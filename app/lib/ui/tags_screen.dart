import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/client.dart' show ApiException;
import '../core/tags.dart' show tagsFromJson;
import '../state/app_controller.dart';
import '../store/database.dart';
import 'common.dart';
import 'theme.dart';

/// Tag management parity with web TagsView: hue-hashed chip cards
/// (hash*31 %360 → hsl bg 70%/92%, text 55%/32%), per-card 重命名/合并/
/// 删除 actions, and tap-the-chip → 书签页快速筛选 via the app controller's
/// [AppController.tagFilterRequest]. Server ops ride /api/tags/rename and
/// /api/tags/delete — the same endpoints the web uses (merge = rename onto
/// an existing name; server semantics: normalization, merge-dedup, per-row
/// revision bumps so every client re-pulls).
class TagsScreen extends StatelessWidget {
  const TagsScreen({super.key});

  /// web tagHue: h = (h*31 + charCode) >>> 0, then % 360
  static int tagHue(String t) {
    var h = 0;
    for (final c in t.codeUnits) {
      h = (h * 31 + c) & 0xFFFFFFFF;
    }
    return h % 360;
  }

  @override
  Widget build(BuildContext context) {
    final db = context.read<AppController>().db;
    return Scaffold(
      // 无顶栏：底部导航已标明所在页
      body: SafeArea(
        bottom: false,
        child: StreamBuilder<List<Node>>(
          stream: db.watchAllLive(),
          builder: (context, snap) {
            final counts = <String, int>{};
            for (final r in snap.data ?? const <Node>[]) {
              for (final t in tagsFromJson(r.tags)) {
                counts[t] = (counts[t] ?? 0) + 1;
              }
            }
            if (counts.isEmpty) {
              return const MdEmpty(
                icon: Icons.label_outline,
                title: '还没有标签',
                hint: '在编辑书签或批量打标签后，标签会出现在这里',
              );
            }
            final tags = counts.keys.toList()..sort();
            return GridView.builder(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 260,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.75,
              ),
              itemCount: tags.length,
              itemBuilder: (context, i) {
                final tag = tags[i];
                return _TagCard(
                  tag: tag,
                  count: counts[tag]!,
                  onFilter: () {
                    final app = context.read<AppController>();
                    app.tagFilterRequest.value = tag;
                  },
                  onRename: () => _rename(context, tag),
                  onMerge: () => _merge(context, tag),
                  onDelete: () => _confirmDelete(context, tag),
                );
              },
            );
          },
        ),
      ),
    );
  }

  void _toast(BuildContext context, String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  String _errMsg(Object e) =>
      e is ApiException ? e.message : '网络异常，请稍后重试';

  /// 重命名（输入已有标签名即合并）— 原 web/app 语义原样保留
  Future<void> _rename(BuildContext context, String oldName) async {
    final c = TextEditingController(text: oldName);
    try {
      final result = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('重命名标签'),
          content: TextField(
            controller: c,
            autofocus: true,
            decoration: const InputDecoration(labelText: '新名称（输入已有标签名即合并）'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('确定')),
          ],
        ),
      );
      if (result == null || result.isEmpty || result == oldName) return;
      if (!context.mounted) return;
      await _postRename(context, oldName, result,
          success: (n) => '已重命名（影响 $n 个书签）');
    } finally {
      c.dispose();
    }
  }

  /// 合并：选目标标签（列出现有标签），重命名 onto 目标 — 与 web merge 同语义
  Future<void> _merge(BuildContext context, String tag) async {
    final app = context.read<AppController>();
    final db = app.db;
    final rows = await db.select(db.nodes).get();
    final others = <String>{};
    for (final r in rows) {
      others.addAll(tagsFromJson(r.tags));
    }
    others.remove(tag);
    if (others.isEmpty) {
      if (!context.mounted) return;
      _toast(context, '没有其他标签可合并');
      return;
    }
    final list = others.toList()..sort();
    if (!context.mounted) return;
    final target = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('合并「$tag」到…'),
        children: [
          for (final t in list)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, t),
              child: Text(t),
            ),
        ],
      ),
    );
    if (target == null || target.isEmpty) return;
    if (!context.mounted) return;
    await _postRename(context, tag, target,
        success: (n) => '已合并到「$target」（影响 $n 个书签）');
  }

  Future<void> _postRename(
    BuildContext context,
    String from,
    String to, {
    required String Function(dynamic affected) success,
  }) async {
    final app = context.read<AppController>();
    try {
      final r = await app.client
          .post('/api/tags/rename', body: {'from': from, 'to': to}) as Map<String, dynamic>;
      if (!context.mounted) return;
      _toast(context, success(r['affected'] ?? 0));
    } catch (e) {
      if (!context.mounted) return;
      _toast(context, '操作失败：${_errMsg(e)}');
    }
  }

  Future<void> _confirmDelete(BuildContext context, String tag) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除标签'),
        content: Text('从所有书签移除标签「$tag」？（不影响书签本身）'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    if (!context.mounted) return;
    final app = context.read<AppController>();
    try {
      final r = await app.client
          .post('/api/tags/delete', body: {'tag': tag}) as Map<String, dynamic>;
      if (!context.mounted) return;
      _toast(context, '已移除（影响 ${r['affected'] ?? 0} 个书签）');
    } catch (e) {
      if (!context.mounted) return;
      _toast(context, '删除失败：${_errMsg(e)}');
    }
  }
}

/// web .tag-card：surface 圆角卡 + 色相胶囊 + 计数 + 动作行（重命名/合并/删除）
class _TagCard extends StatelessWidget {
  const _TagCard({
    required this.tag,
    required this.count,
    required this.onFilter,
    required this.onRename,
    required this.onMerge,
    required this.onDelete,
  });

  final String tag;
  final int count;
  final VoidCallback onFilter;
  final VoidCallback onRename;
  final VoidCallback onMerge;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final p = MdTheme.of(context);
    final hue = TagsScreen.tagHue(tag);
    // web: hsl(h 70% 92%) bg / hsl(h 55% 32%) text
    final chipBg = HSLColor.fromAHSL(1, hue.toDouble(), 0.7, 0.92).toColor();
    final chipFg = HSLColor.fromAHSL(1, hue.toDouble(), 0.55, 0.32).toColor();
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.border),
        boxShadow: p.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: onFilter,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              decoration: BoxDecoration(
                color: chipBg,
                borderRadius: BorderRadius.circular(999),
              ),
              constraints: const BoxConstraints(maxWidth: 200),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.label_outline, size: 13, color: chipFg),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(tag,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600, color: chipFg)),
                  ),
                ],
              ),
            ),
          ),
          const Spacer(),
          Text('$count 个书签',
              style: TextStyle(fontSize: 12, color: p.text3)),
          const SizedBox(height: 2),
          Divider(height: 1, thickness: 1, color: p.border),
          Row(
            children: [
              _act(p, '重命名', onRename),
              _act(p, '合并', onMerge),
              const Spacer(),
              _act(p, '删除', onDelete, danger: true),
            ],
          ),
        ],
      ),
    );
  }

  Widget _act(MdPalette p, String label, VoidCallback onTap, {bool danger = false}) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: danger ? p.danger : p.batchText,
        minimumSize: Size.zero,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(label, style: const TextStyle(fontSize: 12.5)),
    );
  }
}
