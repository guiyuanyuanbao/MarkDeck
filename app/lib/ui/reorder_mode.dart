import 'dart:math' as math;

import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';

import '../core/urls.dart';
import '../store/database.dart';
import '../sync/driver.dart' show SyncDriver;
import 'common.dart';
import 'theme.dart';
import 'widgets.dart';

/// 原地拖动排序共享件。排序模式不换页、不换布局：浏览页的列表行与
/// 网格卡片用这里的 [DragTarget]+[LongPressDraggable] 包装后即可拖动。
///
/// 落点分区（对齐 web bookmarkDnd）：
/// - 列表行：上/下半区 = 插到该行前/后；文件夹行中间带 = 移入
/// - 网格卡片：左 1/4 = 前、右 1/4 = 后、中间带 = 文件夹移入 / URL 前后对分
///
/// 镜像先行：位置/父节点在提交函数里重写（整桶 1..n / 桶尾），随后
/// journal 交出 LWW 凭证，由引擎 sweep 推 position-only ops
/// （docs/protocol.md §排序同步；R1 路径）。
enum DropZone { before, after, inside }

/// 拖拽会话状态：被拖项、悬停目标与落点分区；行几何经 per-id GlobalKey
/// 读取，自动滚动挂接浏览页的 ScrollController。
class DragOrderModel extends ChangeNotifier {
  final _rowKeys = <String, GlobalKey>{};
  ScrollController? scroll;

  String? dragId;
  String? hoverId;
  DropZone? hoverZone;

  GlobalKey keyFor(String id) => _rowKeys.putIfAbsent(id, () => GlobalKey());

  RenderBox? boxFor(String id) {
    final ctx = _rowKeys[id]?.currentContext;
    final box = ctx?.findRenderObject();
    return box is RenderBox && box.hasSize ? box : null;
  }

  void start(String id) {
    dragId = id;
    notifyListeners();
  }

  void track(Node target, Offset global,
      {required bool grid, required String othersId}) {
    final zone = zoneFor(target, global, grid: grid, othersId: othersId);
    if (zone == null) return;
    if (hoverId != target.id || hoverZone != zone) {
      hoverId = target.id;
      hoverZone = zone;
      notifyListeners();
    }
  }

  /// 投放时刻的分区判定：与 track 完全同一几何（指示=落点，单一事实源）。
  /// 返回 null = 行几何不可得（行被回收等），调用方应放弃本次提交。
  DropZone? zoneFor(Node target, Offset global,
      {required bool grid, required String othersId}) {
    final box = boxFor(target.id);
    if (box == null) return null;
    final origin = box.localToGlobal(Offset.zero);
    final w = box.size.width;
    final h = box.size.height;
    if (w <= 0 || h <= 0) return null;
    // 双轴都归一化到 0..1（web gridDropZone 同款输入）：此前 dy 是像素、
    // dx 是比例，网格里 1-dy 恒为负 → afterEdge 恒最小 → 每次投放都被判
    // 成「放到后面」，文件夹中心移入永远不可达（de00833 回归）。
    final dx = (global.dx - origin.dx) / w;
    final dy = (global.dy - origin.dy) / h;
    final iconRegion = !grid && dx * w < _listIconZoneWidth;
    return resolveDropZone(
      grid: grid,
      isFolder: target.type == 'folder',
      dx: dx,
      dy: dy,
      iconRegion: iconRegion,
    );
  }

  void clearHover(String id) {
    if (hoverId == id) {
      hoverId = null;
      hoverZone = null;
      notifyListeners();
    }
  }

  void end() {
    dragId = null;
    hoverId = null;
    hoverZone = null;
    notifyListeners();
  }

  /// 拖近列表上下边缘 64px 时渐进滚动，保证长列表/网格可达折叠项
  void autoScroll(Offset global) {
    if (scroll == null || !scroll!.hasClients) return;
    const edge = 64.0;
    const speed = 16.0;
    final pos = scroll!.position;
    final viewport = _viewportRect();
    if (viewport == null) return;
    if (global.dy < viewport.top + edge) {
      final t = 1 - (global.dy - viewport.top) / edge;
      scroll!.jumpTo(math.max(0.0, pos.pixels - speed * (0.3 + t)));
    } else if (global.dy > viewport.bottom - edge) {
      final t = 1 - (viewport.bottom - global.dy) / edge;
      scroll!.jumpTo(math.min(pos.maxScrollExtent, pos.pixels + speed * (0.3 + t)));
    }
  }

  Rect? _viewportRect() {
    final box = scroll?.position.context.storageContext.findRenderObject();
    return box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
  }
}

