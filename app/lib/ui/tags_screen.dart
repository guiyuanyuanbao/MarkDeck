import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/client.dart' show ApiException;
import '../core/tags.dart' show tagsFromJson;
import '../state/app_controller.dart';
import '../store/database.dart';
import 'theme.dart';

/// Tag management: counts, rename (merge = rename onto an existing name),
/// delete. Server-side ops via /api/tags/rename and /api/tags/delete — the
/// same endpoints the web TagsView uses (requireAny: the paired device token
/// works). Server semantics apply: normalization, merge-dedup on rename,
/// per-row revision bumps so every client re-pulls. Mirror tags follow via
/// the driver's server-tags patch after the next reconcile.
class TagsScreen extends StatelessWidget {
  const TagsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final db = context.read<AppController>().db;
    final p = MdTheme.of(context);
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
              return Center(
                child: Text('还没有标签', style: TextStyle(color: p.text3)),
              );
            }
            final tags = counts.keys.toList()..sort();
            return ListView.builder(
              itemCount: tags.length,
              itemBuilder: (context, i) {
                final tag = tags[i];
                return ListTile(
                  leading: Icon(Icons.label_outline, color: p.primary),
                  title: Text(tag),
                  trailing: Text('${counts[tag]}'),
                  onTap: () => _rename(context, tag),
                  onLongPress: () => _confirmDelete(context, tag),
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

  Future<void> _rename(BuildContext context, String oldName) async {
    final c = TextEditingController(text: oldName);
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
    final app = context.read<AppController>();
    try {
      final r = await app.client
          .post('/api/tags/rename', body: {'from': oldName, 'to': result}) as Map<String, dynamic>;
      if (!context.mounted) return;
      _toast(context, '已重命名（影响 ${r['affected'] ?? 0} 个书签）');
    } catch (e) {
      if (!context.mounted) return;
      _toast(context, '重命名失败：${_errMsg(e)}');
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
