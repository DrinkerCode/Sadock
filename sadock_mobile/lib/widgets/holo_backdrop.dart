import "dart:math" as math;

import "package:flutter/material.dart";

import "../core/theme/sadock_theme.dart";

/// 深空全息背景：细网格、扫描线与缓慢漂移的数据粒子。
class HoloBackdrop extends StatelessWidget {
  const HoloBackdrop({super.key, required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        painter: _HoloPainter(progress: progress),
        size: Size.infinite,
      ),
    );
  }
}

class _HoloPainter extends CustomPainter {
  const _HoloPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = SadockTheme.arcReactor.withValues(alpha: 0.05)
      ..strokeWidth = 0.5;
    const step = 44.0;
    for (var x = 0.0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var y = 0.0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    final scanY = ((progress * 1.7) % 1.0) * size.height;
    final scan = Paint()
      ..color = SadockTheme.arcReactor.withValues(alpha: 0.09)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, scanY), Offset(size.width, scanY), scan);

    final colors = [
      SadockTheme.arcReactor,
      SadockTheme.thinking,
      SadockTheme.listening,
      SadockTheme.warning,
    ];
    for (var index = 0; index < 30; index++) {
      final seed = index * 0.61803398875;
      final x = ((seed * 97.31) % 1.0) * size.width;
      final y =
          ((seed * 53.71 + progress * 0.12 * (index.isEven ? 1 : -1)) % 1.0) *
          size.height;
      final radius = 0.7 + 1.3 * math.sin(progress * math.pi * 2 + seed * 6);
      final color = colors[index % colors.length];
      final paint = Paint()
        ..color = color.withValues(alpha: 0.12 + 0.16 * radius.abs());
      canvas.drawCircle(Offset(x, y), radius.abs(), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _HoloPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
