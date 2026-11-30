import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/ids.dart';
import '../core/tags.dart';
import '../state/app_controller.dart';
import '../store/database.dart';

export '../core/tags.dart' show tagsFromJson, tagsToJson, normalizeTag;

/// Bottom-sheet editor for creating/editing a bookmark or folder. Writes
/// the mirror immediately + journals the touch so the next reconcile
/// pushes it with the right LWW clock.
Future<void> showEditSheet(
  BuildContext context,
  AppDatabase db, {
  Node? existing,
  String parentId = '',
  String presetTitle = '',
  String presetUrl = '',
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _EditSheet(
      db: db,
      existing: existing,
      parentId: parentId,
      presetTitle: presetTitle,
      presetUrl: presetUrl,
    ),
  );
}

class _EditSheet extends StatefulWidget {
  const _EditSheet({
    required this.db,
    this.existing,
    required this.parentId,
    this.presetTitle = '',
    this.presetUrl = '',
  });

  final AppDatabase db;
  final Node? existing;
  final String parentId;
  final String presetTitle;
  final String presetUrl;

  @override
  State<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<_EditSheet> {
  late final TextEditingController _title;
  late final TextEditingController _url;
  late final TextEditingController _note;
  late List<String> _tags;
  bool _favorite = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _title = TextEditingController(text: e?.title ?? widget.presetTitle);
    _url = TextEditingController(text: e?.url ?? widget.presetUrl);
    _note = TextEditingController(text: e?.note ?? '');
    _tags = e == null ? [] : tagsFromJson(e.tags);
    _favorite = e?.favorite ?? false;
  }

  bool get _isFolder => widget.existing?.type == 'folder';
  bool get _isUrl => widget.existing == null || widget.existing!.type == 'url';

  @override
  void dispose() {
    _title.dispose();
    _url.dispose();
    _note.dispose();
    super.dispose();
  }

  String? _titleError;

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      // silent no-op read as a dead button: surface the reason
      setState(() => _titleError = '标题不能为空');
      return;
    }
    setState(() => _titleError = null);
    final e = widget.existing;
    final controller = Provider.of<AppController>(context, listen: false);
    if (e == null) {
      // create: mint a client-side id — the server accepts client-chosen ids
      final id = mintLocalId();
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      await widget.db.into(widget.db.nodes).insert(NodesCompanion.insert(
            id: id,
            parentId: Value(widget.parentId),
            type: _isUrl ? 'url' : 'folder',
            title: title,
            url: Value(_isUrl ? _url.text.trim() : null),
            note: Value(_note.text.trim()),
            favorite: Value(_favorite),
            position: Value(await _nextPosition(widget.parentId)),
            createdAt: Value(now),
            updatedAt: Value(now),
            tags: Value(tagsToJson(_tags)),
          ));
      await controller.driver.journalTouch(
        id,
        title: title,
        url: _isUrl ? _url.text.trim() : null,
        tags: _tags.isEmpty ? null : _tags,
      );
    } else {
      // title writes the mirror directly too: the touch journal can be
      // overwritten by a later no-field touch (e.g. a drag reorder of the
      // same row), and a mirror-only title change re-derives the push.
      await (widget.db.update(widget.db.nodes)..where((r) => r.id.equals(e.id))).write(
        NodesCompanion(
          title: Value(title),
          url: _isUrl ? Value(_url.text.trim()) : const Value.absent(),
          note: Value(_note.text.trim()),
          favorite: Value(_favorite),
          tags: Value(tagsToJson(_tags)),
        ),
      );
      // Clearing tags must go through the direct tags endpoint: the engine
      // drops empty tag sets from update ops (TS byte-equality contract),
      // so a cleared set would silently survive on the server and come back
      // with the next pull. Non-empty sets ride the journal as before (LWW
      // protected), matching the web's update-with-tags path.
      final origTags = tagsFromJson(e.tags);
      if (_tags.isEmpty && origTags.isNotEmpty) {
        try {
          await controller.client.put('/api/bookmarks/${e.id}/tags', body: {'tags': []});
        } catch (_) {
          // offline / revoked: the local clear stays queued-free; the next
          // reconcile's server-tags patch restores the server set (LWW-safe)
        }
      }
      // note/favorite are SERVER-ONLY fields in the engine contract (the
      // chrome.bookmarks surface has neither, and update ops drop them) —
      // they must ride the direct PUT path like tag clears, or the server
      // never learns about them and the next reconcile's server-fields
      // patch would revert the user's toggle.
      final noteChanged = _note.text.trim() != (e.note);
      final favChanged = _favorite != e.favorite;
      if (noteChanged || favChanged) {
        try {
          await controller.client.put('/api/bookmarks/${e.id}', body: {
            if (noteChanged) 'note': _note.text.trim(),
            if (favChanged) 'favorite': _favorite,
          });
        } catch (_) {
          // offline: the PUT is lost (no queue). Same tradeoff as the tag
          // clear — the next reconcile adopts the server's note/favorite
          // once the touch journal clears, reverting the offline edit.
          // Local values only stand while a pending touch on the row keeps
          // the driver patch away; the edit survives until then.
        }
      }
      await controller.driver.journalTouch(
        e.id,
        title: title,
        url: _isUrl ? _url.text.trim() : null,
        tags: _tags,
      );
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<double> _nextPosition(String parentId) async {
    final sibs = await (widget.db.select(widget.db.nodes)
          ..where((r) => r.parentId.equals(parentId)))
        .get();
    if (sibs.isEmpty) return 1.0;
    return sibs.map((s) => s.position).reduce((a, b) => a > b ? a : b) + 1.0;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.existing == null ? '新建' : '编辑',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _title,
            autofocus: true,
            onChanged: (_) {
              if (_titleError != null) setState(() => _titleError = null);
            },
            decoration: InputDecoration(
              labelText: '标题',
              border: const OutlineInputBorder(),
              errorText: _titleError,
            ),
          ),
          const SizedBox(height: 12),
          if (!_isFolder) ...[
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'URL', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _note,
            decoration: const InputDecoration(labelText: '备注（可选）', border: OutlineInputBorder()),
            maxLines: 2,
          ),
          const SizedBox(height: 12),
          TagsField(
            initial: _tags,
            onChanged: (tags) => _tags = tags,
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('收藏'),
            value: _favorite,
            onChanged: (v) => setState(() => _favorite = v),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.check),
            label: const Text('保存'),
          ),
        ],
      ),
    );
  }
}

