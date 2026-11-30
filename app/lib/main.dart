import 'dart:async';
import 'dart:io' show exit;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'state/app_controller.dart';
import 'ui/browse_screen.dart';
import 'ui/edit_sheet.dart';
import 'ui/mine_screen.dart';
import 'ui/pair_screen.dart';
import 'ui/tags_screen.dart';
import 'ui/theme.dart';
import 'ui/trash_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.dark);
  // Release builds have no console: route framework + async errors into
  // logcat (tagged) so field diagnosis is possible without a crash SDK.
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('MD-ERR: ${details.exceptionAsString()}');
  };
  PlatformDispatcher.instance.onError = (e, stack) {
    debugPrint('MD-ERR-ASYNC: $e\n$stack');
    return true; // handled: keep the isolate alive
  };
  runApp(const MarkDeckApp());
}

class MarkDeckApp extends StatelessWidget {
  const MarkDeckApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => AppController()..boot(),
      child: Consumer<AppController>(
        builder: (context, app, _) {
          if (app.booted && app.bootError != null) {
            // fatal: db/storage failure at boot — a retryable fatal screen
            // instead of an infinite spinner with no diagnosis
            return MaterialApp(
              title: 'MarkDeck',
              home: Scaffold(
                body: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline, size: 40),
                        const SizedBox(height: 12),
                        const Text('启动失败',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 8),
                        Text('${app.bootError}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 12, color: Colors.grey)),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: () => exit(0), // user relaunches the app
                          child: const Text('关闭应用'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }
          final palette = themes[app.themeId]!.$2;
          return MdTheme(
            palette: palette,
            child: MaterialApp(
              title: 'MarkDeck',
              theme: materialTheme(palette),
              home: app.booted
                  ? (app.paired ? const HomeShell() : const PairScreen())
                  : const BootingScreen(),
            ),
          );
        },
      ),
    );
  }
}

class BootingScreen extends StatelessWidget {
  const BootingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = MdTheme.of(context);
    return Scaffold(
      backgroundColor: p.bg,
      body: Center(child: CircularProgressIndicator(color: p.primary)),
    );
  }
}

/// Bottom-tab IA (phone convention): 书签 · 回收站 · 标签 · 我的。
/// Low-frequency/admin surfaces (工具/导入导出/设备/设置) live inside 我的
/// behind admin gating. Content tabs are independent Scaffolds in an
/// IndexedStack, so tab state survives switches.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _tab = 0;
  StreamSubscription<String>? _shareSub;
  // Captured while live: dispose() removes a listener via this field and
  // must not do ancestor lookups on a defunct element.
  late final AppController _app = context.read<AppController>();

  static const _method = MethodChannel('markdeck/share');

  // 书签 · 回收站 · 标签 · 我的
  static const _tabs = [
    (Icons.bookmark_outline, Icons.bookmark, '书签'),
    (Icons.delete_outline, Icons.delete, '回收站'),
    (Icons.label_outline, Icons.label, '标签'),
    (Icons.person_outline, Icons.person, '我的'),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listenShares();
    // 标签页点标签 → 切到书签 Tab 并筛选（消费在 BrowseScreen）
    _app.tagFilterRequest.addListener(_onTagFilterRequest);
  }

  void _onTagFilterRequest() {
    if (_app.tagFilterRequest.value == null) return;
    setState(() => _tab = 0);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _app.tagFilterRequest.removeListener(_onTagFilterRequest);
    _shareSub?.cancel();
    // drop the share handler: HomeShell unmounts on unpair — a stale
    // closure must not answer the next cold-start share
    _method.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final app = _app;
    switch (state) {
      case AppLifecycleState.resumed:
        app.onAppResume();
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        app.onAppPause();
      default:
        break;
    }
  }

  void _listenShares() {
    _method.setMethodCallHandler((call) async {
      if (call.method == 'onShare' && call.arguments is String) {
        _openQuickSave(call.arguments as String);
      }
      return null;
    });
    _method.invokeMethod<String>('takePendingShare').then((pending) {
      if (pending != null && pending.isNotEmpty) _openQuickSave(pending);
    }).catchError((_) {});
  }

  void _openQuickSave(String payload) {
    if (!mounted) return;
    final app = context.read<AppController>();
    // Consumed either way (shown or rejected): a kept payload would re-open
    // the editor on the NEXT cold start, surprising the user twice.
    _method.invokeMethod<String>('consumeShare').then((_) {}, onError: (_) {});
    if (!app.paired) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('先完成配对才能收藏分享的内容')));
      return;
    }
    final lines = payload.trim().split('\n');
    var url = '';
    var title = '';
    for (final line in lines) {
      final t = line.trim();
      if (t.isEmpty) continue;
      if (url.isEmpty && (t.startsWith('http://') || t.startsWith('https://'))) {
        url = t;
      } else if (title.isEmpty) {
        title = t;
      }
    }
    if (url.isEmpty) return;
    if (title.isEmpty) {
      try {
        title = Uri.parse(url).host;
      } on FormatException {
        title = url;
      }
    }
    showEditSheet(context, app.db, presetTitle: title, presetUrl: url);
  }

  @override
  Widget build(BuildContext context) {
    final p = MdTheme.of(context);
    return Scaffold(
      backgroundColor: p.bg,
      body: IndexedStack(
        index: _tab,
        children: [
          const BrowseScreen(),
          TrashScreen(active: _tab == 1),
          const TagsScreen(),
          const MineScreen(),
        ],
      ),
      // 网盘风底导航：悬浮圆角胶囊条（soft 阴影浮在内容上），去 M3 默认大指示块
      bottomNavigationBar: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: p.border),
          boxShadow: p.cardShadow,
        ),
        child: SafeArea(
          top: false,
          child: NavigationBarTheme(
            data: NavigationBarThemeData(
              backgroundColor: Colors.transparent,
              surfaceTintColor: Colors.transparent,
              indicatorColor: p.primarySoft,
              elevation: 0,
              height: 62,
              labelTextStyle: const WidgetStatePropertyAll(
                TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
              iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
                    color: states.contains(WidgetState.selected)
                        ? p.primary
                        : p.text3,
                  )),
            ),
            child: NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: (i) => setState(() => _tab = i),
              destinations: [
                for (final t in _tabs)
                  NavigationDestination(
                    icon: Icon(t.$1),
                    selectedIcon: Icon(t.$2, color: p.primary),
                    label: t.$3,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
