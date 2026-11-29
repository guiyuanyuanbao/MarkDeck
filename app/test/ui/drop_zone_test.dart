import 'package:flutter_test/flutter_test.dart';
import 'package:markdeck/ui/reorder_mode.dart';

/// 落点分区纯函数表驱动测试 — 对齐 web bookmarkDnd.test.ts 的网格用例
/// （nearest-edge、中心移入、平局归 before）+ app 列表语义（50/50 插行、
/// 文件夹行图标区移入）。DragOrderModel.track 保证传入的 dx/dy 已归一化。
void main() {
  group('grid (web gridDropZone 对齐)', () {
    test('URL 卡片四角/中心：nearest-edge，平局归 before', () {
      // 左上角 → before；右下角 → after
      expect(resolveDropZone(grid: true, isFolder: false, dx: 0.0, dy: 0.0),
          DropZone.before);
      expect(resolveDropZone(grid: true, isFolder: false, dx: 1.0, dy: 1.0),
          DropZone.after);
      // 中心点：before=min(.5,.5)=.5, after=min(.5,.5)=.5 → 平局归 before
      expect(resolveDropZone(grid: true, isFolder: false, dx: 0.5, dy: 0.5),
          DropZone.before);
      // 右半缘：after 更近
      expect(resolveDropZone(grid: true, isFolder: false, dx: 0.9, dy: 0.5),
          DropZone.after);
      // 左半缘：before 更近
      expect(resolveDropZone(grid: true, isFolder: false, dx: 0.1, dy: 0.5),
          DropZone.before);
      // 下缘（dy>dx 且 1-dy 更小）：after — 回归单元 bug（dy 像素混用）的
      // 反例：dy=0.9 时 after 必须胜出，而非恒 before/恒 after
      expect(resolveDropZone(grid: true, isFolder: false, dx: 0.5, dy: 0.9),
          DropZone.after);
      // 上缘：before
      expect(resolveDropZone(grid: true, isFolder: false, dx: 0.5, dy: 0.1),
          DropZone.before);
    });

    test('文件夹卡片中心 >0.25 → inside；四缘接近 → 插行', () {
      expect(resolveDropZone(grid: true, isFolder: true, dx: 0.5, dy: 0.5),
          DropZone.inside);
      expect(resolveDropZone(grid: true, isFolder: true, dx: 0.4, dy: 0.6),
          DropZone.inside);
      // 上缘接近 = before 插行（也让「拖到文件夹卡上缘」可插入其前）
      expect(resolveDropZone(grid: true, isFolder: true, dx: 0.5, dy: 0.1),
          DropZone.before);
      // 下缘接近 = after
      expect(resolveDropZone(grid: true, isFolder: true, dx: 0.5, dy: 0.9),
          DropZone.after);
      // 左缘/右缘
      expect(resolveDropZone(grid: true, isFolder: true, dx: 0.1, dy: 0.5),
          DropZone.before);
      expect(resolveDropZone(grid: true, isFolder: true, dx: 0.9, dy: 0.5),
          DropZone.after);
      // 边界：恰在 0.25 不算中心（严格 >）
      expect(resolveDropZone(grid: true, isFolder: true, dx: 0.25, dy: 0.5),
          DropZone.before);
    });

    test('md-others 卡与普通文件夹一致：中心 = 移入其他书签桶', () {
      // md-others 也是 folder：中心带照常 inside（_commitDrop 负责桶语义）
      expect(resolveDropZone(grid: true, isFolder: true, dx: 0.5, dy: 0.5),
          DropZone.inside);
    });
  });

  group('list (web BookmarkList 行 50/50 + app 图标区移入)', () {
    test('URL 行：上 50% 前插 / 下 50% 后插', () {
      expect(resolveDropZone(grid: false, isFolder: false, dx: 0.5, dy: 0.49),
          DropZone.before);
      expect(resolveDropZone(grid: false, isFolder: false, dx: 0.5, dy: 0.51),
          DropZone.after);
    });

    test('文件夹行：中间 50% 带 = 移入；上下 1/4 = 前插/后插', () {
      // 中间带（dy 0.25..0.75）= 移入 —— web 文件夹卡的行版，手机上可靠命中
      expect(resolveDropZone(grid: false, isFolder: true, dx: 0.8, dy: 0.3),
          DropZone.inside);
      expect(resolveDropZone(grid: false, isFolder: true, dx: 0.8, dy: 0.5),
          DropZone.inside);
      expect(resolveDropZone(grid: false, isFolder: true, dx: 0.8, dy: 0.7),
          DropZone.inside);
      // 上 1/4 = 前插
      expect(resolveDropZone(grid: false, isFolder: true, dx: 0.8, dy: 0.1),
          DropZone.before);
      // 下 1/4 = 后插
      expect(resolveDropZone(grid: false, isFolder: true, dx: 0.8, dy: 0.9),
          DropZone.after);
      // 边界：dy=0.25/0.75 恰好落在中间带内（含端点）
      expect(resolveDropZone(grid: false, isFolder: true, dx: 0.8, dy: 0.25),
          DropZone.inside);
      expect(resolveDropZone(grid: false, isFolder: true, dx: 0.8, dy: 0.75),
          DropZone.inside);
    });

    test('文件夹行左侧图标区（<48px）= 移入（任意 dy）', () {
      expect(
          resolveDropZone(grid: false, isFolder: true, dx: 0.1, dy: 0.5,
              iconRegion: true),
          DropZone.inside);
      // 图标区判据由调用方算好传入：图标区之外的 dy 不影响结果
      expect(
          resolveDropZone(grid: false, isFolder: true, dx: 0.1, dy: 0.1,
              iconRegion: true),
          DropZone.inside);
      // 图标区传 false 时走中间带判定
      expect(
          resolveDropZone(grid: false, isFolder: true, dx: 0.1, dy: 0.9,
              iconRegion: false),
          DropZone.after);
    });

    test('URL 行图标区不是移入口（文件夹专属）', () {
      // 列表分支 50/50 只看 dy：上半行 = before
      expect(
          resolveDropZone(grid: false, isFolder: false, dx: 0.1, dy: 0.4,
              iconRegion: true),
          DropZone.before);
      // 下半行（即使指针落在图标区上方）：URL 行恒走 50/50
      expect(
          resolveDropZone(grid: false, isFolder: false, dx: 0.1, dy: 0.6,
              iconRegion: true),
          DropZone.after);
    });
  });
}
