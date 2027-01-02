import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/data/seed_catalog.dart';
import '../../core/models/anime_models.dart';
import '../../core/models/public_profile_models.dart';
import '../../core/models/user_profile_models.dart';
import '../../core/theme/omnime_colors.dart';
import '../../core/widgets/liquid_glass.dart';
import '../../core/widgets/omnime_artwork.dart';
import '../../core/widgets/omnime_shimmer.dart';
import '../detail/anime_detail_screen.dart';
import '../streak/models/streak_models.dart';
import '../streak/providers/streak_providers.dart';
import '../streak/widgets/community.dart';
import 'providers/profile_providers.dart';
import 'providers/public_profile_providers.dart';
import 'widgets/profile_header.dart';
import 'widgets/profile_refresh.dart';

// Keep demo profiles independent of both the signed-in account and rank changes.
typedef _Profile = ({
  String bio,
  int titles,
  int episodes,
  int hours,
  List<int> picks,
});
const _profiles = <String, _Profile>{
  'me': (
    bio:
        'Suka cerita petualangan. Kalau sudah dengar lagu pembukanya, jarang bisa berhenti di satu episode.',
    titles: 38,
    episodes: 286,
    hours: 107,
    picks: [0, 2, 1],
  ),
  'u1': (
    bio:
        'Satu episode sebelum tidur. Sudah jadi kebiasaan sejak mulai nonton One Piece.',
    titles: 96,
    episodes: 854,
    hours: 328,
    picks: [2, 1, 0],
  ),
  'u2': (
    bio: 'Lebih suka nunggu satu musim tamat, baru maraton pas akhir pekan.',
    titles: 82,
    episodes: 721,
    hours: 274,
    picks: [3, 2, 0],
  ),
  'u3': (
    bio: 'Koleksi teori setelah tiap episode. Masih sering salah tebak.',
    titles: 64,
    episodes: 562,
    hours: 221,
    picks: [3, 0, 1],
  ),
  'u4': (
    bio: 'Selalu punya daftar anime buat ditonton bareng teman.',
    titles: 55,
    episodes: 478,
    hours: 178,
    picks: [1, 3, 0],
  ),
  'u5': (
    bio: 'Biasanya yang ngatur jadwal nobar Jumat malam.',
    titles: 47,
    episodes: 359,
    hours: 138,
    picks: [0, 3, 2],
  ),
  'u6': (
    bio: 'Adegan pertarungan bagus pasti aku putar ulang.',
    titles: 44,
    episodes: 316,
    hours: 126,
    picks: [1, 2, 0],
  ),
  'u7': (
    bio: 'Nonton sambil sarapan sebelum berangkat kerja.',
    titles: 41,
    episodes: 297,
    hours: 114,
    picks: [2, 3, 1],
  ),
  'u8': (
    bio: 'Lagi cari anime misteri buat akhir pekan.',
    titles: 36,
    episodes: 242,
    hours: 96,
    picks: [3, 1, 2],
  ),
};

class PublicProfileScreen extends ConsumerWidget {
  const PublicProfileScreen({super.key, this.memberId = 'me'});
  final String memberId;

  bool get _isDemoId =>
      memberId == 'me' || RegExp(r'^u[1-8]$').hasMatch(memberId);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentUser = ref.watch(profileUserProvider);
    final isOwnRealProfile =
        currentUser != null && currentUser.uid == memberId;
    final useRealBackend = !_isDemoId || isOwnRealProfile;

    if (useRealBackend) {
      return _RealPublicProfileView(
        userId: memberId,
        isOwner: isOwnRealProfile,
      );
    }

    return _DemoPublicProfileView(memberId: memberId);
  }
}

class _RealPublicProfileView extends ConsumerWidget {
  const _RealPublicProfileView({
    required this.userId,
    required this.isOwner,
  });

  final String userId;
  final bool isOwner;

