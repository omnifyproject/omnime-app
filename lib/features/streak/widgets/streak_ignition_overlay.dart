import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'streak_flame.dart';

/// Displays a full-screen blurred ignition celebration when a user lights
/// their daily streak, then automatically closes after a few seconds.
Future<void> showStreakIgnitionOverlay(
  BuildContext context, {
  required int previousStreak,
  required int newStreak,
  required int xpEarned,
  bool isReplay = false,
  Duration autoCloseAfter = const Duration(milliseconds: 2800),
}) {
  return Navigator.of(context, rootNavigator: true).push<void>(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: false,
      transitionDuration: const Duration(milliseconds: 260),
      reverseTransitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (routeContext, animation, secondaryAnimation) {
        return _StreakIgnitionOverlay(
          previousStreak: previousStreak,
          newStreak: newStreak,
          xpEarned: xpEarned,
          isReplay: isReplay,
          autoCloseAfter: autoCloseAfter,
        );
      },
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(
          opacity: CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          ),
          child: child,
        );
      },
    ),
  );
}

class _StreakIgnitionOverlay extends StatefulWidget {
  const _StreakIgnitionOverlay({
    required this.previousStreak,
    required this.newStreak,
    required this.xpEarned,
    required this.isReplay,
    required this.autoCloseAfter,
  });

  final int previousStreak;
  final int newStreak;
  final int xpEarned;
  final bool isReplay;
  final Duration autoCloseAfter;

  @override
  State<_StreakIgnitionOverlay> createState() => _StreakIgnitionOverlayState();
}

