import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/core/data/user_profile_repository.dart';
import 'package:omnime/core/widgets/omnime_refresh_pill.dart';
import 'package:omnime/core/models/user_profile_models.dart';
import 'package:omnime/features/profile/providers/profile_providers.dart';
import 'package:omnime/features/profile/public_profile_screen.dart';
import 'package:omnime/features/streak/models/streak_models.dart';
import 'package:omnime/features/streak/streak_detail_screen.dart';
import 'package:omnime/features/streak/widgets/streak_flame.dart';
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
  Future<void> ensureUserDocument(User user) async {}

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

void main() {
  setUp(() {
    StreakFlame.disableAmbientLoopForTesting = true;
  });

  tearDown(() {
    StreakFlame.disableAmbientLoopForTesting = false;
  });

  test(
    'MockStreakNotifier ignites once and replays sequence without double XP',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final initial = container.read(mockStreakProvider);
      expect(initial.currentStreak, 6);
      expect(initial.isLitToday, isFalse);
      expect(initial.currentXp, 1420);

      container.read(mockStreakProvider.notifier).igniteToday();
      final lit = container.read(mockStreakProvider);
      expect(lit.currentStreak, 7);
      expect(lit.isLitToday, isTrue);
      expect(lit.currentXp, 1520);
      expect(lit.igniteSequence, 1);
      expect(lit.milestones.first.unlocked, isTrue);

      container.read(mockStreakProvider.notifier).igniteToday();
      final replayed = container.read(mockStreakProvider);
      expect(replayed.currentStreak, 7);
      expect(replayed.currentXp, 1520);
      expect(replayed.igniteSequence, 2);

      container.read(mockStreakProvider.notifier).resetDemo();
      final reset = container.read(mockStreakProvider);
      expect(reset.currentStreak, 6);
      expect(reset.isLitToday, isFalse);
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
    await tester.tap(find.byTooltip('Aturan dan simulasi'));
    await tester.pumpAndSettle();
    expect(find.text('Ulangi simulasi'), findsOneWidget);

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
      expect(find.text('Level 12'), findsOneWidget);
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
      expect(find.text('1520 / 2000 XP'), findsOneWidget);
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
}
