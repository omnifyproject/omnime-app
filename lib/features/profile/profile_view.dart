import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/data/supabase_watch_store.dart';
import '../../core/models/anime_models.dart';
import '../../core/models/user_profile_models.dart';
import '../../core/services/app_update_service.dart';
import '../../core/theme/omnime_colors.dart';
import '../../core/widgets/app_update_sheet.dart';
import '../../core/widgets/liquid_glass.dart';
import '../../core/widgets/omnime_artwork.dart';
import '../../core/widgets/omnime_icons.dart';
import '../../core/widgets/omnime_refresh_pill.dart';
import '../../core/widgets/omnime_shimmer.dart';
import '../../core/widgets/omnime_toast.dart';
import '../detail/anime_detail_screen.dart';
import '../downloads/downloads_screen.dart';
import '../player/stream_player_screen.dart';
import '../settings/app_settings_screen.dart';
import '../settings/providers/settings_providers.dart';
import 'providers/profile_providers.dart';
import 'services/watch_stats_service.dart';

part 'widgets/profile_cards.dart';

enum _ProfileFilter { all, saved, history }

enum _SavedSortMode { newest, titleAsc, ratingDesc }

/// User profile screen backed by Firebase Auth and Cloud Firestore streams.
class ProfileView extends ConsumerStatefulWidget {
  const ProfileView({
    super.key,
    required this.onRequestLogout,
  });

  final VoidCallback onRequestLogout;

