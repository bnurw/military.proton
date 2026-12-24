/// Custom hand-drawn icons — Military Proton's own icon set.
///
/// Drawn with [CustomPainter] paths in a 24x24 coordinate box, stroke
/// based with round caps/joins, one consistent optical weight. No
/// Material [IconData], no emoji: the same custom-icon approach Nur
/// asked for from Imishong Tunes. Colour follows the caller (black by
/// default), size scales the whole drawing.
library;

import 'package:flutter/material.dart';

/// The custom icons available to section headers and rows.
enum CustomIconName {
  /// 90-day goal.
  flag,

  /// Blocked apps.
  lock,

  /// Open lock (toggle off / allowed).
  lockOpen,

  /// Gaming caps.
  gamepad,

  /// Always-allowed apps.
  shieldCheck,
  shieldPlain,

  /// Notification block windows.
  bellOff,

  /// Deep-work blocks.
  timer,

  /// Strictness.
  shield,

  /// Emergency contacts.
  phone,

  /// Faith / spiritual mode.
  spark,

  /// Calculation method.
  calculator,

  /// Seasonal observance.
  calendar,

  /// Location & timezone.
  locationPin,

  /// Today's anchors.
  clock,

  /// Only tighter, never weaker (agreement).
  tightenUp,

  /// Streak flame (agreement).
  flame,

  /// Accessibility blocker (permission).
  eye,

  /// Notification access / notifications (permission).
  bell,

  /// Usage access (permission).
  chart,

  /// Overlay permission.
  layers,

  /// Exact alarms (permission).
  alarm,

  /// Battery exemption (permission).
  battery,

  /// Settings row chevron (opens a page).
  chevronRight,

  /// Back arrow (sub-page header).
  arrowLeft,

  /// Plus (add buttons — symbol only, no text).
  plus,

  /// Info 'i' (About button on Today).
  info,

  /// Tick (a checklist item marked done).
  check,

  /// Star (keep a notification in the inbox).
  star,

  /// Trash (delete a notification from the inbox).
  trash,

  /// Emergency key (one key out of a lock session).
  key,
}

/// One custom icon, drawn by hand with paths.
class CustomIcon extends StatelessWidget {
  /// Creates a custom icon.
  const CustomIcon(
    this.name, {
    super.key,
    this.size = 22,
    this.color = const Color(0xFF111111),
  });

  /// Which icon to draw.
  final CustomIconName name;

  /// Square size in logical pixels.
  final double size;

  /// Stroke (and dot) colour.
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _CustomIconPainter(name: name, color: color),
      ),
    );
  }
}

class _CustomIconPainter extends CustomPainter {
  const _CustomIconPainter({required this.name, required this.color});

