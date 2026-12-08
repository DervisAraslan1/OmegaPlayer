import 'package:flutter/material.dart';

import '../theme.dart';

/// Ω işareti; [progress] 0→1 arasında çizilerek belirir.
class OmegaLogo extends StatelessWidget {
  final double size, progress, stroke;
  final Color? color;
  final bool glow;
  const OmegaLogo({super.key, this.size = 30, this.progress = 1, this.stroke = 9, this.color, this.glow = true});

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size(size, size * 104 / 120),
        painter: _OmegaPainter(progress, stroke, color ?? OC.accent, glow),
      );
}

class _OmegaPainter extends CustomPainter {
  final double progress, stroke;
  final Color color;
  final bool glow;
  _OmegaPainter(this.progress, this.stroke, this.color, this.glow);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 120);
    final path = Path()
      ..moveTo(14, 96)
      ..lineTo(40, 96)
      ..lineTo(38.2, 77.1)
      ..arcToPoint(const Offset(81.8, 77.1), radius: const Radius.circular(38), largeArc: true, clockwise: true)
      ..lineTo(80, 96)
      ..lineTo(106, 96);
    var draw = path;
    if (progress < 1) {
      final m = path.computeMetrics().first;
      draw = m.extractPath(0, m.length * progress.clamp(0.0, 1.0));
    }
    if (glow) {
      canvas.drawPath(
          draw,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke * 1.6
            ..strokeCap = StrokeCap.round
            ..color = color.withValues(alpha: .45)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
    }
    canvas.drawPath(
        draw,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = color);
  }

  @override
  bool shouldRepaint(_OmegaPainter o) => o.progress != progress || o.color != color;
}
