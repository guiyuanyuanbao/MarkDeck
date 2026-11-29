// ignore_for_file: invalid_use_of_protected_member
// setState 经扩展调用仍是本库 State 子类成员的合法使用（part of 同库），
// @protected 注解无法识别 extension 场景，逐文件豁免。
part of 'browse_screen.dart';

// 分区扩展：private 成员在库内可见（part of 同库），
// extension 让本文件的成员仍挂在 _BrowseScreenState 上。
extension _BrowseHeader on _BrowseScreenState {
  // ---- header block (breadcrumbs + title + toolbar) ----
  // web .crumbs 对齐：无边框文字面包屑（hover/active 才有着色），更轻。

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
          if (crumbs.length > 1) ...[
            SizedBox(
              height: 30,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (var i = 0; i < crumbs.length; i++) ...[
                    if (i > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Icon(Icons.chevron_right,
                            size: 12, color: p.text3),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: i == crumbs.length - 1
                            ? null
                            : () => setState(() {
                                  _folderId = crumbs[i].$1;
                                  _exitSelect();
                                  // 换桶后 _drag 的行 key/悬停态仍指旧桶，残留
                                  // 会让下一次拖拽分区错位：直接退出排序模式
                                  if (_reordering) {
                                    _reordering = false;
                                    _drag.end();
                                  }
                                }),
                        child: Padding(
                          padding:
                              const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                          child: Text(
                            crumbs[i].$2,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: i == crumbs.length - 1
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: i == crumbs.length - 1
                                  ? p.text
                                  : p.text2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 6),
          ],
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
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                            color: p.text)),
                    Text('$count 项',
                        style: TextStyle(fontSize: 12.5, color: p.text3)),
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
              const SizedBox(width: 4),
              _iconBtn(
                p,
                _tagFilter.isEmpty ? Icons.label_outline : Icons.label,
                '按标签筛选',
                active: _tagFilter.isNotEmpty,
                onTap: _reordering ? null : () => _pickTag(rows),
              ),
              const SizedBox(width: 4),
              _iconBtn(
                p,
                _view == _ViewMode.grid ? Icons.view_list_outlined : Icons.grid_view,
                _view == _ViewMode.grid ? '列表视图' : '图标视图',
                onTap: _reordering
                    ? null
                    : () => setState(
                        () => _view = _view == _ViewMode.grid ? _ViewMode.list : _ViewMode.grid),
              ),
              const SizedBox(width: 4),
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
                // web .bm-tag 胶囊：soft 底 + primary 字，删除钮内联
                Container(
                  padding: const EdgeInsets.only(left: 12),
                  decoration: BoxDecoration(
                    color: p.primarySoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_tagFilter,
                          style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: p.primary)),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close, size: 14),
                        color: p.primary,
                        onPressed: () => setState(() => _tagFilter = ''),
                      ),
                    ],
                  ),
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
