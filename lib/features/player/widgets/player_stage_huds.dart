import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/theme/omnime_colors.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../../core/widgets/omnime_artwork.dart';

String formatPlayerClock(Duration duration) {
  final totalSec = duration.inSeconds < 0 ? 0 : duration.inSeconds;
  final hours = totalSec ~/ 3600;
  final mins = (totalSec % 3600) ~/ 60;
  final secs = totalSec % 60;
  if (hours > 0) {
    return '$hours:${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }
  return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
}

/// Compact HUD banner shown while hot-swapping video resolutions.
class PlayerResolutionSwitchHud extends StatelessWidget {
  const PlayerResolutionSwitchHud({
    super.key,
    required this.fromQuality,
    required this.toQualityBadge,
    required this.tagLabel,
    required this.positionLabel,
    required this.bitrateLabel,
    this.isLandscape = false,
  });

  final String fromQuality;
  final String toQualityBadge;
  final String tagLabel;
  final String positionLabel;
  final String bitrateLabel;
  final bool isLandscape;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: isLandscape ? 328 : 290),
      child: LiquidGlassSurface(
        borderRadius: BorderRadius.circular(20),
        blurSigma: 6.0,
        refraction: 0.85,
        dispersion: 0.55,
        tintAlpha: 0.40,
        tintColor: const Color(0x880C101B),
        borderWidth: 1.25,
        padding: EdgeInsets.symmetric(
          horizontal: isLandscape ? 16 : 14,
          vertical: isLandscape ? 13 : 11,
        ),
        child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2.4,
              color: OmnimeColors.accentBlue,
              backgroundColor: Color(0x33FFFFFF),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      fromQuality,
                      style: const TextStyle(
                        color: OmnimeColors.textMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Text(
                      '→',
                      style: TextStyle(
                        color: OmnimeColors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: OmnimeColors.primaryBlue,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        toQualityBadge,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      tagLabel,
                      style: const TextStyle(
                        color: OmnimeColors.textMuted,
                        fontSize: 10.5,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  isLandscape
                      ? 'Mengganti kualitas stream...'
                      : 'Menyesuaikan kualitas stream...',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: OmnimeColors.textPrimary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  '${isLandscape ? 'Playback tetap di' : 'Posisi tetap'} $positionLabel · Buffer $bitrateLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: OmnimeColors.textMuted,
                    fontSize: 10.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      ),
    );
  }
}

/// Brief pill confirmation shown once a resolution switch completes.
class PlayerResolutionToast extends StatelessWidget {
  const PlayerResolutionToast({
    super.key,
    required this.message,
  });

  final String message;

  @override
  Widget build(BuildContext context) {
    return LiquidGlassSurface(
      borderRadius: BorderRadius.circular(9999),
      blurSigma: 5.5,
      refraction: 0.85,
      dispersion: 0.55,
      tintAlpha: 0.36,
      tintColor: const Color(0x88101624),
      borderWidth: 1.25,
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 17,
            height: 17,
            decoration: const BoxDecoration(
              color: OmnimeColors.successEmerald,
              shape: BoxShape.circle,
            ),
            child: const Center(
              child: Icon(LucideIcons.check, size: 11, color: Colors.white),
            ),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: OmnimeColors.textPrimary,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Floating skip pill driven by `data.skip_times` intervals from `/anime/episode`.
class PlayerSkipIntroPill extends StatelessWidget {
  const PlayerSkipIntroPill({
    super.key,
    required this.skipSeconds,
    required this.onTap,
    this.label = 'Lewati Intro',
    this.isLandscape = false,
  });

  final int skipSeconds;
  final VoidCallback onTap;
  final String label;
  final bool isLandscape;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: LiquidGlassSurface(
        borderRadius: BorderRadius.circular(9999),
        blurSigma: 5.5,
        refraction: 0.85,
        dispersion: 0.55,
        tintAlpha: 0.36,
        tintColor: const Color(0x800D1220),
        borderWidth: 1.25,
        padding: EdgeInsets.symmetric(
          horizontal: isLandscape ? 13 : 11,
          vertical: isLandscape ? 8 : 6,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              LucideIcons.fast_forward,
              size: 13,
              color: OmnimeColors.textPrimary,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                color: OmnimeColors.textPrimary,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: OmnimeColors.primaryBlue,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '+${skipSeconds}s',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Countdown card shown before advancing automatically to the next episode.
class PlayerAutoNextCard extends StatelessWidget {
  const PlayerAutoNextCard({
    super.key,
    required this.animeTitle,
    required this.nextEpisodeNumber,
    required this.secondsRemaining,
    required this.totalCountdownSeconds,
    required this.thumbnailUrl,
    required this.assetThumb,
    required this.onCancel,
    required this.onPlayNow,
  });

  final String animeTitle;
  final int nextEpisodeNumber;
  final int secondsRemaining;
  final int totalCountdownSeconds;
  final String? thumbnailUrl;
  final String? assetThumb;
  final VoidCallback onCancel;
  final VoidCallback onPlayNow;

  @override
  Widget build(BuildContext context) {
    final progress = totalCountdownSeconds > 0
        ? ((totalCountdownSeconds - secondsRemaining) / totalCountdownSeconds)
            .clamp(0.0, 1.0)
        : 1.0;

    return SizedBox(
      width: 288,
      child: LiquidGlassSurface(
        borderRadius: BorderRadius.circular(20),
        blurSigma: 6.5,
        refraction: 0.85,
        dispersion: 0.55,
        tintAlpha: 0.42,
        tintColor: const Color(0x990E1320),
        borderWidth: 1.25,
        padding: const EdgeInsets.all(12),
        child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 72,
                  height: 46,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      OmnimeArtwork(
                        imageUrl: thumbnailUrl,
                        assetPath: assetThumb,
                        fit: BoxFit.cover,
                      ),
                      Container(color: Colors.black.withValues(alpha: 0.35)),
                      Center(
                        child: Text(
                          'EP $nextEpisodeNumber',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'BERIKUTNYA · $secondsRemaining DETIK',
                      style: const TextStyle(
                        color: OmnimeColors.accentBlue,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$animeTitle · Episode $nextEpisodeNumber',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: OmnimeColors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 1),
                    const Text(
                      'Lanjut otomatis setelah kredit',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: OmnimeColors.textMuted,
                        fontSize: 10.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 3,
              backgroundColor: Colors.white.withValues(alpha: 0.12),
              color: OmnimeColors.primaryBlue,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              SizedBox(
                height: 32,
                child: OutlinedButton(
                  onPressed: onCancel,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: const Color(0xFF1C2233),
                    foregroundColor: OmnimeColors.textPrimary,
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.10),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'Batal',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 32,
                  child: FilledButton(
                    onPressed: onPlayNow,
                    style: FilledButton.styleFrom(
                      backgroundColor: OmnimeColors.primaryBlue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: const StadiumBorder(),
                    ),
                    child: Text(
                      '▶  Putar Sekarang (${secondsRemaining}d)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
    );
  }
}

/// Inline playback error HUD with retry and mirror/quality switching actions.
class PlayerStreamErrorHud extends StatelessWidget {
  const PlayerStreamErrorHud({
    super.key,
    this.serverLabel = '',
    required this.detailMessage,
    required this.onRetry,
    this.onSwitchServer,
    this.secondaryLabel = 'Ganti Kualitas',
    this.isLandscape = false,
  });

  final String serverLabel;
  final String detailMessage;
  final VoidCallback onRetry;
  final VoidCallback? onSwitchServer;
  final String secondaryLabel;
  final bool isLandscape;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: isLandscape ? 340 : 296),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF101420).withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.14),
                width: 1.0,
              ),
            ),
            padding: EdgeInsets.all(isLandscape ? 16 : 13),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: OmnimeColors.errorCrimson.withValues(alpha: 0.22),
                        shape: BoxShape.circle,
                      ),
                      child: const Center(
                        child: Icon(
                          LucideIcons.circle_alert,
                          size: 16,
                          color: OmnimeColors.dangerText,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            serverLabel.trim().isNotEmpty
                                ? 'Gagal memuat stream $serverLabel'
                                : 'Gagal memuat stream',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: OmnimeColors.textPrimary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            detailMessage,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: OmnimeColors.textMuted,
                              fontSize: 11,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 34,
                        child: onSwitchServer == null
                            ? FilledButton(
                                onPressed: onRetry,
                                style: FilledButton.styleFrom(
                                  backgroundColor: OmnimeColors.primaryBlue,
                                  foregroundColor: Colors.white,
                                  shape: const StadiumBorder(),
                                ),
                                child: const Text(
                                  'Muat Ulang',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              )
                            : OutlinedButton(
                                onPressed: onRetry,
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: const Color(0xFF1D2335),
                                  foregroundColor: OmnimeColors.textPrimary,
                                  side: BorderSide(
                                    color: Colors.white.withValues(alpha: 0.12),
                                  ),
                                  shape: const StadiumBorder(),
                                ),
                                child: const Text(
                                  'Muat Ulang',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                      ),
                    ),
                    if (onSwitchServer != null) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: SizedBox(
                          height: 34,
                          child: FilledButton(
                            onPressed: onSwitchServer,
                            style: FilledButton.styleFrom(
                              backgroundColor: OmnimeColors.primaryBlue,
                              foregroundColor: Colors.white,
                              shape: const StadiumBorder(),
                            ),
                            child: Text(
                              secondaryLabel,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-stage lock scrim with tap-to-reveal unlock pill.
class PlayerScreenLockOverlay extends StatelessWidget {
  const PlayerScreenLockOverlay({
    super.key,
    required this.showPrompt,
    required this.onTapStage,
    required this.onUnlock,
  });

  final bool showPrompt;
  final VoidCallback onTapStage;
  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTapStage,
      child: Container(
        color: showPrompt
            ? Colors.black.withValues(alpha: 0.28)
            : Colors.transparent,
        alignment: Alignment.bottomCenter,
        padding: const EdgeInsets.only(bottom: 30),
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: showPrompt ? 1.0 : 0.0,
          child: IgnorePointer(
            ignoring: !showPrompt,
            child: GestureDetector(
              onTap: onUnlock,
              child: LiquidGlassSurface(
                borderRadius: BorderRadius.circular(9999),
                blurSigma: 5.5,
                refraction: 0.85,
                dispersion: 0.55,
                tintAlpha: 0.34,
                borderWidth: 1.25,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      LucideIcons.lock,
                      size: 14,
                      color: OmnimeColors.textPrimary,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Layar terkunci · Ketuk untuk membuka',
                      style: TextStyle(
                        color: OmnimeColors.textPrimary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Vertical brightness and volume indicator bars for landscape swipe gestures.
class PlayerGestureHudOverlay extends StatelessWidget {
  const PlayerGestureHudOverlay({
    super.key,
    required this.brightness,
    required this.volume,
    required this.showBrightness,
    required this.showVolume,
  });

  final double brightness;
  final double volume;
  final bool showBrightness;
  final bool showVolume;

  @override
  Widget build(BuildContext context) {
    final bPct = (brightness * 100).round().clamp(0, 100);
    final vPct = (volume * 100).round().clamp(0, 100);
    final visible = showBrightness || showVolume;

    final activeIcon = showBrightness && !showVolume
        ? LucideIcons.sun
        : (vPct == 0 ? LucideIcons.volume_x : LucideIcons.volume_2);
    final activeAccent = showBrightness && !showVolume
        ? OmnimeColors.warningAmber
        : OmnimeColors.accentBlue;
    final activeBannerText = showBrightness && showVolume
        ? 'Kecerahan $bPct% · Volume $vPct%'
        : showBrightness
            ? 'Kecerahan · $bPct%'
            : 'Volume · $vPct%';

    return IgnorePointer(
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: visible ? 1.0 : 0.0,
        child: Stack(
          children: [
            // Top center iOS 26 Liquid Glass banner pill with safe horizontal clearance
            // so it NEVER collides with the left Brightness or right Volume meter pills.
            Positioned(
              top: 18,
              left: 90,
              right: 90,
              child: Center(
                child: LiquidGlassSurface(
                  borderRadius: BorderRadius.circular(9999),
                  blurSigma: 5.5,
                  refraction: 0.85,
                  dispersion: 0.55,
                  tintAlpha: 0.36,
                  tintColor: const Color(0x880C101B),
                  borderWidth: 1.25,
                  showShadow: false,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(activeIcon, size: 14, color: activeAccent),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          activeBannerText,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: OmnimeColors.textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            fontFeatures: <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (showBrightness)
              Positioned(
                left: 20,
                top: 0,
                bottom: 0,
                child: Center(
                  child: _VerticalMeterPill(
                    icon: LucideIcons.sun,
                    value: brightness,
                    percentLabel: '$bPct%',
                    accentColor: OmnimeColors.warningAmber,
                  ),
                ),
              ),
            if (showVolume)
              Positioned(
                right: 20,
                top: 0,
                bottom: 0,
                child: Center(
                  child: _VerticalMeterPill(
                    icon: vPct == 0
                        ? LucideIcons.volume_x
                        : LucideIcons.volume_2,
                    value: volume,
                    percentLabel: '$vPct%',
                    accentColor: OmnimeColors.accentBlue,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _VerticalMeterPill extends StatelessWidget {
  const _VerticalMeterPill({
    required this.icon,
    required this.value,
    required this.percentLabel,
    required this.accentColor,
  });

  final IconData icon;
  final double value;
  final String percentLabel;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 54,
      child: LiquidGlassSurface(
        borderRadius: BorderRadius.circular(9999),
        blurSigma: 5.8,
        refraction: 0.85,
        dispersion: 0.55,
        tintAlpha: 0.38,
        tintColor: const Color(0x880B0F1A),
        borderWidth: 1.25,
        showShadow: false,
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: accentColor),
            const SizedBox(height: 10),
            SizedBox(
              width: 5,
              height: 88,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    Container(color: Colors.white.withValues(alpha: 0.18)),
                    FractionallySizedBox(
                      heightFactor: value.clamp(0.0, 1.0),
                      widthFactor: 1.0,
                      child: Container(
                        decoration: BoxDecoration(
                          color: accentColor,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 9),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                percentLabel,
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(
                  color: OmnimeColors.textPrimary,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  fontFeatures: <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Edge-anchored ripple arcs and chevron feedback pill for double-tap seeks.
class PlayerDoubleTapSeekOverlay extends StatefulWidget {
  const PlayerDoubleTapSeekOverlay({
    super.key,
    required this.isForward,
    required this.accumulatedSeconds,
    required this.visible,
    this.tapNonce = 0,
  });

  final bool isForward;
  final int accumulatedSeconds;
  final bool visible;
  final int tapNonce;

  @override
  State<PlayerDoubleTapSeekOverlay> createState() =>
      _PlayerDoubleTapSeekOverlayState();
}

class _PlayerDoubleTapSeekOverlayState extends State<PlayerDoubleTapSeekOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _arcController;

  @override
  void initState() {
    super.initState();
    _arcController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 580),
    );
    if (widget.visible && widget.accumulatedSeconds > 0) {
      _arcController.forward(from: 0.0);
    }
  }

  @override
  void didUpdateWidget(covariant PlayerDoubleTapSeekOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible &&
        widget.accumulatedSeconds > 0 &&
        (widget.tapNonce != oldWidget.tapNonce ||
            !oldWidget.visible ||
            widget.isForward != oldWidget.isForward)) {
      _arcController.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _arcController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isForward = widget.isForward;
    // Blue tint for forward skip, neutral silver for rewind.
    final arcColor =
        isForward ? OmnimeColors.primaryBlue : const Color(0xFF94A3B8);
    final chevronColor =
        isForward ? OmnimeColors.accentBlue : const Color(0xFFE2E8F0);
    final pillTint =
        isForward ? const Color(0xA60B1220) : const Color(0x9E141822);

    return IgnorePointer(
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        opacity: widget.visible && widget.accumulatedSeconds > 0 ? 1.0 : 0.0,
        child: AnimatedBuilder(
          animation: _arcController,
          builder: (context, _) {
            final t = _arcController.value;
            final glide = Curves.easeOutCubic.transform(t);
            final pillScale = 0.94 + (0.06 * glide);

            double chevronAlpha(int index) {
              final order = isForward ? index : (2 - index);
              final phase = ((t * 1.35) - (order * 0.18)).clamp(0.0, 1.0);
              if (phase <= 0.0) return 0.32;
              final wave = phase < 0.5 ? (phase * 2.0) : ((1.0 - phase) * 2.0);
              return (0.32 + wave * 0.68).clamp(0.32, 1.0);
            }

            return Stack(
              fit: StackFit.expand,
              children: [
                // Smooth progressive 3-stage edge waves (inner -> mid -> outer ripple)
                CustomPaint(
                  painter: _DoubleTapEdgeArcPainter(
                    isForward: isForward,
                    progress: t,
                    color: arcColor,
                    rimColor: chevronColor,
                  ),
                ),
                // Seek pill + caption positioned cleanly inside the active edge zone
                Align(
                  alignment: isForward
                      ? const Alignment(0.68, 0.0)
                      : const Alignment(-0.68, 0.0),
                  child: Transform.scale(
                    scale: pillScale,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        LiquidGlassSurface(
                          borderRadius: BorderRadius.circular(9999),
                          blurSigma: 5.5,
                          refraction: 0.85,
                          dispersion: 0.55,
                          tintAlpha: 0.48,
                          tintColor: pillTint,
                          borderWidth: 1.2,
                          showShadow: false,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 15,
                            vertical: 8,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: List<Widget>.generate(3, (i) {
                                  return Transform.translate(
                                    offset: Offset(
                                      (isForward ? 1 : -1) * (i - 1) * 0.5,
                                      0,
                                    ),
                                    child: Opacity(
                                      opacity: chevronAlpha(i),
                                      child: Icon(
                                        isForward
                                            ? LucideIcons.chevron_right
                                            : LucideIcons.chevron_left,
                                        size: 14,
                                        color: chevronColor,
                                      ),
                                    ),
                                  );
                                }),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '${isForward ? '+' : '-'}${widget.accumulatedSeconds}s',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  fontFeatures: <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          isForward
                              ? 'Ketuk 2× kanan · Lewati maju'
                              : 'Ketuk 2× kiri · Mundur',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.86),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            shadows: const <Shadow>[
                              Shadow(
                                color: Color(0xAA000000),
                                blurRadius: 6,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _DoubleTapEdgeArcPainter extends CustomPainter {
  const _DoubleTapEdgeArcPainter({
    required this.isForward,
    required this.progress,
    required this.color,
    required this.rimColor,
  });

  final bool isForward;
  final double progress;
  final Color color;
  final Color rimColor;

  @override
  void paint(Canvas canvas, Size size) {
    // Anchor off the right or left edge and emit 3 staggered progressive waves
    // rolling outward smoothly (inner bloom -> mid wave -> outer trailing ripple).
    final cx = isForward ? size.width * 1.06 : -size.width * 0.06;
    final cy = size.height * 0.5;
    final t = progress.clamp(0.0, 1.0);

    // Wave 1: Inner core wave (0.00 -> 0.52), rises smoothly and stays anchored
    final w1 = Curves.easeOutCubic.transform((t / 0.52).clamp(0.0, 1.0));
    if (w1 > 0.001) {
      final rx1 = size.width * (0.04 + 0.24 * w1);
      final ry1 = size.height * (0.24 + 0.28 * w1);
      final rect1 = Rect.fromCenter(
        center: Offset(cx, cy),
        width: rx1 * 2,
        height: ry1 * 2,
      );
      canvas.drawOval(
        rect1,
        Paint()
          ..color = color.withValues(alpha: 0.22 * w1)
          ..style = PaintingStyle.fill,
      );
      canvas.drawOval(
        rect1,
        Paint()
          ..color = rimColor.withValues(alpha: 0.36 * w1)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.15,
      );
    }

    // Wave 2: Middle rolling wave (0.12 -> 0.78), blooms outward behind Wave 1
    final raw2 = ((t - 0.12) / 0.66).clamp(0.0, 1.0);
    final w2 = Curves.easeOutCubic.transform(raw2);
    if (raw2 > 0.001) {
      final fade2 = raw2 < 0.7 ? 1.0 : (1.0 - ((raw2 - 0.7) / 0.3) * 0.35);
      final rx2 = size.width * (0.08 + 0.30 * w2);
      final ry2 = size.height * (0.30 + 0.38 * w2);
      final rect2 = Rect.fromCenter(
        center: Offset(cx, cy),
        width: rx2 * 2,
        height: ry2 * 2,
      );
      canvas.drawOval(
        rect2,
        Paint()
          ..color = color.withValues(alpha: 0.14 * w2 * fade2)
          ..style = PaintingStyle.fill,
      );
      canvas.drawOval(
        rect2,
        Paint()
          ..color = rimColor.withValues(alpha: 0.26 * w2 * fade2)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
    }

    // Wave 3: Outer feathering ripple (0.24 -> 1.00), expands and dissipates smoothly
    final raw3 = ((t - 0.24) / 0.76).clamp(0.0, 1.0);
    final w3 = Curves.easeOutCubic.transform(raw3);
    if (raw3 > 0.001) {
      final bell3 = raw3 < 0.35
          ? (raw3 / 0.35)
          : (1.0 - ((raw3 - 0.35) / 0.65)).clamp(0.0, 1.0);
      final rx3 = size.width * (0.14 + 0.35 * w3);
      final ry3 = size.height * (0.36 + 0.46 * w3);
      final rect3 = Rect.fromCenter(
        center: Offset(cx, cy),
        width: rx3 * 2,
        height: ry3 * 2,
      );
      canvas.drawOval(
        rect3,
        Paint()
          ..color = color.withValues(alpha: 0.09 * bell3)
          ..style = PaintingStyle.fill,
      );
      canvas.drawOval(
        rect3,
        Paint()
          ..color = rimColor.withValues(alpha: 0.24 * bell3)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.95,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DoubleTapEdgeArcPainter oldDelegate) =>
      oldDelegate.isForward != isForward ||
      oldDelegate.progress != progress ||
      oldDelegate.color != color;
}
