// Pure-Dart three-way reconciliation engine for the MarkDeck Android app.
// No IO, no Flutter imports — unit-tested with `flutter test`. The driver in
// driver.dart supplies server/local trees and executes the planned ops.
//
// This is a faithful port of extension/src/reconcile.ts (the TS engine);
// algorithm invariants are locked by the ported Vitest suites and the
// differential fixtures under test/fixtures/engine_cases/.
//
// Model:
//   base  — snapshot of the server tree at the last successful reconcile.
//           In the app, localId == serverId always (we own the local tree),
//           but the field is kept so the algorithm matches the TS engine.
//   server — the server's live tree right now (GET /api/sync/tree).
//   local — the app's live tree right now (SQLite nodes table).
//   touch — tiny journal of local edits since the last reconcile:
//           { localId → { at, removed?, title?, url?, tags?, reordered? } }.
//           Supplies LWW timestamps; NOT an op queue — edits are re-derived
//           by diffing local against base.
//
// The plan is idempotent: reconciling the same three trees twice yields
// zero ops the second time. A failed reconcile never advances base, so
// offline edits replay automatically without a queue or echo guard.

part 'engine_wire.dart';
part 'engine_ops.dart';
part 'engine_helpers.dart';
part 'engine_sweep.dart';
part 'engine_support.dart';
// ---- per-reconcile context ----

class _Ctx {
  _Ctx({
    required this.chromeOps,
    required this.serverOps,
    required this.stats,
    required this.binding,
    required this.reverse,
    required this.serverById,
    required this.localById,
    required this.localChildren,
    required this.serverRank,
    required this.unboundByUrl,
    required this.touch,
    required this.deviceId,
    required this.othersId,
    this.barRootLid,
    this.otherRootLid,
  });

  final List<LocalOp> chromeOps;
  final List<ServerOp> serverOps;
  final SyncStats stats;
  final Map<String, String?> binding; // serverId -> localId as the plan leaves it
  final Map<String, String> reverse; // localId -> serverId
  final Map<String, ServerNode> serverById;
  final Map<String, LocalNode> localById;
  final Map<String, List<LocalNode>> localChildren;
  final Map<String, int> serverRank;
  final Map<String, List<LocalNode>> unboundByUrl;
  final TouchJournal touch;
  final String deviceId;
  final String othersId;
  final String? barRootLid;
  final String? otherRootLid;
  // parents whose child order is re-asserted server-side by this plan's
  // reorder sweep — planPositionOnly suppresses the opposing convergence
  // moves for their children (they would fight the sweep).
  final Set<String> sweptParents = {};
}

