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
                        dragAnchorStrategy: pointerDragAnchorStrategy,
                        onDragStarted: () => _drag.start(n.id),
                        onDragUpdate: (d) => _drag.autoScroll(d.globalPosition),
                        onDragEnd: (_) => _drag.end(),
                        onDraggableCanceled: (_, _) => _drag.end(),
                        feedback: dragFeedback(context, p, n),
                        childWhenDragging:
                            Opacity(opacity: 0.3, child: _listRowBody(p, n, reorder: true)),
                        child: _listRowBody(p, n, reorder: true),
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
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: children.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: p.border, indent: 56),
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

  Widget _listRowBody(MdPalette p, Node n, {bool reorder = false}) {
    final isFolder = n.type == 'folder';
    final selected = _selected.contains(n.id);
    return Container(
      color: !reorder && selected ? p.primarySoft : p.surface,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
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
                        ? Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: p.primarySoft,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Icon(Icons.folder_rounded,
                                size: 18, color: p.primary),
                          )
                        : BookmarkAvatar(url: n.url ?? '', title: n.title, size: 32)),
          ),
          const SizedBox(width: 10),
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
                              fontWeight: FontWeight.w500,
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
                  Text(reorder ? '文件夹 · 松手移入' : '文件夹',
                      style: TextStyle(
                          fontSize: 12,
                          color: reorder ? p.primary : p.text3))
                else
                  Text(n.url ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: p.text3)),
              ],
            ),
          ),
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

  Widget _empty(MdPalette p) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: p.primarySoft,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(Icons.bookmark_border, size: 30, color: p.primary),
          ),
          const SizedBox(height: 12),
          Text(
            _folderId == 'root' ? '还没有书签' : '这个文件夹是空的',
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: p.text),
          ),
          const SizedBox(height: 4),
          Text(
            _folderId == 'root' ? '桌面端与插件中的书签会自动同步到这里' : '点「新书签」添加，或从其它设备同步',
            style: TextStyle(fontSize: 12, color: p.text3),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
