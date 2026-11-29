import 'dart:async';

import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/sync_api.dart';
import '../core/tags.dart';
import '../core/urls.dart';
import '../state/app_controller.dart';
import '../store/database.dart';
import 'common.dart';
import 'edit_sheet.dart' show showEditSheet, showCreateFolder;
import 'reorder_mode.dart';
import 'theme.dart';
import 'widgets.dart';

part 'browse_header.dart';
part 'browse_reorder.dart';
part 'browse_batch.dart';
part 'browse_grid.dart';
part 'browse_list.dart';
part 'browse_search_actions.dart';

/// 书签 — file-manager body mirroring web BookmarksView: breadcrumbs +
/// title/meta, toolbar (search / tag filter / view switch / 新书签),
/// selection batch bar, list or grid content. Grid mode is the phone-first
/// default (web defaults to list on desktop; a phone benefits from icons).
///
/// Section members live in same-directory part files: browse_header.dart
/// (面包屑头部), browse_reorder.dart (排序模式), browse_batch.dart (批量栏),
/// browse_grid.dart, browse_list.dart, browse_search_actions.dart (全局搜索
/// + 行为/批量操作).
class BrowseScreen extends StatefulWidget {
  const BrowseScreen({super.key});

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

enum _ViewMode { list, grid }

class _BrowseScreenState extends State<BrowseScreen> {
  String _folderId = 'root'; // synthetic bar root in the mirror
  final _selected = <String>{};
  bool _selecting = false;
  bool _reordering = false;
  final _drag = DragOrderModel();
  final _reorderScroll = ScrollController();
  _ViewMode _view = _ViewMode.grid;
  String _tagFilter = '';
  bool _searchOpen = false;
  final _query = TextEditingController();
  // 全局搜索（web doSearch 对齐：/api/search + 300ms 防抖）
  Timer? _searchDebounce;
  int _searchSeq = 0;
  bool _searching = false;
  List<ServerBookmark>? _searchResults;
  String? _searchError;

  // Captured once while the element is live: dispose() must not do ancestor
  // lookups (element is defunct by the time State.dispose runs).
  late final AppController _app = context.read<AppController>();
  AppDatabase get _db => _app.db;

  bool get _searchActive =>
      _searchOpen && _query.text.trim().isNotEmpty;

  // 同步成功后检查被服务端拒绝的 op：静默吞掉会让「拖了没生效」成谜
  int _rejectEpochSeen = -1;

  void _checkRejects() {
    final app = context.read<AppController>();
    if (app.dataEpoch == _rejectEpochSeen) return;
    _rejectEpochSeen = app.dataEpoch;
    final rejects = app.driver.lastRejects;
    if (rejects.isNotEmpty) {
      _snack('${rejects.length} 项操作被服务端拒绝（可能被其他设备的更新覆盖）');
    }
  }

  @override
  void initState() {
    super.initState();
    _drag.scroll = _reorderScroll;
    // 标签页「点标签跳筛选」（web parity）：消费请求并置回 null
    _app.tagFilterRequest.addListener(_onTagFilterRequest);
  }

  void _onTagFilterRequest() {
    final tag = _app.tagFilterRequest.value;
    if (tag == null || tag.isEmpty) return;
    setState(() {
      _tagFilter = tag;
      _searchOpen = false;
      _selecting = false;
      _selected.clear();
      _reordering = false;
      _drag.end();
    });
    _app.tagFilterRequest.value = null;
  }

  @override
  void dispose() {
    _app.tagFilterRequest.removeListener(_onTagFilterRequest);
    _reorderScroll.dispose();
    _drag.dispose();
    _query.dispose();
    _searchDebounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = MdTheme.of(context);
    // post-frame: showSnackBar during build trips the framework's
    // build-phase debug trap (scaffold.dart's dedicated assert)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkRejects();
    });
    // Bare tab page (no Scaffold of its own): the shell provides the bottom
    // nav, this SafeArea keeps the header clear of the status bar. PopScope
    // lets the SYSTEM back gesture/button exit in-page modes (排序/选择)
    // instead of leaving the app — no custom swipe implementation.
    return PopScope(
      canPop: !_reordering && !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        setState(() {
          if (_reordering) {
            _reordering = false;
            _drag.end();
          } else {
            _exitSelect();
          }
        });
      },
      child: SafeArea(
        bottom: false,
        child: StreamBuilder<List<Node>>(
          stream: _db.watchAllLive(),
          builder: (context, snap) {
            final rows = snap.data ?? const <Node>[];
            // 浏览中的文件夹被任意端删除后，镜像不再有该行：自动回根，
            // 否则面包屑断链、用户被困在空页面（切 Tab 也回不去）
            if (_folderId != 'root' &&
                !_reordering &&
                !rows.any((r) => r.id == _folderId)) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _folderId != 'root') {
                  setState(() => _folderId = 'root');
                }
              });
            }
            final children = _filtered(rows);
            return Column(
              children: [
                _head(p, rows, children.length),
                if (_selecting) _batchBar(p),
                Expanded(
                  child: snap.hasData
                      ? _searchActive
                          ? _searchList(p, rows)
                          : (children.isEmpty
                              ? _empty(p)
                              : (_view == _ViewMode.grid
                                  ? _grid(p, children, rows)
                                  : _list(p, children, rows)))
                      : Center(child: CircularProgressIndicator(color: p.primary)),
                ),
                if (_reordering) _reorderBarSlim(p),
              ],
            );
          },
        ),
      ),
    );
  }
  // ---- data ----

  List<Node> _filtered(List<Node> rows) {
    final serverParent = _folderId == 'root' ? '' : _folderId;
    // 顺序真值 = 纯 position 序（与网页 BookmarksView / 引擎 rank 一致，
    // 文件夹不提前分组——排序模式所见即所同步）。md-others 是服务端管理
    // 的固定尾项（pos=9999/10001），强制排最后且不参与位置重写。
    final othersId = _app.driver.othersId;
    var kids = rows.where((r) => r.parentId == serverParent).toList()
      ..sort((a, b) {
        final oa = a.id == othersId ? 1 : 0;
        final ob = b.id == othersId ? 1 : 0;
        if (oa != ob) return oa - ob;
        final c = a.position.compareTo(b.position);
        return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
      });
    // 搜索是全局的（/api/search，web 对齐），不走这里的本地过滤
    if (_tagFilter.isNotEmpty) {
      kids = kids.where((r) => tagsFromJson(r.tags).contains(_tagFilter)).toList();
    }
    return kids;
  }

  String get _folderName {
    if (_folderId == 'root') return '书签栏';
    final name = _titleCache[_folderId];
    return name ?? '文件夹';
  }

  final _titleCache = <String, String>{};

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}
