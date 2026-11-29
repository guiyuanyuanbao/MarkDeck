import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdeck/api/client.dart';
import 'package:markdeck/api/sync_api.dart';
import 'package:markdeck/sync/driver.dart';
import 'package:markdeck/store/database.dart' hide BaseEntry;

/// Server-tags patch regression: tags live ONLY in the driver patch (the
/// engine's wire types have no tags field — TS byte-equality is frozen).
/// Without the patch, tags written by the web/other devices never reach the
/// app mirror, and the tags screen / tag filter / edit sheet all lie.
class FakeSyncApi extends SyncApi {
  FakeSyncApi() : super(_FakeClient());

  List<ServerBookmark> nextTree = [];
  final appliedBatches = <List<Map<String, dynamic>>>[];
  int head = 1;
  String othersId = 'md-others';

  @override
  Future<SyncTree> tree() async {
    return SyncTree(head: head, othersId: othersId, nodes: nextTree);
  }

  @override
  Future<ApplyResult> apply(List<Map<String, dynamic>> ops) async {
    appliedBatches.add(ops);
    // a REAL server reflects successful ops into its tree — the fake must do
    // the same (including tags: update ops carry 'tags' and SetTags applies)
    for (final op in ops) {
      final id = op['id'] as String;
      switch (op['op']) {
        case 'create':
          nextTree = [
            ...nextTree.where((n) => n.id != id),
            ServerBookmark(
              id: id,
              parentId: op['parentId'] as String? ?? '',
              type: op['type'] as String? ?? 'url',
              title: op['title'] as String? ?? '',
              url: op['url'] as String?,
              position: (op['position'] as num?)?.toDouble() ?? 0,
              revision: head,
              updatedAt: (op['updatedAt'] as num?)?.toInt() ?? 0,
              deviceId: op['deviceId'] as String?,
              tags: (op['tags'] as List?)?.cast<String>() ?? const [],
            ),
          ];
        case 'update':
          nextTree = [
            for (final n in nextTree)
              if (n.id == id)
                ServerBookmark(
                  id: n.id,
                  parentId: op['parentId'] as String? ?? n.parentId,
                  type: n.type,
                  title: op['title'] as String? ?? n.title,
                  url: op['url'] as String? ?? n.url,
                  position: (op['position'] as num?)?.toDouble() ?? n.position,
                  revision: head,
                  updatedAt: (op['updatedAt'] as num?)?.toInt() ?? n.updatedAt,
                  deviceId: op['deviceId'] as String?,
                  tags: op.containsKey('tags')
                      ? (op['tags'] as List).cast<String>()
                      : n.tags,
                )
              else
                n,
          ];
        case 'delete':
          nextTree = nextTree.where((n) => n.id != id).toList();
      }
    }
    head += ops.length;
    return ApplyResult(results: const [], head: head);
  }
}

class _FakeClient extends ApiClient {}

