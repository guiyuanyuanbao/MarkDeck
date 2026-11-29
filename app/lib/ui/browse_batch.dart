// ignore_for_file: invalid_use_of_protected_member
// setState 经扩展调用仍是本库 State 子类成员的合法使用（part of 同库），
// @protected 注解无法识别 extension 场景，逐文件豁免。
part of 'browse_screen.dart';

// 分区扩展：private 成员在库内可见（part of 同库），
// extension 让本文件的成员仍挂在 _BrowseScreenState 上。
extension _BrowseBatch on _BrowseScreenState {
  // ---- batch bar (web .batch-bar：圆角浮条，非通栏色带) ----

  Widget _batchBar(MdPalette p) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: p.primarySoft,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _batchBorder(p)),
        ),
        child: Row(
          children: [
            Text('已选 ${_selected.length} 项',
                style: TextStyle(
                    fontSize: 13, color: p.batchText, fontWeight: FontWeight.w600)),
            const Spacer(),
            _batchBtn(p, '打标签', _selected.isEmpty ? null : _batchTag),
            _batchBtn(p, '移动', _selected.isEmpty ? null : _batchMove),
            _batchBtn(p, '删除', _selected.isEmpty ? null : _batchDelete, danger: true),
          ],
        ),
      ),
    );
  }

  /// web 用 color-mix(primary 30%, white) 做描边，这里在 soft 底上再向 primary
  /// 混 35% 得到同观感的淡描边。
  Color _batchBorder(MdPalette p) => Color.fromARGB(
        (p.primarySoft.a * 255.0).round(),
        ((p.primarySoft.r + (p.primary.r - p.primarySoft.r) * 0.35) * 255.0).round(),
        ((p.primarySoft.g + (p.primary.g - p.primarySoft.g) * 0.35) * 255.0).round(),
        ((p.primarySoft.b + (p.primary.b - p.primarySoft.b) * 0.35) * 255.0).round(),
      );

  Widget _batchBtn(MdPalette p, String label, VoidCallback? onTap, {bool danger = false}) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: danger ? p.danger : p.batchText,
        minimumSize: Size.zero,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(label, style: const TextStyle(fontSize: 12.5)),
    );
  }
}
