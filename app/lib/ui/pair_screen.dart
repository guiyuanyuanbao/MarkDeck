import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_controller.dart';
import 'common.dart';
import 'theme.dart';

/// First-run pairing: server URL + 6-digit code from the desktop admin page.
/// Validation rules mirror extension/src/options.ts (^https?:// + ^\d{6}$).
class PairScreen extends StatefulWidget {
  const PairScreen({super.key});

  @override
  State<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends State<PairScreen> {
  final _server = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  bool get _serverValid =>
      _server.text.trim().startsWith('http://') || _server.text.trim().startsWith('https://');
  bool get _codeValid => RegExp(r'^\d{6}$').hasMatch(_code.text.trim());

  @override
  void dispose() {
    _server.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _pair() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<AppController>().pair(
            server: _server.text.trim(),
            code: _code.text.trim(),
            deviceName: 'Android',
          );
    } catch (e) {
      final msg = e.toString();
      setState(() {
        if (msg.contains('401')) {
          _error = '配对码无效或已过期';
        } else if (msg.contains('429')) {
          _error = '尝试次数过多，请稍候再试';
        } else if (msg.contains('Cleartext HTTP traffic')) {
          // Android 9+ blocks plaintext http:// unless the app opts in via
          // networkSecurityConfig — surface the OS-level denial clearly.
          _error = 'Android 9 及以上禁止明文 HTTP 连接，请使用 https:// 服务器地址';
        } else {
          _error = '连接失败：$msg';
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = MdTheme.of(context);
    // web .login-wrap：primary 径向光晕渐变底 + 悬浮卡片（登录/配对同风格）
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [p.loginBg1, p.loginBg2],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: p.primary.withValues(alpha: 0.35),
                            offset: const Offset(0, 2),
                            blurRadius: 10,
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.asset('assets/logo.png', width: 56, height: 56),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'MarkDeck 配对',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w700, color: p.text),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '在桌面端管理页 → 设置 → 设备同步\n生成 6 位配对码，填入下方完成配对',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.text2, fontSize: 13),
                  ),
                  const SizedBox(height: 24),
                  MdSectionCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _server,
                          keyboardType: TextInputType.url,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            labelText: '服务器地址',
                            hintText: 'https://markdeck.example.com',
                            errorText: _server.text.isEmpty || _serverValid
                                ? null
                                : '需以 http(s):// 开头',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _code,
                          keyboardType: TextInputType.number,
                          maxLength: 6,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            labelText: '配对码',
                            hintText: '6 位数字',
                            counterText: '',
                            errorText:
                                _code.text.isEmpty || _codeValid ? null : '6 位数字',
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(_error!,
                                style: TextStyle(color: p.danger, fontSize: 13)),
                          ),
                        FilledButton(
                          onPressed:
                              (_busy || !_serverValid || !_codeValid) ? null : _pair,
                          child: _busy
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(strokeWidth: 2))
                              : const Text('配对'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
