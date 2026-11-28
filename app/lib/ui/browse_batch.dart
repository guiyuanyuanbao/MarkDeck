// ignore_for_file: invalid_use_of_protected_member
// setState 经扩展调用仍是本库 State 子类成员的合法使用（part of 同库），
// @protected 注解无法识别 extension 场景，逐文件豁免。
part of 'browse_screen.dart';

// 分区扩展：private 成员在库内可见（part of 同库），
// extension 让本文件的成员仍挂在 _BrowseScreenState 上。
extension _BrowseBatch on _BrowseScreenState {
  // ---- batch bar (web .batch-bar) ----

  Widget _batchBar(MdPalette p) {
    return Container(
      color: p.primarySoft,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Text('已选 ${_selected.length} 项',
              style: TextStyle(fontSize: 13, color: p.primary, fontWeight: FontWeight.w600)),
          const Spacer(),
          _batchBtn(p, '打标签', _selected.isEmpty ? null : _batchTag),
          _batchBtn(p, '移动', _selected.isEmpty ? null : _batchMove),
          _batchBtn(p, '删除', _selected.isEmpty ? null : _batchDelete, danger: true),
        ],
      ),
    );
  }

  Widget _batchBtn(MdPalette p, String label, VoidCallback? onTap, {bool danger = false}) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: danger ? p.danger : p.primary,
        minimumSize: Size.zero,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(label, style: const TextStyle(fontSize: 12.5)),
    );
  }
}