  void _openAnimeDetail(BuildContext context, FavoriteAnimePick pick) {
    final seed = AnimeItem(
      id: pick.animeId,
      title: pick.title,
      posterUrl: pick.posterUrl,
    );
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push('/anime/${Uri.encodeComponent(pick.animeId)}', extra: seed);
    } else {
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AnimeDetailScreen(animeId: pick.animeId, seedItem: seed),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final remoteAsync = ref
        .watch(publicProfileByIdProvider(userId))
        .unwrapPrevious();
    final cachedOwn = isOwner
        ? ref.watch(cachedMyPublicProfileProvider).valueOrNull
        : null;
    final currentUser = ref.watch(profileUserProvider);
    final repoConfigured =
        ref.watch(publicProfileRepositoryProvider).isSupabaseConfigured;

    final remoteLoaded = remoteAsync.valueOrNull;
    final loaded =
        (remoteLoaded?.userId == userId ? remoteLoaded : null) ??
        (isOwner && cachedOwn?.userId == userId ? cachedOwn : null);
    final hasOwnerError = isOwner && remoteAsync.hasError && loaded == null;
    final PublicProfile? effective = loaded ??
        (isOwner && currentUser != null && !remoteAsync.isLoading
            ? buildDraftPublicProfile(
                uid: currentUser.uid,
                fallbackDisplayName: resolveProfileDisplayName(
                  authName: currentUser.displayName,
                ),
                fallbackAvatarUrl: currentUser.photoURL,
              )
            : null);

    if (remoteAsync.isLoading && effective == null) {
      return const Scaffold(
        backgroundColor: OmnimeColors.obsidian,
        body: OmnimePublicProfileSkeleton(),
      );
    }

    if (effective == null) {
      return CommunityPage(
        title: 'Profil Publik',
        body: Padding(
          padding: const EdgeInsets.only(top: 40),
          child: Text(
            remoteAsync.hasError
                ? 'Gagal memuat profil publik. Coba lagi nanti.'
                : (repoConfigured
                      ? 'Profil ini tidak tersedia atau sedang privat.'
                      : 'Supabase belum dikonfigurasi.'),
            style: ink(15, muted, FontWeight.w400),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    final streakSnap = ref
        .watch(leaderboardProvider(LeaderboardMetric.streak))
        .unwrapPrevious()
        .valueOrNull;
    final levelSnap = ref
        .watch(leaderboardProvider(LeaderboardMetric.level))
        .unwrapPrevious()
        .valueOrNull;
    final realStreakRank =
        streakSnap?.entries
            .where((e) => e.id == userId)
            .firstOrNull
            ?.rank ??
        (isOwner ? streakSnap?.myRank : null) ??
        0;
    final realLevelRank =
        levelSnap?.entries
            .where((e) => e.id == userId)
            .firstOrNull
            ?.rank ??
        (isOwner ? levelSnap?.myRank : null) ??
        0;
    final initials = effective.displayName
        .trim()
        .characters
        .take(2)
        .toString()
        .toUpperCase();
    final safeInitials = initials.isEmpty ? 'O' : initials;
    final myStreak = isOwner ? ref.watch(activeStreakProvider) : null;
    final StreakState? realOwnerStreak =
        (isOwner && myStreak != null && !myStreak.isMockData)
        ? myStreak
        : null;
    final useOwnerDemoFallback = isOwner && !repoConfigured;
    final demoBoard = useOwnerDemoFallback
        ? ref.watch(mockLeaderboardProvider(LeaderboardMetric.streak))
        : const <LeaderboardEntry>[];
    final demoMeEntry = useOwnerDemoFallback
        ? demoBoard.firstWhere((m) => m.isCurrentUser)
        : null;
    final streakRank = realStreakRank > 0
        ? realStreakRank
        : (demoMeEntry != null ? demoBoard.indexOf(demoMeEntry) + 1 : 0);
    final levelRank = realLevelRank > 0
        ? realLevelRank
        : (useOwnerDemoFallback
              ? ref
                        .watch(mockLeaderboardProvider(LeaderboardMetric.level))
                        .indexWhere((m) => m.isCurrentUser) +
                    1
              : 0);
    final remoteStats = isOwner
        ? null
        : ref.watch(publicUserStatsProvider(userId)).valueOrNull;
    final ({int streakDays, int level, int totalXp})? recordStats =
        realOwnerStreak != null
        ? (
            streakDays: realOwnerStreak.currentStreak,
            level: realOwnerStreak.level,
            totalXp: realOwnerStreak.totalXp,
          )
        : (demoMeEntry != null
              ? (
                  streakDays: demoMeEntry.streakDays,
                  level: demoMeEntry.level,
                  totalXp: demoMeEntry.xp,
                )
              : (remoteStats != null
                    ? (
                        streakDays: remoteStats.currentStreak,
                        level: remoteStats.level,
                        totalXp: remoteStats.totalXp,
                      )
                    : null));
    final lit = isOwner
        ? (myStreak?.isLitToday ?? false)
        : (remoteStats != null && remoteStats.currentStreak > 0);
    final large = MediaQuery.textScalerOf(context).scale(14) > 18;

    final savedCount = isOwner
        ? (ref.watch(savedAnimeProvider).valueOrNull?.length ?? 0)
        : 0;
    final historyItems = isOwner
        ? (ref.watch(watchHistoryProvider).valueOrNull ??
              const <WatchHistoryEntry>[])
        : const <WatchHistoryEntry>[];
    final watchedTitles = isOwner
        ? historyItems.map((h) => h.animeId).toSet().length
        : 0;
    final ownerStats = isOwner
        ? ref.watch(userProfileStatsProvider).valueOrNull
        : null;
    final continueItems = isOwner
        ? (ref.watch(continueWatchingProvider).valueOrNull ??
              const <WatchProgressEntry>[])
        : const <WatchProgressEntry>[];
    final historyMinutes = isOwner
        ? historyItems.fold<int>(
            0,
            (sum, h) => sum + (h.watchedMinutes > 0 ? h.watchedMinutes : 0),
          )
        : 0;
    final continueMinutes = isOwner
        ? continueItems.fold<int>(
            0,
            (sum, c) =>
                sum +
                (c.positionSeconds >= 30
                    ? (c.positionSeconds / 60).round().clamp(1, 180)
                    : 0),
          )
        : 0;
    final totalHours = isOwner
        ? (math.max(
                    ownerStats?.totalWatchMinutes ?? 0,
                    historyMinutes + continueMinutes,
                  ) /
                  60.0)
              .round()
        : 0;

    final avatarFallback = Container(
      width: 94,
      height: 94,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [OmnimeColors.primaryBlue, Color(0xFF0A2A66)],
        ),
      ),
      alignment: Alignment.center,
      child: Text(safeInitials, style: ink(28)),
    );
    final avatar = ClipOval(
      child: SizedBox(
        width: 94,
        height: 94,
        child: effective.avatarUrl != null
            ? CachedNetworkImage(
                imageUrl: effective.avatarUrl!,
                fit: BoxFit.cover,
                memCacheWidth: 282,
                memCacheHeight: 282,
                placeholder: (_, _) => avatarFallback,
                errorWidget: (_, _, _) => avatarFallback,
              )
            : avatarFallback,
      ),
    );

    return Scaffold(
      backgroundColor: OmnimeColors.obsidian,
      body: ProfileRefresh(
        key: ValueKey(userId),
        onRefresh: () async {
          await Future.wait<void>([
            ref
                .refresh(publicProfileByIdProvider(userId).future)
                .catchError((_) => null),
            if (isOwner)
              ref.read(myStreakProvider.notifier).refresh()
            else
              ref
                  .refresh(publicUserStatsProvider(userId).future)
                  .catchError((_) => null),
          ]);
        },
        child: CustomScrollView(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          slivers: [
            ProfileHeader(
              title: 'Profil Publik',
              cover: effective.fallbackAssetBanner,
              coverUrl: effective.networkBannerUrl,
              avatar: avatar,
              leading: IconButton(
                tooltip: 'Kembali',
                onPressed: () => Navigator.maybePop(context),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.transparent,
                ),
                icon: const Icon(
                  LucideIcons.chevron_left,
                  color: Colors.white,
                  size: 25,
                ),
              ),
              actions: [
                if (!effective.isPublic)
                  Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: OmnimeColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text('Privat', style: ink(12, muted)),
                    ),
                  ),
              ],
            ),
            SliverSafeArea(
              top: false,
              sliver: SliverToBoxAdapter(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
                      child: Column(
                        children: [
                          Text(
                            effective.displayName,
                            style: ink(27, Colors.white, FontWeight.w800),
                            textAlign: TextAlign.center,
                          ),
                          if (hasOwnerError) ...[
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: OmnimeColors.surfaceElevated,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                'Gagal memuat data cloud. Tarik untuk coba lagi.',
                                style: ink(12, OmnimeColors.warningAmber, FontWeight.w400),
                              ),
                            ),
                          ],
                          const SizedBox(height: 10),
                          Text(
                            effective.bio.isEmpty
                                ? 'Belum ada bio.'
                                : effective.bio,
                            style: ink(
                              14,
                              muted,
                              FontWeight.w400,
                            ).copyWith(height: 1.45),
                            textAlign: TextAlign.center,
                          ),
                          if (isOwner) ...[
                            const SizedBox(height: 20),
                            Wrap(
                              alignment: WrapAlignment.center,
                              runSpacing: 14,
                              children: [
                                for (final (value, label) in [
                                  (savedCount, 'Tersimpan'),
                                  (watchedTitles, 'Anime'),
                                  (totalHours, 'Jam nonton'),
                                ])
                                  Container(
                                    width: large
                                        ? null
                                        : (MediaQuery.sizeOf(context).width - 44)
                                                  .clamp(150.0, 552.0) /
                                              3,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      border: label == 'Anime' && !large
                                          ? const Border.symmetric(
                                              vertical: BorderSide(
                                                color: Colors.white12,
                                              ),
                                            )
                                          : null,
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text('$value', style: ink(21)),
                                        Text(
                                          label,
                                          style: ink(12, muted, FontWeight.w400),
                                          textAlign: TextAlign.center,
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                            if (recordStats != null) ...[
                              const SizedBox(height: 21),
                              ProfileRecord(
                                streakDays: recordStats.streakDays,
                                level: recordStats.level,
                                totalXp: recordStats.totalXp,
                                rank: realOwnerStreak != null
                                    ? realStreakRank
                                    : streakRank,
                                levelRank: realOwnerStreak != null
                                    ? realLevelRank
                                    : levelRank,
                                lit: lit,
                                large: large,
                                subtitle: realOwnerStreak != null
                                    ? (realStreakRank > 0
                                          ? 'Peringkat streak #$realStreakRank'
                                          : 'Rekor ${realOwnerStreak.longestStreak} hari')
                                    : 'Demo · Peringkat #$streakRank',
                              ),
                            ],
                          ],
                          if (!isOwner &&
                              remoteStats != null &&
                              recordStats != null) ...[
                            const SizedBox(height: 21),
                            ProfileRecord(
                              streakDays: recordStats.streakDays,
                              level: recordStats.level,
                              totalXp: recordStats.totalXp,
                              rank: realStreakRank,
                              levelRank: realLevelRank,
                              lit: lit,
                              large: large,
                              subtitle: realStreakRank > 0
                                  ? 'Peringkat streak #$realStreakRank'
                                  : 'Rekor ${remoteStats.longestStreak} hari',
                            ),
                          ],
                          const SizedBox(height: 26),
                          Row(
                            children: [
                              Expanded(
                                child: Text('Anime favorit', style: ink(21)),
                              ),
                              Text('Top 3', style: ink(13, muted)),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (effective.favoritePicks.isEmpty)
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: OmnimeColors.surfaceCard,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(
                                'Belum memilih anime favorit.',
                                style: ink(13.5, muted, FontWeight.w400),
                                textAlign: TextAlign.center,
                              ),
                            )
                          else
                            for (final (i, pick)
                                in effective.favoritePicks.indexed) ...[
                              if (i > 0)
                                const Divider(color: Colors.white10, height: 1),
                              _RealPick(
                                position: i + 1,
                                pick: pick,
                                onTap: () => _openAnimeDetail(context, pick),
                              ),
                            ],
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

class _RealPick extends StatelessWidget {
  const _RealPick({
    required this.position,
    required this.pick,
    required this.onTap,
  });

  final int position;
  final FavoriteAnimePick pick;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final poster = ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 70,
        height: 96,
        child: OmnimeArtwork(
          imageUrl: pick.posterUrl,
          memCacheWidth: OmnimeArtwork.thumbCacheWidth,
          fit: BoxFit.cover,
        ),
      ),
    );
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            poster,
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('0$position', style: ink(12, ice)),
                  const SizedBox(height: 4),
                  Text(pick.title, style: ink(16)),
                  if (pick.note.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text(
                      pick.note,
                      style: ink(
                        13,
                        muted,
                        FontWeight.w400,
                      ).copyWith(height: 1.4),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 6),
            const Icon(LucideIcons.chevron_right, size: 16, color: muted),
          ],
        ),
      ),
    );
  }
}

class _DemoPublicProfileView extends ConsumerWidget {
  const _DemoPublicProfileView({required this.memberId});
  final String memberId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final board = ref.watch(mockLeaderboardProvider(LeaderboardMetric.streak));
    final rank = board.indexWhere((m) => m.id == memberId);
    final profile = _profiles[memberId];
    if (rank < 0 || profile == null) {
      return CommunityPage(
        title: 'Profil Publik',
        body: Text('Profil ini tidak tersedia.', style: ink(16)),
      );
    }
    final member = board[rank];
    final lit =
        !member.isCurrentUser || ref.watch(mockStreakProvider).isLitToday;

    final levelRank =
        ref
            .watch(mockLeaderboardProvider(LeaderboardMetric.level))
            .indexWhere((m) => m.id == memberId) +
        1;
    final large = MediaQuery.textScalerOf(context).scale(14) > 18;
    final cover = profile.picks.first;
    return Scaffold(
      backgroundColor: OmnimeColors.obsidian,
      body: ProfileRefresh(
        key: ValueKey(memberId),
        onRefresh: () async {
          for (final metric in LeaderboardMetric.values) {
            ref.invalidate(mockLeaderboardProvider(metric));
          }
        },
        child: CustomScrollView(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          slivers: [
            ProfileHeader(
              title: 'Profil Publik',
              cover: cover == 0
                  ? SeedCatalog.heroBannerAsset
                  : SeedCatalog.trendingWeekly[cover].posterAsset,
              avatar: CommunityPortrait(member, size: 94, round: true),
              leading: IconButton(
                tooltip: 'Kembali',
                onPressed: () => Navigator.maybePop(context),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.transparent,
                ),
                icon: const Icon(
                  LucideIcons.chevron_left,
                  color: Colors.white,
                  size: 25,
                ),
              ),
              actions: [
                Padding(
                  padding: const EdgeInsets.only(right: 18),
                  child: Text('Demo', style: ink(12)),
                ),
              ],
            ),
            SliverSafeArea(
              top: false,
              sliver: SliverToBoxAdapter(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
                      child: Column(
                        children: [
                          Text(
                            member.name,
                            style: ink(27, Colors.white, FontWeight.w800),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            profile.bio,
                            style: ink(
                              14,
                              muted,
                              FontWeight.w400,
                            ).copyWith(height: 1.45),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 20),
                          Wrap(
                            alignment: WrapAlignment.center,
                            runSpacing: 14,
                            children: [
                              for (final (value, label) in [
                                (profile.titles, 'Anime'),
                                (profile.episodes, 'Episode'),
                                (profile.hours, 'Jam nonton'),
                              ])
                                Container(
                                  width: large
                                      ? null
                                      : (MediaQuery.sizeOf(context).width - 44)
                                                .clamp(150.0, 552.0) /
                                            3,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    border: label == 'Episode' && !large
                                        ? const Border.symmetric(
                                            vertical: BorderSide(
                                              color: Colors.white12,
                                            ),
                                          )
                                        : null,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text('$value', style: ink(21)),
                                      Text(
                                        label,
                                        style: ink(12, muted, FontWeight.w400),
                                        textAlign: TextAlign.center,
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 21),
                          ProfileRecord(
                            streakDays: member.streakDays,
                            level: member.level,
                            totalXp: member.xp,
                            rank: rank + 1,
                            levelRank: levelRank,
                            lit: lit,
                            large: large,
                          ),
                          const SizedBox(height: 26),
                          Row(
                            children: [
                              Expanded(
                                child: Text('Anime favorit', style: ink(21)),
                              ),
                              Text('Top 3', style: ink(13, muted)),
                            ],
                          ),
                          const SizedBox(height: 4),
                          for (final (i, index) in profile.picks.indexed) ...[
                            if (i > 0)
                              const Divider(color: Colors.white10, height: 1),
                            _Pick(
                              position: i + 1,
                              anime: SeedCatalog.trendingWeekly[index],
                              note: _notes[index][memberId == 'me' ? 0 : 1],
                              onTap: () => _synopsis(
                                context,
                                SeedCatalog.trendingWeekly[index],
                              ),
                            ),
                          ],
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

  void _synopsis(BuildContext context, SeedAnimeEntry anime) {
    showOmnimeGlassSheet<void>(
      context: context,
      builder: (c) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 30),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const OmnimeGlassSheetGrabber(),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => Navigator.pop(c),
                child: Text('Tutup', style: ink(14, ice)),
              ),
            ),
            Text(anime.title, style: ink(21)),
            const SizedBox(height: 6),
            Text(anime.meta, style: ink(13, ice)),
            const SizedBox(height: 14),
            Text(
              anime.synopsis,
              style: ink(15, muted, FontWeight.w400).copyWith(height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}

const _notes = [
  [
    'Awalnya penasaran sama balapannya. Malah betah karena Johnny dan Gyro.',
    'Suka banget cara Gyro ngajarin Johnny lewat hal-hal kecil.',
  ],
  [
    'Setiap Asta mulai teriak, rasanya pengin ikut nyemangatin.',
    'Kalau lagi capek, biasanya aku putar ulang adegan Black Bulls.',
  ],
  [
    'Kapalnya boleh ganti, tapi Going Merry tetap favoritku.',
    'Masih ingat rasanya pertama kali sampai di Water Seven.',
  ],
  [
    'Selalu coba nebak duluan sebelum Maomao buka suara.',
    'Ekspresi Maomao setiap ketemu racun itu nggak ada duanya.',
  ],
];

class _Pick extends StatelessWidget {
  const _Pick({
    required this.position,
    required this.anime,
    required this.note,
    required this.onTap,
  });
  final int position;
  final SeedAnimeEntry anime;
  final String note;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.textScalerOf(context).scale(14) > 18;
    final poster = ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.asset(
        anime.posterAsset,
        fit: BoxFit.cover,
        width: 70,
        height: 96,
        cacheWidth: 240,
        excludeFromSemantics: true,
      ),
    );
    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '0$position   /   ${anime.meta.split(' · ').skip(1).join(' · ')}',
          style: ink(12, ice),
        ),
        const SizedBox(height: 4),
        Text(anime.title.split(':').first, style: ink(16)),
        const SizedBox(height: 5),
        Text(
          note,
          style: ink(13, muted, FontWeight.w400).copyWith(height: 1.4),
        ),
      ],
    );
    return Semantics(
      button: true,
      hint: 'Baca sinopsis',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: large
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [poster, const SizedBox(height: 10), copy],
                )
              : Row(
                  children: [
                    poster,
                    const SizedBox(width: 14),
                    Expanded(child: copy),
                    const SizedBox(width: 6),
                    const Icon(
                      LucideIcons.chevron_right,
                      size: 16,
                      color: muted,
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
