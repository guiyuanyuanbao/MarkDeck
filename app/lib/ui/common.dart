import 'package:flutter/material.dart';

import 'theme.dart';

/// Net-disk style folder icon (web --md-folder-grad: orange 135° gradient).
/// Used in grid cards, list rows, pickers and trash — one visual everywhere.
class MdFolderIcon extends StatelessWidget {
  const MdFolderIcon({super.key, this.size = 40, this.radius});

  final double size;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final r = radius ?? size * 0.28;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [MdPalette.folderGradTop, MdPalette.folderGradBottom],
        ),
        borderRadius: BorderRadius.circular(r),
      ),
      child: Icon(Icons.folder_rounded,
          size: size * 0.55, color: Colors.white),
    );
  }
}

/// Illustrated empty state (web .md-empty): rounded soft tile + title + hint.
class MdEmpty extends StatelessWidget {
  const MdEmpty({
    super.key,
    required this.icon,
    required this.title,
    this.hint,
  });

  final IconData icon;
  final String title;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final p = MdTheme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: _mix(p.primary, Colors.white, 0.8),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(icon, size: 28, color: p.text3),
          ),
          const SizedBox(height: 14),
          Text(title,
              style: TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w600, color: p.text2)),
          if (hint != null) ...[
            const SizedBox(height: 4),
            Text(hint!,
                style: TextStyle(fontSize: 12.5, color: p.text3),
                textAlign: TextAlign.center),
          ],
        ],
      ),
    );
  }
}

Color _mix(Color a, Color b, double t) => Color.fromARGB(
      (a.a * 255.0).round(),
      ((a.r + (b.r - a.r) * t) * 255.0).round(),
      ((a.g + (b.g - a.g) * t) * 255.0).round(),
      ((a.b + (b.b - a.b) * t) * 255.0).round(),
    );

/// Section card (web .section-card): floating surface group with soft shadow
/// used by 我的 / 配对 / 登录 pages instead of heavy bordered boxes.
class MdSectionCard extends StatelessWidget {
  const MdSectionCard({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final p = MdTheme.of(context);
    return Container(
      padding: padding ?? const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.border),
        boxShadow: p.cardShadow,
      ),
      child: child,
    );
  }
}

/// Section label (web .panel-title): small bold uppercase-ish heading.
class MdSectionLabel extends StatelessWidget {
  const MdSectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = MdTheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 0, 8),
      child: Text(text,
          style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
              color: p.text2)),
    );
  }
}