/// Plan a reconcile: server ops first (server LWW judges), then local ops.
SyncPlan planSync(PlanInput input) {
  final base = input.base != null && input.base!.head > 0 ? input.base : null;
  final serverById = {for (final n in input.server) n.id: n};
  final localById = {for (final n in input.local) n.id: n};

  final chromeOps = <LocalOp>[];
  final serverOps = <ServerOp>[];
  final stats = SyncStats();

  // serverId -> localId binding as this plan leaves it (seeded from base)
  final binding = <String, String?>{};
  if (base != null) {
    base.entries.forEach((sid, e) => binding[sid] = e.localId);
  }

  // reverse index: localId -> serverId (from base bindings)
  final reverse = <String, String>{};
  binding.forEach((sid, lid) {
    if (lid != null) reverse[lid] = sid;
  });

  // structural binding: app other-bookmarks root ↔ canonical holder
  final otherRootLocal = input.local.where((n) => n.isOtherRoot).firstOrNull;
  if (otherRootLocal != null) {
    binding[input.othersId] = otherRootLocal.id;
    reverse[otherRootLocal.id] = input.othersId;
  }

  final barRootLocal = input.local
      .where((n) => n.parentId.isEmpty && n.type == 'folder' && !identical(n, otherRootLocal))
      .firstOrNull;

  // index local children by parent for move/position planning
  final localChildren = <String, List<LocalNode>>{};
  for (final n in input.local) {
    (localChildren[n.parentId] ??= []).add(n);
  }

  // server children by parent — rank 0..n-1 by position (rank converges;
  // raw positions never do). The canonical holder occupies no slot.
  final serverChildren = <String, List<ServerNode>>{};
  for (final n in input.server) {
    (serverChildren[n.parentId] ??= []).add(n);
  }
  final serverRank = <String, int>{};
  for (final arr in serverChildren.values) {
    arr.sort((a, b) => a.position.compareTo(b.position));
    var rank = 0;
    for (final n in arr) {
      if (n.id == input.othersId) continue;
      serverRank[n.id] = rank++;
    }
  }

  // URL adoption index: unbound local url nodes by normalized url
  final unboundByUrl = <String, List<LocalNode>>{};
  for (final n in input.local) {
    if (n.type != 'url') continue;
    if (reverse.containsKey(n.id)) continue; // already bound via base
    final key = normBookmarkUrl(n.url);
    (unboundByUrl[key] ??= []).add(n);
  }

  final ctx = _Ctx(
    chromeOps: chromeOps,
    serverOps: serverOps,
    stats: stats,
    binding: binding,
    reverse: reverse,
    serverById: serverById,
    localById: localById,
    localChildren: localChildren,
    serverRank: serverRank,
    unboundByUrl: unboundByUrl,
    touch: input.touch,
    deviceId: input.deviceId,
    othersId: input.othersId,
    barRootLid: barRootLocal?.id,
    otherRootLid: otherRootLocal?.id,
  );

  // ---- Pass 0.5: reorder sweep (detection) — see sweepLocalOrder ----
  final sweepPositions = _sweepLocalOrder(ctx, input, base);

  // ---- Pass 1: server-side rows ----
  // Orphan normalization first: a row whose parent id is not itself in the
  // server tree re-parents to top level (matching server Restore semantics).
  final orphanIds = <String>{};
  final normalizedServer = input.server.map((sn) {
    if (sn.parentId.isNotEmpty && !serverById.containsKey(sn.parentId)) {
      orphanIds.add(sn.id);
      return sn.copyWith(parentId: '');
    }
    return sn;
  }).toList();

  for (final sn in normalizedServer) {
    final bEntry = base?.entries[sn.id];
    final localId = binding[sn.id];
    final ln = localId != null ? localById[localId] : null;

    if (bEntry == null) {
      // NEW on the server (was not in base). Bind or create locally.
      // A structurally bound row never creates: the app root IS the bucket.
      if (sn.id == input.othersId && otherRootLocal != null) {
        binding[sn.id] = otherRootLocal.id;
        continue;
      }
      // unbound same-URL local node: adopt it (no duplicate) — the
      // force-resync / first-pair adoption path.
      if (sn.type == 'url') {
        final cand = unboundByUrl[normBookmarkUrl(sn.url)]?.firstOrNull;
        if (cand != null) {
          _adoptBinding(ctx, sn.id, cand, normBookmarkUrl(sn.url));
          // Title divergence on adoption: a journaled local edit NEWER than
          // the server row must PUSH (the pending edit survives forceResync).
          if (cand.title != sn.title) {
            final tt = _touchAt(input.touch, cand.id);
            if (tt > sn.updatedAt) {
              _pushLocalState(ctx, sn, cand, cand.id);
            } else if (input.touch[cand.id] == null) {
              chromeOps.add(LocalUpdate(serverId: sn.id, localId: cand.id, title: sn.title, url: sn.url));
            }
          }
          continue;
        }
      }
      // folders: adopt same-title unbound folder(s) under the same bound
      // parent (two rebuilds converge on one folder shell). DUPLICATE-SAFE
      // (N-to-N, mirrors the TS engine): historical storms leave multiple
      // same-title copies on BOTH sides; the old same.length==1 rule
      // aborted adoption then — every unbound copy re-pushed as a create
      // each reconcile (the 2026-11-30 folder storm). Pair candidates
      // deterministically: both sides sorted by (index/position, id),
      // k-th server row adopts the k-th local copy. NOT for
      // freshly-journaled local folders on a PAIRED device (pending own
      // create racing another device's create). On a FIRST pair
      // (base == null) every local node is pre-pair content being
      // IMPORTED: touch must NOT block adoption there.
      if (sn.type == 'folder') {
        final parentLid = sn.parentId.isEmpty && barRootLocal != null
            ? barRootLocal.id
            : sn.parentId == input.othersId && otherRootLocal != null
                ? otherRootLocal.id
                : binding[sn.parentId];
        if (parentLid != null) {
          final sibs = localChildren[parentLid] ?? const [];
          final same = sibs
              .where((s) => s.type == 'folder' && s.title == sn.title && !reverse.containsKey(s.id))
              .toList();
          if (same.isNotEmpty) {
            final peers = (serverChildren[sn.parentId] ?? const <ServerNode>[])
                .where((x) => x.type == 'folder' && x.title == sn.title)
                .toList()
              ..sort((a, b) {
                final c = a.position.compareTo(b.position);
                if (c != 0) return c;
                return a.id.compareTo(b.id);
              });
            final k = peers.indexWhere((x) => x.id == sn.id);
            final cand = (k >= 0 && k < same.length ? same[k] : null) ?? (same.length == 1 ? same.first : null);
            final candTouch = cand != null ? _touchAt(input.touch, cand.id) : 0;
            final serverNewer = sn.updatedAt > candTouch;
            final pendingOwnCreate =
                base != null && cand != null && input.touch[cand.id] != null && !serverNewer;
            if (cand != null && !pendingOwnCreate) {
              _adoptBinding(ctx, sn.id, cand, normBookmarkUrl(cand.url));
              continue;
            }
          }
        }
      }
      chromeOps.add(_createOpFromServerRow(sn));
      continue;
    }

    // row existed in base: three-way compare
    final serverChanged = !_serverEq(bEntry.server, sn);
    final localChanged = ln != null
        ? _localDiffers(ln, bEntry.server, input.touch, localId)
        : true; // null binding = never placed
    // a placement-only touch (reorder/move journal, content still equal to
    // base) must NOT enter the both-changed LWW branch: its fresh timestamp
    // would out-race a concurrent remote rename and push the stale title
    // back (the recorded same-window rollback, docs/protocol.md 已知边界).
    // The journal vouches PLACEMENT, not content — content belongs to the
    // server (absorb below), the placement axis to the sweep. A real edit
    // (title/url ≠ base, or a removal) keeps the full LWW treatment.
    final rowPlacementOnly =
        ln != null && _placementOnly(ln, bEntry.server, input.touch, localId);

    if (ln == null) {
      // STRUCTURAL GUARD FIRST: the canonical holder is not user data. A
      // removal touch on its mirror row (batch delete reaching the root
      // bucket, or a stray journal) must NEVER plan a server delete — that
      // would destroy the whole other-bookmarks bucket server-side. The
      // row simply re-materializes locally below.
      if (sn.id == input.othersId) {
        if (serverChanged || localId == null) {
          chromeOps.add(_createOpFromServerRow(sn));
        }
        continue;
      }
      // the local node is gone. Distinguish WHY:
      //  - touch says the user deleted it locally AND newer than the server
      //    row → push the delete (deletes are LWW too; a server RESTORE
      //    bumps updatedAt past the deletion and re-creates locally).
      //  - binding null (never placed) → nothing local to lose.
      //  - otherwise vanished un-journaled → recreate from the server row.
      final tRemoved = localId != null ? (input.touch[localId]?.removed ?? false) : false;
      if (localId != null && tRemoved && (input.touch[localId]!.at > sn.updatedAt)) {
        serverOps.add(ServerOp.delete(id: sn.id, updatedAt: input.touch[localId]!.at));
        stats.pushed++;
        continue;
      }
      if (serverChanged || localId == null) {
        chromeOps.add(_createOpFromServerRow(sn));
      } else {
        // unchanged row whose local node vanished without a journal entry:
        // adopt by URL or recreate
        if (sn.type == 'url') {
          final cand = unboundByUrl[normBookmarkUrl(sn.url)]?.firstOrNull;
          if (cand != null) {
            _adoptBinding(ctx, sn.id, cand, normBookmarkUrl(sn.url));
            continue;
          }
        }
        chromeOps.add(_createOpFromServerRow(sn));
      }
      continue;
    }

    // both sides present
    // ORPHAN REPAIR FIRST: a row whose server parent died converges on the
    // app's healthy placement (push the parent fix) regardless of content.
    if (orphanIds.contains(sn.id)) {
      final localParentSid = reverse[ln.parentId] ?? '';
      serverOps.add(ServerOp.update(
        id: sn.id,
        title: ln.title,
        parentId: localParentSid == input.othersId ? input.othersId : '',
        updatedAt: maxInt(_touchAt(input.touch, localId), input.now),
        deviceId: input.deviceId,
        observedRevision: sn.revision,
      ));
      stats.pushed++;
      continue;
    }
    if (serverChanged && localChanged && !rowPlacementOnly) {
      // both moved since base: LWW by timestamps (touch time vs server time)
      final t = _touchAt(input.touch, localId);
      if (t > sn.updatedAt) {
        _pushLocalState(ctx, sn, ln, localId, baseServer: bEntry.server);
      } else {
        _planServerToLocal(ctx, sn, ln, localId, serverRank[sn.id] ?? 0);
      }
    } else if (serverChanged) {
      // server moved on, or the local side is placement-only (content
      // belongs to the server): absorb the server state into the app.
      // The sweptParents set suppresses the position writeback when this
      // same plan's sweep re-asserts the local order for the bucket.
      _planServerToLocal(ctx, sn, ln, localId, serverRank[sn.id] ?? 0);
      // a placement-only row that genuinely moved cross-parent keeps its
      // placement: push the parent axis (base-gating suppresses the
      // content fields — only parentId/position ride). The empty-op guard
      // skips rows whose placement matches the server.
      if (rowPlacementOnly) _pushLocalState(ctx, sn, ln, localId, baseServer: bEntry.server);
    } else if (localChanged) {
      // Guard against re-pushing DOOMED updates: when the local touch is
      // STRICTLY OLDER than the server row, the local content is STALE —
      // absorb the server state instead of re-pushing forever. EQUAL
      // timestamps still push (the server's observedRevision tie rule lets
      // a legitimate follow-up edit win; resync runs sub-second).
      final t = _touchAt(input.touch, localId);
      if (t < sn.updatedAt) {
        _planServerToLocal(ctx, sn, ln, localId, serverRank[sn.id] ?? 0);
      } else {
        _pushLocalState(ctx, sn, ln, localId, baseServer: bEntry.server);
      }
    } else {
      // convergence check: positions may still drift. Structurally bound
      // rows never move — their app position is the root bucket's own.
      if (sn.id != input.othersId) {
        _planPositionOnly(ctx, sn, ln, localId, serverRank[sn.id] ?? 0);
      }
    }
  }

  // ---- Pass 2: rows in base that the server tree no longer carries ----
  final rebindingEntries = <String, BaseEntry>{};
  if (base != null) {
    base.entries.forEach((sid, entry) {
      if (serverById.containsKey(sid)) return; // handled in pass 1
      final localId = binding[sid] ?? entry.localId;
      final ln = localId != null ? localById[localId] : null;

      // UNCONFIRMED MINTED ROW: revision 0 means the server never accepted
      // this create — a pending local ADDITION, not a server deletion.
      // Re-push with the parent re-rooted to the nearest SURVIVING ancestor.
      if (entry.server.revision == 0 && ln != null) {
        var parentSid = '';
        var anc = entry.server.parentId;
        var depth = 0;
        while (anc.isNotEmpty && depth < 50) {
          if (anc.isEmpty || serverById.containsKey(anc) || anc == input.othersId) {
            parentSid = anc;
            break;
          }
          final baseParent = base.entries[anc];
          if (baseParent != null && baseParent.localId != null && localById.containsKey(baseParent.localId)) {
            anc = baseParent.server.parentId;
          } else {
            break;
          }
          depth++;
        }
        final t = _touchAt(input.touch, localId) != 0
            ? _touchAt(input.touch, localId)
            : entry.server.updatedAt;
        if (entry.server.type == 'url') {
          serverOps.add(ServerOp.create(
            id: sid,
            parentId: parentSid,
            type: 'url',
            title: ln.title,
            url: ln.url ?? '',
            position: (ln.index + 1).toDouble(),
            updatedAt: maxInt(t, entry.server.updatedAt),
          ));
        } else {
          serverOps.add(ServerOp.create(
            id: sid,
            parentId: parentSid,
            type: 'folder',
            title: ln.title,
            position: (ln.index + 1).toDouble(),
            updatedAt: maxInt(t, entry.server.updatedAt),
          ));
        }
        stats.pushed++;
        // keep the minted base entry but refresh the projected parent so a
        // rejected push re-plans identically (re-rooted, never as a delete)
        rebindingEntries[sid] = BaseEntry(
          server: entry.server.copyWith(parentId: parentSid),
          localId: ln.id,
        );
        return;
      }

      // server deleted the row. If the local side edited it after base, the
      // local edit wins: push an undelete-style recreate.
      final t = localId != null ? _touchAt(input.touch, localId) : 0;
      // STRUCTURAL GUARD (mirror of pass-1): the canonical holder must not
      // be removed locally when the server row disappears (a server-side
      // soft delete of md-others cascades its children server-side but the
      // holder itself is structural). Removing the mirror holder row would
      // orphan every still-local child of the others bucket exactly like a
      // local parent-only delete does. Keep the row; it re-binds when the
      // server row comes back (restore) or the next full import.
      if (sid == input.othersId) {
        if (ln != null && t > entry.server.updatedAt) {
          serverOps.add(ServerOp.update(
            id: sid,
            title: ln.title,
            undelete: true,
            updatedAt: t,
            deviceId: input.deviceId,
            observedRevision: entry.server.revision,
          ));
          stats.pushed++;
        }
        return;
      }
      if (ln != null && t > entry.server.updatedAt) {
        serverOps.add(ServerOp.update(
          id: sid,
          title: ln.title,
          url: ln.type == 'url' ? (ln.url ?? '') : null,
          undelete: true,
          updatedAt: t,
          deviceId: input.deviceId,
          observedRevision: entry.server.revision,
        ));
        stats.pushed++;
        return;
      }
      // The undelete push already lost once (t <= updatedAt): deletion wins.
      // Plan the local remove (touch consumed so pass 3 does not resurrect
      // the node as a fresh create — that would ping-pong remove/create).
      if (ln != null && localId != null) {
        chromeOps.add(LocalRemove(serverId: sid, localId: ln.id));
        stats.chromeRemoves++;
        binding.remove(sid);
        return;
      }

      // adoption rescue: an unbound local node with the same URL is the same
      // bookmark re-imported — rebind instead of deleting.
      if (entry.server.type == 'url') {
        final cand = unboundByUrl[normBookmarkUrl(entry.server.url)];
        if (cand != null && cand.isNotEmpty) {
          _adoptBinding(ctx, sid, cand.first, normBookmarkUrl(entry.server.url));
          rebindingEntries[sid] = BaseEntry(server: entry.server, localId: cand.first.id);
          return;
        }
      }

      if (ln != null) {
        chromeOps.add(LocalRemove(serverId: sid, localId: ln.id));
        stats.chromeRemoves++;
      }
      // else: local node already gone — binding just dissolves
      binding.remove(sid);
    });
  }

  // ---- Pass 3: local rows with no server counterpart ----
  final excluded = <String>{};
  if (otherRootLocal != null) excluded.add(otherRootLocal.id);
  final barRootId = barRootLocal?.id;
  for (final n in input.local) {
    if (n.parentId.isEmpty) continue; // root buckets
    if (excluded.contains(n.id)) continue;
    if (reverse.containsKey(n.id)) continue; // bound: handled in pass 1/2
    // parent must resolve to an in-scope ancestor (walk up)
    var anc = n.parentId;
    var resolved = false;
    var depth = 0;
    while (anc.isNotEmpty && depth < 50) {
      if (anc == barRootId || anc == otherRootLocal?.id) {
        resolved = true;
        break;
      }
      if (reverse.containsKey(anc)) {
        resolved = true;
        break;
      }
      anc = localById[anc]?.parentId ?? '';
      depth++;
    }
    if (!resolved) continue; // outside the synced scope
    // unbound local node: mint a server id. In the app the local id IS the
    // server id (we own both), but minting stays content-derived so the
    // plan is stable across re-plans — same contract as the TS engine.
    final touchT = _touchAt(input.touch, n.id);
    final t = touchT != 0
        ? touchT
        : (n.dateAdded != null && n.dateAdded! > 0 ? n.dateAdded! : input.now);
    final minted = mintStableId(n);
    binding[minted] = n.id;
    reverse[n.id] = minted;
    // CRITICAL data-loss guard: the local parent may be bound to a row the
    // server has just deleted. Re-root the create to the nearest ancestor
    // the server still holds so content cannot be destroyed by this race.
    var parentSid = '';
    {
      var ancLid = n.parentId;
      var depth2 = 0;
      while (ancLid.isNotEmpty && depth2 < 50) {
        final sid = reverse[ancLid];
        if (sid != null) {
          if (sid == input.othersId) {
            parentSid = input.othersId;
            break;
          }
          // live on the server, OR minted earlier in THIS pass (parents
          // precede children in the local walk)
          final mintedQueued = serverOps.any((o) => o.op == 'create' && o.id == sid);
          if (serverById.containsKey(sid) || mintedQueued) {
            parentSid = sid;
            break;
          }
          // bound but server-deleted: walk further up the LOCAL chain
          ancLid = localById[ancLid]?.parentId ?? '';
          depth2++;
          continue;
        }
        if (ancLid == barRootId) {
          parentSid = '';
          break;
        }
        if (ancLid == otherRootLocal?.id) {
          parentSid = input.othersId;
          break;
        }
        ancLid = localById[ancLid]?.parentId ?? '';
        depth2++;
      }
    }
    final tags = input.touch[n.id]?.tags;
    if (n.type == 'url') {
      serverOps.add(ServerOp.create(
        id: minted,
        parentId: parentSid,
        type: 'url',
        title: n.title,
        url: n.url ?? '',
        position: (n.index + 1).toDouble(),
        tags: tags,
        updatedAt: t,
      ));
    } else {
      serverOps.add(ServerOp.create(
        id: minted,
        parentId: parentSid,
        type: 'folder',
        title: n.title,
        position: (n.index + 1).toDouble(),
        tags: tags,
        updatedAt: t,
      ));
    }
    stats.pushed++;
  }

  // ---- topology: local creates must be parent-first ----
  final orderedChrome = _topoSortChrome(chromeOps);

  // ---- new base: server tree as-is + bindings established by this plan ----
  final newBaseEntries = <String, BaseEntry>{};
  for (final sn in input.server) {
    newBaseEntries[sn.id] = BaseEntry(server: sn, localId: binding[sn.id]);
  }
  // rows this plan PUSHES as creates (minted ids) must enter the new base
  // too — otherwise the next reconcile re-plans them (duplicate-create churn)
  for (final o in serverOps) {
    if (o.op != 'create') continue;
    if (newBaseEntries.containsKey(o.id)) continue;
    newBaseEntries[o.id] = BaseEntry(
      server: ServerNode(
        id: o.id,
        parentId: o.parentId ?? '',
        type: o.type ?? 'url',
        title: o.title ?? '',
        url: (o.url == null || o.url!.isEmpty) ? null : o.url,
        position: o.position ?? 0,
        revision: 0,
        updatedAt: o.updatedAt,
        deviceId: input.deviceId,
      ),
      localId: binding[o.id],
    );
  }
  newBaseEntries.addAll(rebindingEntries);

  // ---- merge the sweep's target positions into the ops ----
  // One op per row per batch: a row with a content op absorbs its swept
  // position; a row with no content op gets a position-only op. "Needs
  // writing" is judged by RANK, never by the raw position.
  sweepPositions.forEach((sid, slot) {
    final sn = serverById[sid];
    if (sn == null) return;
    final slotChanged = (ctx.serverRank[sid] ?? slot - 1) != slot - 1 ||
        (sn.position - slot).abs() >= 0.0001;
    final existing = serverOps.where((o) => o.op == 'update' && o.id == sid).firstOrNull;
    if (existing != null) {
      // a real drift must survive the merge; an equal-value write would
      // only churn the row's LWW clock
      if (slotChanged) {
        existing.setPosition(slot);
        stats.positionPushes++;
      }
      return;
    }
    if (!slotChanged) return; // already exact on the server
    final localId = binding[sid];
    final t = (localId != null ? (input.touch[localId]?.at ?? 0) : 0) != 0
        ? input.touch[localId]!.at
        : input.now;
    serverOps.add(ServerOp.update(
      id: sid,
      position: slot.toDouble(),
      updatedAt: maxInt(t, input.now),
      deviceId: input.deviceId,
      observedRevision: sn.revision,
    ));
    stats.positionPushes++;
  });

  stats.planned = orderedChrome.length + serverOps.length;
  return SyncPlan(
    chromeOps: orderedChrome,
    serverOps: serverOps,
    newBaseEntries: newBaseEntries,
    stats: stats,
  );
}

