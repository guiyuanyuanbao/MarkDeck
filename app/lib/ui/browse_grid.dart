// ignore_for_file: invalid_use_of_protected_member
// setState 经扩展调用仍是本库 State 子类成员的合法使用（part of 同库），
// @protected 注解无法识别 extension 场景，逐文件豁免。
part of 'browse_screen.dart';

// 分区扩展：private 成员在库内可见（part of 同库），
// extension 让本文件的成员仍挂在 _BrowseScreenState 上。
extension _BrowseGrid on _BrowseScreenState {
  // ---- grid (web BookmarkGrid card) ----

  Widget _grid(MdPalette p, List<Node> children, List<Node> rows) {
    final othersId = _app.driver.othersId;
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      controller: _reordering ? _reorderScroll : null,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 120,
        mainAxisExtent: 124,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      ),
      itemCount: children.length,
      itemBuilder: (context, i) {
        final n = children[i];
        if (!_reordering) return _card(p, n);
        // md-others 是服务端管理的固定尾项：可作移入/插行目标，不可拖动本体
        final draggable = n.id != othersId;
        // 卡片构建必须落在 ListenableBuilder 闭包内：拖拽悬停状态变化时
        // _drag.notifyListeners 触发重建，卡片在闭包外构建会因 identical
        // 短路被 Flutter 跳过 → 落点指示（插入缘/移入高亮）永不渲染。
        return ListenableBuilder(
          listenable: _drag,
          builder: (context, _) {
            final card = _card(p, n);
            return DragTarget<String>(
              onWillAcceptWithDetails: (d) => canAcceptDrop(rows, d.data, n),
              onMove: (d) =>
                  _drag.track(n, d.offset, grid: true, othersId: _app.driver.othersId),
              onLeave: (_) => _drag.clearHover(n.id),
              onAcceptWithDetails: (d) => unawaited(
                  _commitDrop(n, d.offset, rows, children, grid: true)),
              builder: (_, _, _) => KeyedSubtree(
                key: _drag.keyFor(n.id),
                child: draggable
                    ? LongPressDraggable<String>(
                        data: n.id,
                        // 指尖锚点：details.offset 恒等于指尖全局坐标，DragOrderModel.track
                        // 的分区几何依赖这一点（默认 childDragAnchorStrategy 是被拖卡片
                        // 左上角，会把分区判定带偏）；视觉居中/上抬由 feedback 内部的
                        // Transform.translate 完成。
                        dragAnchorStrategy: pointerDragAnchorStrategy,
                        onDragStarted: () => _drag.start(n.id),
                        onDragUpdate: (d) => _drag.autoScroll(d.globalPosition),
                        onDragEnd: (_) => _drag.end(),
                        onDraggableCanceled: (_, _) => _drag.end(),
                        feedback: dragFeedback(context, p, n, grid: true),
                        childWhenDragging: Opacity(opacity: 0.3, child: card),
                        child: card,
                      )
                    : card,
              ),
            );
          },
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
      // 左缘插入线（web .drop-before 同款粗缘）
      border = Border(left: side(p.primary, 4), top: side(p.primary, 1.5), right: side(p.border), bottom: side(p.border));
    } else if (zone == DropZone.after) {
      // 右缘插入线
      border = Border(left: side(p.border), top: side(p.border), right: side(p.primary, 4), bottom: side(p.border));
    } else {
      // 文件夹移入
      border = Border.fromBorderSide(side(p.primary, 2));
    }
    return Material(
      // 列表体感对齐：before/after 时目标卡也泛 soft 底（列表 .droppable 同款），
      // 与边缘插入线一起构成和列表 drop-line 同级的醒目度
      color: zone != null || (selected && !_reordering)
          ? p.primarySoft
          : p.surface,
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
          // web .bm-card：默认卡影，选中/落点态浮起（shadow-lg）
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: border,
            boxShadow:
                (zone == DropZone.inside || selected || inside) ? p.cardShadowLg : p.cardShadow,
          ),
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
          child: Stack(
            // 插入竖条贴在卡片缘外(-8px)，需要允许出界绘制
            clipBehavior: Clip.none,
            children: [
              Column(
                children: [
                  SizedBox(
                    height: 44,
                    child: Center(
                      child: isFolder
                          ? const MdFolderIcon(size: 40)
                          : BookmarkAvatar(url: n.url ?? '', title: n.title, size: 40),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    n.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 12.5, fontWeight: FontWeight.w500, color: p.text, height: 1.3),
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
                          fontSize: 10, color: Colors.white, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              // web .drop-before/::after 同款竖向插入条：贴目标卡缘、纵贯全高，
              // 与列表 drop-line 同级的可视信号
              if (zone == DropZone.before || zone == DropZone.after)
                Positioned(
                  top: 6,
                  bottom: 6,
                  left: zone == DropZone.before ? -8 : null,
                  right: zone == DropZone.after ? -8 : null,
                  child: Container(
                    width: 4,
                    decoration: BoxDecoration(
                      color: p.primary,
                      borderRadius: BorderRadius.circular(2),
                      boxShadow: [
                        BoxShadow(
                          color: p.primary.withValues(alpha: 0.35),
                          blurRadius: 6,
                          spreadRadius: 2,
                        ),
                      ],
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
