// ignore_for_file: invalid_use_of_protected_member
// setState 经扩展调用仍是本库 State 子类成员的合法使用（part of 同库），
// @protected 注解无法识别 extension 场景，逐文件豁免。
part of 'browse_screen.dart';

// 分区扩展：private 成员在库内可见（part of 同库），
// extension 让本文件的成员仍挂在 _BrowseScreenState 上。
extension _BrowseHeader on _BrowseScreenState {
  // ---- header block (breadcrumbs + title + toolbar) ----

  Widget _head(MdPalette p, List<Node> rows, int count) {
    // refresh title cache from the full row set
    for (final r in rows) {
      if (r.type == 'folder') _titleCache[r.id] = r.title;
    }
    final crumbs = _crumbs(rows);
    return Container(
      color: p.surface,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // breadcrumbs — only past the root; at root the title below says
          // the same thing and the duplicate line reads as a bug.
          // 胶囊式路径：与整体 pill/卡片风格一致，点击目标大、层级清晰。
          if (crumbs.length > 1)
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (var i = 0; i < crumbs.length; i++) ...[
                    if (i > 0)
                      Icon(Icons.chevron_right, size: 13, color: p.text3),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Material(
                        color: i == crumbs.length - 1 ? p.primarySoft : p.bg,
                        borderRadius: BorderRadius.circular(999),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: i == crumbs.length - 1
                              ? null
                              : () => setState(() {
                                    _folderId = crumbs[i].$1;
                                    _exitSelect();
                                  }),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 5),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                  color: i == crumbs.length - 1
                                      ? p.primary
                                      : p.border),
                            ),
                            child: Text(
                              crumbs[i].$2,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: i == crumbs.length - 1
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: i == crumbs.length - 1
                                    ? p.primary
                                    : p.text2,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (crumbs.length > 1) const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_folderName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w700, color: p.text)),
                    Text('$count 项', style: TextStyle(fontSize: 12, color: p.text3)),
                  ],
                ),
              ),
              // 排序模式下锁定其余工具（会改变可见集合，破坏拖拽映射）
              _iconBtn(p, Icons.search, _searchOpen ? '关闭搜索' : '搜索',
                  active: _searchOpen,
                  onTap: _reordering
                      ? null
                      : () => setState(() {
                            _searchOpen = !_searchOpen;
                            if (!_searchOpen) {
                              _searchDebounce?.cancel();
                              _query.clear();
                              _searchResults = null;
                              _searchError = null;
                              _searching = false;
                            }
                          })),
              const SizedBox(width: 6),
              _iconBtn(
                p,
                _tagFilter.isEmpty ? Icons.label_outline : Icons.label,
                '按标签筛选',
                active: _tagFilter.isNotEmpty,
                onTap: _reordering ? null : () => _pickTag(rows),
              ),
              const SizedBox(width: 6),
              _iconBtn(
                p,
                _view == _ViewMode.grid ? Icons.view_list_outlined : Icons.grid_view,
                _view == _ViewMode.grid ? '列表视图' : '图标视图',
                onTap: _reordering
                    ? null
                    : () => setState(
                        () => _view = _view == _ViewMode.grid ? _ViewMode.list : _ViewMode.grid),
              ),
              const SizedBox(width: 6),
              _iconBtn(p, Icons.swap_vert, _reordering ? '退出排序' : '拖动排序',
                  active: _reordering, onTap: () => _toggleReorder(rows)),
            ],
          ),
          if (!_reordering && _searchOpen) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _query,
              autofocus: true,
              onChanged: (_) => _onQueryChanged(),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 18),
                hintText: '全局搜索标题 / URL / 备注',
                suffixIcon: _query.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () => setState(() {
                          _query.clear();
                          _searchDebounce?.cancel();
                          _searchResults = null;
                          _searchError = null;
                          _searching = false;
                        }),
                      ),
              ),
            ),
          ],
          if (_tagFilter.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                Chip(
                  label: Text(_tagFilter),
                  onDeleted: () => setState(() => _tagFilter = ''),
                  deleteIcon: const Icon(Icons.close, size: 16),
                ),
              ],
            ),
          ],
          if (!_reordering) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                FilledButton.icon(
                  onPressed: () => showEditSheet(
                    context,
                    _db,
                    parentId: _folderId == 'root' ? '' : _folderId,
                  ),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('新书签'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => showCreateFolder(context, _db, _folderId),
                  icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                  label: const Text('新文件夹'),
                ),
                const Spacer(),
                if (_selecting)
                  TextButton(onPressed: _exitSelect, child: const Text('取消'))
                else
                  TextButton(
                    onPressed: () => setState(() => _selecting = true),
                    child: const Text('选择'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  List<(String, String)> _crumbs(List<Node> rows) {
    if (_folderId == 'root') return [('root', '书签栏')];
    final chain = <(String, String)>[];
    var cur = rows.where((r) => r.id == _folderId).firstOrNull;
    while (cur != null) {
      chain.insert(0, (cur.id, cur.title));
      cur = rows.where((r) => r.id == cur!.parentId).firstOrNull;
    }
    return [('root', '书签栏'), ...chain];
  }
}
