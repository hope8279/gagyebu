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

/// 도넛 바깥에 분류 이름과 %를 쓰고, 조각과 같은 색 선으로 이어요.
/// 작은 조각([minShare] 미만)은 글자가 겹쳐서 이름을 붙이지 않아요 (아래 목록에는 모두 나와요).
class LabeledDonut extends StatelessWidget {
  const LabeledDonut({
    super.key,
    required this.names,
    required this.values,
    required this.colors,
    required this.center,
  });

  final List<String> names;
  final List<int> values;
  final List<Color> colors;
  final Widget center;

  static const minShare = .03;
  static const _height = 270.0;
  static const _row = 36.0;

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
    maxScaleFactor: 1.1,
    child: LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final size = min(w * .46, 180.0), r = size / 2;
        final c = Offset(w / 2, _height / 2);
        final labels = _layout(c, r);
        return SizedBox(
          height: _height,
          child: Stack(
            children: [
              Positioned.fill(child: CustomPaint(painter: _LinePainter(labels, c, r))),
              Positioned(
                left: c.dx - r,
                top: c.dy - r,
                width: size,
                height: size,
                child: Donut(
                  values: values,
                  colors: colors,
                  center: SizedBox(
                    width: size * .62,
                    child: FittedBox(fit: BoxFit.scaleDown, child: center),
                  ),
                ),
              ),
              for (final l in labels)
                Positioned(
                  key: Key('slice-${names[l.i]}'),
                  left: l.right ? c.dx + r + 26 : 0,
                  right: l.right ? 0 : w - (c.dx - r - 26),
                  top: l.y - _row / 2,
                  height: _row,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: l.right ? CrossAxisAlignment.start : CrossAxisAlignment.end,
                    children: [
                      Text(
                        names[l.i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, height: 1.2, fontWeight: FontWeight.w700),
                      ),
                      Text('${(l.share * 100).toStringAsFixed(1)}%', style: const TextStyle(fontSize: 12, height: 1.2)),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );

  List<_Label> _layout(Offset c, double r) {
    final total = values.fold<int>(0, (a, b) => a + b);
    if (total == 0) return [];
    final all = <_Label>[];
    var start = -pi / 2;
    for (var i = 0; i < values.length; i++) {
      final share = values[i] / total;
      final angle = start + share * pi;
      start += share * 2 * pi;
      if (share < minShare) continue;
      all.add(_Label(i, share, angle, colors[i], cos(angle) >= 0, c.dy + sin(angle) * (r + 16)));
    }
    const top = _row / 2, bottom = _height - _row / 2;
    final out = <_Label>[];
    for (final right in [true, false]) {
      final side = all.where((l) => l.right == right).toList();
      // 자리보다 많으면 큰 것부터
      final room = (_height / _row).floor();
      if (side.length > room) {
        side.sort((a, b) => b.share.compareTo(a.share));
        side.removeRange(room, side.length);
      }
      side.sort((a, b) => a.y.compareTo(b.y));
      // 겹치는 이웃끼리 서로 반씩 밀어내요
      for (var pass = 0; pass < 200; pass++) {
        var moved = false;
        for (final l in side) {
          l.y = l.y.clamp(top, bottom);
        }
        for (var k = 1; k < side.length; k++) {
          final over = _row - (side[k].y - side[k - 1].y);
          if (over <= .5) continue;
          side[k - 1].y -= over / 2;
          side[k].y += over / 2;
          moved = true;
        }
        if (!moved) break;
      }
      out.addAll(side);
    }
    return out;
  }
}

class _Label {
  _Label(this.i, this.share, this.angle, this.color, this.right, this.y);
  final int i;
  final double share, angle;
  final Color color;
  final bool right;
  double y;
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.labels, this.c, this.r);
  final List<_Label> labels;
  final Offset c;
  final double r;

  @override
  void paint(Canvas canvas, Size size) {
    for (final l in labels) {
      final dir = Offset(cos(l.angle), sin(l.angle));
      final from = c + dir * (r + 2), out = c + dir * (r + 9);
      final x = l.right ? 1 : -1;
      canvas.drawPath(
        Path()
          ..moveTo(from.dx, from.dy)
          ..lineTo(out.dx, out.dy)
          ..lineTo(c.dx + x * (r + 14), l.y)
          ..lineTo(c.dx + x * (r + 22), l.y),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..strokeJoin = StrokeJoin.round
          ..color = l.color,
      );
    }
  }

  @override
  bool shouldRepaint(_LinePainter o) => o.labels != labels || o.c != c || o.r != r;
}
