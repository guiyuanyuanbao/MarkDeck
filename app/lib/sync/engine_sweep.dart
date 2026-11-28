part of 'engine.dart'; // reorder sweep + topology

// ---- reorder sweep: local child order → server positions ----

// Detect local reordering and record the new child order for the server.
// Returns target slots (serverId → 1-based slot); the caller merges them
// into the final op set. Preconditions per bucket (all must hold):
//   - real parent in the sync scope;
//   - the local bucket is fully populated (every child bound or pending
//     pass-3 create; every live server child present locally);
//   - the local sequence and the server rank sequence differ;
//   - the touch journal vouches a reorder/move since the last reconcile;
//   - LWW gate: the newest touch beats any sibling edited remotely since
//     base (per-row) and the newest remote edit overall (bucket-level).
Map<String, double> _sweepLocalOrder(
  _Ctx ctx,
  PlanInput input,
  Base? base,
) {
  // bucket the server tree by parent once (rank-ordered)
  final serverKidsByParent = <String, List<ServerNode>>{};
  for (final sn in input.server) {
    (serverKidsByParent[sn.parentId] ??= []).add(sn);
  }
  for (final arr in serverKidsByParent.values) {
    arr.sort((a, b) => a.position.compareTo(b.position));
  }

  // candidate buckets: bar root + other root + every folder bound to a row
  // the current tree still carries
  final buckets = <({String serverParentId, String localParentId})>[];
  if (ctx.barRootLid != null) {
    buckets.add((serverParentId: '', localParentId: ctx.barRootLid!));
  }
  if (ctx.otherRootLid != null) {
    buckets.add((serverParentId: ctx.othersId, localParentId: ctx.otherRootLid!));
  }
  ctx.binding.forEach((sid, lid) {
    if (lid == null) return;
    final sn = ctx.serverById[sid];
    if (sn != null && sn.type == 'folder' && input.server.any((x) => x.id == sid)) {
      buckets.add((serverParentId: sid, localParentId: lid));
    }
  });

  final positions = <String, double>{};
  for (final bucket in buckets) {
    final localKids = [...(ctx.localChildren[bucket.localParentId] ?? const <LocalNode>[])]
      ..sort((a, b) => a.index.compareTo(b.index));
    final serverKids = (serverKidsByParent[bucket.serverParentId] ?? const <ServerNode>[])
        .where((k) => k.id != ctx.othersId)
        .toList();
    if (bucket.serverParentId.isEmpty && localKids.isEmpty) continue;
    if (bucket.serverParentId.isNotEmpty &&
        bucket.serverParentId != ctx.othersId &&
        serverKids.isEmpty &&
        localKids.isEmpty) {
      continue;
    }

    // full-population checks (see the TS engine for the reasoning)
    var complete = true;
    for (final k in localKids) {
      if (ctx.touch[k.id]?.removed ?? false) continue; // pending remove
      if (!ctx.reverse.containsKey(k.id)) continue; // pending create: participates
      final boundSid = ctx.reverse[k.id]!;
      if (!ctx.serverById.containsKey(boundSid)) {
        complete = false; // stale binding
        break;
      }
    }
    if (!complete) continue;
    for (final sk in serverKids) {
      final lid = ctx.binding[sk.id];
      final ln = lid != null ? ctx.localById[lid] : null;
      if (ln == null) {
        // never placed (pass 1 creates — transient) or VACATING (its node
        // was deleted; pass 2 removes both sides — must not block sweep)
        if (lid != null && (ctx.touch[lid]?.removed ?? false)) continue;
        complete = false;
        break;
      }
      if (ln.parentId != bucket.localParentId) {
        complete = false;
        break;
      }
    }
    if (!complete) continue;

    // Touch vouch: reorder journal on the PARENT or a move journal on any
    // CHILD newer than the last successful reconcile.
    final head = base?.head ?? 0;
    var newestTouch = 0;
    var vouched = head > 0 &&
        (ctx.touch[bucket.localParentId]?.reordered ?? false) &&
        (ctx.touch[bucket.localParentId]?.at ?? 0) > 0;
    for (final s in localKids) {
      final t = ctx.touch[s.id]?.at ?? 0;
      if (ctx.touch[s.id]?.removed ?? false) continue; // deleted rows never vouch
      if (t > 0) vouched = vouched || t > 0;
      if (t > newestTouch) newestTouch = t;
    }
    if (!vouched || newestTouch == 0) continue;

    // per-sibling drift over the FULL local sequence
    final sweep = <({ServerNode sn, double slot})>[];
    var driftedCount = 0;
    var target = 0;
    for (final ln in localKids) {
      if (ctx.touch[ln.id]?.removed ?? false) continue; // pending remove: skip slot
      final sid = ctx.reverse[ln.id];
      final sn = sid != null ? ctx.serverById[sid] : null;
      if (sn == null) {
        target++; // pending create: its slot is index+1 via the create op
        continue;
      }
      final drift = target != (ctx.serverRank[sid] ?? target);
      if (drift) driftedCount++;
      sweep.add((sn: sn, slot: (target + 1).toDouble()));
      target++;
    }
    if (driftedCount == 0) continue;

    // LWW gate (sequence-level, two checks)
    var remoteConflictAt = 0;
    var staleSweep = false;
    for (final s in sweep) {
      final baseAt = base?.entries[s.sn.id]?.server.updatedAt ?? 0;
      if (s.sn.updatedAt > baseAt) {
        // remotely edited since base: the drag must be strictly newer
        final lid = ctx.binding[s.sn.id];
        final t = (lid != null ? (ctx.touch[lid]?.at ?? 0) : 0) != 0
            ? ctx.touch[lid]!.at
            : newestTouch;
        if (t <= s.sn.updatedAt) {
          staleSweep = true;
          break;
        }
        if (s.sn.updatedAt > remoteConflictAt) remoteConflictAt = s.sn.updatedAt;
      }
    }
    if (staleSweep) continue;
    if (newestTouch <= remoteConflictAt) continue;

    // re-assert the local order server-side
    for (final s in sweep) {
      positions[s.sn.id] = s.slot;
    }
    ctx.sweptParents.add(bucket.localParentId);
  }
  return positions;
}