/// Comma-separated tag input. Kept as its own widget so the parent's
/// _tags list updates on every change without re-creating the controller.
class TagsField extends StatefulWidget {
  const TagsField({super.key, required this.initial, required this.onChanged});

  final List<String> initial;
  final ValueChanged<List<String>> onChanged;

  @override
  State<TagsField> createState() => _TagsFieldState();
}

class _TagsFieldState extends State<TagsField> {
  late final TextEditingController _c;

  @override
  void initState() {
    super.initState();
    _c = TextEditingController(text: widget.initial.join(', '));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _c,
      decoration: const InputDecoration(
        labelText: '标签（逗号分隔）',
        border: OutlineInputBorder(),
      ),
      onChanged: (v) => widget.onChanged(parseTagInput(v)),
    );
  }
}

/// New-folder dialog: mint a client id and insert into the mirror.
Future<void> showCreateFolder(
  BuildContext context,
  AppDatabase db,
  String folderId,
) async {
  final c = TextEditingController();
  try {
    return await _showCreateFolderDialog(context, db, folderId, c);
  } finally {
    c.dispose();
  }
}

Future<void> _showCreateFolderDialog(
  BuildContext context,
  AppDatabase db,
  String folderId,
  TextEditingController c,
) async {
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('新建文件夹'),
      content: TextField(
        controller: c,
        autofocus: true,
        decoration: const InputDecoration(labelText: '文件夹名'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('创建')),
      ],
    ),
  );
  if (name == null || name.isEmpty) return;
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  // 秒级时间戳+名称哈希会在同一秒的不同文件夹撞出相同 id（nodes PK 冲突
  // 直接崩），改用微秒时钟+随机后缀的 mintLocalId
  final id = mintLocalId();
  final parent = folderId == 'root' ? '' : folderId;
  final sibs = await (db.select(db.nodes)..where((r) => r.parentId.equals(parent))).get();
  var pos = 1.0;
  if (sibs.isNotEmpty) {
    pos = sibs.map((s) => s.position).reduce((a, b) => a > b ? a : b) + 1.0;
  }
  await db.into(db.nodes).insert(NodesCompanion.insert(
        id: id,
        parentId: Value(parent),
        type: 'folder',
        title: name,
        position: Value(pos),
        createdAt: Value(now),
        updatedAt: Value(now),
      ));
  if (!context.mounted) return;
  final controller = Provider.of<AppController>(context, listen: false);
  await controller.driver.journalTouch(id, title: name);
}
