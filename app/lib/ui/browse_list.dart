// ignore_for_file: invalid_use_of_protected_member
// setState 经扩展调用仍是本库 State 子类成员的合法使用（part of 同库），
// @protected 注解无法识别 extension 场景，逐文件豁免。
part of 'browse_screen.dart';

// 分区扩展：private 成员在库内可见（part of 同库），
// extension 让本文件的成员仍挂在 _BrowseScreenState 上。
extension _BrowseList on _BrowseScreenState {
  // ---- list (web BookmarkList row) ----

  Widget _list(MdPalette p, List<Node> children, List<Node> rows) {
    if (_reordering) {
      final othersId = _app.driver.othersId;
      return ListView.builder(
        controller: _reorderScroll,
        // 与普通模式同水平内边距：排序行不再顶到屏幕两缘
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
        itemCount: children.length,
        itemBuilder: (context, i) {
          final n = children[i];
          // md-others 是服务端管理的固定尾项：可作移入目标，不可拖动本体
          final draggable = n.id != othersId;
          return ListenableBuilder(
            listenable: _drag,
            builder: (context, _) {
              final showLine =
                  _drag.hoverId == n.id && _drag.hoverZone != DropZone.inside;
              final lineAbove = showLine && _drag.hoverZone == DropZone.before;
              return Column(
                children: [
                  // 常驻占位：插入线出现/消失不再改变行高，消除悬停中
                  // 阈值抖动（边界反复跳区 → 投放落错位置）
                  dropLine(p, visible: lineAbove),
                  DragTarget<String>(
                    onWillAcceptWithDetails: (d) => canAcceptDrop(rows, d.data, n),
                    onMove: (d) =>
                        _drag.track(n, d.offset, grid: false, othersId: _app.driver.othersId),
                    onLeave: (_) => _drag.clearHover(n.id),
                    onAcceptWithDetails: (d) => unawaited(
                        _commitDrop(n, d.offset, rows, children, grid: false)),
                    builder: (_, _, _) => KeyedSubtree(
                      key: _drag.keyFor(n.id),
                      child: draggable
                          ? LongPressDraggable<String>(
                              data: n.id,
                              // 指尖锚点：details.offset 恒等于指尖全局坐标（track 几何
                              // 依赖），视觉居中由 feedback 内部 Transform.translate 完成
                              dragAnchorStrategy: pointerDragAnchorStrategy,
                              onDragStarted: () => _drag.start(n.id),
                              onDragUpdate: (d) => _drag.autoScroll(d.globalPosition),
                              onDragEnd: (_) => _drag.end(),
                              onDraggableCanceled: (_, _) => _drag.end(),
                              feedback: dragFeedback(context, p, n),
                              childWhenDragging: Opacity(
                                  opacity: 0.3, child: _listRowBody(p, n, reorder: true)),
                              child: _listRowBody(p, n, reorder: true,
                                  inside: _drag.hoverId == n.id &&
                                      _drag.hoverZone == DropZone.inside),
                            )
                          : _listRowBody(p, n, reorder: true,
                              inside: _drag.hoverId == n.id &&
                                  _drag.hoverZone == DropZone.inside),
                    ),
                  ),
                  dropLine(p, visible: showLine && !lineAbove),
                ],
              );
            },
          );
        },
      );
    }
    // web .bm-row 对齐：无边框行浮在页面底色上（不做 Divider 切割）
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
      itemCount: children.length,
      itemBuilder: (context, i) {
        final n = children[i];
        return InkWell(
          onTap: () {
            if (_selecting) {
              _toggle(n.id);
            } else if (n.type == 'folder') {
              setState(() => _folderId = n.id);
            } else {
              _open(n.url);
            }
          },
          onLongPress: () {
            setState(() {
              _selecting = true;
              _selected.add(n.id);
            });
          },
          child: _listRowBody(p, n),
        );
      },
    );
  }

  Widget _listRowBody(MdPalette p, Node n, {bool reorder = false, bool inside = false}) {
    final isFolder = n.type == 'folder';
    final selected = _selected.contains(n.id);
    // web .bm-row：圆角行 + 透明底，选中着 primarySoft；排序拖到文件夹
    // 中心带（inside）= .droppable：soft 底 + primary 描边，副标题提示移入
    // 列几何固定（web .bm-tags 固定列的手机版）：[36 图标][弹性标题/URL]
    // [112 右对齐标签列][24 尾槽]——所有行共享列位置，长标签省略不撑行。
    final tags = tagsFromJson(n.tags);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 1),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: inside
            ? p.primarySoft
            : (!reorder && selected ? p.primarySoft : Colors.transparent),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color: inside
                ? p.primary
                : !reorder && selected
                    ? _mix2(p.primarySoft, p.primary, 0.35)
                    : Colors.transparent,
            width: inside ? 1.5 : 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 36,
            child: _selecting && !reorder
                ? Checkbox(
                    value: selected,
                    onChanged: (_) => _toggle(n.id),
                    visualDensity: VisualDensity.compact,
                  )
                : (isFolder
                    ? const MdFolderIcon(size: 32, radius: 9)
                    : BookmarkAvatar(url: n.url ?? '', title: n.title, size: 32)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(n.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: p.text)),
                    ),
                    if (n.favorite)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Icon(Icons.star, size: 13, color: p.warning),
                      ),
                    if (n.note.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Icon(Icons.sticky_note_2_outlined,
                            size: 13, color: p.text3),
                      ),
                  ],
                ),
                if (isFolder)
                  Text(
                      inside
                          ? '松手移入此文件夹'
                          : reorder
                              ? '文件夹 · 松手移入'
                              : '文件夹',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: inside ? FontWeight.w700 : FontWeight.w400,
                          color: inside
                              ? p.primary
                              : reorder
                                  ? p.primary
                                  : p.text3))
                else
                  Text(n.url ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: p.text3)),
              ],
            ),
          ),
          // 固定标签列：排序/选择模式下让位（隐藏），否则 2 枚胶囊 + 溢出数
          if (!reorder && !_selecting && tags.isNotEmpty)
            _tagCluster(p, tags)
          else if (!reorder && !_selecting)
            const SizedBox(width: 60),
          _trailingSlot(p, n, isFolder: isFolder, reorder: reorder),
        ],
      ),
    );
  }

  /// 固定 112px 右对齐标签列：最多 2 枚 bm-tag 胶囊 + 「+N」，
  /// 每枚强制单行省略——长标签不再换行撑高整行。
  Widget _tagCluster(MdPalette p, List<String> tags) {
    return SizedBox(
      width: 112,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          for (var i = 0; i < tags.length && i < 2; i++)
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                  decoration: BoxDecoration(
                    color: p.primarySoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(tags[i],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: p.primary)),
                ),
              ),
            ),
          if (tags.length > 2)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text('+${tags.length - 2}',
                  style: TextStyle(fontSize: 11, color: p.text3)),
            ),
        ],
      ),
    );
  }

  /// 24px 尾槽：排序=拖动把手（唯一一处）；文件夹=chevron；其余=行菜单。
  Widget _trailingSlot(MdPalette p, Node n, {required bool isFolder, required bool reorder}) {
    if (reorder) {
      return SizedBox(
        width: 24,
        child: Icon(Icons.drag_indicator, size: 18, color: p.text3),
      );
    }
    if (_selecting) {
      return const SizedBox(width: 24);
    }
    if (isFolder) {
      // 文件夹此前无任何行内操作入口（重命名只能靠 sync、删除只能靠批量
      // 选择）——加 ⋮ 菜单，与 URL 行同构。chevron 保住了吗？没有：24px
      // 尾槽装不下两个入口，而整行点击本来就是「进入」，chevron 是冗余
      // 提示。菜单项里不含「打开」（= 进入，点击行本体）。
      return PopupMenuButton<String>(
        icon: Icon(Icons.more_vert, size: 18, color: p.text3),
        onSelected: (v) => _rowAction(v, n),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'edit', child: Text('重命名')),
          PopupMenuItem(value: 'move', child: Text('移动到…')),
          PopupMenuItem(value: 'delete', child: Text('删除')),
        ],
      );
    }
    return PopupMenuButton<String>(
      icon: Icon(Icons.more_vert, size: 18, color: p.text3),
      onSelected: (v) => _rowAction(v, n),
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'open', child: Text('打开')),
        PopupMenuItem(value: 'edit', child: Text('编辑')),
        PopupMenuItem(value: 'move', child: Text('移动到…')),
        PopupMenuItem(value: 'delete', child: Text('删除')),
      ],
    );
  }

  Color _mix2(Color a, Color b, double t) => Color.fromARGB(
        (a.a * 255.0).round(),
        ((a.r + (b.r - a.r) * t) * 255.0).round(),
        ((a.g + (b.g - a.g) * t) * 255.0).round(),
        ((a.b + (b.b - a.b) * t) * 255.0).round(),
      );

  Widget _empty(MdPalette p) {
    // web .md-empty 插画风空态（common.dart MdEmpty）
    return MdEmpty(
      icon: Icons.bookmark_border,
      title: _folderId == 'root' ? '还没有书签' : '这个文件夹是空的',
      hint: _folderId == 'root'
          ? '桌面端与插件中的书签会自动同步到这里'
          : '点「新书签」添加 · 或用行菜单「移动到…」移入书签',
    );
  }
}