// ---- planning helpers ----

LocalCreate _createOpFromServerRow(ServerNode sn) => LocalCreate(
      serverId: sn.id,
      parentServerId: sn.parentId,
      type: sn.type,
      title: sn.title,
      url: sn.url,
      index: maxInt(0, sn.position.round() - 1),
    );

void _adoptBinding(_Ctx ctx, String sid, LocalNode cand, String urlKey) {
  ctx.binding[sid] = cand.id;
  ctx.reverse[cand.id] = sid;
  ctx.unboundByUrl.remove(urlKey);
  ctx.stats.adopted++;
}

// apply server state to the local tree (update/move/remove-and-recreate).
// URL changes re-materialize the row (matching the TS engine's chrome
// constraint — the app could update in place, but the ops stay identical
// so the differential fixtures hold for both engines).
void _planServerToLocal(_Ctx ctx, ServerNode sn, LocalNode ln, String? localId, int rank) {
  final urlChanged = sn.type == 'url' && normBookmarkUrl(ln.url) != normBookmarkUrl(sn.url);
  if (urlChanged) {
    ctx.chromeOps.add(LocalRemove(serverId: sn.id, localId: localId));
    ctx.stats.chromeRemoves++;
    ctx.chromeOps.add(LocalCreate(
      serverId: sn.id,
      parentServerId: sn.parentId,
      type: 'url',
      title: sn.title,
      url: sn.url,
      index: rank,
    ));
    ctx.stats.chromeCreates++;
    return;
  }
  if (ln.title != sn.title) {
    ctx.chromeOps.add(LocalUpdate(serverId: sn.id, localId: localId, title: sn.title, url: sn.url));
    ctx.stats.chromeUpdates++;
  }
  _planPositionOnly(ctx, sn, ln, localId, rank);
}

