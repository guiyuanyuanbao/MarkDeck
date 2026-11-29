import 'package:flutter_test/flutter_test.dart';
import 'package:markdeck/sync/engine.dart';

// The canonical holder (md-others) is structural, not user data. A removal
// touch on its mirror row (batch delete reaching the root bucket, or a
// stray journal) must never plan a SERVER delete of the holder — that
// would destroy the whole other-bookmarks bucket server-side. Found by the
// 2026-11-30 app audit; guarded in engine pass-1 + UI selection.
void main() {
  ServerNode sn(String id, String type, String title,
      {String parentId = '',
      String? url,
      double position = 1,
      int revision = 5,
      int updatedAt = 1000}) {
    return ServerNode(
        id: id,
        parentId: parentId,
        type: type,
        title: title,
        url: url,
        position: position,
        revision: revision,
        updatedAt: updatedAt);
  }

  LocalNode ln(String id, String type, String title,
      {String parentId = '',
      String? url,
      int index = 0,
      bool isOtherRoot = false}) {
    return LocalNode(
        id: id,
        parentId: parentId,
        type: type,
        title: title,
        url: url,
        index: index,
        isOtherRoot: isOtherRoot);
  }

  test('journaled removal of the canonical holder never deletes it server-side', () {
    final holder = sn('md-others', 'folder', '其他书签', position: 9999, revision: 7);
    final b1 = sn('b1', 'url', 'Inside', url: 'https://x', parentId: 'md-others');
    final base = Base(head: 500, othersId: 'md-others', entries: {
      'md-others': BaseEntry(server: holder, localId: 'md-others'),
      'b1': BaseEntry(server: b1, localId: 'b1'),
    });
    final local = [
      ln('bar', 'folder', '书签栏'),
      // holder row deleted locally (e.g. a batch delete that swept it up)
      ln('b1', 'url', 'Inside', url: 'https://x', parentId: 'md-others', index: 0),
    ];
    final touch = {'md-others': TouchEntry(at: 5000, removed: true)};

    final p = planSync(PlanInput(
      server: [holder, b1],
      local: local,
      base: base,
      touch: touch,
      deviceId: 'dev-1',
      now: 6000,
      othersId: 'md-others',
    ));

    expect(
      p.serverOps.where((o) => o.op == 'delete').map((o) => o.id),
      isNot(contains('md-others')),
      reason: 'canonical holder must never be server-deleted by a local mirror removal',
    );
  });
}
