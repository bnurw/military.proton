/// Original dot-art widgets (Nur): dot ring loading and a
/// dot-art logo mark whose dots morph between a scattered cloud,
/// a ring and a shield. Pastel, own identity. Reduced motion:
/// still shapes, no rotation.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'tokens.dart';

/// Loading ring made of dots, pastel gradient around the circle.
class DotRingLoading extends StatefulWidget {
  const DotRingLoading({this.size = 72, super.key});
  final double size;
  @override
  State<DotRingLoading> createState() => _DotRingLoadingState();
}

class _DotRingLoadingState extends State<DotRingLoading>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool reduced = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: 'Loading',
      child: AnimatedBuilder(
        animation: _c,
        builder: (BuildContext context, Widget? child) => CustomPaint(
          size: Size.square(widget.size),
          painter: _DotRingPainter(reduced ? 0 : _c.value),
        ),
      ),
    );
  }
}

class _DotRingPainter extends CustomPainter {
  _DotRingPainter(this.t);
  final double t;
  static const int _dots = 28;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    final double radius = size.width / 2 - 6;
    for (int i = 0; i < _dots; i++) {
      final double a = (i / _dots) * math.pi * 2 + t * math.pi * 2;
      // Bright head fading around the ring, pastel hues.
      final double fade = 1 - i / _dots;
      final Color hue = AppColors.sectionHues[i % AppColors.sectionHues.length];
      final Paint paint = Paint()
        ..color = Color.lerp(
          AppColors.border,
          hue,
          0.35 + 0.65 * fade,
        )!.withValues(alpha: 0.35 + 0.65 * fade);
      canvas.drawCircle(
        center + Offset(math.cos(a) * radius, math.sin(a) * radius),
        2.2 + 2.4 * fade,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_DotRingPainter old) => old.t != t;
}

/// Dot-art logo mark: dots morph cloud -> ring -> shield as
/// [progress] goes 0..1 (splash entry). Original geometry.
class DotLogoMark extends StatelessWidget {
  const DotLogoMark({required this.progress, this.size = 200, super.key});
  final double progress;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _DotLogoPainter(progress.clamp(0, 1)),
    );
  }
}

class _DotLogoPainter extends CustomPainter {
  _DotLogoPainter(this.t);
  final double t;
  static const int _dots = 420;

  // Deterministic pseudo-random per dot.
  double _rand(int i, int salt) {
    final double x = math.sin(i * 127.1 + salt * 311.7) * 43758.5453;
    return x - x.floorToDouble();
  }

  Offset _cloud(int i, Size size) =>
      Offset(_rand(i, 1) * size.width, _rand(i, 2) * size.height);

  Offset _ring(int i, Size size) {
    final Offset c = size.center(Offset.zero);
    final double a = (i / _dots) * math.pi * 2;
    final double r = size.width * (0.34 + 0.05 * (i % 3));
    return c + Offset(math.cos(a) * r, math.sin(a) * r);
  }

  Offset _shield(int i, Size size) {
    // Shield outline filled by rows: width narrows to a point.
    final double v = _rand(i, 3); // 0 top .. 1 bottom point
    final double half = v < 0.55 ? 0.30 : 0.30 * (1 - (v - 0.55) / 0.45 * 0.92);
    final double u = (_rand(i, 4) * 2 - 1) * half;
    return Offset(size.width * (0.5 + u), size.height * (0.14 + v * 0.72));
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (int i = 0; i < _dots; i++) {
      // Staggered per dot so a wave crosses the shape.
      final double local = ((t - _rand(i, 5) * 0.35) / 0.65).clamp(0, 1);
      final double e = Curves.easeOutCubic.transform(local);
      final Offset from = t < 0.5 ? _cloud(i, size) : _ring(i, size);
      final Offset to = t < 0.5 ? _ring(i, size) : _shield(i, size);
      final double phase = t < 0.5 ? e : e;
      Offset p = Offset.lerp(from, to, phase)!;
      // Jump arc while travelling.
      p = p.translate(0, -math.sin(phase * math.pi) * 14);
      final Color hue = AppColors.sectionHues[i % AppColors.sectionHues.length];
      final Paint paint = Paint()
        ..color = Color.lerp(
          hue,
          AppColors.textPrimary,
          0.45,
        )!.withValues(alpha: 0.25 + 0.75 * e);
      canvas.drawCircle(p, 2.1, paint);
    }
  }

  @override
  bool shouldRepaint(_DotLogoPainter old) => old.t != t;
}