  @override
  ConsumerState<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends ConsumerState<ProfileView> {
  static const double _refreshTriggerOffset = 68.0;
  static const int _historyPageSize = 25;
  int _historyLimit = _historyPageSize;

  final ValueNotifier<double> _pullOffset = ValueNotifier<double>(0.0);
  _ProfileFilter _filter = _ProfileFilter.all;
  _SavedSortMode _sortMode = _SavedSortMode.newest;
  bool _manualRefreshing = false;
  bool _loadingReleaseNotes = false;
  bool _isPointerDown = false;
  bool _armedToRefresh = false;

  Future<void> _handleManualCloudSync() async {
    HapticFeedback.lightImpact();
    final result = await ref.read(cloudSyncProvider.notifier).syncNow();
    if (!mounted) return;
    if (result.offline) {
      showOmnimeToast(
        context,
        message: 'Kamu sedang offline',
        subtitle: 'Data akan tersinkron saat koneksi kembali.',
        icon: LucideIcons.wifi_off,
        tone: OmnimeToastTone.warning,
      );
    } else if (result.ok) {
      showOmnimeToast(
        context,
        message: 'Riwayat & bookmark tersinkron ke Cloud',
        icon: LucideIcons.cloud_check,
        tone: OmnimeToastTone.success,
      );
    } else if (result.pendingCount > 0) {
      showOmnimeToast(
        context,
        message: '${result.pendingCount} data menunggu sinkronisasi',
        subtitle: 'Coba lagi beberapa saat.',
        icon: LucideIcons.cloud_upload,
        tone: OmnimeToastTone.warning,
      );
    } else {
      showOmnimeToast(
        context,
        message: 'Gagal menyinkronkan data',
        subtitle: 'Periksa koneksi internet lalu coba lagi.',
        icon: LucideIcons.circle_alert,
        tone: OmnimeToastTone.error,
      );
    }
  }

  Future<void> _openReleaseNotes() async {
    if (_loadingReleaseNotes) return;
    HapticFeedback.lightImpact();
    setState(() => _loadingReleaseNotes = true);
    try {
      final result = await AppUpdateService.fetchCurrentReleaseNotes();
      if (!mounted) return;
      await showReleaseNotesSheet(
        context,
        version: result.version,
        notes: result.notes,
        fromCache: result.fromCache,
      );
    } finally {
      if (mounted) {
        setState(() => _loadingReleaseNotes = false);
      }
    }
  }

  @override
  void dispose() {
    _pullOffset.dispose();
    super.dispose();
  }

  bool _handleScrollNotification(ScrollNotification notification, int titles) {
    if (_manualRefreshing || notification.depth != 0) return false;
    final pixels = notification.metrics.pixels;

    if (notification is ScrollUpdateNotification) {
      if (_filter == _ProfileFilter.history &&
          _historyLimit < titles &&
          notification.metrics.extentAfter < 300) {
        setState(() => _historyLimit += _historyPageSize);
      }
      final overscroll = pixels < 0 ? (-pixels).clamp(0.0, 140.0) : 0.0;
      if (overscroll != _pullOffset.value) {
        _pullOffset.value = overscroll;
      }
      if (_isPointerDown) {
        if (overscroll >= _refreshTriggerOffset && !_armedToRefresh) {
          _armedToRefresh = true;
          HapticFeedback.mediumImpact();
        } else if (overscroll < _refreshTriggerOffset * 0.72) {
          _armedToRefresh = false;
        }
      }
    } else if (notification is ScrollEndNotification) {
      if (!_isPointerDown && !_manualRefreshing) {
        _pullOffset.value = 0.0;
      }
    }
    return false;
  }

  void _handlePointerUpOrCancel() {
    _isPointerDown = false;
    final shouldRefresh = _armedToRefresh && !_manualRefreshing;
    _armedToRefresh = false;
    if (shouldRefresh) {
      _refreshProfile();
    }
  }

  Future<void> _refreshProfile() async {
    if (_manualRefreshing) return;
    setState(() => _manualRefreshing = true);
    _pullOffset.value = 0.0;

    final user = ref.read(profileUserProvider);
    try {
      await Future.wait<void>([
        if (user != null) ...[
          user.reload().timeout(const Duration(seconds: 2)).catchError((_) {}),
          ref
              .read(userProfileRepositoryProvider)
              .ensureUserDocument(user)
              .timeout(const Duration(seconds: 2))
              .catchError((_) {}),
          ref.read(userProfileRepositoryProvider).refreshWatchData(user.uid),
        ],
        Future<void>.delayed(const Duration(milliseconds: 650)),
      ]);
    } catch (_) {
      if (mounted && ref.read(profileUserProvider)?.uid == user?.uid) {
        _showInfoToast('Gagal menyegarkan data tontonan. Coba lagi.');
      }
    } finally {
      if (mounted) {
        setState(() => _manualRefreshing = false);
      }
    }
  }

  void _cycleSortMode() {
    HapticFeedback.selectionClick();
    setState(() {
      _sortMode = switch (_sortMode) {
        _SavedSortMode.newest => _SavedSortMode.titleAsc,
        _SavedSortMode.titleAsc => _SavedSortMode.ratingDesc,
        _SavedSortMode.ratingDesc => _SavedSortMode.newest,
      };
    });
    final label = switch (_sortMode) {
      _SavedSortMode.newest => 'Diurutkan: Terbaru disimpan',
      _SavedSortMode.titleAsc => 'Diurutkan: Judul A-Z',
      _SavedSortMode.ratingDesc => 'Diurutkan: Rating tertinggi',
    };
    showOmnimeToast(
      context,
      message: label,
      icon: LucideIcons.arrow_up_down,
      tone: OmnimeToastTone.info,
      duration: const Duration(milliseconds: 1700),
    );
  }

  List<SavedAnimeEntry> _sortSaved(List<SavedAnimeEntry> input) {
    final copy = List<SavedAnimeEntry>.from(input);
    switch (_sortMode) {
      case _SavedSortMode.newest:
        copy.sort((a, b) => b.savedAt.compareTo(a.savedAt));
      case _SavedSortMode.titleAsc:
        copy.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
      case _SavedSortMode.ratingDesc:
        copy.sort((a, b) {
          final rb = double.tryParse(b.displayRating) ?? 0.0;
          final ra = double.tryParse(a.displayRating) ?? 0.0;
          return rb.compareTo(ra);
        });
    }
    return copy;
  }

  void _showInfoToast(String message) {
    showOmnimeToast(
      context,
      message: message,
      tone: OmnimeToastTone.info,
    );
  }

  void _openAnimeDetail(String animeId, {AnimeItem? seedItem}) {
    if (animeId.trim().isEmpty) return;
    HapticFeedback.lightImpact();
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push('/anime/${Uri.encodeComponent(animeId)}', extra: seedItem);
    } else {
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AnimeDetailScreen(
            animeId: animeId,
            seedItem: seedItem,
          ),
        ),
      );
    }
  }

  Future<void> _confirmClearHistory(String uid) async {
    HapticFeedback.lightImpact();
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (dialogContext) {
        return Dialog(
          backgroundColor: OmnimeColors.surfaceCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: const BorderSide(color: OmnimeColors.borderMedium),
          ),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Hapus Riwayat Tontonan?',
                  style: TextStyle(
                    color: OmnimeColors.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Daftar Lanjutkan Menonton dan Riwayat Terakhir di akunmu akan dikosongkan.',
                  style: TextStyle(
                    color: OmnimeColors.textSecondary,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(dialogContext).pop(false),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: OmnimeColors.textPrimary,
                          side: const BorderSide(
                            color: OmnimeColors.borderMedium,
                          ),
                          minimumSize: const Size.fromHeight(44),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text('Batal'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () => Navigator.of(dialogContext).pop(true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: OmnimeColors.errorCrimson,
                          foregroundColor: Colors.white,
                          minimumSize: const Size.fromHeight(44),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text('Hapus'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );

    if (confirmed != true) return;
    try {
      await ref.read(userProfileRepositoryProvider).clearWatchHistory(uid);
      if (mounted) _showInfoToast('Riwayat tontonan berhasil dihapus.');
    } catch (_) {
      if (mounted) {
        _showInfoToast('Gagal menghapus riwayat. Periksa koneksi internetmu.');
      }
    }
  }

  AnimeItem _savedEntryToAnimeItem(SavedAnimeEntry entry) {
    return AnimeItem(
      id: entry.id,
      title: entry.title,
      posterUrl: entry.posterUrl,
      rating: entry.rating,
      type: entry.type,
      status: entry.status,
      genres: entry.genres,
      views: entry.views,
      currentEpisode: entry.currentEpisode,
    );
  }

  Future<void> _showSavedItemActions(
    String uid,
    SavedAnimeEntry item,
  ) async {
    HapticFeedback.lightImpact();
    await showOmnimeGlassSheet<void>(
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
                title: item.title,
                subtitle: '${item.metaLine} · ★ ${item.displayRating}',
                onClose: () => Navigator.of(sheetContext).pop(),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.of(sheetContext).pop();
                    final continueItems =
                        ref.read(continueWatchingProvider).valueOrNull ??
                            const <WatchProgressEntry>[];
                    openAnimePlayback(
                      context,
                      _savedEntryToAnimeItem(item),
                      continueList: continueItems,
                    );
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: OmnimeColors.primaryBlue,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                  icon: const OmnimePlayIcon(size: 13),
                  label: const Text(
                    'Tonton Sekarang',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    Navigator.of(sheetContext).pop();
                    try {
                      await ref
                          .read(userProfileRepositoryProvider)
                          .removeSavedAnime(uid, item.id);
                      if (mounted) {
                        _showInfoToast(
                          '${item.title} dihapus dari Tersimpan.',
                        );
                      }
                    } catch (_) {
                      if (mounted) {
                        _showInfoToast('Gagal memperbarui daftar tersimpan.');
                      }
                    }
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: OmnimeColors.dangerText,
                    side: BorderSide(
                      color: OmnimeColors.dangerText.withValues(alpha: 0.32),
                    ),
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(LucideIcons.bookmark_minus, size: 16),
                  label: const Text(
                    'Hapus dari Tersimpan',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  List<T> _watchRows<T>(AsyncValue<List<T>> state, String? uid) {
    final error = state.asError?.error;
    if (error is WatchSyncException<T> && error.uid == uid) {
      return error.cached ?? const [];
    }
    return state.valueOrNull ?? const [];
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(profileUserProvider);
    // Riverpod retains the previous account's values while new streams load.
    final profile =
        ref.watch(userProfileStatsProvider).unwrapPrevious().valueOrNull;
    final stats = profile?.uid == user?.uid ? profile : null;
    final savedSync = ref.watch(savedAnimeProvider).unwrapPrevious();
    final progressSync = ref.watch(continueWatchingProvider).unwrapPrevious();
    final historySync = ref.watch(watchHistoryProvider).unwrapPrevious();
    final cloudSync = ref.watch(cloudSyncProvider);
    final appVersion = ref.watch(appVersionProvider).maybeWhen(
          data: (v) => v == '-' ? '' : 'v$v',
          orElse: () => '',
        );
    final historyFailed = progressSync.hasError || historySync.hasError;
    final rawSaved = _watchRows(savedSync, user?.uid);
    final continueItems = _watchRows(progressSync, user?.uid);
    final historyItems = _watchRows(historySync, user?.uid);
    final localGenreCounts = user == null
        ? const <String, int>{}
        : ref.watch(localGenreCountsProvider(user.uid)).valueOrNull ??
            const <String, int>{};

    final savedItems = _sortSaved(rawSaved);
    final bottomInset = MediaQuery.of(context).padding.bottom + 108;

    final displayName = (user?.displayName?.trim().isNotEmpty == true)
        ? user!.displayName!.trim()
        : (stats?.displayName.isNotEmpty == true
            ? stats!.displayName
            : 'Pengguna Omnime');
    final email = (user?.email?.trim().isNotEmpty == true)
        ? user!.email!.trim()
        : (stats?.email.isNotEmpty == true
            ? stats!.email
            : 'Masuk dengan Akun Google');
    final photoUrl = normalizeGooglePhotoUrl(user?.photoURL ?? stats?.photoUrl);
    final initials = _buildInitials(displayName);

    final savedCount = savedItems.length;
    final watchedAnimeIds = <String>{
      for (final h in historyItems)
        if (h.animeId.trim().isNotEmpty) h.animeId.trim(),
      for (final c in continueItems)
        if (c.animeId.trim().isNotEmpty && c.positionSeconds >= 5)
          c.animeId.trim(),
    };
    final completedEpisodesCount = historyItems.map((e) => e.id).toSet().length;
    final watchedCount = math.max(
      stats?.watchedCount ?? 0,
      math.max(completedEpisodesCount, watchedAnimeIds.length),
    );
    final historyMinutes = historyItems.fold<int>(
      0,
      (sum, h) => sum + (h.watchedMinutes > 0 ? h.watchedMinutes : 0),
    );
    final continueMinutes = continueItems.fold<int>(
      0,
      (sum, c) =>
          sum +
          (c.positionSeconds >= 30
              ? (c.positionSeconds / 60).round().clamp(1, 180)
              : 0),
    );
    final effectiveTotalMinutes = math.max(
      stats?.totalWatchMinutes ?? 0,
      historyMinutes + continueMinutes,
    );
    final totalWatchLabel =
        UserProfileStats.formatWatchMinutes(effectiveTotalMinutes);
    final favoriteGenre = WatchStatsService.computeFavoriteGenre(
      firestoreGenreCounts: stats?.genreCounts ?? const <String, int>{},
      firestoreFavoriteGenre: stats?.favoriteGenre,
      localGenreCounts: localGenreCounts,
      savedItems: rawSaved,
      historyItems: historyItems,
      continueItems: continueItems,
    );
    final hasAnyWatchSummary = completedEpisodesCount > 0 ||
        effectiveTotalMinutes > 0 ||
        favoriteGenre != 'Belum ada';

    final showSaved =
        _filter == _ProfileFilter.all || _filter == _ProfileFilter.saved;
    final showHistory =
        _filter == _ProfileFilter.all || _filter == _ProfileFilter.history;
    final showAccountSession = _filter == _ProfileFilter.all;

    final unifiedHistory = _buildUnifiedWatchHistory(
      continueItems: continueItems,
      historyItems: historyItems,
    );
    final displayedHistory = unifiedHistory
        .take(_filter == _ProfileFilter.all ? 4 : _historyLimit)
        .toList(growable: false);
    final hasMoreHistoryInAllTab =
        _filter == _ProfileFilter.all && unifiedHistory.length > 4;

    final Widget body = _manualRefreshing
        ? OmnimeProfileSkeleton(
            key: const ValueKey<String>('profile_skeleton_refresh'),
            bottomInset: bottomInset,
          )
        : SafeArea(
            key: const ValueKey<String>('profile_content_loaded'),
            bottom: false,
            child: Listener(
              onPointerDown: (_) => _isPointerDown = true,
              onPointerUp: (_) => _handlePointerUpOrCancel(),
              onPointerCancel: (_) => _handlePointerUpOrCancel(),
              child: NotificationListener<ScrollNotification>(
                onNotification: (event) =>
                    _handleScrollNotification(event, unifiedHistory.length),
                child: ListView(
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  padding: EdgeInsets.fromLTRB(0, 14, 0, bottomInset),
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Profile',
                                  style: TextStyle(
                                    color: OmnimeColors.textPrimary,
                                    fontSize: 26,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.5,
                                    height: 1.2,
                                  ),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Akun, koleksi & riwayat tontonan',
                                  style: TextStyle(
                                    color: OmnimeColors.textMuted,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w400,
                                    height: 1.35,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          GestureDetector(
                            onTap: () {
                              HapticFeedback.lightImpact();
                              final router = GoRouter.maybeOf(context);
                              if (router != null) {
                                router.push('/settings');
                              } else {
                                Navigator.of(context).push<void>(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const AppSettingsScreen(),
                                  ),
                                );
                              }
                            },
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: OmnimeColors.surfaceCard,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.08),
                                ),
                              ),
                              child: const Icon(
                                LucideIcons.settings,
                                size: 18,
                                color: OmnimeColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Container(
                        decoration: BoxDecoration(
                          color: OmnimeColors.surfaceCard,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.07),
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(17, 17, 17, 14),
                              child: Row(
                                children: [
                                  _GoogleAvatarCircle(
                                    photoUrl: photoUrl,
                                    initials: initials,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          displayName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: OmnimeColors.textPrimary,
                                            fontSize: 16.5,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: -0.2,
                                            height: 1.2,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          email,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: OmnimeColors.textMuted,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w400,
                                          ),
                                        ),
                                        const SizedBox(height: 7),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 9,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: OmnimeColors.surfaceElevated,
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            border: Border.all(
                                              color: Colors.white
                                                  .withValues(alpha: 0.08),
                                            ),
                                          ),
                                          child: const Text(
                                            'Akun Google',
                                            style: TextStyle(
                                              color: OmnimeColors.textSecondary,
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w600,
                                              height: 1.15,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  GestureDetector(
                                    onTap: widget.onRequestLogout,
                                    child: Container(
                                      height: 34,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF22293D),
                                        borderRadius:
                                            BorderRadius.circular(9999),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            LucideIcons.log_out,
                                            size: 13.5,
                                            color: OmnimeColors.dangerText,
                                          ),
                                          SizedBox(width: 6),
                                          Text(
                                            'Keluar',
                                            style: TextStyle(
                                              color: OmnimeColors.dangerText,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              height: 1,
                              color: Colors.white.withValues(alpha: 0.08),
                            ),
                            _CloudSyncStrip(
                              sync: cloudSync,
                              hasStreamError: historyFailed || savedSync.hasError,
                              onSyncTap: _handleManualCloudSync,
                            ),
                            Container(
                              height: 1,
                              color: Colors.white.withValues(alpha: 0.08),
                            ),
                            IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: _ProfileStatCell(
                                      value: '$savedCount',
                                      label: 'Tersimpan',
                                    ),
                                  ),
                                  const _VerticalStatDivider(),
                                  Expanded(
                                    child: _ProfileStatCell(
                                      value: '$watchedCount',
                                      label: 'Ditonton',
                                    ),
                                  ),
                                  const _VerticalStatDivider(),
                                  Expanded(
                                    child: _ProfileStatCell(
                                      value: totalWatchLabel,
                                      label: 'Total Nonton',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (hasAnyWatchSummary) ...[
                              Container(
                                height: 1,
                                color: Colors.white.withValues(alpha: 0.08),
                              ),
                              IntrinsicHeight(
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      child: _ProfileStatCell(
                                        value: '$completedEpisodesCount',
                                        label: 'Ep Selesai',
                                      ),
                                    ),
                                    const _VerticalStatDivider(),
                                    Expanded(
                                      child: _ProfileStatCell(
                                        value: favoriteGenre,
                                        label: 'Genre Favorit',
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: _ProfileSegmentedControl(
                        selected: _filter,
                        savedCount: savedCount,
                        onChanged: (next) {
                          HapticFeedback.selectionClick();
                          setState(() {
                            _filter = next;
                            _historyLimit = _historyPageSize;
                          });
                        },
                      ),
                    ),
                    const SizedBox(height: 22),
                    if (showHistory) ...[
                      _ProfileSectionHeader(
                        title: 'Riwayat Tontonan',
                        subtitle: historyFailed
                            ? 'Sinkronisasi gagal. Tarik untuk mencoba lagi.'
                            : 'Terakhir ditonton & progres episode',
                        actionLabel: unifiedHistory.isNotEmpty
                            ? 'Hapus riwayat'
                            : null,
                        onAction: user != null
                            ? () => _confirmClearHistory(user.uid)
                            : null,
                      ),
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: unifiedHistory.isNotEmpty
                            ? Container(
                                decoration: BoxDecoration(
                                  color: OmnimeColors.surfaceCard,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color:
                                        Colors.white.withValues(alpha: 0.07),
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Column(
                                  children: [
                                    ...List<Widget>.generate(
                                      displayedHistory.length,
                                      (i) {
                                        final item = displayedHistory[i];
                                        return Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            _UnifiedHistoryRow(
                                              item: item,
                                              onTap: () {
                                                final prog = item.progressEntry;
                                                if (prog != null) {
                                                  openWatchEntry(context, prog);
                                                  return;
                                                }
                                                final hist = item.historyEntry;
                                                if (hist != null) {
                                                  _openAnimeDetail(
                                                    hist.animeId,
                                                    seedItem: AnimeItem(
                                                      id: hist.animeId,
                                                      title: hist.title,
                                                      posterUrl: hist.posterUrl,
                                                      currentEpisode:
                                                          hist.episodeNumber,
                                                    ),
                                                  );
                                                }
                                              },
                                            ),
                                            if (i <
                                                    displayedHistory.length -
                                                        1 ||
                                                hasMoreHistoryInAllTab)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  left: 74,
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
                                    if (hasMoreHistoryInAllTab)
                                      InkWell(
                                        onTap: () {
                                          HapticFeedback.selectionClick();
                                          setState(
                                            () => _filter =
                                                _ProfileFilter.history,
                                          );
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 16,
                                            vertical: 13,
                                          ),
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  'Lihat semua riwayat (${unifiedHistory.length})',
                                                  textAlign: TextAlign.center,
                                                  style: const TextStyle(
                                                    color: OmnimeColors.accentBlue,
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              const Text(
                                                '›',
                                                style: TextStyle(
                                                  color:
                                                      OmnimeColors.accentBlue,
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              )
                            : _ProfileEmptyCard(
                                icon: LucideIcons.history,
                                title: historyFailed
                                    ? 'Riwayat belum bisa dimuat'
                                    : 'Belum ada riwayat tontonan',
                                subtitle: historyFailed
                                    ? 'Periksa koneksi lalu tarik untuk mencoba lagi.'
                                    : 'Episode yang kamu tonton akan otomatis tercatat di sini.',
                              ),
                      ),
                      const SizedBox(height: 24),
                    ],
                    if (showSaved) ...[
                      _ProfileSectionHeader(
                        title: 'Daftar Tersimpan',
                        subtitle: savedSync.hasError
                            ? 'Sinkronisasi gagal. Tarik untuk mencoba lagi.'
                            : '$savedCount judul ditandai · Sub Indo',
                        actionLabel: savedItems.isNotEmpty ? 'Urutkan' : null,
                        actionIcon: LucideIcons.arrow_up_down,
                        onAction: _cycleSortMode,
                      ),
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: savedItems.isNotEmpty
                            ? Container(
                                decoration: BoxDecoration(
                                  color: OmnimeColors.surfaceCard,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color:
                                        Colors.white.withValues(alpha: 0.07),
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Column(
                                  children: List<Widget>.generate(
                                    savedItems.length,
                                    (i) {
                                      final item = savedItems[i];
                                      return Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _SavedAnimeRow(
                                            entry: item,
                                            showPrimaryWatchButton: i == 0,
                                            onTap: () => _openAnimeDetail(
                                              item.id,
                                              seedItem:
                                                  _savedEntryToAnimeItem(item),
                                            ),
                                            onLongPress: user != null
                                                ? () => _showSavedItemActions(
                                                      user.uid,
                                                      item,
                                                    )
                                                : null,
                                            onTapWatch: () => openAnimePlayback(
                                              context,
                                              _savedEntryToAnimeItem(item),
                                              continueList: continueItems,
                                            ),
                                          ),
                                          if (i < savedItems.length - 1)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                left: 80,
                                              ),
                                              child: Container(
                                                height: 1,
                                                color: Colors.white
                                                    .withValues(alpha: 0.07),
                                              ),
                                            ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              )
                            : _ProfileEmptyCard(
                                icon: LucideIcons.bookmark,
                                title: savedSync.hasError
                                    ? 'Daftar tersimpan belum bisa dimuat'
                                    : 'Daftar tersimpan masih kosong',
                                subtitle: savedSync.hasError
                                    ? 'Periksa koneksi lalu tarik untuk mencoba lagi.'
                                    : 'Ketuk tombol Simpan pada anime di Beranda agar muncul di sini.',
                              ),
                      ),
                      const SizedBox(height: 24),
                    ],
                    if (showAccountSession)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'AKUN & SESI',
                              style: TextStyle(
                                color: OmnimeColors.textMuted,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.7,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Container(
                              decoration: BoxDecoration(
                                color: OmnimeColors.surfaceCard,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.07),
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Column(
                                children: [
                                  InkWell(
                                    onTap: () {
                                      HapticFeedback.lightImpact();
                                      final router = GoRouter.maybeOf(context);
                                      if (router != null) {
                                        router.push('/downloads');
                                      } else {
                                        Navigator.of(context).push<void>(
                                          MaterialPageRoute<void>(
                                            builder: (_) =>
                                                const DownloadsScreen(),
                                          ),
                                        );
                                      }
                                    },
                                    child: const _ProfileActionRow(
                                      title: 'Daftar Unduhan Offline',
                                      subtitle:
                                          'Kelola episode siap tonton offline',
                                      actionText: 'Buka ›',
                                      actionColor: OmnimeColors.accentBlue,
                                    ),
                                  ),
                                  const _RowHairline(),
                                  InkWell(
                                    onTap: _openReleaseNotes,
                                    child: _ProfileActionRow(
                                      title: 'Catatan Rilis',
                                      subtitle: _loadingReleaseNotes
                                          ? 'Memuat catatan rilis...'
                                          : 'Lihat perubahan di versi ini',
                                      actionText: appVersion.isNotEmpty
                                          ? '$appVersion ›'
                                          : 'Baca ›',
                                      actionColor: OmnimeColors.accentBlue,
                                    ),
                                  ),
                                  const _RowHairline(),
                                  InkWell(
                                    onTap: () {
                                      HapticFeedback.lightImpact();
                                      final router = GoRouter.maybeOf(context);
                                      if (router != null) {
                                        router.push('/settings');
                                      } else {
                                        Navigator.of(context).push<void>(
                                          MaterialPageRoute<void>(
                                            builder: (_) =>
                                                const AppSettingsScreen(),
                                          ),
                                        );
                                      }
                                    },
                                    child: const _ProfileActionRow(
                                      title: 'Pengaturan & Preferensi',
                                      subtitle:
                                          'Atur kualitas stream, cache & syarat',
                                      actionText: 'Buka ›',
                                      actionColor: OmnimeColors.accentBlue,
                                    ),
                                  ),
                                  const _RowHairline(),
                                  InkWell(
                                    onTap: widget.onRequestLogout,
                                    child: _ProfileActionRow(
                                      title: 'Keluar dari Akun',
                                      titleColor: OmnimeColors.dangerText,
                                      subtitle: 'Akun Google ($email)',
                                      actionText: 'Keluar ›',
                                      actionColor: OmnimeColors.dangerText,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );

    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedSwitcher(
          key: ValueKey(user?.uid),
          duration: const Duration(milliseconds: 420),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: body,
        ),
        OmnimeRefreshGlassPill(
          pullOffsetListenable: _pullOffset,
          triggerOffset: _refreshTriggerOffset,
          isRefreshing: _manualRefreshing,
        ),
      ],
    );
  }

  // Normalize title variants (e.g. "(CN)", "the", punctuation) so renamed slugs stay deduplicated.
  static String _normalizeHistoryKey(String title, String animeId) {
    final cleaned = title
        .toLowerCase()
        .replaceAll(RegExp(r'\((cn|jp|kr|sub indo|dub|id)\)'), ' ')
        .replaceAll(RegExp(r'\bthe\b'), ' ')
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
    if (cleaned.length >= 4) return cleaned;
    return animeId.trim().toLowerCase();
  }

  static List<_UnifiedHistoryItem> _buildUnifiedWatchHistory({
    required List<WatchProgressEntry> continueItems,
    required List<WatchHistoryEntry> historyItems,
  }) {
    final byAnime = <String, _UnifiedHistoryItem>{};

    for (final c in continueItems) {
      final key = _normalizeHistoryKey(c.title, c.animeId);
      final candidate = _UnifiedHistoryItem.fromProgress(c);
      final prev = byAnime[key];
      if (prev == null || candidate.timestamp.isAfter(prev.timestamp)) {
        byAnime[key] = candidate;
      }
    }

    for (final h in historyItems) {
      final key = _normalizeHistoryKey(h.title, h.animeId);
      final prev = byAnime[key];
      if (prev != null) {
        if (!h.watchedAt.isAfter(prev.timestamp)) continue;
        final progress = prev.progressEntry;
        if (progress != null &&
            progress.episodeNumber > h.episodeNumber &&
            progress.positionSeconds > 0 &&
            progress.durationSeconds > 0 &&
            !prev.isCompleted) {
          continue;
        }
      }
      byAnime[key] = _UnifiedHistoryItem.fromHistory(h);
    }

    final merged = byAnime.values.toList(growable: false)
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return merged;
  }

  static String _buildInitials(String name) {
    final parts =
        name.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    if (parts.isEmpty) return 'O';
    if (parts.length == 1) return parts[0][0].toUpperCase();
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }
}

class _CloudSyncStrip extends StatelessWidget {
  const _CloudSyncStrip({
    required this.sync,
    required this.hasStreamError,
    required this.onSyncTap,
  });

  final CloudSyncState sync;
  final bool hasStreamError;
  final VoidCallback onSyncTap;

  @override
  Widget build(BuildContext context) {
    final effectivePhase = (sync.phase == CloudSyncPhase.idle && hasStreamError)
        ? CloudSyncPhase.error
        : sync.phase;
    final (Color dotColor, String label) = switch (effectivePhase) {
      CloudSyncPhase.syncing => (OmnimeColors.accentBlue, 'Menyinkronkan...'),
      CloudSyncPhase.synced => (
          OmnimeColors.successEmerald,
          'Tersinkron ke Cloud',
        ),
      CloudSyncPhase.pending => (
          const Color(0xFFF59E0B),
          '${sync.pendingCount} data menunggu sinkron',
        ),
      CloudSyncPhase.offline => (OmnimeColors.textMuted, 'Offline'),
      CloudSyncPhase.error => (OmnimeColors.dangerText, 'Perlu sinkronisasi'),
      CloudSyncPhase.idle => (
          OmnimeColors.successEmerald,
          'Tersinkron ke Cloud',
        ),
    };
    final timeText = formatRelativeSyncTime(sync.lastSyncedAt);
    final displayText = (timeText.isNotEmpty &&
            effectivePhase != CloudSyncPhase.syncing)
        ? '$label · $timeText'
        : label;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 10),
      child: Row(
        children: [
          if (effectivePhase == CloudSyncPhase.syncing)
            const SizedBox(
              width: 10,
              height: 10,
              child: CircularProgressIndicator(
                strokeWidth: 1.6,
                color: OmnimeColors.accentBlue,
              ),
            )
          else
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              displayText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: effectivePhase == CloudSyncPhase.error
                    ? OmnimeColors.dangerText
                    : OmnimeColors.textSecondary,
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: effectivePhase == CloudSyncPhase.syncing ? null : onSyncTap,
            behavior: HitTestBehavior.opaque,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: OmnimeColors.surfaceElevated,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.08),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    LucideIcons.refresh_cw,
                    size: 11,
                    color: effectivePhase == CloudSyncPhase.syncing
                        ? OmnimeColors.textMuted
                        : OmnimeColors.accentBlue,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'Sinkronkan',
                    style: TextStyle(
                      color: effectivePhase == CloudSyncPhase.syncing
                          ? OmnimeColors.textMuted
                          : OmnimeColors.accentBlue,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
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