void main() {
  late AppDatabase db;
  late FakeSyncApi api;
  late SyncDriver driver;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.customStatement('PRAGMA foreign_keys = OFF');
    api = FakeSyncApi();
    driver = SyncDriver(api: api, db: db, deviceId: 'dev-1', othersId: 'md-others');
  });

  tearDown(() async => db.close());

  ServerBookmark url({
    required String id,
    required String title,
    List<String> tags = const [],
    int updatedAt = 1000,
  }) =>
      ServerBookmark(
        id: id,
        parentId: '',
        type: 'url',
        title: title,
        url: 'https://x/$id',
        position: 1,
        revision: 5,
        updatedAt: updatedAt,
        tags: tags,
      );

  Future<String> mirrorTags(String id) async {
    final row = await (db.select(db.nodes)..where((n) => n.id.equals(id)))
        .getSingleOrNull();
    return row?.tags ?? '<missing>';
  }

  Future<String?> touchTags(String id) async {
    final t = await (db.select(db.touches)..where((x) => x.id.equals(id)))
        .getSingleOrNull();
    return t?.tags;
  }

  test('web-written tags pull into the mirror on reconcile', () async {
    api.nextTree = [
      url(id: 'u1', title: '页面', tags: ['work']),
      ServerBookmark(
          id: 'md-others',
          parentId: '',
          type: 'folder',
          title: '其他书签',
          position: 9999,
          revision: 6,
          updatedAt: 1000),
    ];
    await driver.reconcile('seed');
    expect(await mirrorTags('u1'), jsonEncode(['work']),
        reason: 'server tags must reach the mirror or the tags screens lie');
  });

  test('server tag rename/delete propagates on the next cycle', () async {
    api.nextTree = [
      url(id: 'u1', title: '页面', tags: ['work']),
      ServerBookmark(
          id: 'md-others',
          parentId: '',
          type: 'folder',
          title: '其他书签',
          position: 9999,
          revision: 6,
          updatedAt: 1000),
    ];
    await driver.reconcile('seed');
    // web renames work -> job
    api.nextTree = [url(id: 'u1', title: '页面', tags: ['job'], updatedAt: 2000)];
    await driver.reconcile('remote-rename');
    expect(await mirrorTags('u1'), jsonEncode(['job']));
  });

  test('a pending local tag push is not clobbered by the stale tree', () async {
    api.nextTree = [
      url(id: 'u1', title: '页面'),
      ServerBookmark(
          id: 'md-others',
          parentId: '',
          type: 'folder',
          title: '其他书签',
          position: 9999,
          revision: 6,
          updatedAt: 1000),
    ];
    await driver.reconcile('seed');
    api.appliedBatches.clear();

    // user tags the row locally; the tree in this cycle predates the push
    await (db.update(db.nodes)..where((n) => n.id.equals('u1')))
        .write(NodesCompanion(tags: Value(jsonEncode(['app-tag']))));
    await driver.journalTouch('u1', tags: ['app-tag']);
    await driver.reconcile('tag');

    final tagOps = [
      for (final batch in api.appliedBatches)
        for (final op in batch)
          if (op['op'] == 'update' && op.containsKey('tags')) op,
    ];
    expect(tagOps, hasLength(1), reason: 'non-empty tag sets ride the update op');
    expect(tagOps.first['tags'], ['app-tag']);
    expect(await mirrorTags('u1'), jsonEncode(['app-tag']),
        reason: 'the patch must skip rows whose own tag push is still pending');
    expect(await touchTags('u1'), isNull, reason: 'touches cleared after success');
    expect(api.nextTree.first.tags, ['app-tag'],
        reason: 'fake server applied the tags');
  });

  test('a tag push that loses LWW converges to the server answer next cycle',
      () async {
    // server row is NEWER than any local touch clock (real epoch now + 100):
    // the engine absorbs the server state and the stale push never fires
    final future = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 100;
    api.nextTree = [
      url(id: 'u1', title: '页面', tags: ['srv-new'], updatedAt: future),
      ServerBookmark(
          id: 'md-others',
          parentId: '',
          type: 'folder',
          title: '其他书签',
          position: 9999,
          revision: 6,
          updatedAt: 1000),
    ];
    await driver.reconcile('seed');
    await (db.update(db.nodes)..where((n) => n.id.equals('u1')))
        .write(NodesCompanion(tags: Value(jsonEncode(['stale-tag']))));
    await driver.journalTouch('u1', tags: ['stale-tag'], removed: false);

    // cycle 1: touch pending → patch must NOT overwrite (push may yet win)
    await driver.reconcile('stale-tag');
    expect(await mirrorTags('u1'), jsonEncode(['stale-tag']));
    expect(api.nextTree.first.tags, ['srv-new'],
        reason: 'the doomed push was absorbed, server answer stands');

    // cycle 2: touches gone → server truth lands
    await driver.reconcile('settle');
    expect(await mirrorTags('u1'), jsonEncode(['srv-new']));
  });

  test('app-created row with tags pushes them on the create op', () async {
    api.nextTree = [
      ServerBookmark(
          id: 'md-others',
          parentId: '',
          type: 'folder',
          title: '其他书签',
          position: 9999,
          revision: 6,
          updatedAt: 1000),
    ];
    await driver.reconcile('seed');
    api.appliedBatches.clear();

    const localId = 'i5z3kxx-abc';
    await db.into(db.nodes).insert(NodesCompanion.insert(
          id: localId,
          parentId: const Value(''),
          type: 'url',
          title: '新页',
          url: const Value('https://new'),
          position: const Value(2.0),
          createdAt: Value(1900),
          tags: Value(jsonEncode(['fresh'])),
        ));
    await driver.journalTouch(localId, tags: ['fresh']);
    await driver.reconcile('create-tagged');
    final createOps = [
      for (final batch in api.appliedBatches)
        for (final op in batch)
          if (op['op'] == 'create' && op['title'] == '新页') op,
    ];
    expect(createOps, hasLength(1));
    expect(createOps.first['tags'], ['fresh'],
        reason: 'create ops carry non-empty tag sets');
    expect(api.nextTree.map((n) => n.id), contains(createOps.first['id']));
  });

  test('web tags reach app-created rows through the server-id binding', () async {
    // The app-created mirror row keeps its UI-minted local id while the
    // engine pushes it under a minted server id (base_entries.localId holds
    // the binding). The server-tags patch must resolve server ids through
    // that binding or web-side tag edits never reach such rows.
    api.nextTree = [
      ServerBookmark(
          id: 'md-others',
          parentId: '',
          type: 'folder',
          title: '其他书签',
          position: 9999,
          revision: 6,
          updatedAt: 1000),
    ];
    await driver.reconcile('seed');
    api.appliedBatches.clear();

    const localId = 'i5zclock-xyz';
    await db.into(db.nodes).insert(NodesCompanion.insert(
          id: localId,
          parentId: const Value(''),
          type: 'url',
          title: '离线页',
          url: const Value('https://offline'),
          position: const Value(2.0),
          createdAt: Value(1900),
        ));
    await driver.journalTouch(localId);
    // intercept: rewrite the create op id to the server-minted id the way
    // the engine's mintStableId does, and record the binding in base
    await driver.reconcile('create');
    final createOps = [
      for (final batch in api.appliedBatches)
        for (final op in batch)
          if (op['op'] == 'create' && op['title'] == '离线页') op,
    ];
    expect(createOps, hasLength(1));
    final minted = createOps.first['id'] as String;
    expect(minted, isNot(localId), reason: 'engine mints a server id');
    // the binding exists in base (server id -> mirror local id)
    final base = await (db.select(db.baseEntries)
          ..where((b) => b.serverId.equals(minted)))
        .getSingleOrNull();
    expect(base?.localId, localId);

    // web writes tags afterwards: next tree carries them under the SERVER id
    api.nextTree = [
      ServerBookmark(
          id: minted,
          parentId: '',
          type: 'url',
          title: '离线页',
          url: 'https://offline',
          position: 2,
          revision: 9,
          updatedAt: 2000,
          tags: ['web-side']),
      ServerBookmark(
          id: 'md-others',
          parentId: '',
          type: 'folder',
          title: '其他书签',
          position: 9999,
          revision: 10,
          updatedAt: 1000),
    ];
    await driver.reconcile('web-tags');
    expect(await mirrorTags(localId), jsonEncode(['web-side']),
        reason: 'server ids must resolve through the base binding');
  });
}
