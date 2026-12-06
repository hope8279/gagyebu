import 'dart:math';

import 'package:material_ui/material_ui.dart';

/// 분류별 비율을 보여 주는 도넛 차트.
class Donut extends StatelessWidget {
  const Donut({super.key, required this.values, required this.colors, required this.center});

  final List<int> values;
  final List<Color> colors;
  final Widget center;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: MediaQuery.of(context).disableAnimations ? Duration.zero : const Duration(milliseconds: 500),
              curve: Curves.easeOutCubic,
              builder: (_, t, _) => CustomPaint(
                painter: _DonutPainter(values, colors, Theme.of(context).colorScheme.surfaceContainerHighest, t),
              ),
            ),
          ),
          center,
        ],
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.values, this.colors, this.track, this.progress);
  final List<int> values;
  final List<Color> colors;
  final Color track;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * .15;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: (size.width - stroke) / 2);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawArc(rect, 0, 2 * pi, false, p..color = track);
    final total = values.fold<int>(0, (a, b) => a + b);
    if (total == 0) return;
    var start = -pi / 2;
    const gap = .012;
    for (var i = 0; i < values.length; i++) {
      final sweep = values[i] / total * 2 * pi * progress;
      canvas.drawArc(rect, start, max(sweep - gap, .004), false, p..color = colors[i]);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter o) => o.progress != progress || o.values != values || o.track != track;
}
