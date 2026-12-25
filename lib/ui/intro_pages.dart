/// Onboarding intro (Nur): dot-art pages in Military Proton's own
/// pastel identity. Layout ideas only from reference screenshots;
/// all artwork is original dot geometry drawn here.
///
/// The dots are one particle field: when the page changes every
/// dot jumps in an arc from the old shape into the new one
/// (phone -> seated figure -> keys), so the art morphs instead
/// of swapping. Reduced motion shows each shape still.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';

/// Which dot shape is showing.
enum DotShape { phone, seated, keys }

/// Three intro pages before Step 1 setup.
class OnboardingIntro extends StatefulWidget {
  const OnboardingIntro({required this.onDone, super.key});

  final VoidCallback onDone;

  @override
  State<OnboardingIntro> createState() => _OnboardingIntroState();
}

class _OnboardingIntroState extends State<OnboardingIntro> {
  int _page = 0;

  static const List<DotShape> _shapes = <DotShape>[
    DotShape.phone,
    DotShape.seated,
    DotShape.keys,
  ];

  void _next() {
    if (_page < 2) {
      setState(() => _page++);
    } else {
      widget.onDone();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool reduced = MediaQuery.disableAnimationsOf(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.xl,
          AppSpacing.lg,
          AppSpacing.xl,
          AppSpacing.xl,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                for (int i = 0; i < 3; i++) ...<Widget>[
                  AnimatedContainer(
                    duration: reduced
                        ? Duration.zero
                        : const Duration(milliseconds: 300),
                    width: i == _page ? 28 : 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: i == _page
                          ? AppColors.textPrimary
                          : AppColors.border,
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                const Spacer(),
                if (_page > 0)
                  TextButton(
                    onPressed: () => setState(() => _page--),
                    child: const Text('Back'),
                  ),
              ],
            ),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const SizedBox(height: AppSpacing.md),
                    // One particle field for all pages: dots jump
                    // and morph from shape to shape.
                    DotMorphArt(shape: _shapes[_page]),
                    const SizedBox(height: AppSpacing.lg),
                    AnimatedSwitcher(
                      duration: reduced
                          ? Duration.zero
                          : const Duration(milliseconds: 350),
                      child: _pageBody(_page),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            if (_page == 0)
              _HoldButton(onHeld: _next)
            else
              SizedBox(
                width: double.infinity,
                height: 58,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.textPrimary,
                    foregroundColor: AppColors.onAccent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                    ),
                  ),
                  onPressed: _next,
                  child: Text(
                    _page == 1 ? 'Continue' : 'Start setup',
                    style: AppType.button,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _pageBody(int page) {
    return switch (page) {
      0 => const Column(
        key: ValueKey<int>(0),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Stop the scroll.',
            style: TextStyle(
              fontSize: 38,
              height: 1.1,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
              color: AppColors.textPrimary,
            ),
          ),
          SizedBox(height: AppSpacing.md),
          Text(
            'Block the scroll. Keep the app. Long video, chats and '
            'emergency always stay open.',
            style: TextStyle(
              fontSize: 16,
              height: 1.45,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
      1 => const Column(
        key: ValueKey<int>(1),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'That is what\nMilitary Proton does.',
            style: TextStyle(
              fontSize: 36,
              height: 1.12,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
              color: AppColors.textPrimary,
            ),
          ),
          SizedBox(height: AppSpacing.md),
          Text(
            'It gives you a short pause when you open a distracting '
            'app. Then you choose what to do next — for 90 days, '
            'rules only get stricter.',
            style: TextStyle(
              fontSize: 16,
              height: 1.45,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
      _ => Column(
        key: const ValueKey<int>(2),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'Give us the keys.',
            style: TextStyle(
              fontSize: 38,
              height: 1.1,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          const Text(
            'To create friction and give you your time back, '
            'Military Proton needs deep system access. You turn '
            'these on after signing, one by one, each explained '
            'first.',
            style: TextStyle(
              fontSize: 16,
              height: 1.45,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          for (final (CustomIconName, String, Color) row
              in <(CustomIconName, String, Color)>[
                (
                  CustomIconName.layers,
                  'Display over other apps',
                  AppColors.pastelBlue,
                ),
                (
                  CustomIconName.bell,
                  'Send notifications',
                  AppColors.pastelPink,
                ),
                (
                  CustomIconName.eye,
                  'App blocker (Accessibility)',
                  AppColors.pastelMint,
                ),
                (
                  CustomIconName.chart,
                  'Usage access',
                  AppColors.pastelLavender,
                ),
              ])
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: row.$3,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.border),
                    ),
                    child: CustomIcon(row.$1, size: 22),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Text(
                      row.$2,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.textMuted, width: 2),
                    ),
                  ),
                ],
              ),
            ),
          const Text(
            'Nothing leaves your phone. Everything stays on this '
            'device, encrypted.',
            style: AppType.bodySecondary,
          ),
        ],
      ),
    };
  }
}

/// Press-and-hold button: fill grows while held, letting go
/// resets. Reduced motion: a plain tap continues.
class _HoldButton extends StatefulWidget {
  const _HoldButton({required this.onHeld});

  final VoidCallback onHeld;

  @override
  State<_HoldButton> createState() => _HoldButtonState();
}

class _HoldButtonState extends State<_HoldButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1200),
      )..addStatusListener((AnimationStatus status) {
        if (status == AnimationStatus.completed) {
          widget.onHeld();
        }
      });

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool reduced = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      label: reduced ? 'Continue' : 'Hold a little longer to continue',
      child: GestureDetector(
        onTap: reduced ? widget.onHeld : null,
        onTapDown: reduced ? null : (_) => _controller.forward(),
        onTapUp: reduced ? null : (_) => _controller.reverse(),
        onTapCancel: reduced ? null : _controller.reverse,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (BuildContext context, Widget? child) {
            return Container(
              height: 58,
              decoration: BoxDecoration(
                color: AppColors.surfaceRaised,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
              child: Stack(
                children: <Widget>[
                  FractionallySizedBox(
                    widthFactor: _controller.value,
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.pastelBlue,
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                      ),
                    ),
                  ),
                  Center(
                    child: Text(
                      _controller.value > 0.05
                          ? 'Hold a little longer'
                          : 'Hold to continue',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Morphing dot particle art. The same dots jump in arcs from
/// one shape into the next; idle dots breathe gently.
class DotMorphArt extends StatefulWidget {
  const DotMorphArt({required this.shape, super.key});

  final DotShape shape;

  @override
  State<DotMorphArt> createState() => _DotMorphArtState();
}

class _DotMorphArtState extends State<DotMorphArt>
    with TickerProviderStateMixin {
  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  late final AnimationController _idle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2800),
  );

  late List<Offset> _from;
  late List<Offset> _to;

  @override
  void initState() {
    super.initState();
    _to = _pointsFor(widget.shape);
    // First appearance: dots assemble from a scattered cloud.
    _from = <Offset>[
      for (int i = 0; i < _to.length; i++)
        Offset(
          0.5 + 0.45 * math.sin(i * 12.9898),
          0.5 + 0.45 * math.cos(i * 78.233),
        ),
    ];
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _morph.value = 1;
      _idle.stop();
    } else {
      if (!_morph.isAnimating && _morph.value == 0) {
        _morph.forward();
      }
      if (!_idle.isAnimating) {
        _idle.repeat();
      }
    }
  }

  @override
  void didUpdateWidget(DotMorphArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.shape != widget.shape) {
      _from = _pointsFor(oldWidget.shape);
      _to = _pointsFor(widget.shape);
      if (MediaQuery.disableAnimationsOf(context)) {
        _morph.value = 1;
      } else {
        _morph.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _morph.dispose();
    _idle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: switch (widget.shape) {
        DotShape.phone => 'Dot art of a phone with a play button',
        DotShape.seated => 'Dot art of a person sitting calmly',
        DotShape.keys => 'Dot art of three keys on a ring',
      },
      child: SizedBox(
        height: 330,
        width: double.infinity,
        child: AnimatedBuilder(
          animation: Listenable.merge(<Listenable>[_morph, _idle]),
          builder: (BuildContext context, Widget? child) {
            return CustomPaint(
              painter: _DotMorphPainter(
                from: _from,
                to: _to,
                progress: Curves.easeInOutCubic.transform(_morph.value),
                idlePhase: _idle.value,
                shape: widget.shape,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _DotMorphPainter extends CustomPainter {
  const _DotMorphPainter({
    required this.from,
    required this.to,
    required this.progress,
    required this.idlePhase,
    required this.shape,
  });

  final List<Offset> from;
  final List<Offset> to;
  final double progress;
  final double idlePhase;
  final DotShape shape;

  static const List<Color> _palette = <Color>[
    Color(0xFF2F4B7C),
    Color(0xFF1E7A6B),
    Color(0xFFB23A6B),
    Color(0xFF23232B),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    // Soft pastel ground blob behind the dots.
    final Color blob = switch (shape) {
      DotShape.phone => AppColors.pastelBlue,
      DotShape.seated => AppColors.pastelMint,
      DotShape.keys => AppColors.pastelPink,
    };
    canvas.drawCircle(
      Offset(size.width / 2, size.height / 2),
      math.min(size.width, size.height) * 0.46,
      Paint()..color = blob.withValues(alpha: 0.55),
    );
    final double side = math.min(size.width, size.height * 1.15);
    final Offset origin = Offset(
      (size.width - side) / 2,
      (size.height - side) / 2,
    );
    final Paint paint = Paint();
    for (int i = 0; i < to.length; i++) {
      // Each dot starts a little after its neighbour: a wave of
      // jumping dots crosses the shape instead of a flat slide.
      final double delay = (i % 97) / 97 * 0.35;
      final double t = ((progress - delay) / (1 - 0.35)).clamp(0.0, 1.0);
      final double eased = Curves.easeOutCubic.transform(t);
      Offset point = Offset.lerp(from[i], to[i], eased)!;
      // The jump: arc up mid-flight, land in the new shape.
      final double jump = math.sin(t * math.pi) * 0.07;
      // Idle breathing once landed.
      final double breathe =
          math.sin((idlePhase + (i % 53) / 53) * math.pi * 2) * 0.004;
      point = Offset(point.dx, point.dy - jump + breathe * t);
      paint.color = _palette[i % _palette.length].withValues(
        alpha: 0.55 + 0.45 * eased,
      );
      canvas.drawCircle(
        origin + Offset(point.dx * side, point.dy * side),
        1.9,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_DotMorphPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.idlePhase != idlePhase ||
      oldDelegate.shape != shape;
}

/// Fixed-count point cloud for a shape, sorted by angle around
/// the centre so morphing dots travel short, readable paths.
List<Offset> _pointsFor(DotShape shape) {
  const int count = 850;
  final List<Offset> candidates = <Offset>[];
  for (double y = 0.02; y < 0.99; y += 0.0135) {
    for (double x = 0.02; x < 0.99; x += 0.0135) {
      final Offset p = Offset(
        x + 0.004 * math.sin(x * 91 + y * 57),
        y + 0.004 * math.cos(x * 43 - y * 71),
      );
      if (_inside(shape, p)) {
        candidates.add(p);
      }
    }
  }
  candidates.sort((Offset a, Offset b) {
    final double aa = math.atan2(a.dy - 0.5, a.dx - 0.5);
    final double ab = math.atan2(b.dy - 0.5, b.dx - 0.5);
    final int byAngle = aa.compareTo(ab);
    if (byAngle != 0) {
      return byAngle;
    }
    return (a - const Offset(0.5, 0.5)).distance.compareTo(
      (b - const Offset(0.5, 0.5)).distance,
    );
  });
  if (candidates.isEmpty) {
    return List<Offset>.filled(count, const Offset(0.5, 0.5));
  }
  return <Offset>[
    for (int i = 0; i < count; i++)
      candidates[(i * candidates.length / count).floor()],
  ];
}

bool _inside(DotShape shape, Offset p) => switch (shape) {
  DotShape.phone => _phone(p),
  DotShape.seated => _seated(p),
  DotShape.keys => _keys(p),
};

double _segmentDistance(Offset p, Offset a, Offset b) {
  final Offset ab = b - a;
  final double lengthSq = ab.dx * ab.dx + ab.dy * ab.dy;
  final double t = lengthSq == 0
      ? 0
      : (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / lengthSq).clamp(0.0, 1.0);
  return (p - (a + ab * t)).distance;
}

bool _nearSegment(Offset p, Offset a, Offset b, double width) =>
    _segmentDistance(p, a, b) < width;

bool _rectBorder(Offset p, Rect rect, double width) {
  if (!rect.inflate(width).contains(p)) {
    return false;
  }
  return !rect.deflate(width).contains(p);
}

bool _phone(Offset p) {
  if (_rectBorder(p, const Rect.fromLTRB(0.30, 0.04, 0.70, 0.96), 0.016)) {
    return true;
  }
  if (_rectBorder(p, const Rect.fromLTRB(0.36, 0.14, 0.64, 0.48), 0.012)) {
    return true;
  }
  // Play triangle inside the top card.
  if (p.dx > 0.45 && p.dx < 0.58 && p.dy > 0.24 && p.dy < 0.38) {
    final double half = (p.dx - 0.45) / 0.13 * 0.07;
    if ((p.dy - 0.31).abs() < 0.07 - half) {
      return true;
    }
  }
  if (_nearSegment(
        p,
        const Offset(0.37, 0.57),
        const Offset(0.63, 0.57),
        0.010,
      ) ||
      _nearSegment(
        p,
        const Offset(0.37, 0.64),
        const Offset(0.56, 0.64),
        0.010,
      )) {
    return true;
  }
  if (_rectBorder(p, const Rect.fromLTRB(0.36, 0.73, 0.64, 0.90), 0.012)) {
    return true;
  }
  return _nearSegment(
    p,
    const Offset(0.46, 0.815),
    const Offset(0.56, 0.815),
    0.012,
  );
}

bool _seated(Offset p) {
  // Head.
  if ((p - const Offset(0.5, 0.16)).distance < 0.085) {
    return true;
  }
  // Torso.
  if (p.dy > 0.27 && p.dy < 0.62) {
    final double halfWidth = 0.10 + (p.dy - 0.27) * 0.22;
    if ((p.dx - 0.5).abs() < halfWidth) {
      return true;
    }
  }
  // Arms resting out to the knees.
  if (_nearSegment(
        p,
        const Offset(0.42, 0.36),
        const Offset(0.16, 0.58),
        0.045,
      ) ||
      _nearSegment(
        p,
        const Offset(0.58, 0.36),
        const Offset(0.84, 0.58),
        0.045,
      )) {
    return true;
  }
  // Crossed legs: two long strokes and a base arc.
  if (_nearSegment(
        p,
        const Offset(0.14, 0.86),
        const Offset(0.72, 0.64),
        0.05,
      ) ||
      _nearSegment(
        p,
        const Offset(0.86, 0.86),
        const Offset(0.28, 0.64),
        0.05,
      )) {
    return true;
  }
  final double base =
      ((p.dx - 0.5) / 0.38) * ((p.dx - 0.5) / 0.38) +
      ((p.dy - 0.80) / 0.13) * ((p.dy - 0.80) / 0.13);
  return base > 0.75 && base < 1.15 && p.dy > 0.72;
}

bool _keys(Offset p) {
  // Top ring.
  final double ring = (p - const Offset(0.5, 0.20)).distance;
  if (ring > 0.13 && ring < 0.165) {
    return true;
  }
  bool key(Offset head, Offset tip) {
    final double headDistance = (p - head).distance;
    if (headDistance > 0.055 && headDistance < 0.09) {
      return true;
    }
    if (_nearSegment(p, head, tip, 0.022)) {
      return true;
    }
    // Two teeth near the tip, perpendicular-ish.
    final Offset dir = (tip - head) / (tip - head).distance;
    final Offset perp = Offset(-dir.dy, dir.dx);
    for (final double along in <double>[0.78, 0.92]) {
      final Offset base = head + (tip - head) * along;
      if (_nearSegment(p, base, base + perp * 0.07, 0.018)) {
        return true;
      }
    }
    return false;
  }

  return key(const Offset(0.30, 0.38), const Offset(0.08, 0.68)) ||
      key(const Offset(0.70, 0.38), const Offset(0.92, 0.68)) ||
      key(const Offset(0.5, 0.46), const Offset(0.5, 0.94));
}
