import 'package:flutter/material.dart';

class HorizonOverlay extends StatelessWidget {
  const HorizonOverlay({
    required this.tiltDegrees,
    required this.horizonDegrees,
    required this.active,
    super.key,
  });

  final double tiltDegrees;
  final double horizonDegrees;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final level = tiltDegrees <= 3.5;
    return IgnorePointer(
      child: CustomPaint(
        painter: _HorizonPainter(
          tiltDegrees: tiltDegrees,
          horizonDegrees: horizonDegrees,
          color: active
              ? (level ? const Color(0xFF55F2B0) : const Color(0xFFFFD166))
              : Colors.white70,
        ),
      ),
    );
  }
}

class _HorizonPainter extends CustomPainter {
  const _HorizonPainter({
    required this.tiltDegrees,
    required this.horizonDegrees,
    required this.color,
  });

  final double tiltDegrees;
  final double horizonDegrees;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-horizonDegrees * 3.141592653589793 / 180);
    canvas.drawLine(
      Offset(-size.width * 0.42, 0),
      Offset(size.width * 0.42, 0),
      paint,
    );
    canvas.drawCircle(Offset.zero, 7, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _HorizonPainter oldDelegate) {
    return oldDelegate.tiltDegrees != tiltDegrees ||
        oldDelegate.horizonDegrees != horizonDegrees ||
        oldDelegate.color != color;
  }
}
