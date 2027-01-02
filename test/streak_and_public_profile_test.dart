import 'dart:async';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:omnime/core/data/public_profile_repository.dart';
import 'package:omnime/core/data/streak_repository.dart';
import 'package:omnime/core/data/user_profile_repository.dart';
import 'package:omnime/core/models/public_profile_models.dart';
import 'package:omnime/core/security/network_security_guard.dart';
import 'package:omnime/core/widgets/omnime_refresh_pill.dart';
import 'package:omnime/core/models/user_profile_models.dart';
import 'package:omnime/features/player/models/stream_models.dart';
import 'package:omnime/features/profile/edit_public_profile_screen.dart';
import 'package:omnime/features/profile/providers/profile_providers.dart';
import 'package:omnime/features/profile/providers/public_profile_providers.dart';
import 'package:omnime/features/profile/public_profile_screen.dart';
import 'package:omnime/features/streak/models/mission_models.dart';
import 'package:omnime/features/streak/models/streak_models.dart';
import 'package:omnime/features/streak/providers/streak_providers.dart';
import 'package:omnime/features/streak/streak_detail_screen.dart';
import 'package:omnime/features/streak/widgets/rank_showcase.dart';
import 'package:omnime/features/streak/widgets/streak_flame.dart';
import 'package:omnime/features/streak/widgets/streak_ignition_overlay.dart';
import 'package:omnime/features/streak/widgets/community.dart';

class _MockUser extends Fake implements User {
  @override
  String get uid => 'demo-uid';
  @override
  String? get displayName => 'IdlerSMP';
  @override
  String? get email => 'private@example.com';
  @override
  String? get photoURL => null;
}

class _MockRepo extends UserProfileRepository {
  @override
  Stream<UserProfileStats?> watchUserStats(String uid) => Stream.value(
    const UserProfileStats(
      uid: 'demo-uid',
      displayName: 'IdlerSMP',
      email: 'private@example.com',
      watchedCount: 15,
      totalWatchMinutes: 438,
      favoriteGenre: 'Action',
    ),
  );

  @override
  Stream<List<SavedAnimeEntry>> watchSavedAnime(String uid) =>
      Stream.value(const <SavedAnimeEntry>[]);

  @override
  Stream<List<WatchProgressEntry>> watchContinueWatching(String uid) =>
      Stream.value(const <WatchProgressEntry>[]);

  @override
  Stream<List<WatchHistoryEntry>> watchHistory(String uid) =>
      Stream.value(const <WatchHistoryEntry>[]);
}

class _FakeConfiguredPublicProfileRepo extends PublicProfileRepository {
  _FakeConfiguredPublicProfileRepo()
    : super(
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'fake-anon-key',
      );

  @override
  Future<PublicProfile?> fetchProfile(String userId) async => null;

  @override
  Future<PublicProfile?> readCachedProfile(String userId) async => null;
}

class _FakeStreakRepo extends StreakRepository {
  _FakeStreakRepo(this._handler)
    : super(
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'fake-anon-key',
      );

  final Future<StreakState> Function(String uid, int deltaMinutes) _handler;
  int calls = 0;

  @override
  Future<StreakState> recordWatchMinutes(String uid, int deltaMinutes) {
    calls++;
    return _handler(uid, deltaMinutes);
  }
}

