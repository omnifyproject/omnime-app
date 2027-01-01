import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/data/supabase_watch_store.dart';
import '../../core/models/anime_models.dart';
import '../../core/models/public_profile_models.dart';
import '../../core/models/user_profile_models.dart';
import '../../core/services/app_update_service.dart';
import '../../core/theme/omnime_colors.dart';
import '../../core/widgets/app_update_sheet.dart';
import '../../core/widgets/liquid_glass.dart';
import '../../core/widgets/omnime_artwork.dart';
import '../../core/widgets/omnime_icons.dart';
import 'widgets/profile_refresh.dart';
import '../../core/widgets/omnime_toast.dart';
import '../detail/anime_detail_screen.dart';
import '../downloads/downloads_screen.dart';
import '../player/stream_player_screen.dart';
import '../settings/app_settings_screen.dart';
import '../settings/providers/settings_providers.dart';
import '../streak/models/streak_models.dart';
import '../streak/providers/streak_providers.dart';
import '../streak/streak_detail_screen.dart';
import '../streak/widgets/community.dart' show ink, ice, muted;
import '../streak/widgets/streak_flame.dart';
import 'edit_public_profile_screen.dart';
import 'providers/profile_providers.dart';
import 'providers/public_profile_providers.dart';
import 'public_profile_screen.dart';
import 'services/watch_stats_service.dart';
import 'widgets/profile_header.dart';

part 'widgets/profile_cards.dart';

enum _ProfileFilter { all, saved, history }

enum _SavedSortMode { newest, titleAsc, ratingDesc }

/// User profile screen backed by Firebase Auth and Supabase streams.
class ProfileView extends ConsumerStatefulWidget {
  const ProfileView({
    super.key,
    required this.onRequestLogout,
    this.isPublicView = false,
  });

  final VoidCallback onRequestLogout;
  final bool isPublicView;

  @override
  ConsumerState<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends ConsumerState<ProfileView> {
  static const int _historyPageSize = 25;
  int _historyLimit = _historyPageSize;

  _ProfileFilter _filter = _ProfileFilter.all;
  _SavedSortMode _sortMode = _SavedSortMode.newest;
  bool _loadingReleaseNotes = false;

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

  bool _handleScrollNotification(ScrollNotification notification, int titles) {
    if (notification.depth == 0 &&
        notification is ScrollUpdateNotification &&
        _filter == _ProfileFilter.history &&
        _historyLimit < titles &&
        notification.metrics.extentAfter < 300) {
      setState(() => _historyLimit += _historyPageSize);
    }
    return false;
  }

  Future<void> _refreshProfile() async {
    final user = ref.read(profileUserProvider);
    if (user != null) {
      ref.read(streakRepositoryProvider).invalidateLeaderboardCache(user.uid);
    }
    try {
      await Future.wait<void>([
        if (user != null) ...[
          user.reload().timeout(const Duration(seconds: 2)).catchError((_) {}),
          ref.read(userProfileRepositoryProvider).refreshWatchData(user.uid),
          ref.refresh(myPublicProfileProvider.future).catchError((_) => null),
          ref.read(myStreakProvider.notifier).refresh(),
          ref.read(myMissionsProvider.notifier).refresh(),
          ref
              .refresh(leaderboardProvider(LeaderboardMetric.streak).future)
              .then<void>((_) {}, onError: (Object _) {}),
          ref
              .refresh(leaderboardProvider(LeaderboardMetric.level).future)
              .then<void>((_) {}, onError: (Object _) {}),
        ],
      ]);
    } catch (_) {
      if (mounted && ref.read(profileUserProvider)?.uid == user?.uid) {
        _showInfoToast('Gagal menyegarkan data tontonan. Coba lagi.');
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
    showOmnimeToast(context, message: message, tone: OmnimeToastTone.info);
  }

  void _openSettings() {
    HapticFeedback.lightImpact();
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push('/settings');
    } else {
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => const AppSettingsScreen()),
      );
    }
  }

