// ignore_for_file: invalid_use_of_protected_member
// setState 经扩展调用仍是本库 State 子类成员的合法使用（part of 同库），
// @protected 注解无法识别 extension 场景，逐文件豁免。
part of 'browse_screen.dart';

// 分区扩展：private 成员在库内可见（part of 同库），
// extension 让本文件的成员仍挂在 _BrowseScreenState 上。
extension _BrowseReorder on _BrowseScreenState {
  // ---- reorder mode (原地排序：当前布局直接可拖，底部窄栏提示) ----

  void _toggleReorder(List<Node> rows) {
    if (_reordering) {
      setState(() {
        _reordering = false;
        _drag.end();
      });
      return;
    }
    if (_searchOpen || _query.text.trim().isNotEmpty || _tagFilter.isNotEmpty) {
      _snack('请先清除搜索或标签筛选');
      return;
    }
    final serverParent = _folderId == 'root' ? '' : _folderId;
    if (!rows.any((r) => r.parentId == serverParent)) {
      _snack('当前文件夹为空');
      return;
    }
    _exitSelect();
    setState(() {
      _reordering = true;
      _searchOpen = false;
      _tagFilter = '';
    });
  }

  Widget _reorderBarSlim(MdPalette p) {
    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.border)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        children: [
          Icon(Icons.swap_vert, size: 16, color: p.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _view == _ViewMode.grid
                  ? '拖动排序：卡片边缘插行 · 文件夹卡中间移入'
                  : '拖动排序：行边缘插行 · 文件夹行中间/图标移入',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: p.text2),
            ),
          ),
          TextButton(
            onPressed: () => setState(() {
              _reordering = false;
              _drag.end();
            }),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  Widget _iconBtn(MdPalette p, IconData icon, String tooltip,
      {bool active = false, required VoidCallback? onTap}) {
    return Material(
      color: active ? p.primarySoft : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Tooltip(
          message: tooltip,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Icon(icon,
                size: 20,
                color: active
                    ? p.primary
                    : onTap == null
                        ? p.text3
                        : p.text2),
          ),
        ),
      ),
    );
  }
}
