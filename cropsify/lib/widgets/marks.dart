import 'package:flutter/material.dart';

/// The Cropsify seedling mark, traced 1:1 from the auth mock's inline SVG
/// (viewBox 0 0 120 120). Splash draws the full lockup (two rings, stem,
/// both leaves, bud); the login screen draws the reduced single-ring version.
class CropsifyMark extends StatelessWidget {
  final double size;
  final Color stem;
  final bool showInnerRing;
  final bool showBud;
  final double ringWidth;

  /// The rings and the left leaf. Green throughout the app now.
  final Color ring;
  final Color accent;

  const CropsifyMark({
    super.key,
    required this.size,
    this.stem = Colors.white,
    this.showInnerRing = true,
    this.showBud = true,
    this.ringWidth = 1,
    this.ring = _mint,
    this.accent = _mint,
  });

  /// 96px splash lockup, on the dark green splash: white stem, mint rings.
  const CropsifyMark.splash({super.key, this.size = 96})
      : stem = Colors.white,
        showInnerRing = true,
        showBud = true,
        ringWidth = 1.4,
        ring = _mint,
        accent = _mint;

  /// The full lockup for a green background (the auth screens' header).
  const CropsifyMark.onDark({super.key, this.size = 40})
      : stem = Colors.white,
        showInnerRing = true,
        showBud = true,
        ringWidth = 2,
        ring = _mint,
        accent = _mint;

  /// 46px lockup on a light background — one ring, no bud, dark green.
  const CropsifyMark.compact({super.key, this.size = 46})
      : stem = _forest,
        showInnerRing = false,
        showBud = false,
        ringWidth = 1.4,
        ring = _leaf,
        accent = _leaf;

  static const _mint = Color(0xFF9FE0B5);
  static const _forest = Color(0xFF1E6B3F);
  static const _leaf = Color(0xFF2E8B57);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _MarkPainter(
          stem: stem,
          showInnerRing: showInnerRing,
          showBud: showBud,
          ringWidth: ringWidth,
          ring: ring,
          accent: accent,
        ),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  final Color stem;
  final bool showInnerRing;
  final bool showBud;
  final double ringWidth;
  final Color ring;
  final Color accent;
  _MarkPainter({
    required this.stem,
    required this.showInnerRing,
    required this.showBud,
    required this.ringWidth,
    required this.ring,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 120, size.height / 120);

    Paint stroke(Color c, double w, {double opacity = 1}) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..color = c.withOpacity(opacity);

    // Outer ring — always present.
    canvas.drawCircle(
      const Offset(60, 60),
      52,
      stroke(ring, ringWidth, opacity: showInnerRing ? .55 : 1),
    );
    if (showInnerRing) {
      canvas.drawCircle(const Offset(60, 60), 44, stroke(ring, 1.6));
    }

    // Stem: the compact mark's stem stops 2px lower than the splash one.
    final stemTop = showBud ? 44.0 : 46.0;
    canvas.drawLine(const Offset(60, 88), Offset(60, stemTop), stroke(stem, 2));

    // Leaves sit 2px lower on the compact mark, matching the SVG paths.
    final drop = showBud ? 0.0 : 2.0;

    final right = Path()
      ..moveTo(60, 62 + drop)
      ..relativeCubicTo(0, -10, 6, -17, 17, -18)
      ..relativeCubicTo(-1, 11, -7, 17, -17, 18)
      ..close();
    canvas.drawPath(right, stroke(stem, 1.8));

    final left = Path()
      ..moveTo(60, 74 + drop)
      ..relativeCubicTo(0, -9, -5, -15, -15, -16)
      ..relativeCubicTo(1, 10, 6, 15, 15, 16)
      ..close();
    canvas.drawPath(left, stroke(accent, 1.8));

    if (showBud) {
      final bud = Path()
        ..moveTo(60, 44)
        ..relativeCubicTo(4.5, -2.5, 4.5, -9, 0, -12)
        ..relativeCubicTo(-4.5, 3, -4.5, 9.5, 0, 12)
        ..close();
      canvas.drawPath(bud, stroke(stem, 1.8));
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MarkPainter old) =>
      old.stem != stem ||
      old.showInnerRing != showInnerRing ||
      old.showBud != showBud ||
      old.ringWidth != ringWidth ||
      old.ring != ring ||
      old.accent != accent;
}

/// The onboarding illustration — seedling over furrow lines inside two rings
/// (viewBox 0 0 200 170 in the mock).
class OnboardingMark extends StatelessWidget {
  const OnboardingMark({super.key});
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 200,
      height: 170,
      child: CustomPaint(painter: _OnboardingPainter()),
    );
  }
}

class _OnboardingPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 200, size.height / 170);

    Paint stroke(Color c, double w, {double opacity = 1}) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..color = c.withOpacity(opacity);

    canvas.drawCircle(const Offset(100, 80), 66, stroke(const Color(0xFFCFE3D5), 1.4));
    canvas.drawCircle(const Offset(100, 80), 46, stroke(const Color(0xFF2E8B57), 1.4, opacity: .8));

    // Furrows.
    canvas.drawLine(const Offset(34, 116), const Offset(166, 116), stroke(const Color(0xFFA9CDB3), 1.2));
    canvas.drawLine(const Offset(46, 128), const Offset(154, 128), stroke(const Color(0xFFCFE3D5), 1.2));
    canvas.drawLine(const Offset(58, 140), const Offset(142, 140), stroke(const Color(0xFFCFE3D5), 1.2));

    // Stem.
    canvas.drawLine(const Offset(100, 116), const Offset(100, 58), stroke(const Color(0xFF1E6B3F), 1.6));

    final right = Path()
      ..moveTo(100, 84)
      ..relativeCubicTo(0, -11, 7, -19, 19, -20)
      ..relativeCubicTo(-1, 12, -8, 19, -19, 20)
      ..close();
    canvas.drawPath(right, stroke(const Color(0xFF1E6B3F), 1.5));

    final left = Path()
      ..moveTo(100, 98)
      ..relativeCubicTo(0, -10, -6, -17, -17, -18)
      ..relativeCubicTo(1, 11, 7, 17, 17, 18)
      ..close();
    canvas.drawPath(left, stroke(const Color(0xFF2E8B57), 1.5));

    final bud = Path()
      ..moveTo(100, 58)
      ..relativeCubicTo(5, -3, 5, -10, 0, -13)
      ..relativeCubicTo(-5, 3, -5, 10, 0, 13)
      ..close();
    canvas.drawPath(bud, stroke(const Color(0xFF1E6B3F), 1.5));

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _OnboardingPainter oldDelegate) => false;
}

/// The faint 34px vertical rule pattern the dark screens carry behind content.
class RulePattern extends StatelessWidget {
  const RulePattern({super.key});
  @override
  Widget build(BuildContext context) {
    return Positioned.fill(child: CustomPaint(painter: _RulePainter()));
  }
}

class _RulePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = const Color(0xFFE8E1CF).withOpacity(.06)
      ..strokeWidth = 1;
    for (double x = 0; x < size.width; x += 34) {
      canvas.drawLine(Offset(x + .5, 0), Offset(x + .5, size.height), p);
    }
  }

  @override
  bool shouldRepaint(covariant _RulePainter oldDelegate) => false;
}