/// 列表行的「移入」触达区宽度：左侧图标一带（app 无侧边栏树，这是列表
/// 视图里唯一的拖拽移入口）。超出此区 = 上下 50% 插行（web BookmarkList
/// 行语义：上 50% 前插 / 下 50% 后插）。
const double _listIconZoneWidth = 48.0;

/// 落点分区纯函数（表驱动测试对齐 web bookmarkDnd.test.ts）。dx/dy 均为
/// 0..1 归一化（目标行/卡内比例），[iconRegion] 仅列表行有效。
///
/// - 网格：nearest-edge（web gridDropZone 逐字）——before=min(dx,dy)、
///   after=min(1-dx,1-dy)，文件夹且两缘都 >0.25 = 中心 50%×50% 移入；
///   平局归 before。md-others 卡与普通文件夹一致：中心 = 移入其他书签桶。
/// - 列表：文件夹行 = web 文件夹卡的行版——中间 50% 带（dy 0.25..0.75）
///   或左侧图标区 = 移入；上下 1/4 = 前插/后插。URL 行上下 50/50 插行。
///   md-others 行的 before/after 由 _commitDrop 归并为「普通序列末尾」。
DropZone resolveDropZone({
  required bool grid,
  required bool isFolder,
  required double dx,
  required double dy,
  bool iconRegion = false,
}) {
  if (!grid) {
    if (isFolder) {
      // 中间带足够大（半行高）才能在手机上可靠命中；图标区是补偿入口
      if (iconRegion || (dy >= 0.25 && dy <= 0.75)) return DropZone.inside;
      return dy < 0.25 ? DropZone.before : DropZone.after;
    }
    return dy < 0.5 ? DropZone.before : DropZone.after;
  }
  final beforeEdge = math.min(dx, dy);
  final afterEdge = math.min(1 - dx, 1 - dy);
  if (isFolder && beforeEdge > 0.25 && afterEdge > 0.25) {
    return DropZone.inside;
  }
  return beforeEdge <= afterEdge ? DropZone.before : DropZone.after;
}

/// 目标能否接收被拖项：不能是自己；文件夹目标不能在被拖项的子树内（环）
bool canAcceptDrop(List<Node> rows, String draggedId, Node target) {
  if (draggedId == target.id) return false;
  if (target.type != 'folder') return true;
  final byId = {for (final r in rows) r.id: r};
  String? cur = target.id;
  while (cur != null && cur.isNotEmpty) {
    if (cur == draggedId) return false;
    cur = byId[cur]?.parentId;
  }
  return true;
}

/// 同级插行：从纯位置序列摘出被拖项，插到目标前/后，整桶重写 1..n。
/// 序列须排除 md-others（固定尾项，位置由服务端管理，永不重写）。
Future<void> commitReorderInsert(
    AppDatabase db, SyncDriver driver, String folderId, List<Node> seq,
    String draggedId, String targetId,
    {required bool before}) async {
  final from = seq.indexWhere((r) => r.id == draggedId);
  if (from < 0) return;
  final dragged = seq.removeAt(from);
  var ti = seq.indexWhere((r) => r.id == targetId);
  if (ti < 0) return;
  seq.insert(before ? ti : ti + 1, dragged);
  for (var i = 0; i < seq.length; i++) {
    final pos = (i + 1).toDouble();
    if ((seq[i].position - pos).abs() < 1e-9) continue;
    await (db.update(db.nodes)..where((r) => r.id.equals(seq[i].id)))
        .write(NodesCompanion(position: Value(pos)));
  }
  await driver.journalTouch(draggedId);
  final bucketKey = folderId == 'root' ? 'root' : folderId;
  await driver.journalReorder(bucketKey);
}

