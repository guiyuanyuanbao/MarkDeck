// ignore_for_file: invalid_use_of_protected_member
// setState 经扩展调用仍是本库 State 子类成员的合法使用（part of 同库），
// @protected 注解无法识别 extension 场景，逐文件豁免。
part of 'browse_screen.dart';

// 分区扩展：private 成员在库内可见（part of 同库），
// extension 让本文件的成员仍挂在 _BrowseScreenState 上。
extension _BrowseActions on _BrowseScreenState {
  // ---- helpers ----

  // ---- global search (web doSearch parity) ----

  void _onQueryChanged() {
    setState(() {});
    _searchDebounce?.cancel();
    final q = _query.text.trim();
    if (q.isEmpty) {
      _searchResults = null;
      _searchError = null;
      _searching = false;
      return;
    }
    _searching = true;
    final seq = ++_searchSeq;
    _searchDebounce = Timer(const Duration(milliseconds: 300), () => _runSearch(q, seq));
  }

  Future<void> _runSearch(String q, int seq) async {
    try {
      final j = await _app.client
          .get('/api/search', query: {'q': q, 'limit': '50'}) as Map<String, dynamic>;
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        // server nil-encodes empty sets — never assume a non-null array
        _searchResults = (j['results'] as List? ?? [])
            .map((r) => ServerBookmark.fromJson(r as Map<String, dynamic>))
            .toList();
        _searching = false;
        _searchError = null;
      });
    } catch (e) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _searchError = '$e';
        _searching = false;
      });
    }
  }

  String _pathOf(String parentId, Map<String, Node> byId) {
    final parts = <String>[];
    var cur = parentId;
    var depth = 0;
    while (cur.isNotEmpty && depth < 32) {
      final row = byId[cur];
      if (row == null) break;
      parts.insert(0, row.title);
      cur = row.parentId;
      depth++;
    }
    return parts.isEmpty ? '书签栏' : parts.join(' / ');
  }

  Widget _searchList(MdPalette p, List<Node> rows) {
    if (_searching && _searchResults == null) {
      return Center(child: CircularProgressIndicator(color: p.primary));
    }
    if (_searchError != null) {
      return Center(
        child: Text('搜索失败：$_searchError',
            style: TextStyle(color: p.danger, fontSize: 13)),
      );
    }
    final res = _searchResults ?? const <ServerBookmark>[];
    if (res.isEmpty) {
      return Center(child: Text('没有匹配的书签', style: TextStyle(color: p.text3)));
    }
    final byId = {for (final r in rows) r.id: r};
    // 主列表同语言：圆角浮行（hover 底），不做 Divider 切割
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
      itemCount: res.length,
      itemBuilder: (context, i) {
        final r = res[i];
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 1),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              if (r.type == 'folder') {
                setState(() {
                  _folderId = r.id;
                  _searchDebounce?.cancel();
                  _query.clear();
                  _searchResults = null;
                  _searchOpen = false;
                });
              } else {
                _open(r.url);
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 36,
                    child: r.type == 'folder'
                        ? Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: p.primarySoft,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child:
                                Icon(Icons.folder_rounded, size: 18, color: p.primary),
                          )
                        : BookmarkAvatar(url: r.url ?? '', title: r.title, size: 32),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(r.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: p.text)),
                        if (r.type != 'folder')
                          Text(r.url ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: p.text3)),
                        Text(
                          r.type == 'folder' ? '文件夹 · 点击进入' : _pathOf(r.parentId, byId),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: p.text3),
                        ),
                      ],
                    ),
                  ),
                  if (r.type != 'folder')
                    Icon(Icons.open_in_new, size: 16, color: p.text3),
                ],
              ),
            ),
          ),
        );
      },
    );
  }


  /// 排序拖放的落点提交：文件夹图标区/中心带 = 移入（目标桶头部）；
  /// 其余 = 同级插行。md-others（其他书签）是固定尾项、不参与位置重写：
  /// 对它 before/after 都解释为「插到普通序列末尾」（seq 不含 others，
  /// target 换成末项）；inside = 移入其他书签文件夹。
  ///
  /// 分区判定在投放时刻用 [DragOrderModel.zoneFor] 重算（与悬停指示同一
  /// 几何/纯函数）：指示所见 = 落点所得，不依赖 onMove 的时序残留。
  /// 失败可见（web toast 对齐）：提交失败弹 SnackBar，不再静默吞错。
  Future<void> _commitDrop(Node target, Offset global, List<Node> rows, List<Node> children,
      {required bool grid}) async {
    final dragged = _drag.dragId;
    final zone = _drag.zoneFor(target, global,
            grid: grid, othersId: _app.driver.othersId) ??
        _drag.hoverZone;
    _drag.end();
    if (dragged == null || zone == null) return;
    final othersId = _app.driver.othersId;
    try {
      if (zone == DropZone.inside && target.type == 'folder') {
        if (dragged == target.id) return;
        await commitMoveInto(_db, _app.driver, rows, dragged, target.id);
        _snack('已移入「${target.title}」');
        return;
      }
      final seq = List.of(children)..removeWhere((r) => r.id == othersId);
      if (seq.isEmpty) return;
      if (target.id == othersId) {
        // 其他书签的 before/after = 列表末尾（它上方/下方）
        await commitReorderInsert(_db, _app.driver, _folderId, seq, dragged, seq.last.id,
            before: false);
      } else {
        if (!seq.any((r) => r.id == target.id)) return;
        await commitReorderInsert(_db, _app.driver, _folderId, seq, dragged, target.id,
            before: zone == DropZone.before);
      }
      _snack('已排序');
    } catch (e) {
      _snack('排序未能同步：$e');
    }
  }

  String _host(String? url) => urlHost(url) ?? '书签';

  void _toggle(String id) {
    // md-others is the structurally bound canonical holder — a journaled
    // removal of its mirror row plans a SERVER delete of the holder
    // (pass-1 removal semantics), which would destroy the bucket. Never
    // selectable for batch ops.
    if (id == _app.driver.othersId) return;
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
      if (_selected.isEmpty) _selecting = false;
    });
  }

  void _exitSelect() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  Future<void> _open(String? url) async {
    if (url == null || url.isEmpty) return;
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _rowAction(String action, Node n) async {
    switch (action) {
      case 'open':
        await _open(n.url);
      case 'edit':
        await showEditSheet(context, _db, existing: n);
      case 'move':
        // web「移动到…」单条路径：任意目标文件夹（自身子树被 picker 剪枝）
        final target = await pickFolder(context, _db, excludeIds: {n.id});
        if (target == null) return;
        final serverParent = target == 'root' ? '' : target;
        final rows = await _db.allNodes();
        await commitMoveInto(_db, _app.driver, rows, n.id, target);
        _snack('已移入「${_titleOf(rows, serverParent)}」');
      case 'delete':
        // same cascade rule as _batchDelete: a folder row must take its
        // subtree or pending child creates orphan permanently
        final parentCtx = context;
        final messenger = ScaffoldMessenger.of(parentCtx);
        // confirm BEFORE any await: showDialog right after _rowAction is
        // invoked keeps the context gap-free for the analyzer (and the
        // count comes from the mirror, read after the dialog closes)
        final doomed = withDescendants(await _db.allNodes(), {n.id});
        if (doomed.length > 1 && parentCtx.mounted) {
          final ok = await showDialog<bool>(
            context: parentCtx,
            builder: (ctx) => AlertDialog(
              title: Text('删除「${n.title}」'),
              content: Text('该文件夹包含 ${doomed.length - 1} 项内容，将一并删除（服务端回收站可恢复）。'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
                FilledButton(
                  style: FilledButton.styleFrom(
                      backgroundColor: MdTheme.of(ctx).danger),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('删除'),
                ),
              ],
            ),
          );
          if (ok != true) return;
          // delete proceeds even if this screen unmounted mid-confirm: the
          // mirror+journal writes are backend state, not UI state
          for (final id in doomed) {
            await _app.driver.journalTouch(id, removed: true);
          }
          await (_db.delete(_db.nodes)..where((r) => r.id.isIn(doomed))).go();
          messenger.showSnackBar(SnackBar(content: Text('已删除「${n.title}」')));
        } else {
          for (final id in doomed) {
            await _app.driver.journalTouch(id, removed: true);
          }
          await (_db.delete(_db.nodes)..where((r) => r.id.isIn(doomed))).go();
        }
    }
  }

  String _titleOf(List<Node> rows, String serverParent) {
    if (serverParent.isEmpty) return '书签栏';
    for (final r in rows) {
      if (r.id == serverParent) return r.title;
    }
    return '文件夹';
  }

  Future<void> _pickTag(List<Node> rows) async {
    final counts = <String, int>{};
    for (final r in rows) {
      for (final t in tagsFromJson(r.tags)) {
        counts[t] = (counts[t] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) {
      _snack('还没有任何标签');
      return;
    }
    final tags = counts.keys.toList()..sort();
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) {
        final pc = MdTheme.of(ctx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('按标签筛选',
                    style: TextStyle(
                        fontSize: 14.5, fontWeight: FontWeight.w700, color: pc.text)),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    // 「全部」= 清除筛选；其余按计数排序铺开
                    _tagChip(ctx, pc, '全部', null, null),
                    for (final t in tags) _tagChip(ctx, pc, t, counts[t], t),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    if (chosen != null) setState(() => _tagFilter = chosen);
  }

  /// 筛选弹层选项胶囊：bm-tag 同款 soft 底胶囊 + 计数徽标
  Widget _tagChip(BuildContext ctx, MdPalette p, String label, int? count, String? value) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: () => Navigator.pop(ctx, value ?? ''),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: p.primarySoft,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: p.primary)),
            if (count != null) ...[
              const SizedBox(width: 5),
              Text('$count',
                  style: TextStyle(fontSize: 11.5, color: p.batchText)),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _batchDelete() async {
    // Deleting a folder must take its whole subtree: a folder-only mirror
    // delete orphans not-yet-synced children — their pending creates then
    // resolve no ancestor in pass 3 (the parent row is gone) and are skipped
    // forever while the touch clear erases their journal. Cascade-delete the
    // mirror rows and journal each, so every row carries its own removal
    // voucher and the server cascade has nothing left to reclaim.
    final doomed = withDescendants(await _db.allNodes(), _selected);
    for (final id in doomed) {
      await _app.driver.journalTouch(id, removed: true);
    }
    await (_db.delete(_db.nodes)..where((r) => r.id.isIn(doomed))).go();
    _exitSelect();
  }

  Future<void> _batchMove() async {
    final target = await pickFolder(context, _db, excludeIds: _selected);
    if (target == null) return;
    final serverParent = target == 'root' ? '' : target;
    // web batch move 语义 = 落到目标桶头部：被选项按所选顺序占据 1..n，
    // 原有成员整体后移，整桶重编号。旧桶不重写（sweep 只对齐 rank）。
    // md-others 持有行位置由服务端管理，重编号不得触碰。
    final othersId = _app.driver.othersId;
    final sibs = await (_db.select(_db.nodes)
          ..where((r) =>
              r.parentId.equals(serverParent) &
              r.id.isNotIn(_selected) &
              r.id.isNotIn([othersId])))
        .get()
      ..sort((a, b) {
        final c = a.position.compareTo(b.position);
        return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
      });
    final ids = _selected.toList();
    for (var i = 0; i < ids.length; i++) {
      await (_db.update(_db.nodes)..where((r) => r.id.equals(ids[i])))
          .write(NodesCompanion(parentId: Value(serverParent), position: Value((i + 1).toDouble())));
      await _app.driver.journalTouch(ids[i]);
    }
    var slot = ids.length + 1.0;
    for (final s in sibs) {
      await (_db.update(_db.nodes)..where((r) => r.id.equals(s.id)))
          .write(NodesCompanion(position: Value(slot)));
      slot += 1.0;
    }
    // 目标桶 sweep 佐证：被移项的 journal 只兜内容位次，兄弟平移要靠
    // 父桶 reordered 才会被 sweep 重排到服务端
    final bucketKey = serverParent.isEmpty ? 'root' : serverParent;
    await _app.driver.journalReorder(bucketKey);
    _exitSelect();
    _snack('已移动 ${ids.length} 项');
  }

  Future<void> _batchTag() async {
    final tags = await promptTags(context);
    if (tags == null) return;
    // web BatchTagDialog 走 batch action:'tag'（服务端 append 到现有 tags）=
    // 合并语义而非整组替换，逐行并集去重保持一致
    for (final id in _selected) {
      final row = await (_db.select(_db.nodes)..where((r) => r.id.equals(id))).getSingle();
      final merged = mergeTags(tagsFromJson(row.tags), tags);
      await (_db.update(_db.nodes)..where((r) => r.id.equals(id)))
          .write(NodesCompanion(tags: Value(tagsToJson(merged))));
      await _app.driver.journalTouch(id, tags: merged);
    }
    _exitSelect();
  }
}
