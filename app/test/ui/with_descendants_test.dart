import 'package:flutter_test/flutter_test.dart';
import 'package:markdeck/store/database.dart';
import 'package:markdeck/ui/widgets.dart';

/// withDescendants 闭包：移动目标的循环防护（客户端先剪掉自身子树，
/// 服务端 Move 的子树校验才不会以 400 静默收场）。
Node _row(String id, String parentId, {String type = 'folder'}) => Node(
      id: id,
      parentId: parentId,
      type: type,
      title: id,
      url: null,
      note: '',
      favorite: false,
      archived: false,
      position: 1,
      revision: 1,
      updatedAt: 1,
      deviceId: '',
      createdAt: 1,
      tags: '[]',
    );

void main() {
  test('single leaf: itself only', () {
    final rows = [_row('a', ''), _row('b', '')];
    expect(withDescendants(rows, {'b'}), {'b'});
  });

  test('folder with children: whole subtree absorbed', () {
    final rows = [
      _row('f1', ''),
      _row('x', 'f1', type: 'url'),
      _row('sub', 'f1'),
      _row('deep', 'sub', type: 'url'),
      _row('b', ''),
    ];
    expect(withDescendants(rows, {'f1'}), {'f1', 'x', 'sub', 'deep'});
  });

  test('multiple ids: union of subtrees', () {
    final rows = [
      _row('f1', ''),
      _row('x', 'f1', type: 'url'),
      _row('f2', ''),
      _row('y', 'f2', type: 'url'),
    ];
    expect(withDescendants(rows, {'f1', 'y'}), {'f1', 'x', 'y'});
  });

  test('nested folder: descendant parent listed before its own id in rows', () {
    // rows order must not matter
    final rows = [
      _row('deep', 'sub', type: 'url'),
      _row('sub', 'f1'),
      _row('f1', ''),
    ];
    expect(withDescendants(rows, {'f1'}), {'f1', 'sub', 'deep'});
  });

  test('cycle-ish data (row parented to itself) terminates', () {
    final rows = [_row('loop', 'loop')];
    expect(withDescendants(rows, {'loop'}), {'loop'});
  });
}
