import 'dart:async';

import 'dart:convert';

import 'package:drift/drift.dart';

import '../api/sync_api.dart';
import '../store/database.dart' hide BaseEntry;
import 'engine.dart';

/// Local projection of the sync state: what the engine needs to see as the
/// "local tree", derived from the SQLite mirror.
///
/// In the app the local tree IS the mirror: the root buckets are synthetic
/// (the app has no browser bookmark bar), so the adapter supplies:
///   - a synthetic bar root (id 'root', parentId '', folder)
///   - the canonical holder row (id othersId) marked isOtherRoot
///   - every mirror row as a child, its index = rank among siblings by
///     position (the mirror stores server positions; the sweep compares
///     ranks, which is exactly what position ordering yields)
class LocalTreeSource {
  LocalTreeSource(this._db);
  final AppDatabase _db;

  static const barRootId = 'root';

  Future<List<LocalNode>> load(String othersId) async {
    final rows = await _db.allNodes();

    // group children by parent, sorted by position then created (server order)
    final byParent = <String, List<Node>>{};
    for (final r in rows) {
      (byParent[r.parentId] ??= []).add(r);
    }
    for (final arr in byParent.values) {
      arr.sort((a, b) {
        final c = a.position.compareTo(b.position);
        if (c != 0) return c;
        return a.createdAt.compareTo(b.createdAt);
      });
    }

    final out = <LocalNode>[
      // synthetic bar root: server top-level rows (parentId '') live here
      LocalNode(
        id: barRootId,
        parentId: '',
        type: 'folder',
        title: '书签栏',
        index: 0,
      ),
    ];

    // the canonical holder is structurally bound: emit it as the other root
    final hasHolder = rows.any((r) => r.id == othersId);
    if (hasHolder) {
      out.add(LocalNode(
        id: othersId,
        parentId: '',
        type: 'folder',
        title: '其他书签',
        index: 0,
        isOtherRoot: true,
      ));
    }

    for (final r in rows) {
      if (r.id == othersId) continue; // the root bucket itself
      final siblings = byParent[r.parentId == '' ? '' : r.parentId] ?? const <Node>[];
      final index = siblings.indexWhere((s) => s.id == r.id);
      out.add(LocalNode(
        id: r.id,
        parentId: r.parentId.isEmpty ? barRootId : r.parentId,
        type: r.type,
        title: r.title,
        url: r.url,
        index: index < 0 ? 0 : index,
        dateAdded: r.createdAt, // pass-3 creates carry the row clock
      ));
    }
    return out;
  }
}

/// The reconcile driver: fetch server tree → plan → push server ops →
/// execute local ops → advance base (only on success). Single-flight so
/// WS bursts cannot interleave. Mirrors extension/src/background.ts
/// reconcileOnce semantics.
class SyncDriver {
  SyncDriver({
    required this.api,
    required this.db,
    required this.deviceId,
    required this.othersId,
  }) : _local = LocalTreeSource(db);

  final SyncApi api;
  final AppDatabase db;
  final String deviceId;
  String othersId;
  final LocalTreeSource _local;

  bool _running = false;
  bool _again = false;
  Timer? _debounce;
  Timer? _poll;
  StreamSubscription<int>? _ws;

  /// Status surface for the UI chip.
  SyncStatus status = SyncStatus.unconfigured;
  String? lastError;
  DateTime? lastSuccessAt;
  SyncStats? lastStats;

  /// Server ids whose ops the last apply REJECTED (per-op win=false /
  /// error). Surfaced for UI feedback — a silently dropped position push
  /// reads to the user as "dragging does nothing".
  List<String> lastRejects = const [];

  final _statusController = StreamController<SyncStatus>.broadcast();
  Stream<SyncStatus> get statusStream => _statusController.stream;

  /// Invoked after every successful reconcile cycle — observers hook
  /// "server data may have changed" side-effects here (e.g. the trash
  /// view refetches, since the mirror only holds live rows).
  void Function()? onSynced;

  void _setStatus(SyncStatus s, {String? error}) {
    status = s;
    lastError = error;
    _statusController.add(s);
  }

