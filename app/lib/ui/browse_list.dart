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
      return ListView.builder(
        controller: _reorderScroll,
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: children.length,
        itemBuilder: (context, i) {
          final n = children[i];
          return ListenableBuilder(
            listenable: _drag,
            builder: (context, _) {
              final showLine =
                  _drag.hoverId == n.id && _drag.hoverZone != DropZone.inside;
              final lineAbove = showLine && _drag.hoverZone == DropZone.before;
              return Column(
                children: [
                  if (lineAbove) dropLine(p),
                  DragTarget<String>(
                    onWillAcceptWithDetails: (d) => canAcceptDrop(rows, d.data, n),
                    onMove: (d) =>
                        _drag.track(n, d.offset, grid: false, othersId: _app.driver.othersId),
                    onLeave: (_) => _drag.clearHover(n.id),
                    onAcceptWithDetails: (d) => _commitDrop(n, d.offset, rows, children),
                    builder: (_, _, _) => KeyedSubtree(
                      key: _drag.keyFor(n.id),
                      child: LongPressDraggable<String>(
                        data: n.id,
                        dragAnchorStrategy: centerLiftDragAnchor(lift: 40),
                        onDragStarted: () => _drag.start(n.id),
                        onDragUpdate: (d) => _drag.autoScroll(d.globalPosition),
                        onDragEnd: (_) => _drag.end(),
                        onDraggableCanceled: (_, _) => _drag.end(),
                        feedback: dragFeedback(context, p, n),
                        childWhenDragging:
                            Opacity(opacity: 0.3, child: _listRowBody(p, n, reorder: true)),
                        child: _listRowBody(p, n, reorder: true,
                            inside: _drag.hoverId == n.id &&
                                _drag.hoverZone == DropZone.inside),
                      ),
                    ),
                  ),
                  if (showLine && !lineAbove) dropLine(p),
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
        children: [
          SizedBox(
            width: 36,
            child: reorder
                ? Icon(Icons.drag_indicator, size: 18, color: p.text3)
                : _selecting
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
          if (!reorder && !_selecting && tags.isNotEmpty) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < tags.length && i < 2; i++)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Container(
                        padding:
                            const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                        decoration: BoxDecoration(
                          color: p.primarySoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(tags[i],
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: p.primary)),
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
            ),
          ],
          if (reorder)
            Icon(Icons.drag_indicator, size: 18, color: p.text3)
          else if (isFolder)
            Icon(Icons.chevron_right, size: 18, color: p.text3)
          else if (!_selecting)
            PopupMenuButton<String>(
              icon: Icon(Icons.more_vert, size: 18, color: p.text3),
              onSelected: (v) => _rowAction(v, n),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'open', child: Text('打开')),
                PopupMenuItem(value: 'edit', child: Text('编辑')),
                PopupMenuItem(value: 'delete', child: Text('删除')),
              ],
            ),
        ],
      ),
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
          : '点「新书签」添加，或从其它设备同步',
    );
  }
}
