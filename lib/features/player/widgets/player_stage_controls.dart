import 'package:flutter/material.dart';

import '../../../core/theme/omnime_colors.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../models/stream_models.dart';

class PlayerScrubberBar extends StatelessWidget {
  const PlayerScrubberBar({
    super.key,
    required this.position,
    required this.buffered,
    required this.duration,
    required this.introSkip,
    required this.endingSkip,
    required this.onSeek,
  });

  final Duration position;
  final Duration buffered;
  final Duration duration;
  final SkipInterval? introSkip;
  final SkipInterval? endingSkip;
  final ValueChanged<Duration> onSeek;

  @override
  Widget build(BuildContext context) {
    final total = duration.inSeconds > 0 ? duration.inSeconds : 1;
    final playedFraction = (position.inSeconds / total).clamp(0.0, 1.0);
    final bufferedFraction = (buffered.inSeconds / total).clamp(0.0, 1.0);
    final opStartFraction =
        introSkip != null ? (introSkip!.startSeconds / total).clamp(0.0, 1.0) : 0.0;
    final opEndFraction =
        introSkip != null ? (introSkip!.endSeconds / total).clamp(0.0, 1.0) : 0.0;
    final edStartFraction =
        endingSkip != null ? (endingSkip!.startSeconds / total).clamp(0.0, 1.0) : 0.0;
    final edEndFraction =
        endingSkip != null ? (endingSkip!.endSeconds / total).clamp(0.0, 1.0) : 0.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth > 0 ? constraints.maxWidth : 1.0;

        void seekAt(double dx) {
          final frac = (dx / width).clamp(0.0, 1.0);
          onSeek(Duration(seconds: (total * frac).round()));
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => seekAt(d.localPosition.dx),
          onHorizontalDragUpdate: (d) => seekAt(d.localPosition.dx),
          child: SizedBox(
            height: 20,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 3.5,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.24),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                FractionallySizedBox(
                  widthFactor: bufferedFraction,
                  child: Container(
                    height: 3.5,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.44),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                if (opEndFraction > opStartFraction)
                  Positioned(
                    left: width * opStartFraction,
                    width: (width * (opEndFraction - opStartFraction))
                        .clamp(4.0, width),
                    child: Container(
                      height: 3.5,
                      decoration: BoxDecoration(
                        color: OmnimeColors.warningAmber.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                if (edEndFraction > edStartFraction)
                  Positioned(
                    left: width * edStartFraction,
                    width: (width * (edEndFraction - edStartFraction))
                        .clamp(4.0, width),
                    child: Container(
                      height: 3.5,
                      decoration: BoxDecoration(
                        color: OmnimeColors.accentBlue.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                FractionallySizedBox(
                  widthFactor: playedFraction,
                  child: Container(
                    height: 3.5,
                    decoration: BoxDecoration(
                      color: OmnimeColors.primaryBlue,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Positioned(
                  left: (width * playedFraction - 6).clamp(0.0, width - 12),
                  child: Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: OmnimeColors.primaryBlue.withValues(alpha: 0.7),
                          blurRadius: 6,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class StageCircleButton extends StatelessWidget {
  const StageCircleButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 34,
    this.iconSize = 16,
  });

  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: size,
        height: size,
        child: LiquidGlassSurface(
          borderRadius: BorderRadius.circular(9999),
          blurSigma: 5.2,
          refraction: 0.85,
          dispersion: 0.55,
          tintAlpha: 0.30,
          tintColor: const Color(0x660B0F1A),
          borderWidth: 1.2,
          showShadow: false,
          child: Center(
            child: Icon(icon, size: iconSize, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class StagePillButton extends StatelessWidget {
  const StagePillButton({
    super.key,
    required this.child,
    required this.onTap,
    this.fillColor,
  });

  final Widget child;
  final VoidCallback onTap;
  final Color? fillColor;

  @override
  Widget build(BuildContext context) {
    final resolvedTint = fillColor ?? const Color(0x660B0F1A);
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        height: 32,
        child: LiquidGlassSurface(
          borderRadius: BorderRadius.circular(9999),
          blurSigma: 5.2,
          refraction: 0.85,
          dispersion: 0.55,
          tintAlpha: fillColor != null ? 0.55 : 0.32,
          tintColor: resolvedTint,
          borderWidth: 1.2,
          showShadow: false,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          child: Center(child: child),
        ),
      ),
    );
  }
}

class SeekCircleButton extends StatelessWidget {
  const SeekCircleButton({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 44,
        height: 44,
        child: LiquidGlassSurface(
          borderRadius: BorderRadius.circular(9999),
          blurSigma: 5.2,
          refraction: 0.85,
          dispersion: 0.55,
          tintAlpha: 0.32,
          tintColor: const Color(0x660B0F1A),
          borderWidth: 1.2,
          showShadow: false,
          child: Center(
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MiniHeaderPill extends StatelessWidget {
  const MiniHeaderPill({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        height: 30,
        child: LiquidGlassSurface(
          borderRadius: BorderRadius.circular(9999),
          blurSigma: 5.0,
          refraction: 0.85,
          dispersion: 0.55,
          tintAlpha: 0.26,
          borderWidth: 1.15,
          showShadow: false,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: const TextStyle(
                color: OmnimeColors.textPrimary,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
