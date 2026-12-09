import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/omnime_colors.dart';
import '../../core/widgets/liquid_glass.dart';
import '../../core/widgets/omnime_artwork.dart';
import '../../core/widgets/omnime_icons.dart';
import '../../core/widgets/omnime_toast.dart';
import '../catalog/catalog_filter_screen.dart';
import '../detail/anime_detail_screen.dart';
import '../player/models/stream_models.dart';
import '../player/stream_player_screen.dart';
import '../settings/providers/settings_providers.dart';
import 'models/download_item.dart';
import 'providers/downloads_providers.dart';

/// Offline downloads manager with storage quota breakdown, live notification
/// preview shortcut, active queue controls, and ready-to-watch library.
class DownloadsScreen extends ConsumerStatefulWidget {
  const DownloadsScreen({super.key});

  @override
  ConsumerState<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends ConsumerState<DownloadsScreen> {
  void _openAnimeDetail(DownloadItem item) {
    if (item.animeId.trim().isEmpty) return;
    HapticFeedback.lightImpact();
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push('/anime/${Uri.encodeComponent(item.animeId)}');
    } else {
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AnimeDetailScreen(animeId: item.animeId),
        ),
      );
    }
  }

  void _playDownloadedEpisode(DownloadItem item) {
    if (item.animeId.trim().isEmpty) return;
    HapticFeedback.lightImpact();
    final args = StreamPlayerArgs(
      animeId: item.animeId,
      animeTitle: item.animeTitle,
      episodeNumber: item.episodeNumber,
      localFilePath: item.localFilePath,
    );
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push(
        '/watch/${Uri.encodeComponent(item.animeId)}?ep=${item.episodeNumber}',
        extra: args,
      );
    } else {
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => StreamPlayerScreen(args: args),
        ),
      );
    }
  }

  void _openCatalog() {
    HapticFeedback.lightImpact();
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push('/catalog');
    } else {
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const CatalogFilterScreen(),
        ),
      );
    }
  }

  void _confirmClearAll(int totalItems) {
    if (totalItems == 0) return;
    HapticFeedback.mediumImpact();
    showOmnimeGlassSheet<void>(
      context: context,
      builder: (sheetContext) {
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const OmnimeGlassSheetGrabber(),
              const SizedBox(height: 12),
              OmnimeGlassSheetHeader(
                title: 'Hapus Semua Unduhan?',
                subtitle: 'Antrean aktif & episode offline akan dibersihkan',
                onClose: () => Navigator.of(sheetContext).pop(),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.09),
                  ),
                ),
                child: Text(
                  'Tindakan ini akan membatalkan antrean unduhan berjalan dan menghapus $totalItems episode offline dari penyimpanan perangkat.',
                  style: const TextStyle(
                    color: Color(0xFFC5CDDC),
                    fontSize: 12.5,
                    height: 1.45,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: Colors.white.withValues(alpha: 0.06),
                          foregroundColor: OmnimeColors.textPrimary,
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.12),
                          ),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text(
                          'Batal',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: FilledButton(
                        onPressed: () async {
                          Navigator.of(sheetContext).pop();
                          await ref.read(downloadsProvider.notifier).clearAll();
                          if (mounted) {
                            showOmnimeToast(
                              context,
                              message: 'Semua unduhan berhasil dihapus',
                              icon: LucideIcons.check,
                              tone: OmnimeToastTone.success,
                            );
                          }
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFE5384E),
                          foregroundColor: Colors.white,
                          shape: const StadiumBorder(),
                        ),
                        child: const Text(
                          'Ya, Hapus Semua',
                          style: TextStyle(
                            fontSize: 14,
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
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.of(context).padding.top;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    final allItems = ref.watch(downloadsProvider);
    final wifiOnly = ref.watch(
      appSettingsProvider.select((s) => s.wifiOnlyDownload),
    );

    final queueItems = allItems
        .where((e) => e.status != DownloadStatus.completed)
        .toList(growable: false);
    final completedItems = allItems
        .where((e) => e.status == DownloadStatus.completed)
        .toList(growable: false);

    final activeDownloading = queueItems
        .where((e) => e.status == DownloadStatus.downloading)
        .toList(growable: false);
    final primaryActive =
        activeDownloading.isNotEmpty ? activeDownloading.first : null;

    final completedMb = completedItems.fold<double>(
      0.0,
      (sum, item) => sum + item.downloadedMb,
    );
    final queuedMb = queueItems.fold<double>(
      0.0,
      (sum, item) => sum + item.downloadedMb,
    );
    final totalUsedMb = completedMb + queuedMb;

    final completedFraction =
        (completedMb / DownloadsNotifier.storageQuotaMb).clamp(0.0, 1.0);
    final queuedFraction =
        (queuedMb / DownloadsNotifier.storageQuotaMb).clamp(0.0, 1.0 - completedFraction);

    final networkMetaLabel = primaryActive != null
        ? (wifiOnly ? 'Wi-Fi Aktif · 4.8 MB/s' : 'Aktif · 4.8 MB/s')
        : (wifiOnly ? 'Hanya Wi-Fi' : 'Wi-Fi & Seluler');

    return Scaffold(
      backgroundColor: OmnimeColors.obsidian,
      body: Stack(
        children: [
          CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            slivers: [
              // Clearance below the pinned top navigation bar
              SliverToBoxAdapter(
                child: SizedBox(height: topInset + 64),
              ),

              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    // Offline storage summary card
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: OmnimeColors.surfaceCard,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'PENYIMPANAN OFFLINE',
                                      style: TextStyle(
                                        color: OmnimeColors.textMuted,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 0.6,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${formatDownloadSizeMb(totalUsedMb)} terpakai',
                                      style: const TextStyle(
                                        color: OmnimeColors.textPrimary,
                                        fontSize: 20,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.3,
                                        height: 25 / 20,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'dari 6.0 GB · ${completedItems.length} episode siap · ${queueItems.length} antrean',
                                      style: const TextStyle(
                                        color: OmnimeColors.textMuted,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w400,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              GestureDetector(
                                onTap: allItems.isEmpty
                                    ? null
                                    : () => _confirmClearAll(allItems.length),
                                child: Container(
                                  height: 32,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1A1F2D),
                                    borderRadius: BorderRadius.circular(9999),
                                    border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: 0.094),
                                    ),
                                  ),
                                  child: Center(
                                    child: Text(
                                      'Hapus Semua',
                                      style: TextStyle(
                                        color: allItems.isEmpty
                                            ? OmnimeColors.textSubtle
                                            : OmnimeColors.dangerText,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),

                          // Dual-Segment Storage Bar (Offline Blue + Queue Accent Blue)
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final fullWidth = constraints.maxWidth;
                              final offlineW = completedFraction > 0
                                  ? (fullWidth * completedFraction)
                                      .clamp(22.0, fullWidth)
                                  : 0.0;
                              final queueW = queuedFraction > 0
                                  ? (fullWidth * queuedFraction)
                                      .clamp(14.0, fullWidth - offlineW)
                                  : 0.0;

                              return Container(
                                height: 8,
                                width: double.infinity,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1C202E),
                                  borderRadius: BorderRadius.circular(9999),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Row(
                                  children: [
                                    if (offlineW > 0)
                                      AnimatedContainer(
                                        duration:
                                            const Duration(milliseconds: 300),
                                        width: offlineW,
                                        height: 8,
                                        decoration: BoxDecoration(
                                          color: OmnimeColors.primaryBlue,
                                          borderRadius:
                                              BorderRadius.circular(9999),
                                        ),
                                      ),
                                    if (offlineW > 0 && queueW > 0)
                                      const SizedBox(width: 2),
                                    if (queueW > 0)
                                      AnimatedContainer(
                                        duration:
                                            const Duration(milliseconds: 300),
                                        width: queueW,
                                        height: 8,
                                        decoration: BoxDecoration(
                                          color: OmnimeColors.accentBlue,
                                          borderRadius:
                                              BorderRadius.circular(9999),
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 18),

                    if (allItems.isEmpty)
                      _DownloadsEmptyCard(onBrowseCatalog: _openCatalog)
                    else ...[
                      // 2. Section / Antrean Berjalan
                      if (queueItems.isNotEmpty) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'ANTREAN BERJALAN (${queueItems.length})',
                              style: const TextStyle(
                                color: OmnimeColors.textMuted,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.4,
                              ),
                            ),
                            Text(
                              networkMetaLabel,
                              style: const TextStyle(
                                color: OmnimeColors.accentBlue,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        for (int i = 0; i < queueItems.length; i++) ...[
                          _DownloadQueueCard(
                            item: queueItems[i],
                            onTap: () => _openAnimeDetail(queueItems[i]),
                            onTogglePause: () {
                              HapticFeedback.selectionClick();
                              ref
                                  .read(downloadsProvider.notifier)
                                  .togglePause(queueItems[i].id);
                            },
                            onCancel: () {
                              HapticFeedback.lightImpact();
                              ref
                                  .read(downloadsProvider.notifier)
                                  .removeItem(queueItems[i].id);
                              showOmnimeToast(
                                context,
                                message: 'Unduhan dibatalkan',
                                subtitle:
                                    '${queueItems[i].animeTitle} · Ep ${queueItems[i].episodeNumber}',
                                icon: LucideIcons.trash_2,
                                tone: OmnimeToastTone.info,
                              );
                            },
                          ),
                          if (i < queueItems.length - 1)
                            const SizedBox(height: 10),
                        ],
                        const SizedBox(height: 18),
                      ],

                      // 3. Section / Siap Tonton Offline
                      if (completedItems.isNotEmpty) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'SIAP TONTON OFFLINE (${completedItems.length})',
                              style: const TextStyle(
                                color: OmnimeColors.textMuted,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.4,
                              ),
                            ),
                            const Text(
                              'Bebas kuota saat diputar',
                              style: TextStyle(
                                color: OmnimeColors.successEmerald,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Container(
                          decoration: BoxDecoration(
                            color: OmnimeColors.surfaceCard,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          foregroundDecoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.08),
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: List<Widget>.generate(
                              completedItems.length,
                              (index) {
                                final item = completedItems[index];
                                return Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _OfflineEpisodeRow(
                                      item: item,
                                      onPlay: () =>
                                          _playDownloadedEpisode(item),
                                      onDelete: () {
                                        HapticFeedback.lightImpact();
                                        ref
                                            .read(downloadsProvider.notifier)
                                            .removeItem(item.id);
                                        showOmnimeToast(
                                          context,
                                          message: 'Episode offline dihapus',
                                          subtitle:
                                              '${item.animeTitle} · Ep ${item.episodeNumber}',
                                          icon: LucideIcons.trash_2,
                                          tone: OmnimeToastTone.info,
                                        );
                                      },
                                    ),
                                    if (index < completedItems.length - 1)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                        ),
                                        child: Container(
                                          height: 1,
                                          color: Colors.white
                                              .withValues(alpha: 0.06),
                                        ),
                                      ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ],

                    SizedBox(height: bottomInset + 36),
                  ]),
                ),
              ),
            ],
          ),

          // Top Header Scroll Fade
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: topInset + 62,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.76, 1.0],
                    colors: [
                      OmnimeColors.obsidian.withValues(alpha: 0.98),
                      OmnimeColors.obsidian.withValues(alpha: 0.92),
                      OmnimeColors.obsidian.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Pinned top navigation bar
          Positioned(
            top: topInset + 6,
            left: 0,
            right: 0,
            height: 44,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.lightImpact();
                      final router = GoRouter.maybeOf(context);
                      if (router != null && router.canPop()) {
                        router.pop();
                      } else {
                        Navigator.of(context).maybePop();
                      }
                    },
                    child: SizedBox(
                      width: 38,
                      height: 38,
                      child: LiquidGlassSurface(
                        borderRadius: BorderRadius.circular(9999),
                        showShadow: false,
                        blurSigma: 8,
                        tintAlpha: 0.28,
                        borderWidth: 1.1,
                        child: const Center(
                          child: Icon(
                            LucideIcons.chevron_left,
                            size: 19,
                            color: OmnimeColors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Text(
                    'Daftar Unduhan',
                    style: TextStyle(
                      color: OmnimeColors.textPrimary,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                      height: 28 / 22,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Active or paused download queue card with progress bar and quick controls.
class _DownloadQueueCard extends StatelessWidget {
  const _DownloadQueueCard({
    required this.item,
    required this.onTap,
    required this.onTogglePause,
    required this.onCancel,
  });

  final DownloadItem item;
  final VoidCallback onTap;
  final VoidCallback onTogglePause;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final isDownloading = item.status == DownloadStatus.downloading;
    final metaLine = isDownloading
        ? '${item.qualityLabel} · ${item.progressPercent}% · ${item.downloadedMb.round()} / ${item.totalMb.round()} MB'
        : '${item.qualityLabel} · Dijeda di ${item.progressPercent}% · ${item.downloadedMb.round()} / ${item.totalMb.round()} MB';
    final statusLine = isDownloading
        ? 'Mengunduh · ~${item.estimatedSecondsRemaining} detik lagi'
        : 'Ketuk lanjut untuk melanjutkan unduhan';

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: OmnimeColors.surfaceCard,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 52,
                  height: 68,
                  decoration: BoxDecoration(
                    color: OmnimeColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: OmnimeArtwork(
                    imageUrl: item.posterUrl,
                    assetPath: item.assetPoster,
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${item.animeTitle} · Episode ${item.episodeNumber}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: OmnimeColors.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        metaLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: OmnimeColors.textMuted,
                          fontSize: 11.5,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        statusLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isDownloading
                              ? OmnimeColors.accentBlue
                              : OmnimeColors.textMuted,
                          fontSize: 11.5,
                          fontWeight:
                              isDownloading ? FontWeight.w500 : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: onTogglePause,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: isDownloading
                          ? const Color(0xFF1A1F2D)
                          : OmnimeColors.primaryBlue,
                      shape: BoxShape.circle,
                      border: isDownloading
                          ? Border.all(
                              color: Colors.white.withValues(alpha: 0.094),
                            )
                          : null,
                    ),
                    child: Center(
                      child: isDownloading
                          ? const Icon(
                              LucideIcons.pause,
                              size: 13,
                              color: OmnimeColors.textPrimary,
                            )
                          : const OmnimePlayIcon(size: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: onCancel,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1A1F2D),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.094),
                      ),
                    ),
                    child: const Center(
                      child: Icon(
                        LucideIcons.x,
                        size: 13,
                        color: OmnimeColors.dangerText,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(9999),
              child: LinearProgressIndicator(
                value: item.progress,
                minHeight: 4,
                backgroundColor: Colors.white.withValues(alpha: 0.10),
                valueColor: AlwaysStoppedAnimation<Color>(
                  isDownloading
                      ? OmnimeColors.primaryBlue
                      : const Color(0xFF64748B),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Completed download row inside `Siap Tonton Offline`.
class _OfflineEpisodeRow extends StatelessWidget {
  const _OfflineEpisodeRow({
    required this.item,
    required this.onPlay,
    required this.onDelete,
  });

  final DownloadItem item;
  final VoidCallback onPlay;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onPlay,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 64,
              decoration: BoxDecoration(
                color: OmnimeColors.surfaceElevated,
                borderRadius: BorderRadius.circular(9),
              ),
              clipBehavior: Clip.antiAlias,
              child: OmnimeArtwork(
                imageUrl: item.posterUrl,
                assetPath: item.assetPoster,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${item.animeTitle} · Ep ${item.episodeNumber}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: OmnimeColors.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${item.qualityLabel} · ${formatDownloadSizeMb(item.totalMb)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: OmnimeColors.textMuted,
                      fontSize: 11.5,
                    ),
                  ),
                  const SizedBox(height: 2),
                  const Row(
                    children: [
                      SizedBox(
                        width: 6,
                        height: 6,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: OmnimeColors.successEmerald,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      SizedBox(width: 5),
                      Text(
                        'Siap Offline',
                        style: TextStyle(
                          color: OmnimeColors.successEmerald,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 28,
              child: FilledButton.icon(
                onPressed: onPlay,
                style: FilledButton.styleFrom(
                  backgroundColor: OmnimeColors.primaryBlue,
                  foregroundColor: OmnimeColors.textPrimary,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const OmnimePlayIcon(size: 8),
                label: const Text(
                  'Putar',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: onDelete,
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: const Color(0xFF1A1F2D),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.094),
                  ),
                ),
                child: const Center(
                  child: Icon(
                    LucideIcons.trash_2,
                    size: 13,
                    color: OmnimeColors.dangerText,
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

class _DownloadsEmptyCard extends StatelessWidget {
  const _DownloadsEmptyCard({required this.onBrowseCatalog});

  final VoidCallback onBrowseCatalog;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
      decoration: BoxDecoration(
        color: OmnimeColors.surfaceCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.08),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: OmnimeColors.surfaceElevated,
              shape: BoxShape.circle,
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: const Icon(
              LucideIcons.download,
              size: 22,
              color: OmnimeColors.accentBlue,
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Belum Ada Episode Diunduh',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: OmnimeColors.textPrimary,
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Ketuk tombol unduh di halaman detail anime untuk menambahkan episode ke antrean dan menontonnya secara offline.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: OmnimeColors.textMuted,
              fontSize: 12.5,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: onBrowseCatalog,
            style: FilledButton.styleFrom(
              backgroundColor: OmnimeColors.primaryBlue,
              foregroundColor: Colors.white,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(
                horizontal: 22,
                vertical: 11,
              ),
            ),
            child: const Text(
              'Jelajahi Katalog',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