// ---- topology: parents before children (local creates) ----

List<LocalOp> _topoSortChrome(List<LocalOp> ops) {
  final creates = ops.whereType<LocalCreate>().toList();
  final others = ops.where((o) => o is! LocalCreate).toList();
  if (creates.isEmpty) return ops;

  // Kahn's algorithm over the create set
  final createByServerId = {for (final c in creates) c.serverId: c};
  final deps = <String, Set<String>>{};
  for (final c in creates) {
    final d = deps[c.serverId] ??= {};
    if (createByServerId.containsKey(c.parentServerId) && c.parentServerId != c.serverId) {
      d.add(c.parentServerId);
    }
  }
  final out = <LocalOp>[];
  final ready = creates.where((c) => (deps[c.serverId]?.length ?? 0) == 0).toList();
  final pending = creates
      .where((c) => (deps[c.serverId]?.length ?? 0) > 0)
      .map((c) => c.serverId)
      .toSet();
  final queue = <LocalCreate>[...ready];
  while (queue.isNotEmpty) {
    final c = queue.removeAt(0);
    out.add(c);
    for (final sid in pending.toList()) {
      final d = deps[sid];
      if (d != null && d.remove(c.serverId) && d.isEmpty) {
        pending.remove(sid);
        queue.add(createByServerId[sid]!);
      }
    }
  }
  if (pending.isNotEmpty) {
    // cycle: cannot happen in a tree, but never hang
    for (final sid in pending) {
      out.add(createByServerId[sid]!);
    }
  }
  return [...out, ...others];
}