/// 拖入文件夹：对齐 web batch move 语义 = 落到目标桶头部。改父后整桶
/// 重编号 1..n（被拖项第 1 位），journal 被拖行 + 目标父（reordered）——
/// 只 journal 被拖行时目标桶兄弟的位次漂移没有 sweep 佐证，服务端会排
/// 在中间而不是头部。md-others 桶内位置同样由这里重写（服务端只管它
/// 自身的尾项位置，不管桶内成员）。
Future<void> commitMoveInto(
    AppDatabase db, SyncDriver driver, List<Node> rows, String draggedId, String targetFolderId) async {
  final serverParent =
      targetFolderId == 'root' ? '' : targetFolderId;
  // 目标桶现有成员（按 position, createdAt = 显示序）：被拖项插到最前，
  // 其余成员依次后移，整桶重写 1..n。md-others 持有行是固定尾项——
  // 位置由服务端管理，重编号不得触碰（root 桶移入时尤其会被扫进来）。
  final siblings = rows
      .where((r) =>
          r.parentId == serverParent &&
          r.id != draggedId &&
          r.id != driver.othersId)
      .toList()
        ..sort((a, b) {
          final c = a.position.compareTo(b.position);
          return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
        });
  await (db.update(db.nodes)..where((r) => r.id.equals(draggedId)))
      .write(NodesCompanion(
    parentId: Value(serverParent),
    position: const Value(1.0),
  ));
  var slot = 2.0;
  for (final s in siblings) {
    await (db.update(db.nodes)..where((r) => r.id.equals(s.id)))
        .write(NodesCompanion(position: Value(slot)));
    slot += 1.0;
  }
  await driver.journalTouch(draggedId);
  final bucketKey = serverParent.isEmpty ? 'root' : serverParent;
  await driver.journalReorder(bucketKey);
}

/// 拖动时的浮起预览：列表行式（同构宽行）或网格卡片式（与所拖视图同形）。
///
/// 锚点策略保持零锚点（指尖=feedback 左上角），这样 DragTarget.onMove 的
/// details.offset 恒等于指尖全局坐标——DragOrderModel.track 的分区几何依赖
/// 这一点。视觉上的「居中+上抬」由内部 Transform.translate 完成：渲染位置
/// 与 hit-test 位置解耦，指尖下方的目标卡片和落点指示全程不被遮住。
Widget dragFeedback(BuildContext context, MdPalette p, Node n, {bool grid = false}) {
  if (!grid) {
    final width = math.min(MediaQuery.of(context).size.width - 24, 420.0);
    return Transform.translate(
      offset: Offset(-width / 2, -40),
      child: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        color: p.surface,
        child: Container(
          width: width,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.primary, width: 1.5),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 32,
                child: n.type == 'folder'
                    ? const MdFolderIcon(size: 32, radius: 9)
                    : BookmarkAvatar(url: n.url ?? '', title: n.title, size: 32),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(n.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.text)),
                    Text(
                      n.type == 'folder' ? '文件夹' : (urlHost(n.url) ?? '书签'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: p.text3),
                    ),
                  ],
                ),
              ),
              Icon(Icons.drag_indicator, size: 18, color: p.text3),
            ],
          ),
        ),
      ),
    );
  }
  return Transform.translate(
    offset: const Offset(-55, -114),
    child: Transform.scale(
      scale: 1.08,
      child: Material(
        elevation: 8,
        color: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: p.primary, width: 1.5),
        ),
        shadowColor: Colors.black45,
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 110,
          height: 116,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
            child: Column(
              children: [
                SizedBox(
                  height: 44,
                  child: Center(
                    child: n.type == 'folder'
                        ? Icon(Icons.folder_rounded, size: 40, color: p.primary)
                        : BookmarkAvatar(url: n.url ?? '', title: n.title, size: 40),
                  ),
                ),
                const SizedBox(height: 6),
                Text(n.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700, color: p.text, height: 1.25)),
                const Spacer(),
                Text(
                  n.type == 'folder' ? '文件夹' : _hostOf(n.url),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10, color: p.text3),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

String _hostOf(String? url) {
  if (url == null || url.isEmpty) return '书签';
  try {
    return Uri.parse(url).host;
  } on FormatException {
    return '书签';
  }
}

/// web .drop-line：2px primary 线 + 左端 8px 圆点。圆点用 Stack Clip.none 出界
/// 绘制——负 margin 会触发 Container 的 isNonNegative 断言（实机红屏）。
/// [visible]=false 时渲染同尺寸透明占位：插入线出现/消失不改变行高，
/// 悬停中的分区几何不漂移。
Widget dropLine(MdPalette p, {bool vertical = false, bool visible = true}) {
  final color = visible ? p.primary : Colors.transparent;
  if (vertical) {
    return Container(
      width: 2.5,
      margin: const EdgeInsets.symmetric(vertical: 8),
      color: color,
    );
  }
  return SizedBox(
    height: 2.5,
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(left: 12, right: 12, top: 0, bottom: 0, child: ColoredBox(color: color)),
        Positioned(
          left: 8,
          top: -3,
          child: Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
        ),
      ],
    ),
  );
}

/// 自定义拖拽锚点已移除：保持框架默认（指尖=feedback 左上角），
/// hit-test/落点分区用的 details.offset 才恒等于指尖坐标；视觉居中
/// 由 dragFeedback 内部的 Transform.translate 完成。
