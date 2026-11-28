// ignore_for_file: invalid_use_of_protected_member
// setState 经扩展调用仍是本库 State 子类成员的合法使用（part of 同库），
// @protected 注解无法识别 extension 场景，逐文件豁免。
part of 'browse_screen.dart';

// 分区扩展：private 成员在库内可见（part of 同库），
// extension 让本文件的成员仍挂在 _BrowseScreenState 上。
extension _BrowseGrid on _BrowseScreenState {
  // ---- grid (web BookmarkGrid card) ----

  Widget _grid(MdPalette p, List<Node> children, List<Node> rows) {
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      controller: _reordering ? _reorderScroll : null,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 110,
        mainAxisExtent: 116,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      ),
      itemCount: children.length,
      itemBuilder: (context, i) {
        final n = children[i];
        final card = _card(p, n);
        if (!_reordering) return card;
        return ListenableBuilder(
          listenable: _drag,
          builder: (context, _) => DragTarget<String>(
            onWillAcceptWithDetails: (d) => canAcceptDrop(rows, d.data, n),
            onMove: (d) =>
                _drag.track(n, d.offset, grid: true, othersId: _app.driver.othersId),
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
                childWhenDragging: Opacity(opacity: 0.3, child: card),
                child: card,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _card(MdPalette p, Node n) {
    final isFolder = n.type == 'folder';
    final selected = _selected.contains(n.id);
    // 排序模式：落点分区可视化（左/右缘插入线、文件夹中心移入）
    final zone = _reordering && _drag.hoverId == n.id ? _drag.hoverZone : null;
    final inside = zone == DropZone.inside;
    BorderSide side(Color c, [double w = 1]) => BorderSide(color: c, width: w);
    Border border;
    if (zone == null) {
      border = Border.fromBorderSide(side(selected ? p.primary : p.border));
    } else if (zone == DropZone.before) {
      // 左缘插入线
      border = Border(left: side(p.primary, 4), top: side(p.primary, 1.5), right: side(p.border), bottom: side(p.border));
    } else if (zone == DropZone.after) {
      // 右缘插入线
      border = Border(left: side(p.border), top: side(p.border), right: side(p.primary, 4), bottom: side(p.border));
    } else {
      // 文件夹移入
      border = Border.fromBorderSide(side(p.primary, 2));
    }
    return Material(
      color: inside || (selected && !_reordering) ? p.primarySoft : p.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          if (_reordering) {
            return; // 排序模式下不导航
          } else if (_selecting) {
            _toggle(n.id);
          } else if (isFolder) {
            setState(() => _folderId = n.id);
          } else {
            _open(n.url);
          }
        },
        onLongPress: _reordering
            ? null
            : () {
                setState(() {
                  _selecting = true;
                  _selected.add(n.id);
                });
              },
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: border,
          ),
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
          child: Stack(
            children: [
              Column(
                children: [
                  SizedBox(
                    height: 44,
                    child: Center(
                      child: isFolder
                          ? Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: p.primarySoft,
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: Icon(Icons.folder_rounded,
                                  size: 22, color: p.primary),
                            )
                          : BookmarkAvatar(url: n.url ?? '', title: n.title, size: 40),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    n.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600, color: p.text, height: 1.25),
                  ),
                  const Spacer(),
                  Text(
                    inside
                        ? '松手移入此文件夹'
                        : isFolder
                            ? '文件夹'
                            : _host(n.url),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 10,
                        color: inside ? p.primary : p.text3,
                        fontWeight: inside ? FontWeight.w700 : FontWeight.w400),
                  ),
                ],
              ),
              if (n.favorite)
                Positioned(
                  top: 0,
                  right: 0,
                  child: Icon(Icons.star, size: 12, color: p.warning),
                ),
              if (_selecting && selected)
                Positioned(
                  top: 0,
                  left: 0,
                  child: Icon(Icons.check_circle, size: 14, color: p.primary),
                ),
              if (zone == DropZone.before || zone == DropZone.after)
                Positioned(
                  top: 2,
                  left: zone == DropZone.before ? 2 : null,
                  right: zone == DropZone.after ? 2 : null,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: p.primary,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      zone == DropZone.before ? '← 放到它前面' : '放到它后面 →',
                      style: const TextStyle(
                          fontSize: 9, color: Colors.white, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
