import 'dart:math' as math;
import 'package:flutter/material.dart';

class StreakFlame extends StatefulWidget {
  const StreakFlame({
    super.key,
    required this.isLit,
    this.size = 48,
    this.igniteSequence = 0,
    this.intensity = 1,
    this.showAmbientGlow = true,
    this.wakeOnMount = false,
  });
  final bool isLit, showAmbientGlow, wakeOnMount;
  final int igniteSequence;
  final double size, intensity;
  static bool disableAmbientLoopForTesting = false;
  @override
  State<StreakFlame> createState() => _FlameState();
}

class _FlameState extends State<StreakFlame>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 8400),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(StreakFlame old) {
    super.didUpdateWidget(old);
    if (old.isLit != widget.isLit) {
      _sync();
    }
  }

  void _sync() {
    final paused =
        !widget.isLit ||
        StreakFlame.disableAmbientLoopForTesting ||
        MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled;
    if (paused) {
      _motion.stop();
      _motion.value = 0;
    } else if (!_motion.isAnimating) {
      _motion.repeat();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: TweenAnimationBuilder<double>(
      tween: Tween(
        begin: widget.wakeOnMount || !widget.isLit ? 0.0 : 1.0,
        end: widget.isLit ? 1.0 : 0.0,
      ),
      duration:
          !widget.isLit ||
              MediaQuery.disableAnimationsOf(context) ||
              StreakFlame.disableAmbientLoopForTesting
          ? Duration.zero
          : const Duration(milliseconds: 1150),
      builder: (_, progress, child) => CustomPaint(
        size: Size.square(widget.size),
        painter: _Fire(
          _motion,
          progress,
          widget.intensity,
          widget.showAmbientGlow,
        ),
      ),
    ),
  );
}