  final CustomIconName name;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final double s = size.width / 24;
    canvas.scale(s);
    final Paint stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final Paint fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    void line(double x1, double y1, double x2, double y2) =>
        canvas.drawLine(Offset(x1, y1), Offset(x2, y2), stroke);
    void dot(double x, double y, [double r = 1.15]) =>
        canvas.drawCircle(Offset(x, y), r, fill);
    void circle(double x, double y, double r) =>
        canvas.drawCircle(Offset(x, y), r, stroke);
    void rrect(double x, double y, double w, double h, double r) =>
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, w, h),
            Radius.circular(r),
          ),
          stroke,
        );
    void path(Path p) => canvas.drawPath(p, stroke);

    Path shieldPath(double inset) {
      final double l = 5 + inset;
      final double r = 19 - inset;
      final double t = 3.5 + inset;
      final double b = 20.5 - inset * 0.6;
      return Path()
        ..moveTo(12, t)
        ..lineTo(r, t + 2)
        ..lineTo(r, 12)
        ..cubicTo(r, 16.5, 15.5, 19, 12, b)
        ..cubicTo(8.5, 19, l, 16.5, l, 12)
        ..lineTo(l, t + 2)
        ..close();
    }

    switch (name) {
      case CustomIconName.flag:
        line(6, 3, 6, 21);
        path(
          Path()
            ..moveTo(6, 4)
            ..cubicTo(9.5, 2.6, 13, 5.4, 18, 4)
            ..lineTo(18, 11)
            ..cubicTo(13, 12.4, 9.5, 9.6, 6, 11),
        );
      case CustomIconName.lock:
        rrect(5, 10.5, 14, 9.5, 2.5);
        path(
          Path()
            ..moveTo(8.2, 10.5)
            ..lineTo(8.2, 7.6)
            ..arcToPoint(
              const Offset(15.8, 7.6),
              radius: const Radius.circular(3.8),
            )
            ..lineTo(15.8, 10.5),
        );
        dot(12, 14.6, 1.3);
        line(12, 15.6, 12, 17.2);
      case CustomIconName.lockOpen:
        rrect(5, 10.5, 14, 9.5, 2.5);
        path(
          Path()
            ..moveTo(8.2, 10.5)
            ..lineTo(8.2, 7.6)
            ..arcToPoint(
              const Offset(15.8, 7.6),
              radius: const Radius.circular(3.8),
            ),
        );
        dot(12, 14.6, 1.3);
        line(12, 15.6, 12, 17.2);
      case CustomIconName.gamepad:
        path(
          Path()
            ..moveTo(7.2, 7)
            ..lineTo(16.8, 7)
            ..cubicTo(19.6, 7, 21.4, 10.2, 21.2, 14.2)
            ..cubicTo(21.1, 16.8, 18.6, 18, 16.6, 16.4)
            ..lineTo(14.8, 15)
            ..lineTo(9.2, 15)
            ..lineTo(7.4, 16.4)
            ..cubicTo(5.4, 18, 2.9, 16.8, 2.8, 14.2)
            ..cubicTo(2.6, 10.2, 4.4, 7, 7.2, 7)
            ..close(),
        );
        line(7.6, 10, 7.6, 13.4);
        line(5.9, 11.7, 9.3, 11.7);
        dot(15.6, 10.6);
        dot(18, 13);
      case CustomIconName.shieldCheck:
        path(shieldPath(0));
        path(
          Path()
            ..moveTo(8.8, 12)
            ..lineTo(11.2, 14.4)
            ..lineTo(15.4, 9.6),
        );
      case CustomIconName.bellOff:
        path(
          Path()
            ..moveTo(6, 16.5)
            ..lineTo(18, 16.5)
            ..cubicTo(16.8, 14.8, 16.4, 13.4, 16.4, 11)
            ..arcToPoint(
              const Offset(7.6, 11),
              radius: const Radius.circular(4.4),
            )
            ..cubicTo(7.6, 13.4, 7.2, 14.8, 6, 16.5)
            ..close(),
        );
        line(10.2, 19.6, 13.8, 19.6);
        line(4.5, 4, 19.5, 20);
      case CustomIconName.timer:
        line(9.5, 3.5, 14.5, 3.5);
        line(12, 3.5, 12, 6.2);
        circle(12, 14, 7.4);
        line(12, 14, 12, 10.2);
        line(12, 14, 15, 15.6);
      case CustomIconName.shield:
        path(shieldPath(0));
        path(shieldPath(3.4));
      case CustomIconName.shieldPlain:
        path(shieldPath(0));
      case CustomIconName.phone:
        path(
          Path()
            ..moveTo(6.8, 3.8)
            ..lineTo(9.4, 3.8)
            ..lineTo(10.6, 8)
            ..lineTo(8.4, 9.8)
            ..cubicTo(9.6, 12.2, 11.8, 14.4, 14.2, 15.6)
            ..lineTo(16, 13.4)
            ..lineTo(20.2, 14.6)
            ..lineTo(20.2, 17.2)
            ..cubicTo(20.2, 18.8, 18.9, 20, 17.4, 19.9)
            ..cubicTo(10.6, 19.3, 4.7, 13.4, 4.1, 6.6)
            ..cubicTo(4, 5.1, 5.2, 3.8, 6.8, 3.8)
            ..close(),
        );
      case CustomIconName.spark:
        path(
          Path()
            ..moveTo(11, 3)
            ..cubicTo(11.7, 7.6, 13.4, 9.3, 18, 10)
            ..cubicTo(13.4, 10.7, 11.7, 12.4, 11, 17)
            ..cubicTo(10.3, 12.4, 8.6, 10.7, 4, 10)
            ..cubicTo(8.6, 9.3, 10.3, 7.6, 11, 3)
            ..close(),
        );
        dot(18.6, 16.8, 1.25);
        dot(16.4, 20.2, 0.9);
      case CustomIconName.calculator:
        rrect(6, 3.5, 12, 17, 2.5);
        line(8.8, 7.6, 15.2, 7.6);
        for (final double y in <double>[11.6, 14.8, 18]) {
          for (final double x in <double>[9.2, 12, 14.8]) {
            dot(x, y, 1);
          }
        }
      case CustomIconName.calendar:
        rrect(4, 5.5, 16, 15, 2.5);
        line(4, 10, 20, 10);
        line(8, 3.5, 8, 7.5);
        line(16, 3.5, 16, 7.5);
        dot(8.2, 14, 1);
        dot(12, 14, 1);
        dot(15.8, 14, 1);
        dot(8.2, 17.4, 1);
        dot(12, 17.4, 1);
      case CustomIconName.locationPin:
        path(
          Path()
            ..moveTo(12, 21)
            ..cubicTo(12, 21, 5.4, 15.2, 5.4, 10)
            ..arcToPoint(
              const Offset(18.6, 10),
              radius: const Radius.circular(6.6),
            )
            ..cubicTo(18.6, 15.2, 12, 21, 12, 21)
            ..close(),
        );
        circle(12, 10, 2.6);
      case CustomIconName.clock:
        circle(12, 12, 8.2);
        line(12, 7.6, 12, 12);
        line(12, 12, 15.4, 13.8);
        // Small top knob, like a wall clock pin.
        dot(12, 12, 1.1);
      case CustomIconName.tightenUp:
        circle(12, 12, 8.4);
        path(
          Path()
            ..moveTo(8.6, 15.4)
            ..lineTo(15.2, 8.8),
        );
        path(
          Path()
            ..moveTo(10.4, 8.6)
            ..lineTo(15.4, 8.6)
            ..lineTo(15.4, 13.6),
        );
      case CustomIconName.eye:
        path(
          Path()
            ..moveTo(2.8, 12)
            ..cubicTo(6, 6.8, 9.4, 4.8, 12, 4.8)
            ..cubicTo(14.6, 4.8, 18, 6.8, 21.2, 12)
            ..cubicTo(18, 17.2, 14.6, 19.2, 12, 19.2)
            ..cubicTo(9.4, 19.2, 6, 17.2, 2.8, 12)
            ..close(),
        );
        circle(12, 12, 3.2);
        dot(12, 12, 1.1);
      case CustomIconName.bell:
        path(
          Path()
            ..moveTo(6, 16.5)
            ..lineTo(18, 16.5)
            ..cubicTo(16.8, 14.8, 16.4, 13.4, 16.4, 11)
            ..arcToPoint(
              const Offset(7.6, 11),
              radius: const Radius.circular(4.4),
            )
            ..cubicTo(7.6, 13.4, 7.2, 14.8, 6, 16.5)
            ..close(),
        );
        line(10.2, 19.6, 13.8, 19.6);
        dot(12, 4.6, 1.1);
      case CustomIconName.chart:
        line(4.5, 4, 4.5, 19.5);
        line(4.5, 19.5, 20, 19.5);
        line(8.5, 16.5, 8.5, 12);
        line(12.5, 16.5, 12.5, 8.5);
        line(16.5, 16.5, 16.5, 6);
      case CustomIconName.layers:
        path(
          Path()
            ..moveTo(12, 3.8)
            ..lineTo(20.5, 8.2)
            ..lineTo(12, 12.6)
            ..lineTo(3.5, 8.2)
            ..close(),
        );
        path(
          Path()
            ..moveTo(4.8, 12.4)
            ..lineTo(12, 16.2)
            ..lineTo(19.2, 12.4),
        );
        path(
          Path()
            ..moveTo(4.8, 16.2)
            ..lineTo(12, 20)
            ..lineTo(19.2, 16.2),
        );
      case CustomIconName.alarm:
        circle(12, 13.4, 6.8);
        line(12, 10, 12, 13.4);
        line(12, 13.4, 14.8, 15);
        line(5.4, 4.6, 8, 7.2);
        line(18.6, 4.6, 16, 7.2);
      case CustomIconName.battery:
        rrect(3, 8, 16, 8.5, 2.5);
        line(21.4, 11, 21.4, 13.5);
        line(7, 11, 7, 13.5);
        line(10.4, 11, 10.4, 13.5);
        line(13.8, 11, 13.8, 13.5);
      case CustomIconName.flame:
        path(
          Path()
            ..moveTo(12, 3)
            ..cubicTo(13.2, 6.4, 17.4, 8.6, 17.4, 13.4)
            ..arcToPoint(
              const Offset(6.6, 13.4),
              radius: const Radius.circular(5.4),
            )
            ..cubicTo(6.6, 9.8, 9.4, 8.2, 10.4, 5.6)
            ..cubicTo(11.2, 7.4, 12.2, 8.4, 13.4, 8.8)
            ..cubicTo(13, 6.6, 12.6, 4.6, 12, 3)
            ..close(),
        );
        path(
          Path()
            ..moveTo(12, 21)
            ..cubicTo(10, 19.6, 9.2, 18.2, 9.6, 16.4)
            ..cubicTo(11, 17.6, 13, 17.6, 14.4, 16.4)
            ..cubicTo(14.8, 18.2, 14, 19.6, 12, 21)
            ..close(),
        );
      case CustomIconName.chevronRight:
        path(
          Path()
            ..moveTo(9.5, 5)
            ..lineTo(16.5, 12)
            ..lineTo(9.5, 19),
        );
      case CustomIconName.plus:
        line(12, 5, 12, 19);
        line(5, 12, 19, 12);
      case CustomIconName.info:
        circle(12, 12, 8.6);
        dot(12, 7.8, 1.25);
        line(12, 11.2, 12, 16.4);
      case CustomIconName.check:
        path(
          Path()
            ..moveTo(4.5, 12.5)
            ..lineTo(9.5, 17.5)
            ..lineTo(19.5, 6.5),
        );
      case CustomIconName.star:
        path(
          Path()
            ..moveTo(12, 3.6)
            ..lineTo(14.7, 9.1)
            ..lineTo(20.7, 10)
            ..lineTo(16.3, 14.2)
            ..lineTo(17.4, 20.2)
            ..lineTo(12, 17.3)
            ..lineTo(6.6, 20.2)
            ..lineTo(7.7, 14.2)
            ..lineTo(3.3, 10)
            ..lineTo(9.3, 9.1)
            ..close(),
        );
      case CustomIconName.trash:
        line(4, 6.5, 20, 6.5);
        path(
          Path()
            ..moveTo(6.5, 6.5)
            ..lineTo(7.6, 20)
            ..lineTo(16.4, 20)
            ..lineTo(17.5, 6.5),
        );
        line(9.5, 6.5, 9.5, 4);
        line(9.5, 4, 14.5, 4);
        line(14.5, 4, 14.5, 6.5);
        line(10, 10.5, 10.4, 16.5);
        line(14, 10.5, 13.6, 16.5);
      case CustomIconName.key:
        circle(8, 15.5, 4.5);
        line(11.2, 12.3, 20, 3.5);
        line(16.5, 7, 19.5, 10);
        line(13.8, 9.7, 16.3, 12.2);
      case CustomIconName.arrowLeft:
        line(19, 12, 5.5, 12);
        path(
          Path()
            ..moveTo(11, 5.5)
            ..lineTo(4.8, 12)
            ..lineTo(11, 18.5),
        );
    }
  }

  @override
  bool shouldRepaint(_CustomIconPainter oldDelegate) =>
      oldDelegate.name != name || oldDelegate.color != color;
}
