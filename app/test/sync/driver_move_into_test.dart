import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:markdeck/api/client.dart';
import 'package:markdeck/api/sync_api.dart';
import 'package:markdeck/sync/driver.dart';
import 'package:markdeck/store/database.dart';
import 'package:markdeck/ui/reorder_mode.dart';

/// commitMoveInto 头部落点契约 + journal 补丁语义。Harness mirrors
/// driver_reorder_test.dart（FakeSyncApi / 内存 drift）。
class FakeSyncApi extends SyncApi {
  FakeSyncApi() : super(_FakeClient());

  List<ServerBookmark> nextTree = [];
  final appliedBatches = <List<Map<String, dynamic>>>[];
  int head = 1;
  String othersId = 'md-others';

  @override
  Future<SyncTree> tree() async => SyncTree(head: head, othersId: othersId, nodes: nextTree);

  @override
  Future<ApplyResult> apply(List<Map<String, dynamic>> ops) async {
    appliedBatches.add(ops);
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

  Future<void> seedBarAndFolder() async {
    api.nextTree = [
      ServerBookmark(
          id: 'a', parentId: '', type: 'url', title: 'A', url: 'https://a', position: 1, revision: 5, updatedAt: 1000),
      ServerBookmark(
          id: 'b', parentId: '', type: 'url', title: 'B', url: 'https://b', position: 2, revision: 6, updatedAt: 1000),
      ServerBookmark(
          id: 'f1', parentId: '', type: 'folder', title: 'Tech', position: 3, revision: 8, updatedAt: 1000),
      ServerBookmark(
          id: 'x', parentId: 'f1', type: 'url', title: 'X', url: 'https://x', position: 1, revision: 9, updatedAt: 1000),
      ServerBookmark(
          id: 'y', parentId: 'f1', type: 'url', title: 'Y', url: 'https://y', position: 2, revision: 10, updatedAt: 1000),
      ServerBookmark(
          id: 'md-others', parentId: '', type: 'folder', title: '其他书签', position: 9999, revision: 7, updatedAt: 1000),
    ];
    await driver.reconcile('seed');
    api.appliedBatches.clear();
  }

  test('commitMoveInto: dragged lands at slot 1, siblings renumbered, parent journaled', () async {
    await seedBarAndFolder();

    final rows = await db.allNodes();
    await commitMoveInto(db, driver, rows, 'a', 'f1');

    final a = await (db.select(db.nodes)..where((n) => n.id.equals('a'))).getSingle();
    expect(a.parentId, 'f1');
    expect(a.position, 1.0);
    final x = await (db.select(db.nodes)..where((n) => n.id.equals('x'))).getSingle();
    final y = await (db.select(db.nodes)..where((n) => n.id.equals('y'))).getSingle();
    expect(x.position, 2.0);
    expect(y.position, 3.0);

    // sweep vouch: the TARGET bucket parent carries a reordered journal,
    // otherwise the sibling shift never reaches the server order
    final touches = await db.select(db.touches).get();
    final f1Touch = touches.where((t) => t.id == 'f1').firstOrNull;
    expect(f1Touch, isNotNull);
    expect(f1Touch!.reordered, true);

    // end-to-end: the reconcile pushes a's new parent + the renumbered slots
    await driver.reconcile('move-into');
    expect(api.appliedBatches, hasLength(1));
    final ops = api.appliedBatches.first;
    final byId = {for (final op in ops) op['id'] as String: op};
    expect(byId['a']!['parentId'], 'f1');
    expect(byId['a']!['position'], 1.0);
    expect(byId['x']!['position'], 2.0);
    expect(byId['y']!['position'], 3.0);

    // fixed-point
    api.appliedBatches.clear();
    await driver.reconcile('fixed');
    expect(api.appliedBatches, isEmpty);
  });

  test('journal patch semantics: drag touch after a tag touch keeps the pending tags', () async {
    await seedBarAndFolder();

    // user tags a row (explicit tags push), then drags it (no-field touch)
    await driver.journalTouch('a', tags: ['work']);
    await driver.journalTouch('a'); // reorder/move touch: no fields

    final touches = await db.select(db.touches).get();
    final t = touches.where((x) => x.id == 'a').firstOrNull;
    expect(t, isNotNull);
    expect(t!.tags, isNotNull); // patch kept the pending tag push
    expect(t.tags!, contains('work'));
  });

  test('journal reorder on the parent does not clobber a pending child edit (different rows)', () async {
    await seedBarAndFolder();
    await driver.journalTouch('a', title: 'A2');
    await driver.journalReorder('root');

    final touches = await db.select(db.touches).get();
    final a = touches.where((x) => x.id == 'a').firstOrNull;
    final root = touches.where((x) => x.id == 'root').firstOrNull;
    expect(a!.title, 'A2');
    expect(root!.reordered, true);
  });

  test('commitReorderInsert: full bucket renumber + reorder journal on the bucket key', () async {
    await seedBarAndFolder();
    final rows = await db.allNodes();
    final seq = rows.where((r) => r.parentId.isEmpty && r.id != 'md-others').toList()
      ..sort((a, b) => a.position.compareTo(b.position));

    // drag B above A
    await commitReorderInsert(db, driver, 'root', seq, 'b', 'a', before: true);

    final a = await (db.select(db.nodes)..where((n) => n.id.equals('a'))).getSingle();
    final b = await (db.select(db.nodes)..where((n) => n.id.equals('b'))).getSingle();
    expect(b.position, 1.0);
    expect(a.position, 2.0);

    final touches = await db.select(db.touches).get();
    final rootTouch = touches.where((t) => t.id == 'root').firstOrNull;
    expect(rootTouch, isNotNull);
    expect(rootTouch!.reordered, true);
  });
}