// The two outer tongues wrap around a white-hot, curved core.
class _Fire extends CustomPainter {
  _Fire(this.motion, this.progress, this.power, this.glow)
    : super(repaint: motion);
  final Animation<double> motion;
  final bool glow;
  final double progress;
  final double power;
  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(size.width / 120);
    final k = const Interval(
      .12,
      .92,
      curve: Curves.easeInOutCubic,
    ).transform(progress);
    double blend(double x, double y) => x + (y - x) * k;
    final t = motion.value;
    final a = t * math.pi * 2;
    // Gentle ripples travel up the sides while the base stays still.
    double wave(double shift) =>
        (math.sin(4 * a - shift) +
            .23 * math.sin(7 * a - 1.7 * shift) +
            .08 * math.sin(11 * a - shift)) *
        power;
    final tip = wave(2.6) * 6, sway = wave(1.1) * 4, wind = wave(.25) * 2;
    final h = math.cos(a * 5) * 2.0 * power + .5 * math.sin(9 * a);
    final core = wave(.6) * 4;
    if (k > 0 && glow && size.width > 60) {
      c.drawCircle(
        const Offset(60, 70),
        48,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Color.fromRGBO(255, 103, 10, k * (.43 + math.sin(6 * a) * .07)),
              Colors.transparent,
            ],
          ).createShader(const Rect.fromLTWH(12, 22, 96, 96)),
      );
    }
    void fill(Path p, List<Color> colors) {
      c.drawPath(
        p,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: colors,
          ).createShader(p.getBounds()),
      );
    }

    // Each curve starts at the corresponding point of the sleeping silhouette.
    final body = Path()
      ..moveTo(60, blend(102, 113))
      ..cubicTo(
        blend(34, 27),
        blend(102, 113),
        blend(20, 12),
        blend(84, 81),
        blend(26, 27),
        blend(61, 55 + sway),
      )
      ..quadraticBezierTo(
        blend(29, 35),
        blend(66, 41 + sway),
        blend(36, 31 + wind),
        blend(66, 32 + sway),
      )
      ..quadraticBezierTo(
        blend(36, 43),
        blend(66, 38 + sway),
        blend(36, 43),
        blend(66, 54),
      )
      ..cubicTo(
        blend(33, 57 + sway),
        blend(42, 40),
        blend(51, 39 + tip),
        blend(35, 22),
        blend(70, 72 + tip),
        blend(33, 5 + h),
      )
      ..quadraticBezierTo(
        blend(58, 63 + tip),
        blend(44, 27),
        blend(72, 74 + sway),
        blend(51, 35),
      )
      ..quadraticBezierTo(
        blend(83, 85 + sway),
        blend(57, 44),
        84,
        blend(67, 60),
      )
      ..quadraticBezierTo(
        blend(91, 94),
        blend(64, 54),
        blend(92, 93 - wind),
        blend(58, 42 - sway),
      )
      ..cubicTo(
        blend(104, 112),
        blend(83, 79),
        blend(86, 96),
        blend(102, 112),
        60,
        blend(102, 113),
      )
      ..close();
    c.drawPath(
      body,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment(k - 1, -1),
          end: Alignment(1 - k, 1),
          colors: [
            Color.lerp(const Color(0xff91a5c6), const Color(0xffffb52b), k)!,
            Color.lerp(const Color(0xff526784), const Color(0xffff5614), k)!,
            Color.lerp(const Color(0xff29364c), const Color(0xffef310a), k)!,
          ],
        ).createShader(body.getBounds()),
    );
    if (k < 1) {
      c.drawPath(
        body,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = Color.fromRGBO(153, 181, 220, .47 * (1 - k)),
      );
    }
    if (k > 0) {
      c.save();
      c.translate(60, blend(99, 111));
      c.scale(k);
      c.translate(-60, -111);
      fill(
        Path()
          ..moveTo(60, 111)
          ..cubicTo(38, 111, 28, 88, 39, 67 + h)
          ..quadraticBezierTo(39, 77, 46, 81)
          ..cubicTo(43, 64, 65 + sway, 56, 61 + core, 36 - h * 2)
          ..cubicTo(88 - tip * .4, 62, 93, 108, 60, 111)
          ..close(),
        const [Color(0xffffe867), Color(0xffff9600)],
      );
      fill(
        Path()
          ..moveTo(60, 109)
          ..cubicTo(42, 108, 53 + sway, 82, 62 + core, 68 + h * 2)
          ..cubicTo(63 + wind, 83, 84, 104, 60, 109)
          ..close(),
        const [Color(0xffffe887), Color(0xfffffce1)],
      );
      c.restore();
    }
    if (size.width >= 60 && k > 0) {
      for (var i = 0; i < 5; i++) {
        final f = (t * (4 + i % 2) + i / 5) % 1;
        final x = (i.isEven ? 23 : 90) + 6 * math.sin(a * 2 + i) + i;
        final y = 57 - f * 54;
        c.drawOval(
          Rect.fromCenter(
            center: Offset(x, y),
            width: 2.0 + i % 3,
            height: 4.0 + i % 3,
          ),
          Paint()
            ..color = Color.fromRGBO(255, 174, 48, k * math.sin(f * math.pi)),
        );
      }
    }
    _face(c, t);
    c.restore();
  }

  void _face(Canvas canvas, double t) {
    final awake = const Interval(
      .28,
      .72,
      curve: Curves.easeInOut,
    ).transform(progress);
    final blink = math.max(0.0, 1 - ((t - .41).abs() / .012)).toDouble();
    final open = awake * (1 - blink);
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 3.5
      ..color = const Color(0xff101926);
    ink.color = Color.lerp(
      const Color(0xff101926),
      const Color(0xff441909),
      awake,
    )!;
    for (final x in [46.0, 74.0]) {
      final w = 6 - open * 4.5;
      final y = 76 - 3 * open;
      canvas.drawPath(
        Path()
          ..moveTo(x - w, y)
          ..quadraticBezierTo(x, 82 - 9 * open, x + w, y),
        ink,
      );
      if (open > 0) {
        canvas.drawOval(
          Rect.fromCenter(center: Offset(x, y), width: 9, height: 13 * open),
          Paint()..color = ink.color,
        );
        canvas.drawCircle(
          Offset(x - 1.1, y - 3 * open),
          1.55 * open,
          Paint()..color = Colors.white,
        );
      }
    }
    final smile = const Interval(
      .55,
      .95,
      curve: Curves.easeOut,
    ).transform(progress);
    if (smile > 0) {
      canvas.drawPath(
        Path()
          ..moveTo(60 - 6 * smile, 82)
          ..quadraticBezierTo(60, 82 + 10 * smile, 60 + 6 * smile, 82),
        ink..strokeWidth = 3 * smile,
      );
      for (final x in [38.0, 82.0]) {
        canvas.drawOval(
          Rect.fromCenter(center: Offset(x, 82), width: 8, height: 4),
          Paint()..color = Color.fromRGBO(255, 68, 32, .68 * smile),
        );
      }
    }
    ink
      ..color = Color.fromRGBO(156, 177, 207, 1 - (progress * 3).clamp(0, 1))
      ..strokeWidth = 2.7;
    for (final (x, y, w) in [(81.0, 38.0, 7.0), (93.0, 20.0, 11.0)]) {
      canvas.drawPath(
        Path()
          ..moveTo(x, y)
          ..lineTo(x + w, y)
          ..lineTo(x, y + w)
          ..lineTo(x + w, y + w),
        ink,
      );
    }
  }

  @override
  bool shouldRepaint(_Fire old) =>
      old.motion != motion ||
      old.progress != progress ||
      old.power != power ||
      old.glow != glow;
}