void _planPositionOnly(_Ctx ctx, ServerNode sn, LocalNode ln, String? localId, int rank) {
  if (ctx.sweptParents.contains(ln.parentId)) return;
  final parentCheck = _localParentMatchesServer(ln, sn.parentId, ctx);
  final parentMismatch = parentCheck == false; // null = undecidable → abstain
  if (ln.index != rank || parentMismatch) {
    ctx.chromeOps.add(LocalMove(
      serverId: sn.id,
      localId: localId,
      parentServerId: sn.parentId,
      index: rank,
    ));
    ctx.stats.chromeMoves++;
  }
}

// push the local node's content to the server. A local MOVE must carry
// the new parent's server id (the browser-only parentId → server id
// translation runs through the binding maps). Content fields ride ONLY on
// an actual difference from the BASE snapshot — a placement-only touch
// (a reorder journal on the parent, a plain move) vouches no content
// edit: carrying the local (stale) title here rolled back a concurrent
// remote rename within the same LWW window (see docs/protocol.md
// 「已知边界」). Omitted fields keep the server row's values (BatchOp
// merges per-field), and the next reconcile converges the mirror onto
// the remote rename through the content pass. A row with no base entry
// (adoption path) has no three-way baseline: the upstream LWW gate
// already decided the local side wins, so the original always-carry
// semantics hold there. TITLE rides on a real base divergence; URL the
// same; position rides only on a parent change (within-bucket slots
// belong to the sweep merge, which sees the FULL local sequence).
//
// Parent resolution covers the STRUCTURAL roots: the app's synthetic bar
// root ('root') maps to server '' and the other-bookmarks holder maps to
// othersId. Without this, a cross-bucket move into/out of the bar root
// resolves localParentSid = null → parentChanged = false → the update op
// ships WITHOUT parentId; the server leaves the row in the old bucket but
// bumps its updatedAt, and the NEXT reconcile then sees server-newer and
// LocalMoves the row BACK into the old bucket — the user's move visibly
// "bounces" one sync cycle after landing. (Extension never hits this: the
// browser cannot move rows across the bar-root scope; the app can.)
void _pushLocalState(_Ctx ctx, ServerNode sn, LocalNode ln, String? localId, {ServerNode? baseServer}) {
  final touchAt = _touchAt(ctx.touch, localId);
  final t = touchAt != 0 ? touchAt : ((ln.dateAdded ?? 0) > 0 ? ln.dateAdded! : DateTime.now().millisecondsSinceEpoch ~/ 1000);
  var localParentSid = ctx.reverse[ln.parentId];
  if (localParentSid == null) {
    if (ctx.barRootLid != null && ln.parentId == ctx.barRootLid) {
      localParentSid = ''; // synthetic bar root ↔ server top level
    } else if (ctx.otherRootLid != null && ln.parentId == ctx.otherRootLid) {
      localParentSid = ctx.othersId; // other-bookmarks holder
    }
  }
  final parentChanged = localParentSid != null && localParentSid != sn.parentId;
  // Content fields ride ONLY on an actual difference from the BASE
  // snapshot — a placement-only touch (reorder journal on the parent, a
  // plain move) vouches no content edit: carrying the local (stale) title
  // here rolled back a concurrent remote rename within the same LWW
  // window (docs/protocol.md 已知边界). Omitted fields keep the server
  // row's values (BatchOp merges per-field); the next reconcile converges
  // the mirror onto the remote rename. No base entry (adoption path) = no
  // three-way baseline: the upstream LWW gate decided the local side wins,
  // so the original always-carry semantics hold there.
  final tags = ctx.touch[localId]?.tags;
  final titleChanged = baseServer != null ? ln.title != baseServer.title : true;
  final urlChanged = ln.url != null &&
      (baseServer != null
          ? normBookmarkUrl(ln.url) != normBookmarkUrl(baseServer.url)
          : normBookmarkUrl(ln.url) != normBookmarkUrl(sn.url));
  final hasTags = tags != null && tags.isNotEmpty;
  // a placement-only touch on a parent whose bucket the sweep did NOT
  // claim (drift == 0) plans an op with no content and no slot —
  // semantically empty. Emitting it would burn the row's LWW clock for
  // nothing and make `pushed` lie; skipping lets the content pass absorb
  // the remote state (the touch is consumed below either way). A pending
  // tags push is app-side content (the TS engine has no tags axis) and
  // must always ride, so it exempts the op from the empty guard.
  if (!titleChanged && !urlChanged && !parentChanged && !hasTags) return;
  ctx.serverOps.add(ServerOp.update(
    id: sn.id,
    title: titleChanged ? ln.title : null,
    url: urlChanged ? ln.url : null,
    parentId: parentChanged ? localParentSid : null,
    position: parentChanged ? (ln.index + 1).toDouble() : null,
    tags: hasTags ? tags : null,
    updatedAt: t,
    deviceId: ctx.deviceId,
    observedRevision: sn.revision,
  ));
  ctx.stats.pushed++;
}