class _StreakIgnitionOverlayState extends State<_StreakIgnitionOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _introController;
  late final AnimationController _emberController;
  Timer? _autoCloseTimer;
  bool _showNewNumber = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _introController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _emberController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    );

    if (StreakFlame.disableAmbientLoopForTesting) {
      _introController.value = 1.0;
      _showNewNumber = true;
      return;
    }

    _emberController.repeat();
    _introController.addListener(_onIntroTick);
    _introController.forward();
    HapticFeedback.heavyImpact();

    _autoCloseTimer = Timer(widget.autoCloseAfter, _close);
  }

  void _onIntroTick() {
    if (_introController.value >= 0.34 && !_showNewNumber) {
      HapticFeedback.mediumImpact();
      setState(() => _showNewNumber = true);
    }
  }

  @override
  void dispose() {
    _autoCloseTimer?.cancel();
    _autoCloseTimer = null;
    _introController.removeListener(_onIntroTick);
    _introController.dispose();
    _emberController.dispose();
    super.dispose();
  }

  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    _autoCloseTimer?.cancel();
    _autoCloseTimer = null;
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final flameSize = (size.width * 0.56).clamp(180.0, 230.0);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: GestureDetector(
        onTap: _close,
        behavior: HitTestBehavior.opaque,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Blurred underlying screen instead of opaque pitch-black backdrop.
            BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, -0.05),
                    radius: 1.05,
                    colors: [
                      const Color(0xFF2D1408).withValues(alpha: 0.62),
                      const Color(0xFF0B0E17).withValues(alpha: 0.68),
                      const Color(0xFF06080E).withValues(alpha: 0.78),
                    ],
                    stops: const [0.0, 0.48, 1.0],
                  ),
                ),
              ),
            ),

            // Clean spark burst across viewport.
            AnimatedBuilder(
              animation: Listenable.merge([_introController, _emberController]),
              builder: (context, _) {
                return CustomPaint(
                  painter: _CelebrationSparksPainter(
                    intro: _introController.value,
                    ambient: _emberController.value,
                  ),
                );
              },
            ),

            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: LayoutBuilder(
                  builder: (context, bounds) => SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: bounds.maxHeight),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(height: 12),
                          AnimatedBuilder(
                            animation: _introController,
                            builder: (context, child) {
                              final raw = (_introController.value / 0.50).clamp(
                                0.0,
                                1.0,
                              );
                              final scale =
                                  Curves.easeInOutCubic.transform(raw) * 0.12 +
                                  0.88;
                              final lift =
                                  (1.0 - Curves.easeOutCubic.transform(raw)) *
                                  10;
                              return Transform.translate(
                                offset: Offset(0, lift),
                                child: Transform.scale(
                                  scale: scale,
                                  child: child,
                                ),
                              );
                            },
                            child: StreakFlame(
                              isLit: true,
                              wakeOnMount: true,
                              size: flameSize,
                              intensity: 1.12,
                              igniteSequence: widget.newStreak,
                            ),
                          ),
                          const SizedBox(height: 8),
                          AnimatedBuilder(
                            animation: _introController,
                            builder: (context, child) {
                              final k = Curves.easeOutCubic.transform(
                                ((_introController.value - 0.22) / 0.36).clamp(
                                  0.0,
                                  1.0,
                                ),
                              );
                              return Opacity(
                                opacity: k,
                                child: Transform.translate(
                                  offset: Offset(0, (1.0 - k) * 20),
                                  child: child,
                                ),
                              );
                            },
                            child: Column(
                              children: [
                                AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 380),
                                  transitionBuilder: (child, anim) {
                                    final slide =
                                        Tween<Offset>(
                                          begin: const Offset(0, 0.42),
                                          end: Offset.zero,
                                        ).animate(
                                          CurvedAnimation(
                                            parent: anim,
                                            curve: Curves.easeOutBack,
                                          ),
                                        );
                                    return FadeTransition(
                                      opacity: anim,
                                      child: SlideTransition(
                                        position: slide,
                                        child: child,
                                      ),
                                    );
                                  },
                                  child: Text(
                                    '${_showNewNumber ? widget.newStreak : widget.previousStreak}',
                                    key: ValueKey<bool>(_showNewNumber),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 74,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -2.8,
                                      height: 1.0,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  'hari berturut-turut',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  widget.isReplay
                                      ? 'Api tetap menyala hari ini.'
                                      : 'Api hari ini sudah menyala.',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Color(0xFFE4E9F4),
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  widget.isReplay || widget.xpEarned <= 0
                                      ? 'Lanjutkan besok.'
                                      : '+${widget.xpEarned} XP · Lanjutkan besok.',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Color(0xFFFFB24D),
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 28),
                          const Text(
                            'Ketuk untuk menutup',
                            style: TextStyle(
                              color: Color(0x99FFFFFF),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 22),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CelebrationSparksPainter extends CustomPainter {
  const _CelebrationSparksPainter({required this.intro, required this.ambient});

  final double intro;
  final double ambient;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width * 0.5;
    final cy = size.height * 0.40;

    // Expanding shock ring.
    if (intro > 0.05 && intro < 0.78) {
      final k = ((intro - 0.05) / 0.73).clamp(0.0, 1.0);
      final ease = Curves.easeOutCubic.transform(k);
      canvas.drawCircle(
        Offset(cx, cy),
        22 + size.shortestSide * 0.68 * ease,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = (3.0 * (1.0 - k)).clamp(0.8, 3.0)
          ..color = const Color(0xFFFFA038).withValues(alpha: (1.0 - k) * 0.48),
      );
    }

    // Crisp radial ember burst.
    if (intro > 0.08 && intro < 0.96) {
      final k = ((intro - 0.08) / 0.88).clamp(0.0, 1.0);
      final ease = Curves.easeOutQuart.transform(k);
      const count = 26;
      for (var i = 0; i < count; i++) {
        final angle = (i / count) * math.pi * 2 + math.sin(i * 4.9) * 0.22;
        final speed = 0.22 + ((i * 23) % 10) * 0.045;
        final dist = size.longestSide * speed * ease;
        final lift = -size.height * 0.14 * k * k;
        final px = cx + math.cos(angle) * dist;
        final py = cy + math.sin(angle) * dist * 0.75 + lift;
        final fade = (1.0 - k) * (1.0 - k * 0.3);
        final r = (1.8 + (i % 3) * 0.9) * (1.0 - k * 0.4);
        canvas.drawCircle(
          Offset(px, py),
          r,
          Paint()
            ..color =
                (i % 3 == 0
                        ? const Color(0xFFFFF3C2)
                        : (i.isEven
                              ? const Color(0xFFFFBA49)
                              : const Color(0xFFFF6A13)))
                    .withValues(alpha: fade * 0.92),
        );
      }
    }

    // Subtle rising ambient sparks.
    const driftCount = 18;
    for (var i = 0; i < driftCount; i++) {
      final seed = i * 3.1;
      final life = ((ambient * (0.65 + (i % 4) * 0.16)) + i / driftCount) % 1.0;
      final x =
          (i / driftCount) * size.width +
          math.sin(life * math.pi * 2.4 + seed) * 22;
      final y = size.height * (1.02 - life * 1.08);
      final fade =
          math.sin(life * math.pi).clamp(0.0, 1.0) *
          (intro * 1.6).clamp(0.0, 1.0);
      canvas.drawCircle(
        Offset(x, y),
        1.4 + (i % 2) * 0.8,
        Paint()
          ..color =
              (i.isEven ? const Color(0xFFFFC145) : const Color(0xFFFF7A18))
                  .withValues(alpha: fade * 0.65),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CelebrationSparksPainter oldDelegate) {
    return oldDelegate.intro != intro || oldDelegate.ambient != ambient;
  }
}