void main() {
  setUp(() {
    StreakFlame.disableAmbientLoopForTesting = true;
  });

  tearDown(() {
    StreakFlame.disableAmbientLoopForTesting = false;
  });

  test('LeaderboardSnapshot parses Supabase RPC payload and handles private/remote flags', () {
    final snap = LeaderboardSnapshot.fromSupabaseJson(<String, dynamic>{
      'metric': 'streak',
      'total_public': 2,
      'my_rank': 2,
      'my_is_public': true,
      'entries': [
        {
          'rank': 1,
          'user_id': 'u_real_1',
          'display_name': 'Raka Pratama',
          'avatar_url': 'https://media.omnifylabs.id/avatars/u1.webp',
          'banner_ref': 'https://media.omnifylabs.id/banners/u1.webp',
          'current_streak': 12,
          'longest_streak': 20,
          'level': 5,
          'total_xp': 900,
          'is_current_user': false,
        },
        {
          'rank': 2,
          'user_id': 'u_real_2',
          'display_name': 'Budi',
          'avatar_url': 'http://insecure.example/a.png',
          'banner_ref': 'preset:c_3',
          'current_streak': 1,
          'longest_streak': 1,
          'level': 1,
          'total_xp': 42,
          'is_current_user': true,
        },
      ],
    }, LeaderboardMetric.streak);
    expect(snap.isMockData, isFalse);
    expect(snap.totalPublic, 2);
    expect(snap.myRank, 2);
    expect(snap.entries.first.isRemote, isTrue);
    expect(snap.entries.first.initials, 'RP');
    expect(snap.entries.first.avatarUrl, 'https://media.omnifylabs.id/avatars/u1.webp');
    expect(snap.entries.last.avatarUrl, isNull);
    expect(snap.entries.last.isCurrentUser, isTrue);
  });

  test('StreakMinuteTracker handles 500ms ticks, throttle retry, and daily cap', () async {
    var mode = 'throttle';
    final repo = _FakeStreakRepo((uid, delta) async {
      final credited = mode == 'credit' ? delta : 0;
      final minutesToday = mode == 'cap' ? 240 : (9 + credited);
      return StreakState.fromSupabaseJson(<String, dynamic>{
        'user_id': uid,
        'today_wib': '2027-01-01',
        'current_streak': minutesToday >= 10 ? 1 : 0,
        'longest_streak': 1,
        'is_lit_today': minutesToday >= 10,
        'minutes_today': minutesToday,
        'daily_target_minutes': 10,
        'freezes_left': 1,
        'freezes_max': 1,
        'total_xp': minutesToday * 2,
        'level': 1,
        'level_xp': minutesToday * 2,
        'next_level_xp': 150,
        'minutes_credited': credited,
        'just_lit_today': mode == 'credit',
      });
    });

    final tracker = StreakMinuteTracker();
    var now = DateTime(2027, 1, 1, 18, 0, 0);
    // Simulate 500ms listener ticks for 61 seconds (should earn 1 full minute).
    for (var i = 0; i <= 122; i++) {
      tracker.recordPlaybackTick(
        isPlaying: true,
        isBuffering: false,
        repo: repo,
        uid: 'u_test',
        now: now,
      );
      now = now.add(const Duration(milliseconds: 500));
    }
    await Future<void>.delayed(Duration.zero);
    expect(repo.calls, 1);
    // Server returned minutes_credited=0 while below daily cap -> retained for retry!
    expect(tracker.pendingMinutes, 1);

    // Retry with credit succeeds and lights streak.
    mode = 'credit';
    final lit = await tracker.flush(
      repo: repo,
      uid: 'u_test',
      force: true,
      now: now,
    );
    expect(lit?.isLitToday, isTrue);
    expect(tracker.pendingMinutes, 0);

    // Daily cap response drops retry loop cleanly.
    mode = 'cap';
    for (var i = 0; i < 35; i++) {
      tracker.recordPlaybackTick(
        isPlaying: true,
        isBuffering: false,
        repo: repo,
        uid: 'u_test',
        now: now,
      );
      now = now.add(const Duration(seconds: 1));
    }
    await tracker.flush(
      repo: repo,
      uid: 'u_test',
      roundHalfMinute: true,
      force: true,
      now: now,
    );
    expect(tracker.pendingMinutes, 0);
  });

  test('live currentWeekDays uses current WIB week instead of mock anchor', () {
    const emptyLive = StreakState(
      userId: 'live_uid',
      currentStreak: 0,
      longestStreak: 0,
      isLitToday: false,
      minutesToday: 0,
      dailyTargetMinutes: kStreakDailyTargetMinutes,
      freezesLeft: 1,
      freezesMax: 1,
      level: 1,
      currentXp: 0,
      nextLevelXp: 150,
      days: <StreakDayRecord>[],
      milestones: <StreakMilestone>[],
      isMockData: false,
    );
    final wib = DateTime.now().toUtc().add(const Duration(hours: 7));
    final today = DateTime(wib.year, wib.month, wib.day);
    final monday = today.subtract(Duration(days: today.weekday - DateTime.monday));
    final week = emptyLive.currentWeekDays;
    expect(week.length, 7);
    expect(week.first.date, monday);
    expect(
      week.where((d) => d.status == StreakDayStatus.todayPending).length,
      1,
    );
  });

  test('MyStreakNotifier.claimLitToast allows only one toast per WIB date', () {
    final container = ProviderContainer(
      overrides: [profileUserProvider.overrideWithValue(null)],
    );
    addTearDown(container.dispose);
    final notifier = container.read(myStreakProvider.notifier);
    expect(notifier.claimLitToast('2027-01-01'), isTrue);
    expect(notifier.claimLitToast('2027-01-01'), isFalse);
    expect(notifier.claimLitToast('2027-01-02'), isTrue);
    expect(notifier.claimLitToast(null), isFalse);
  });

  test(
    'O(1) level curve matches Postgres boundaries up to level 9999',
    () {
      expect(levelFromTotalXp(0), 1);
      expect(levelFromTotalXp(149), 1);
      expect(levelFromTotalXp(150), 2);
      expect(levelFromTotalXp(1890), 10);
      expect(levelFromTotalXp(3000), 13);
      expect(levelFromTotalXp(73574), 90);
      expect(levelFromTotalXp(73575), 91);
      expect(levelFromTotalXp(87075), 100);
      expect(levelFromTotalXp(14935575), 9999);
      expect(levelFromTotalXp(99999999), 9999);
      expect(xpForNextLevel(9999), 0);
      expect(xpForNextLevel(91), 1500);
      expect(cumulativeXpForLevel(10), 1890);
      expect(cumulativeXpForLevel(91), 73575);
    },
  );

  test('StreakState parses monthly restore fields and cache roundtrip', () {
    final parsed = StreakState.fromSupabaseJson(<String, dynamic>{
      'user_id': 'uid_res',
      'today_wib': '2027-01-01',
      'current_streak': 0,
      'longest_streak': 12,
      'is_lit_today': false,
      'minutes_today': 0,
      'daily_target_minutes': 10,
      'restores_left': 4,
      'restores_max': 5,
      'restore_month_wib': '2027-01-01',
      'can_restore': true,
      'recoverable_streak': 10,
      'restored': false,
      'total_xp': 500,
      'level': 4,
      'level_xp': 20,
      'next_level_xp': 195,
    });
    expect(parsed.restoresLeft, 4);
    expect(parsed.restoresMax, 5);
    expect(parsed.canRestore, isTrue);
    expect(parsed.recoverableStreak, 10);

    final cached = StreakState.fromSupabaseJson(parsed.toCacheJson());
    expect(cached.restoresLeft, 4);
    expect(cached.restoresMax, 5);
    expect(cached.canRestore, isTrue);
    expect(cached.recoverableStreak, 10);
    expect(cached.restoreMonthWib, '2027-01-01');
  });

  test('StreakState roundtrips Supabase JSON and cache format', () {
    final json = <String, dynamic>{
      'user_id': 'uid_abc',
      'today_wib': '2027-01-01',
      'week_start_wib': '2026-12-28',
      'current_streak': 7,
      'longest_streak': 12,
      'is_lit_today': true,
      'minutes_today': 14,
      'episodes_today': 1,
      'daily_target_minutes': 10,
      'freezes_left': 1,
      'freezes_max': 1,
      'total_xp': 3000,
      'level': 13,
      'level_xp': 210,
      'next_level_xp': 330,
      'claimed_milestones': [7],
      'week_days': [
        for (var i = 0; i < 7; i++)
          {
            'date': '2026-12-${28 + i > 31 ? (28 + i - 31).toString().padLeft(2, '0') : (28 + i)}',
            'status': i == 4 ? 'todayActive' : (i < 4 ? 'active' : 'upcoming'),
            'minutes_watched': i <= 4 ? 12 : 0,
            'episodes_completed': i <= 4 ? 1 : 0,
          },
      ],
    };
    final parsed = StreakState.fromSupabaseJson(json);
    expect(parsed.isMockData, isFalse);
    expect(parsed.level, 13);
    expect(parsed.currentXp, 210);
    expect(parsed.nextLevelXp, 330);
    expect(parsed.currentWeekDays.length, 7);
    expect(parsed.milestones.first.unlocked, isTrue);

    final cached = StreakState.fromSupabaseJson(parsed.toCacheJson());
    expect(cached.userId, 'uid_abc');
    expect(cached.totalXp, 3000);
    expect(cached.currentStreak, 7);
    expect(cached.claimedMilestones, [7]);
  });

  test(
    'MockStreakNotifier ignites once and replays sequence without double XP',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final initial = container.read(mockStreakProvider);
      expect(initial.currentStreak, 6);
      expect(initial.isLitToday, isFalse);
      expect(initial.totalXp, 1420);
      expect(initial.level, 8);

      container.read(mockStreakProvider.notifier).igniteToday();
      final lit = container.read(mockStreakProvider);
      expect(lit.currentStreak, 7);
      expect(lit.isLitToday, isTrue);
      expect(lit.totalXp, 1590);
      expect(lit.currentXp, 225);
      expect(lit.igniteSequence, 1);
      expect(lit.milestones.first.unlocked, isTrue);

      container.read(mockStreakProvider.notifier).igniteToday();
      final replayed = container.read(mockStreakProvider);
      expect(replayed.currentStreak, 7);
      expect(replayed.totalXp, 1590);
      expect(replayed.igniteSequence, 2);

      container.read(mockStreakProvider.notifier).resetDemo();
      final reset = container.read(mockStreakProvider);
      expect(reset.currentStreak, 6);
      expect(reset.isLitToday, isFalse);
    },
  );

  testWidgets(
    'StreakDetailScreen shows Peringkatmu card when caller ranks outside top 50',
    (tester) async {
      final outsideTop50 = LeaderboardSnapshot.fromSupabaseJson(
        <String, dynamic>{
          'metric': 'streak',
          'total_public': 100,
          'my_rank': 73,
          'my_is_public': true,
          'my_entry': {
            'rank': 73,
            'user_id': 'u_me_outside',
            'display_name': 'Penonton 73',
            'current_streak': 1,
            'longest_streak': 3,
            'level': 2,
            'total_xp': 180,
            'is_current_user': true,
          },
          'entries': [
            {
              'rank': 1,
              'user_id': 'u_top_1',
              'display_name': 'Juara Satu',
              'current_streak': 30,
              'longest_streak': 30,
              'level': 12,
              'total_xp': 2500,
              'is_current_user': false,
            },
          ],
        },
        LeaderboardMetric.streak,
        viewerUid: 'u_me_outside',
      );
      expect(outsideTop50.myEntry?.id, 'u_me_outside');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeStreakProvider.overrideWithValue(
              StreakState.fromSupabaseJson(const <String, dynamic>{
                'user_id': 'u_me_outside',
                'current_streak': 3,
                'longest_streak': 3,
                'total_xp': 120,
                'level': 1,
                'today_wib': '2027-01-01',
              }),
            ),
            leaderboardProvider(
              LeaderboardMetric.streak,
            ).overrideWith((ref) async => outsideTop50),
          ],
          child: const MaterialApp(home: StreakDetailScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Peringkatmu'), findsOneWidget);
      expect(find.text('#73'), findsOneWidget);
      expect(find.text('Peringkat #73 dari 100 profil publik'), findsOneWidget);
    },
  );

  testWidgets('StreakDetailScreen ignites and resets mock streak cleanly', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: StreakDetailScreen())),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<int>(6)), findsOneWidget);
    expect(find.text('Nyalakan api demo'), findsOneWidget);
    expect(find.text('Leaderboard'), findsOneWidget);
    expect(find.text('Raka Pratama'), findsOneWidget);

    // Let the auto-dismiss toast timer finish cleanly.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Nyalakan api demo'));
    await tester.pumpAndSettle();

    // Full-screen ignition overlay appears with updated count and message.
    expect(find.text('Api hari ini sudah menyala.'), findsOneWidget);
    expect(find.text('Ketuk untuk menutup'), findsOneWidget);

    await tester.tap(find.text('Ketuk untuk menutup'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<int>(7)), findsOneWidget);
    await tester.tap(find.byTooltip('Aturan'));
    await tester.pumpAndSettle();
    expect(find.text('Ulangi simulasi'), findsOneWidget);

    await tester.ensureVisible(find.text('Ulangi simulasi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ulangi simulasi'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<int>(6)), findsOneWidget);
    expect(find.text('Nyalakan api demo'), findsOneWidget);
    expect(find.text('Leaderboard'), findsOneWidget);
    expect(find.text('Raka Pratama'), findsOneWidget);

    // Let the auto-dismiss toast timer finish cleanly.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'PublicProfileScreen hides private account and session elements',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            profileUserProvider.overrideWithValue(_MockUser()),
            userProfileRepositoryProvider.overrideWithValue(_MockRepo()),
          ],
          child: const MaterialApp(home: PublicProfileScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Profil Publik'), findsOneWidget);
      expect(find.text('IdlerSMP'), findsOneWidget);
      expect(find.text('Level 8'), findsOneWidget);
      expect(find.text('6 hari beruntun'), findsOneWidget);

      // Private sections must be completely hidden.
      expect(find.text('private@example.com'), findsNothing);
      expect(find.text('Akun Google'), findsNothing);
      expect(find.text('Keluar'), findsNothing);
      expect(find.text('Tersinkron ke Cloud'), findsNothing);
      expect(find.text('AKUN & SESI'), findsNothing);
      expect(find.text('Pratinjau Profil Publik'), findsNothing);
    },
  );
  testWidgets(
    'public pull reloads both rankings while keeping member and streak',
    (t) async {
      await t.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final scope = ProviderContainer();
      addTearDown(scope.dispose);
      scope.read(mockStreakProvider.notifier).igniteToday();
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: const MaterialApp(home: PublicProfileScreen(memberId: 'u2')),
        ),
      );
      await t.pumpAndSettle();
      final ranks = {
        for (final metric in LeaderboardMetric.values)
          metric: scope.read(mockLeaderboardProvider(metric)),
      };
      final progress = scope.read(mockStreakProvider);
      await t.drag(find.byType(CustomScrollView), const Offset(0, 350));
      await t.pump(const Duration(milliseconds: 80));
      expect(
        t
            .widget<OmnimeRefreshGlassPill>(find.byType(OmnimeRefreshGlassPill))
            .isRefreshing,
        isTrue,
      );
      await t.pumpAndSettle();
      for (final metric in ranks.keys) {
        expect(
          scope.read(mockLeaderboardProvider(metric)),
          isNot(same(ranks[metric])),
        );
      }
      expect(scope.read(mockStreakProvider), same(progress));
      expect(find.text('Nadia Kusuma'), findsOneWidget);
      expect(find.text('Peringkat streak #2'), findsOneWidget);
      expect(
        t
            .widget<OmnimeRefreshGlassPill>(find.byType(OmnimeRefreshGlassPill))
            .isRefreshing,
        isFalse,
      );
    },
  );
  for (final size in [
    const Size(320, 640),
    const Size(375, 812),
    const Size(844, 390),
    const Size(800, 1280),
  ]) {
    testWidgets('Leaderboard and public preview at $size', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (c, child) => MediaQuery(
              data: MediaQuery.of(c).copyWith(
                disableAnimations: true,
                textScaler: TextScaler.linear(size.width == 320 ? 2 : 1),
              ),
              child: child!,
            ),
            home: const StreakDetailScreen(),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String text) async {
        final target = find.text(text);
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
      }

      expect(t.widget<StreakFlame>(find.byType(StreakFlame)).isLit, isFalse);
      await t.tap(find.byType(StreakFlame));
      await t.pumpAndSettle();
      expect(t.widget<StreakFlame>(find.byType(StreakFlame)).isLit, isTrue);
      expect(find.text('225 / 255 XP'), findsOneWidget);
      await tap('Lihat semua target');
      expect(find.text('+1200 XP'), findsOneWidget);
      void verifyRank(int position, String name) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('rank-$position')),
            matching: find.text(name),
          ),
          findsOneWidget,
        );
      }

      void checkPodium() {
        Rect photo(int rank) =>
            t.getRect(find.byKey(ValueKey('portrait-$rank')));
        for (var rank = 1; rank <= 3; rank++) {
          expect(find.byKey(ValueKey('round-$rank')), findsOneWidget);
          expect(photo(rank).width, closeTo(photo(rank).height, .1));
        }
        expect(photo(1).top, lessThan(photo(2).top));
        expect(photo(2).top, lessThan(photo(3).top));
        if (size.width != 320) {
          for (var i = 1; i <= 3; i++) {
            final stand = t.getRect(find.byKey(ValueKey('stand-$i')));
            expect(
              stand.top,
              inInclusiveRange(photo(i).center.dy, photo(i).bottom),
            );
            expect(stand.center.dx, closeTo(photo(i).center.dx, 1));
          }
          expect(photo(2).left, lessThan(photo(1).left));
          expect(photo(1).left, lessThan(photo(3).left));
        }
      }

      checkPodium();
      verifyRank(1, 'Raka Pratama');
      verifyRank(2, 'Nadia Kusuma');
      verifyRank(3, 'Dimas Arya');
      await tap('Level');
      checkPodium();
      verifyRank(1, 'Nadia Kusuma');
      verifyRank(2, 'Raka Pratama');
      verifyRank(3, 'Dimas Arya');
      await tap('Nadia Kusuma');
      expect(find.text('Level 25'), findsOneWidget);
      expect(find.text('Peringkat streak #2'), findsOneWidget);
      if (size.width == 375) {
        double gap() =>
            t.getTopLeft(find.text('Nadia Kusuma')).dy -
            t.getBottomLeft(find.byType(CommunityPortrait)).dy;
        final initial = gap();
        await t.drag(find.byType(CustomScrollView), const Offset(0, -80));
        await t.pumpAndSettle();
        expect(gap(), closeTo(initial, 1));
      }
      expect(find.text('One Piece'), findsOneWidget);
      await tap('The Apothecary Diaries 3');
      expect(find.textContaining('Maomao kembali'), findsOneWidget);
      await tap('Tutup');
      expect(find.textContaining('Maomao kembali'), findsNothing);
      await t.tap(find.byTooltip('Kembali'));
      await t.pumpAndSettle();
      expect(find.text('Leaderboard'), findsOneWidget);
      await tap('Peringkatmu');
      expect(find.text('IdlerSMP'), findsOneWidget);
      await t.tap(find.byTooltip('Kembali'));
      await t.pumpAndSettle();
      await tap('Salsa Wijaya');
      expect(find.text('Peringkat streak #4'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('Both flame sizes stay animated and respect reduced motion', (
    t,
  ) async {
    StreakFlame.disableAmbientLoopForTesting = false;
    for (final size in [36.0, 160.0]) {
      Widget flame(bool reduced, {bool lit = true}) => MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Center(
          child: StreakFlame(isLit: lit, size: size),
        ),
      );
      await t.pumpWidget(flame(false, lit: false));
      await t.pump();
      expect(t.binding.hasScheduledFrame, isFalse);
      await t.pumpWidget(flame(false));
      await t.pump(const Duration(seconds: 7));
      expect(t.binding.hasScheduledFrame, isTrue);
      await t.pumpWidget(flame(true));
      await t.pump();
      expect(t.binding.hasScheduledFrame, isFalse);
    }
  });

  test('LeaderboardEntry rejects invalid avatar URLs via sanitizePublicHttpsUrl', () {
    for (final bad in [
      'https:///no-host.png',
      'https://media.omnifylabs.id/has space.webp',
      'http://media.omnifylabs.id/insecure.webp',
      '',
    ]) {
      final entry = LeaderboardEntry.fromSupabaseJson(<String, dynamic>{
        'user_id': 'u_bad',
        'display_name': 'Uji',
        'avatar_url': bad,
      });
      expect(entry.avatarUrl, isNull, reason: 'Expected rejection for: $bad');
    }
    final valid = LeaderboardEntry.fromSupabaseJson(<String, dynamic>{
      'user_id': 'u_ok',
      'display_name': 'Uji Valid',
      'avatar_url': 'https://media.omnifylabs.id/avatars/u_ok.webp',
    });
    expect(valid.avatarUrl, 'https://media.omnifylabs.id/avatars/u_ok.webp');
  });

  testWidgets('showStreakIgnitionOverlay hides +0 XP when xpEarned is zero', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showStreakIgnitionOverlay(
                context,
                previousStreak: 6,
                newStreak: 7,
                xpEarned: 0,
              ),
              child: const Text('Buka'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Buka'));
    await tester.pumpAndSettle();

    expect(find.text('Lanjutkan besok.'), findsOneWidget);
    expect(find.textContaining('+0 XP'), findsNothing);
  });

  testWidgets(
    'PublicProfileScreen hides mock streak stats for signed-in owner when Supabase is configured',
    (tester) async {
      final emptySnap = const LeaderboardSnapshot(
        metric: LeaderboardMetric.streak,
        entries: <LeaderboardEntry>[],
        totalPublic: 0,
        isMockData: false,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            profileUserProvider.overrideWithValue(_MockUser()),
            userProfileRepositoryProvider.overrideWithValue(_MockRepo()),
            publicProfileRepositoryProvider.overrideWithValue(
              _FakeConfiguredPublicProfileRepo(),
            ),
            streakRepositoryProvider.overrideWithValue(
              _FakeStreakRepo((uid, _) async => throw StateError('unused')),
            ),
            myStreakProvider.overrideWith(MyStreakNotifier.new),
            leaderboardProvider(
              LeaderboardMetric.streak,
            ).overrideWith((ref) async => emptySnap),
            leaderboardProvider(
              LeaderboardMetric.level,
            ).overrideWith((ref) async => const LeaderboardSnapshot(
              metric: LeaderboardMetric.level,
              entries: <LeaderboardEntry>[],
              totalPublic: 0,
              isMockData: false,
            )),
            activeStreakProvider.overrideWith(
              (ref) => ref.watch(mockStreakProvider),
            ),
          ],
          child: const MaterialApp(
            home: PublicProfileScreen(memberId: 'demo-uid'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('IdlerSMP'), findsOneWidget);
      expect(find.text('6 hari beruntun'), findsNothing);
      expect(find.text('Level 8'), findsNothing);
      expect(find.textContaining('Demo ·'), findsNothing);
    },
  );

  testWidgets(
    'CommunityPage uses OmnimeRefreshGlassPill instead of default RefreshIndicator',
    (tester) async {
      var refreshed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: CommunityPage(
            title: 'Streak',
            isDemo: false,
            onRefresh: () async {
              refreshed = true;
            },
            body: const SizedBox(height: 600),
          ),
        ),
      );
      expect(find.byType(RefreshIndicator), findsNothing);
      expect(find.byType(OmnimeRefreshGlassPill), findsOneWidget);

      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, 320));
      await tester.pump(const Duration(milliseconds: 80));
      expect(
        tester
            .widget<OmnimeRefreshGlassPill>(find.byType(OmnimeRefreshGlassPill))
            .isRefreshing,
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(refreshed, isTrue);
    },
  );

  test('StreakState.mergeSlimTick handles rollover, empty day, bad week, and preserves restoresLeft', () {
    final base = StreakState.fromSupabaseJson(<String, dynamic>{
      'user_id': 'u_slim',
      'today_wib': '2027-01-01',
      'current_streak': 4,
      'longest_streak': 8,
      'is_lit_today': false,
      'minutes_today': 5,
      'restores_left': 3,
      'restores_max': 5,
      'total_xp': 200,
      'level': 2,
      'level_xp': 50,
      'next_level_xp': 165,
      'week_days': [
        for (var i = 0; i < 7; i++)
          {
            'date': '2026-12-${28 + i > 31 ? (28 + i - 31).toString().padLeft(2, '0') : (28 + i)}',
            'status': i == 4 ? 'todayPending' : (i < 4 ? 'missed' : 'upcoming'),
          },
      ],
    });
    expect(base.mergeSlimTick({'today_wib': '2027-01-02'}), isNull);
    expect(base.mergeSlimTick({'today_wib': ''}), isNull);
    expect(
      base.copyWith(days: const <StreakDayRecord>[]).mergeSlimTick({
        'today_wib': '2027-01-01',
      }),
      isNull,
    );
    final merged = base.mergeSlimTick({
      'today_wib': '2027-01-01',
      'is_lit_today': true,
      'minutes_today': 10,
      'current_streak': 5,
      'total_xp': 230,
      'level': 2,
      'level_xp': 80,
      'next_level_xp': 165,
    });
    expect(merged, isNotNull);
    expect(merged!.restoresLeft, 3);
    expect(merged.isLitToday, isTrue);
    expect(merged.days[4].status, StreakDayStatus.todayActive);
  });

  test('StreakRepository handles just_lit_today refresh, recordNobarActivity, and leaderboard TTL cache', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    NetworkSecurityService.setTestOverride(NetworkSecurityStatus.safe);
    addTearDown(() => NetworkSecurityService.setTestOverride(null));

    final calls = <String>[];
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (req, handler) {
            final path = req.uri.path;
            calls.add(path);
            if (path.endsWith('/get_my_streak_state')) {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: req,
                  statusCode: 200,
                  data: {
                    'user_id': 'u_repo',
                    'today_wib': '2027-01-01',
                    'current_streak': 5,
                    'longest_streak': 5,
                    'is_lit_today': true,
                    'minutes_today': 10,
                    'restores_left': 4,
                    'restores_max': 5,
                    'total_xp': 200,
                    'level': 2,
                    'week_days': [
                      for (var i = 0; i < 7; i++)
                        {'date': '2027-01-0${i + 1}', 'status': i == 0 ? 'todayActive' : 'upcoming'},
                    ],
                  },
                ),
              );
              return;
            }
            if (path.endsWith('/record_nobar_activity')) {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: req,
                  statusCode: 200,
                  data: {
                    'slim': true,
                    'today_wib': '2027-01-01',
                    'current_streak': 5,
                    'longest_streak': 5,
                    'is_lit_today': true,
                    'just_lit_today': true,
                    'minutes_today': 10,
                    'xp_gained': 40,
                    'minutes_credited': 2,
                    'total_xp': 240,
                    'level': 2,
                  },
                ),
              );
              return;
            }
            handler.resolve(
              Response<dynamic>(
                requestOptions: req,
                statusCode: 200,
                data: {
                  'metric': 'streak',
                  'total_public': 1,
                  'my_is_public': true,
                  'entries': [],
                },
              ),
            );
          },
        ),
      );
    final repo = StreakRepository(
      supabaseUrl: 'https://fixture.example.org',
      supabaseAnonKey: 'anon',
      dio: dio,
      tokenProvider: ({bool forceRefresh = false}) async => 'tok',
    );
    final res = await repo.recordNobarActivity(
      uid: 'u_repo',
      deltaMinutes: 2,
      roomCode: 'room1',
      isHost: true,
    );
    expect(res.justLitToday, isTrue);
    expect(calls.any((p) => p.endsWith('/get_my_streak_state')), isTrue);

    calls.clear();
    await repo.fetchLeaderboard(LeaderboardMetric.streak, cacheKey: 'u_repo');
    await repo.fetchLeaderboard(LeaderboardMetric.streak, cacheKey: 'u_repo');
    expect(calls.length, 1);
    repo.invalidateLeaderboardCache('u_repo');
    await repo.fetchLeaderboard(LeaderboardMetric.streak, cacheKey: 'u_repo');
    expect(calls.length, 2);
  });

  test('MyStreakNotifier guards ABA UID switch against stale refresh', () async {
    User? currentUser = _MockUser();
    final pending = <Completer<StreakState>>[];
    final repo = _FakeStreakRepo((_, _) => throw UnimplementedError());
    final container = ProviderContainer(
      overrides: [
        profileUserProvider.overrideWith((ref) => currentUser),
        streakRepositoryProvider.overrideWithValue(
          _ControlledStreakRepo(repo, pending),
        ),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(myStreakProvider, (_, _) {});
    addTearDown(sub.close);
    final notifier = container.read(myStreakProvider.notifier);

    final stale = notifier.refresh();
    final staleCompleter = pending.last;
    currentUser = null;
    container.invalidate(profileUserProvider);
    await Future<void>.delayed(Duration.zero);
    currentUser = _MockUser();
    container.invalidate(profileUserProvider);
    await Future<void>.delayed(Duration.zero);

    staleCompleter.complete(
      StreakState.fromSupabaseJson(const {
        'user_id': 'demo-uid',
        'today_wib': '2027-01-01',
        'current_streak': 99,
      }),
    );
    expect(await stale, isNull);
  });

  testWidgets('StreakDetailScreen live mode exposes unlit flame and missed day semantics', (
    tester,
  ) async {
    final liveUnlit = StreakState.fromSupabaseJson(<String, dynamic>{
      'user_id': 'u_live',
      'today_wib': '2027-01-02',
      'current_streak': 0,
      'longest_streak': 3,
      'is_lit_today': false,
      'minutes_today': 2,
      'daily_target_minutes': 10,
      'restores_left': 5,
      'restores_max': 5,
      'total_xp': 50,
      'level': 1,
      'week_days': [
        for (var i = 0; i < 7; i++)
          {
            'date': '2026-12-${28 + i > 31 ? (28 + i - 31).toString().padLeft(2, '0') : (28 + i)}',
            'status': i == 0 ? 'missed' : (i == 5 ? 'todayPending' : 'upcoming'),
          },
      ],
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeStreakProvider.overrideWithValue(liveUnlit),
          leaderboardProvider(LeaderboardMetric.streak).overrideWith(
            (ref) async => const LeaderboardSnapshot(
              metric: LeaderboardMetric.streak,
              entries: <LeaderboardEntry>[],
              totalPublic: 0,
              myIsPublic: false,
              viewerUid: 'u_live',
            ),
          ),
        ],
        child: const MaterialApp(home: StreakDetailScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('Api belum menyala')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Terlewat')), findsOneWidget);
  });

  testWidgets('RankShowcase renders 1 and 2 entries without overflow', (
    tester,
  ) async {
    const one = [
      LeaderboardEntry(
        id: 'u1',
        name: 'Satu',
        initials: 'S',
        avatarColorValue: 0xFF0057FF,
        avatarEndColorValue: 0xFF0A2A66,
        streakDays: 10,
        level: 4,
        xp: 500,
        rank: 1,
        isRemote: true,
      ),
    ];
    const two = [
      ...one,
      LeaderboardEntry(
        id: 'u2',
        name: 'Dua',
        initials: 'D',
        avatarColorValue: 0xFF0057FF,
        avatarEndColorValue: 0xFF0A2A66,
        streakDays: 7,
        level: 3,
        xp: 350,
        rank: 2,
        isRemote: true,
      ),
    ];
    for (final list in [one, two]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RankShowcase(members: list, byDays: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('EditPublicProfileScreen skips R2 delete on DB save error and tolerates post-save delete failure', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final initial = const PublicProfile(
      userId: 'demo-uid',
      displayName: 'IdlerSMP',
      bannerRef: 'https://media.test.example/banners/demo-uid.webp?v=1',
      avatarUrl: 'https://media.test.example/avatars/demo-uid.webp?v=1',
      isPublic: true,
    );
    final fakeRepo = _SpyPublicProfileRepo(
      initial: initial,
      saveError: const PublicProfileException('Supabase 500'),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileUserProvider.overrideWithValue(_MockUser()),
          userProfileRepositoryProvider.overrideWithValue(_MockRepo()),
          publicProfileRepositoryProvider.overrideWithValue(fakeRepo),
          streakRepositoryProvider.overrideWithValue(
            _FakeStreakRepo((_, _) async => StreakState.buildInitialMock()),
          ),
          myMissionsProvider.overrideWith(_NoopMissionsNotifier.new),
        ],
        child: const MaterialApp(home: EditPublicProfileScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Reset banner'));
    await tester.pump();
    await tester.tap(find.text('Reset foto'));
    await tester.pump();
    await tester.tap(find.text('Simpan'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(fakeRepo.saveCalls, 1);
    expect(fakeRepo.deleteBannerCalls, 0);
    expect(fakeRepo.deleteAvatarCalls, 0);
    expect(find.text('Supabase 500'), findsOneWidget);

    fakeRepo.saveError = null;
    fakeRepo.deleteError = const PublicProfileException('R2 delete 502');
    await tester.tap(find.text('Simpan'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 200));
    expect(fakeRepo.saveCalls, 2);
    expect(fakeRepo.deleteBannerCalls, 1);
    expect(fakeRepo.deleteAvatarCalls, 1);
    expect(find.text('R2 delete 502'), findsNothing);
    expect(find.text('Profil berhasil diperbarui'), findsOneWidget);
    // Drain toast auto-dismiss timer so no pending timer assertion triggers.
    await tester.pump(const Duration(seconds: 4));
  });

  test('MyStreakNotifier drops stale recordMinutes and restoreStreak across A -> null -> A', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final pendingMinutes = <Completer<StreakState>>[];
    final pendingRestores = <Completer<StreakState>>[];
    final repo = _AbaStreakRepo(pendingMinutes, pendingRestores);
    final userBox = _MutableUserBox(_MockUser());
    final container = ProviderContainer(
      overrides: [
        profileUserProvider.overrideWith((ref) => userBox.current),
        streakRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(myStreakProvider, (_, _) {});
    addTearDown(sub.close);
    await container.read(myStreakProvider.future);
    final notifier = container.read(myStreakProvider.notifier);

    final staleMinFuture = notifier.recordMinutes(5);
    final staleMinCompleter = pendingMinutes.last;
    userBox.current = null;
    container.invalidate(profileUserProvider);
    await Future<void>.delayed(Duration.zero);
    userBox.current = _MockUser();
    container.invalidate(profileUserProvider);
    final fresh = await container.read(myStreakProvider.future);

    staleMinCompleter.complete(
      fresh!.copyWith(currentStreak: 99, totalXp: 9999, justLitToday: true),
    );
    expect(await staleMinFuture, isNull);
    expect(container.read(myStreakProvider).valueOrNull?.currentStreak, fresh.currentStreak);

    final staleRestoreFuture = notifier.restoreStreak();
    final staleRestoreCompleter = pendingRestores.last;
    userBox.current = null;
    container.invalidate(profileUserProvider);
    await Future<void>.delayed(Duration.zero);
    userBox.current = _MockUser();
    container.invalidate(profileUserProvider);
    final fresh2 = await container.read(myStreakProvider.future);

    staleRestoreCompleter.complete(
      fresh2!.copyWith(currentStreak: 77, totalXp: 7777, restored: true),
    );
    expect(await staleRestoreFuture, isNull);
    expect(container.read(myStreakProvider).valueOrNull?.currentStreak, fresh2.currentStreak);
  });

  testWidgets('PublicProfileScreen uses ownerStats totalWatchMinutes instead of capped history', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final fakeProfileRepo = _FakeConfiguredPublicProfileRepo();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileUserProvider.overrideWithValue(_MockUser()),
          userProfileRepositoryProvider.overrideWithValue(_MockRepo()),
          publicProfileRepositoryProvider.overrideWithValue(fakeProfileRepo),
          streakRepositoryProvider.overrideWithValue(
            _FakeStreakRepo((_, _) async => StreakState.buildInitialMock()),
          ),
          myStreakProvider.overrideWith(
            () => _FixedStreakNotifier(
              StreakState.fromSupabaseJson(<String, dynamic>{
                'user_id': 'demo-uid',
                'current_streak': 1,
                'longest_streak': 1,
                'total_xp': 42,
                'level': 1,
              }),
            ),
          ),
          leaderboardProvider.overrideWith(
            (ref, metric) async => LeaderboardSnapshot(
              metric: metric,
              entries: const <LeaderboardEntry>[],
              totalPublic: 0,
              myIsPublic: true,
              viewerUid: 'demo-uid',
            ),
          ),
        ],
        child: const MaterialApp(home: PublicProfileScreen(memberId: 'demo-uid')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Jam nonton'), findsOneWidget);
    // _MockRepo reports totalWatchMinutes = 438 (7.3h -> rounds to 7h) with empty history.
    expect(find.text('7'), findsOneWidget);
  });
}

class _NoopMissionsNotifier extends MissionsNotifier {
  @override
  Future<MissionsSnapshot?> build() async =>
      const MissionsSnapshot(userId: 'demo-uid', missions: <MissionItem>[]);

  @override
  Future<MissionsSnapshot?> refresh() async =>
      const MissionsSnapshot(userId: 'demo-uid', missions: <MissionItem>[]);
}

class _FixedStreakNotifier extends MyStreakNotifier {
  _FixedStreakNotifier(this._state);
  final StreakState _state;
  @override
  Future<StreakState?> build() async => _state;
}

class _MutableUserBox {
  _MutableUserBox(this.current);
  User? current;
}

class _AbaStreakRepo extends StreakRepository {
  _AbaStreakRepo(this._pendingMinutes, this._pendingRestores)
    : super(
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon',
      );
  final List<Completer<StreakState>> _pendingMinutes;
  final List<Completer<StreakState>> _pendingRestores;

  @override
  Future<StreakState> fetchMyStreak(String uid) async =>
      StreakState.fromSupabaseJson(<String, dynamic>{
        'user_id': uid,
        'current_streak': 2,
        'longest_streak': 5,
        'total_xp': 120,
        'level': 1,
      });

  @override
  Future<StreakState> recordWatchMinutes(String uid, int deltaMinutes) {
    final c = Completer<StreakState>();
    _pendingMinutes.add(c);
    return c.future;
  }

  @override
  Future<StreakState> restoreMyStreak(String uid) {
    final c = Completer<StreakState>();
    _pendingRestores.add(c);
    return c.future;
  }
}

class _SpyPublicProfileRepo extends PublicProfileRepository {
  _SpyPublicProfileRepo({
    required this.initial,
    this.saveError,
  }) : super(
         supabaseUrl: 'https://example.supabase.co',
         supabaseAnonKey: 'anon',
         mediaUploadUrl: 'https://worker.test.workers.dev',
       );

  final PublicProfile initial;
  Object? saveError;
  Object? deleteError;
  int saveCalls = 0;
  int deleteBannerCalls = 0;
  int deleteAvatarCalls = 0;

  @override
  Future<PublicProfile?> fetchProfile(String userId) async => initial;

  @override
  Future<PublicProfile?> readCachedProfile(String userId) async => initial;

  @override
  Future<PublicProfile> saveProfile(PublicProfile profile) async {
    saveCalls++;
    final err = saveError;
    if (err != null) throw err;
    return profile;
  }

  @override
  Future<void> deleteBanner() async {
    deleteBannerCalls++;
    final err = deleteError;
    if (err != null) throw err;
  }

  @override
  Future<void> deleteAvatar() async {
    deleteAvatarCalls++;
    final err = deleteError;
    if (err != null) throw err;
  }
}

class _ControlledStreakRepo extends StreakRepository {
  _ControlledStreakRepo(this._inner, this._pending)
    : super(
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon',
      );
  final StreakRepository _inner;
  final List<Completer<StreakState>> _pending;

  @override
  Future<StreakState> fetchMyStreak(String uid) {
    final c = Completer<StreakState>();
    _pending.add(c);
    return c.future;
  }

  @override
  Future<StreakState> recordWatchMinutes(String uid, int deltaMinutes) =>
      _inner.recordWatchMinutes(uid, deltaMinutes);
}