  void _openStreakDetail() {
    HapticFeedback.lightImpact();
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push('/streak');
    } else {
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => const StreakDetailScreen()),
      );
    }
  }

  void _openEditProfile() {
    if (ref.read(profileUserProvider) == null) return;
    HapticFeedback.lightImpact();
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push('/profile/edit');
    } else {
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const EditPublicProfileScreen(),
        ),
      );
    }
  }

  void _openPublicProfilePreview() {
    HapticFeedback.lightImpact();
    final uid = ref.read(profileUserProvider)?.uid;
    final memberId = (uid != null && uid.isNotEmpty) ? uid : 'me';
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push('/profile/public?id=${Uri.encodeComponent(memberId)}');
    } else {
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => PublicProfileScreen(memberId: memberId),
        ),
      );
    }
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
          builder: (_) =>
              AnimeDetailScreen(animeId: animeId, seedItem: seedItem),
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

  Future<void> _showSavedItemActions(String uid, SavedAnimeEntry item) async {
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
                        _showInfoToast('${item.title} dihapus dari Tersimpan.');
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
    if (widget.isPublicView) return const PublicProfileScreen();
    final user = ref.watch(profileUserProvider);
    // Riverpod retains the previous account's values while new streams load.
    final profile = ref
        .watch(userProfileStatsProvider)
        .unwrapPrevious()
        .valueOrNull;
    final stats = profile?.uid == user?.uid ? profile : null;
    final savedSync = ref.watch(savedAnimeProvider).unwrapPrevious();
    final progressSync = ref.watch(continueWatchingProvider).unwrapPrevious();
    final historySync = ref.watch(watchHistoryProvider).unwrapPrevious();
    final cloudSync = ref.watch(cloudSyncProvider);
    final myPublicProfileAsync = ref
        .watch(myPublicProfileProvider)
        .unwrapPrevious();
    final cachedPublicProfile = ref
        .watch(cachedMyPublicProfileProvider)
        .valueOrNull;
    final remotePublic = myPublicProfileAsync.valueOrNull;
    final myPublicProfile =
        (remotePublic?.userId == user?.uid ? remotePublic : null) ??
        (cachedPublicProfile?.userId == user?.uid ? cachedPublicProfile : null);
    final bannerLoading =
        user != null &&
        myPublicProfile == null &&
        myPublicProfileAsync.isLoading;
    final streak = ref.watch(activeStreakProvider);
    final missions = ref.watch(activeMissionsProvider);
    final rawStreakSnap = ref
        .watch(leaderboardProvider(LeaderboardMetric.streak))
        .unwrapPrevious()
        .valueOrNull;
    final rawLevelSnap = ref
        .watch(leaderboardProvider(LeaderboardMetric.level))
        .unwrapPrevious()
        .valueOrNull;
    final streakBoardSnap =
        rawStreakSnap != null &&
            (user == null
                ? rawStreakSnap.isMockData
                : (!rawStreakSnap.isMockData &&
                      rawStreakSnap.viewerUid == user.uid))
        ? rawStreakSnap
        : null;
    final levelBoardSnap =
        rawLevelSnap != null &&
            (user == null
                ? rawLevelSnap.isMockData
                : (!rawLevelSnap.isMockData &&
                      rawLevelSnap.viewerUid == user.uid))
        ? rawLevelSnap
        : null;
    final myStreakRank = streakBoardSnap?.myRank ?? 0;
    final levelRank = levelBoardSnap?.myRank ?? 0;
    final appVersion = ref
        .watch(appVersionProvider)
        .maybeWhen(data: (v) => v == '-' ? '' : 'v$v', orElse: () => '');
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

    final displayName = resolveProfileDisplayName(
      publicName: myPublicProfile?.displayName,
      authName: user?.displayName,
      statsName: stats?.displayName,
    );
    final email = (user?.email?.trim().isNotEmpty == true)
        ? user!.email!.trim()
        : (stats?.email.isNotEmpty == true
              ? stats!.email
              : 'Masuk dengan Akun Google');
    final photoUrl =
        myPublicProfile?.avatarUrl ??
        normalizeGooglePhotoUrl(user?.photoURL ?? stats?.photoUrl);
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
    final totalWatchLabel = UserProfileStats.formatWatchMinutes(
      effectiveTotalMinutes,
    );
    final favoriteGenre = WatchStatsService.computeFavoriteGenre(
      firestoreGenreCounts: stats?.genreCounts ?? const <String, int>{},
      firestoreFavoriteGenre: stats?.favoriteGenre,
      localGenreCounts: localGenreCounts,
      savedItems: rawSaved,
      historyItems: historyItems,
      continueItems: continueItems,
    );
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

    final Widget body = SafeArea(
      key: const ValueKey<String>('profile_content_loaded'),
      top: false,
      bottom: false,
      child: NotificationListener<ScrollNotification>(
        onNotification: (event) =>
            _handleScrollNotification(event, unifiedHistory.length),
        child: CustomScrollView(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          slivers: [
            SliverAppBar(
              pinned: false,
              stretch: true,
              automaticallyImplyLeading: false,
              backgroundColor: OmnimeColors.obsidian,
              scrolledUnderElevation: 0,
              surfaceTintColor: Colors.transparent,
              titleSpacing: 20,
              centerTitle: false,
              title: Text('Profile', style: ink(22)),
              actions: [
                TextButton.icon(
                  style: TextButton.styleFrom(
                    backgroundColor: Colors.transparent,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 40),
                  ),
                  onPressed: widget.onRequestLogout,
                  icon: const Icon(
                    LucideIcons.log_out,
                    color: OmnimeColors.dangerText,
                    size: 15,
                  ),
                  label: Text(
                    'Keluar',
                    style: ink(13, OmnimeColors.dangerText),
                  ),
                ),
                if (user != null)
                  IconButton(
                    tooltip: 'Edit Profil',
                    onPressed: _openEditProfile,
                    padding: const EdgeInsets.all(4),
                    constraints: const BoxConstraints.tightFor(
                      width: 42,
                      height: 44,
                    ),
                    icon: const SizedBox.square(
                      dimension: 36,
                      child: LiquidGlassSurface(
                        showShadow: false,
                        borderWidth: .8,
                        child: Center(
                          child: Icon(
                            LucideIcons.pencil,
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                IconButton(
                  tooltip: 'Pengaturan',
                  onPressed: _openSettings,
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints.tightFor(
                    width: 42,
                    height: 44,
                  ),
                  icon: const SizedBox.square(
                    dimension: 36,
                    child: LiquidGlassSurface(
                      showShadow: false,
                      borderWidth: .8,
                      child: Center(
                        child: Icon(
                          LucideIcons.settings,
                          size: 18,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              expandedHeight: 180 + MediaQuery.textScalerOf(context).scale(54),
              flexibleSpace: FlexibleSpaceBar(
                collapseMode: CollapseMode.pin,
                background: Stack(
                  fit: StackFit.expand,
                  children: [
                    ProfileBannerImage(
                      cover:
                          myPublicProfile?.fallbackAssetBanner ??
                          kDefaultBannerAsset,
                      imageUrl: myPublicProfile?.networkBannerUrl,
                      isLoading: bannerLoading,
                      alignment: const Alignment(0, -.14),
                    ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0x99030712),
                            Color(0x1f000713),
                            Color(0xb4030b17),
                            OmnimeColors.obsidian,
                          ],
                          stops: [0, .34, .68, 1],
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                        child: Row(
                          children: [
                            Stack(
                              alignment: Alignment.center,
                              children: [
                                SizedBox.square(
                                  dimension: 80,
                                  child: CircularProgressIndicator(
                                    value: streak.xpProgress,
                                    color: ice,
                                    strokeWidth: 3,
                                    strokeCap: StrokeCap.round,
                                    backgroundColor: Colors.white24,
                                    semanticsLabel: streak.isMockData
                                        ? 'Progres level demo'
                                        : 'Progres level',
                                  ),
                                ),
                                _GoogleAvatarCircle(
                                  photoUrl: photoUrl,
                                  initials: initials,
                                ),
                              ],
                            ),
                            const SizedBox(width: 15),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: ink(
                                      26,
                                      Colors.white,
                                      FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text('Akun Google', style: ink(12, ice)),
                                  const SizedBox(height: 2),
                                  Text(
                                    email,
                                    style: ink(
                                      13,
                                      OmnimeColors.textSecondary,
                                      FontWeight.w400,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.only(bottom: bottomInset),
              sliver: SliverList.list(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _ProgressPass(
                          streak: streak,
                          rank: myStreakRank,
                          levelRank: levelRank,
                          dailyMissionsDone: missions.dailyDone,
                          dailyMissionsTotal: missions.dailyTotal,
                          onTap: _openStreakDetail,
                        ),
                        const Divider(
                          height: 1,
                          color: OmnimeColors.borderMedium,
                        ),
                        const SizedBox(height: 14),
                        _WatchSummary(
                          saved: savedCount,
                          watched: watchedCount,
                          duration: totalWatchLabel,
                          episodes: completedEpisodesCount,
                          genre: favoriteGenre,
                        ),
                        _CloudSyncStrip(
                          sync: cloudSync,
                          hasStreamError: historyFailed || savedSync.hasError,
                          onSyncTap: _handleManualCloudSync,
                        ),
                      ],
                    ),
                  ),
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
                      actionLabel: (unifiedHistory.isNotEmpty)
                          ? 'Hapus riwayat'
                          : null,
                      onAction: (user != null)
                          ? () => _confirmClearHistory(user.uid)
                          : null,
                    ),
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: unifiedHistory.isNotEmpty
                          ? _ProfileGroup(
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
                                          if (i < displayedHistory.length - 1 ||
                                              hasMoreHistoryInAllTab)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                left: 84,
                                              ),
                                              child: Container(
                                                height: 1,
                                                color: Colors.white.withValues(
                                                  alpha: 0.06,
                                                ),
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
                                          () =>
                                              _filter = _ProfileFilter.history,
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
                                                  color:
                                                      OmnimeColors.accentBlue,
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 4),
                                            const Text(
                                              '›',
                                              style: TextStyle(
                                                color: OmnimeColors.accentBlue,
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
                          : '$savedCount judul · ${switch (_sortMode) {
                              _SavedSortMode.newest => "Terbaru disimpan",
                              _SavedSortMode.titleAsc => "Judul A–Z",
                              _SavedSortMode.ratingDesc => "Rating tertinggi",
                            }}',
                      actionLabel: savedItems.isNotEmpty ? 'Urutkan' : null,
                      actionIcon: LucideIcons.arrow_up_down,
                      onAction: _cycleSortMode,
                    ),
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: savedItems.isNotEmpty
                          ? _ProfileGroup(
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
                                            seedItem: _savedEntryToAnimeItem(
                                              item,
                                            ),
                                          ),
                                          onLongPress: (user != null)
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
                                              left: 84,
                                            ),
                                            child: Container(
                                              height: 1,
                                              color: Colors.white.withValues(
                                                alpha: 0.07,
                                              ),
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
                          _ProfileGroup(
                            child: Column(
                              children: [
                                InkWell(
                                  onTap: _openPublicProfilePreview,
                                  child: _ProfileActionRow(
                                    icon: LucideIcons.user,
                                    title: 'Pratinjau Profil Publik',
                                    subtitle: myPublicProfile == null
                                        ? 'Lihat tampilan profil publikmu'
                                        : (myPublicProfile.isPublic
                                              ? 'Profil publik aktif'
                                              : 'Profil saat ini privat'),
                                    actionText: '',
                                    actionColor: OmnimeColors.accentBlue,
                                  ),
                                ),
                                const _RowHairline(),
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
                                    icon: LucideIcons.download,
                                    title: 'Daftar Unduhan Offline',
                                    subtitle:
                                        'Kelola episode siap tonton offline',
                                    actionText: '',
                                    actionColor: OmnimeColors.accentBlue,
                                  ),
                                ),
                                const _RowHairline(),
                                InkWell(
                                  onTap: _openReleaseNotes,
                                  child: _ProfileActionRow(
                                    icon: LucideIcons.file_text,
                                    title: 'Catatan Rilis',
                                    subtitle: _loadingReleaseNotes
                                        ? 'Memuat catatan rilis...'
                                        : 'Lihat perubahan di versi ini',
                                    actionText: appVersion.isNotEmpty
                                        ? appVersion
                                        : '',
                                    actionColor: OmnimeColors.accentBlue,
                                  ),
                                ),
                                const _RowHairline(),
                                InkWell(
                                  onTap: _openSettings,
                                  child: const _ProfileActionRow(
                                    icon: LucideIcons.settings,
                                    title: 'Pengaturan & Preferensi',
                                    subtitle:
                                        'Atur kualitas stream, cache & syarat',
                                    actionText: '',
                                    actionColor: OmnimeColors.accentBlue,
                                  ),
                                ),
                                const _RowHairline(),
                                InkWell(
                                  onTap: widget.onRequestLogout,
                                  child: _ProfileActionRow(
                                    icon: LucideIcons.log_out,
                                    title: 'Keluar dari Akun',
                                    titleColor: OmnimeColors.dangerText,
                                    subtitle: 'Akun Google ($email)',
                                    actionText: '',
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
          ],
        ),
      ),
    );
    return ProfileRefresh(
      key: ValueKey(user?.uid),
      onRefresh: _refreshProfile,
      child: body,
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
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((e) => e.isNotEmpty)
        .toList();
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
    final displayText =
        (timeText.isNotEmpty && effectivePhase != CloudSyncPhase.syncing)
        ? '$label · $timeText'
        : label;

    final status = Row(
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
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            displayText,
            style: TextStyle(
              color: effectivePhase == CloudSyncPhase.error
                  ? OmnimeColors.dangerText
                  : OmnimeColors.textSecondary,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
    final syncAction = TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: EdgeInsets.zero,
        backgroundColor: Colors.transparent,
      ),
      onPressed: effectivePhase == CloudSyncPhase.syncing ? null : onSyncTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            LucideIcons.refresh_cw,
            size: 14,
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
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: MediaQuery.textScalerOf(context).scale(14) > 18
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [status, syncAction],
            )
          : Row(
              children: [
                Expanded(child: status),
                const SizedBox(width: 8),
                syncAction,
              ],
            ),
    );
  }
}