  /// Start WS listening + the 1-minute fallback poll (extension md-poll).
  /// Idempotent: repeated calls (boot, resume-after-pause) cancel the old
  /// poll/socket first so timers never stack.
  void start() {
    _connectWs();
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(reconcile('poll'));
    });
  }

  void stop() {
    _ws?.cancel();
    _ws = null;
    _poll?.cancel();
    _poll = null;
    _debounce?.cancel();
    _debounce = null;
  }

  /// Terminal teardown: stop() plus closing the status broadcast stream.
  /// AppController.dispose() calls this; further _setStatus calls after it
  /// would throw on a closed controller.
  void dispose() {
    stop();
    _statusController.close();
  }

  void _connectWs() {
    _ws?.cancel();
    try {
      _ws = api.revisions().listen(
        (_) {
          _wsAttempts = 0; // a live frame proves the connection is healthy
          _schedule('ws-rev');
        },
        onError: (_) {
          // a revoked token must not be masked as a network outage (and
          // must not keep re-authenticating every backoff tick)
          if (status == SyncStatus.unauthorized) return;
          _setStatus(SyncStatus.disconnected);
          _reconnectLater(_wsAttempts++);
        },
        onDone: () {
          // extension parity (background.ts): never downgrade unauthorized
          // to disconnected, never keep retrying a dead token
          if (status == SyncStatus.unauthorized) return;
          if (status != SyncStatus.unconfigured) {
            _setStatus(SyncStatus.disconnected);
            _reconnectLater(_wsAttempts++);
          }
        },
      );
    } catch (e) {
      if (status != SyncStatus.unauthorized) {
        _setStatus(SyncStatus.disconnected, error: '$e');
        _reconnectLater(_wsAttempts++);
      }
    }
  }

  void _reconnectLater([int attempt = 0]) {
    final delay = backoffDelayMs(attempt);
    Timer(Duration(milliseconds: delay), () {
      if (status != SyncStatus.unconfigured) _connectWs();
    });
  }

  /// Track consecutive WS failures so the backoff actually escalates
  /// across retries (fixed attempt=0 forever meant a dead server was
  /// re-probed every ~0.75-1.25s, hammering both ends).
  int _wsAttempts = 0;

  /// Debounced reconcile (WS rev bursts collapse into one run).
  void _schedule(String reason) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () {
      unawaited(reconcile(reason));
    });
  }

  /// Journal a local edit so the next reconcile pushes it with the right
  /// LWW timestamp. Not an op queue — the engine re-derives the diff.
  ///
  /// Patch semantics: omitted fields keep any value already journaled on
  /// this row (insertOnConflictUpdate with Value.absent). A drag reorder
  /// right after a tag edit must not erase the pending tags push.
  Future<void> journalTouch(
    String id, {
    bool removed = false,
    String? title,
    String? url,
    List<String>? tags,
    bool reordered = false,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await db.into(db.touches).insertOnConflictUpdate(TouchesCompanion.insert(
      id: id,
      at: Value(now),
      removed: Value(removed),
      title: title == null ? const Value.absent() : Value(title),
      url: url == null ? const Value.absent() : Value(url),
      tags: tags == null ? const Value.absent() : Value(jsonEncode(tags)),
      reordered: Value(reordered),
    ));
    _schedule('local-edit');
  }

  /// Journal a reorder of a parent's children (mirror-level sort).
  Future<void> journalReorder(String parentId) async {
    await journalTouch(parentId, reordered: true, title: null);
  }

  /// The reconcile cycle. Re-entrant calls coalesce (single-flight + rerun).
  Future<void> reconcile(String reason) async {
    if (!status.canSync) {
      // unconfigured: enter the cycle optimistically — a 401 mid-cycle flips
      // unauthorized, any other failure flips disconnected. Every other
      // non-syncable state (unauthorized) stays blocked.
      if (status != SyncStatus.unconfigured) return;
    }
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      await _once(reason);
      // capture-and-clear: a request arriving during the coalesced rerun
      // must arm the NEXT rerun, not be swallowed by this one
      final rerun = _again;
      _again = false;
      if (rerun) {
        await _once('coalesced');
      }
      onSynced?.call();
    } catch (e) {
      // a failed reconcile never advances base: offline edits replay
      final msg = e.toString();
      if (msg.contains('401') || msg.contains('revoked')) {
        _setStatus(SyncStatus.unauthorized, error: msg);
      } else {
        _setStatus(SyncStatus.disconnected, error: msg);
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _once(String reason) async {
    final tree = await api.tree();
    othersId = tree.othersId;

    final base = await _loadBase();
    final touch = await _loadTouch();
    final local = await _local.load(othersId);

    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final plan = planSync(PlanInput(
      server: [for (final b in tree.nodes) _toServerNode(b)],
      local: local,
      base: base,
      touch: touch,
      deviceId: deviceId,
      now: now,
      othersId: othersId,
    ));
    lastStats = plan.stats;

    // 1. push server ops first — the server's LWW judges each one
    lastRejects = const [];
    List<Map<String, dynamic>> opBatch = const [];
    ApplyResult? result;
    if (plan.serverOps.isNotEmpty) {
      opBatch = [for (final o in plan.serverOps) o.toJson(deviceId)];
      result = await api.apply(opBatch);
      // per-op rejection is normal LWW loss, but silently swallowing it
      // turns "drag did nothing" into a mystery: surface the ids. The
      // server reports LWW losses as {win:false} with error OMITTED
      // (batch.go win:false branches carry no error) — filtering on
      // error != null missed every real loss and kept only hard failures.
      lastRejects = [
        for (final r in result.results)
          if (!r.win) r.id,
      ];
    }

    // 2. execute local ops against the SQLite mirror
    await _executeLocalOps(plan.chromeOps);

    // 2.5 pull server tags into the mirror. The engine's wire types carry no
    // tags (byte-equality with the TS engine is frozen), so tags flow
    // server→app only through this driver-level patch. Rows with a pending
    // tag touch are skipped — our own push wins until the server answers.
    await _syncServerTags(tree.nodes);

    // 3. both sides succeeded → advance base and clear consumed touches
    // head: prefer the apply response's post-apply head (the extension's
    // `newHead ?? data.head`); tree.head alone would lag by the number of
    // ops this very batch applied.
    final newHead =
        (result != null && result.head > tree.head) ? result.head : tree.head;
    await _advanceBase(plan, newHead);
    // Clear ONLY the touches this plan actually saw. A journalTouch that
    // lands mid-cycle (user edit while the reconcile is in flight) arrives
    // after _loadTouch() snapshotted — a blanket delete would destroy its
    // LWW voucher and the next plan would absorb the server state over the
    // user's edit (silent revert). Removal tombstones are cleared with the
    // rest: if the delete push won, the row is gone server-side too (pass-2
    // handles the base entry); if it lost, the recreate-from-server path
    // converges the mirror without a stale tombstone blocking it.
    final loadedTouchIds = touch.keys.toList();
    if (loadedTouchIds.isNotEmpty) {
      await (db.delete(db.touches)..where((t) => t.id.isIn(loadedTouchIds))).go();
    }

    _setStatus(SyncStatus.online);
    lastSuccessAt = DateTime.now();
    if (plan.stats.planned > 0) {
      _debounce?.cancel();
    }
  }

  ServerNode _toServerNode(ServerBookmark b) => ServerNode(
        id: b.id,
        parentId: b.parentId,
        type: b.type,
        title: b.title,
        url: b.url,
        position: b.position,
        revision: b.revision,
        updatedAt: b.updatedAt,
        deviceId: b.deviceId,
      );

  Future<Base?> _loadBase() async {
    final head = await db.metaInt('head');
    if (head == 0) return null;
    final others = await db.metaValue('others_id') ?? othersId;
    final rows = await db.select(db.baseEntries).get();
    final entries = <String, BaseEntry>{};
    for (final r in rows) {
      final j = jsonDecode(r.serverJson) as Map<String, dynamic>;
      entries[r.serverId] = BaseEntry(
        server: ServerNode.fromJson(j),
        // the stored localId is the mirror row this server row is bound to
        // (== serverId for rows absorbed from the server; App-created rows
        // keep their own timestamp-hash id)
        localId: r.localId ?? r.serverId,
        appliedAt: r.appliedAt,
      );
    }
    return Base(head: head, othersId: others, entries: entries);
  }

  Future<TouchJournal> _loadTouch() async {
    final rows = await db.select(db.touches).get();
    final out = <String, TouchEntry>{};
    for (final r in rows) {
      out[r.id] = TouchEntry(
        at: r.at,
        removed: r.removed,
        title: r.title,
        url: r.url,
        tags: r.tags == null ? null : (jsonDecode(r.tags!) as List).cast<String>(),
        reordered: r.reordered,
      );
    }
    return out;
  }

  Future<void> _executeLocalOps(List<LocalOp> ops) async {
    // creates are topologically ordered by the engine (parents first)
    for (final op in ops) {
      // locate the mirror row via the op's LOCAL id when the engine provides
      // one (App-created rows keep their own id, which differs from the
      // minted server id); rows absorbed from the server have
      // localId == serverId.
      switch (op) {
        case LocalCreate(:final serverId, :final parentServerId, :final type, :final title, :final url, :final index):
          final pos = await _positionFor(parentServerId, index);
          await db.into(db.nodes).insertOnConflictUpdate(NodesCompanion.insert(
                id: serverId,
                parentId: Value(parentServerId),
                type: type,
                title: title,
                url: Value(url),
                position: Value(pos),
                createdAt: Value(DateTime.now().millisecondsSinceEpoch ~/ 1000),
              ));
        case LocalUpdate(:final serverId, :final localId, :final title, :final url):
          final rowId = localId ?? serverId;
          await (db.update(db.nodes)..where((n) => n.id.equals(rowId))).write(
            NodesCompanion(
              title: Value(title),
              url: url == null ? const Value.absent() : Value(url),
            ),
          );
        case LocalMove(:final serverId, :final localId, :final parentServerId, :final index):
          final rowId = localId ?? serverId;
          final pos = await _positionFor(parentServerId, index);
          await (db.update(db.nodes)..where((n) => n.id.equals(rowId))).write(
            NodesCompanion(parentId: Value(parentServerId), position: Value(pos)),
          );
        case LocalRemove(:final serverId, :final localId):
          // the server tree is the truth: a mirror row the server dropped is
          // gone here too (the server holds it in its own trash)
          final rowId = localId ?? serverId;
          await (db.delete(db.nodes)..where((n) => n.id.equals(rowId))).go();
      }
    }
  }

  /// Recompute a position for the slot [index] under [parentId].
  Future<double> _positionFor(String parentId, int index) async {
    final sibs = await (db.select(db.nodes)..where((n) => n.parentId.equals(parentId))).get();
    sibs.sort((a, b) => a.position.compareTo(b.position));
    if (sibs.isEmpty) return 1.0;
    if (index <= 0) return sibs.first.position - 1.0;
    if (index >= sibs.length) return sibs.last.position + 1.0;
    return (sibs[index - 1].position + sibs[index].position) / 2.0;
  }

  /// Patch mirror tags from the server tree (web/plugin tag edits, tag
  /// renames and first-pull tags). The engine never plans tag ops itself —
  /// its wire types have no tags field — so tags flow server→app only
  /// through this driver-level patch. LWW-safe: rows whose touch journal
  /// carries a pending tag push are skipped this cycle; if that push loses
  /// LWW server-side, the next cycle (touches cleared) adopts the server's
  /// answer here.
  ///
  /// Same treatment for note/favorite: server-only fields in the engine
  /// contract, mirrored down driver-side whenever the row has no pending
  /// touch at all (any pending touch means this device may be mid-edit on
  /// the row; adopting server values then could clobber it).
  Future<void> _syncServerTags(List<ServerBookmark> nodes) async {
    if (nodes.isEmpty) return;
    final touches = await db.select(db.touches).get();
    final pendingTag = {for (final t in touches) if (t.tags != null) t.id};
    final pendingAny = {for (final t in touches) t.id};
    final rows = {for (final r in await db.allNodes()) r.id: r};
    // server id -> mirror row id. Rows the app created locally keep their
    // UI-minted mirror id while the engine pushes them under a minted
    // server id; the binding lives in base_entries.localId (rows absorbed
    // from the server have localId == serverId).
    final binding = {
      for (final b in await db.select(db.baseEntries).get())
        b.serverId: b.localId ?? b.serverId,
    };
    for (final n in nodes) {
      final rowId = binding[n.id] ?? n.id;
      final row = rows[rowId];
      if (row == null) continue; // not placed yet (pending pass-3 create)
      if (!pendingTag.contains(n.id)) {
        List<String> cur;
        try {
          cur = (jsonDecode(row.tags) as List).cast<String>();
        } on FormatException {
          cur = const [];
        }
        final srv = n.tags;
        var same = cur.length == srv.length;
        for (var i = 0; same && i < srv.length; i++) {
          if (cur[i] != srv[i]) same = false;
        }
        if (!same) {
          // write through the MIRROR id (row.id), not the server id: for
          // app-created rows the mirror row keeps its UI-minted id
          await (db.update(db.nodes)..where((r) => r.id.equals(row.id)))
              .write(NodesCompanion(tags: Value(jsonEncode(srv))));
        }
      }
      if (!pendingAny.contains(n.id)) {
        final noteDirty = row.note != n.note;
        final favDirty = row.favorite != n.favorite;
        if (noteDirty || favDirty) {
          await (db.update(db.nodes)..where((r) => r.id.equals(row.id))).write(
            NodesCompanion(
              note: noteDirty ? Value(n.note) : const Value.absent(),
              favorite: favDirty ? Value(n.favorite) : const Value.absent(),
            ),
          );
        }
      }
    }
  }

  Future<void> _advanceBase(SyncPlan plan, int head) async {
    await db.transaction(() async {
      await db.delete(db.baseEntries).go();
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      for (final e in plan.newBaseEntries.entries) {
        await db.into(db.baseEntries).insert(BaseEntriesCompanion.insert(
              serverId: e.key,
              serverJson: jsonEncode(e.value.server.toJson()),
              localId: Value(e.value.localId),
              appliedAt: Value(now),
            ));
      }
      await db.setMetaInt('head', head);
      await db.setMetaValue('others_id', othersId);
    });
  }
}

enum SyncStatus {
  unconfigured, // no pair yet
  online,
  disconnected, // network/WS down — offline edits queue in the touch journal
  unauthorized; // device token revoked

  bool get canSync => this == online || this == disconnected;

  String get label => switch (this) {
        SyncStatus.unconfigured => '未配置',
        SyncStatus.online => '已同步',
        SyncStatus.disconnected => '离线',
        SyncStatus.unauthorized => '令牌已失效',
      };
}
