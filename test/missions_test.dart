import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/core/data/streak_repository.dart';
import 'package:omnime/features/profile/providers/profile_providers.dart';
import 'package:omnime/features/streak/models/mission_models.dart';
import 'package:omnime/features/streak/models/streak_models.dart';
import 'package:omnime/features/streak/providers/streak_providers.dart';
import 'package:omnime/features/streak/streak_detail_screen.dart';
import 'package:omnime/features/streak/widgets/missions_panel.dart';
import 'package:omnime/features/streak/widgets/streak_flame.dart';

class _TestUser extends Fake implements User {
  _TestUser(this.uid);
  @override
  final String uid;
}

class _ControlledMissionsRepo extends StreakRepository {
  _ControlledMissionsRepo()
    : super(
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon',
      );

  final pending = <Completer<(MissionsSnapshot, StreakState?)>>[];

  @override
  Future<(MissionsSnapshot, StreakState?)> fetchMyMissions(String uid) {
    final c = Completer<(MissionsSnapshot, StreakState?)>();
    pending.add(c);
    return c.future;
  }
}

void main() {
  setUp(() {
    StreakFlame.disableAmbientLoopForTesting = true;
  });

  tearDown(() {
    StreakFlame.disableAmbientLoopForTesting = false;
  });

  test('MissionsSnapshot parses JSON, clamps progress, and counts daily done', () {
    final snap = MissionsSnapshot.fromSupabaseJson(<String, dynamic>{
      'today_wib': '2027-01-01',
      'week_start_wib': '2026-12-28',
      'completed_missions': [
        {
          'id': 'daily_watch_10m',
          'group': 'daily',
          'period_key': '2027-01-01',
          'title': 'Nyalakan Api',
          'xp_reward': 20,
        },
      ],
      'missions': [
        {
          'id': 'daily_watch_10m',
          'group': 'daily',
          'period_key': '2027-01-01',
          'title': 'Nyalakan Api',
          'description': 'Nonton aktif 10 menit hari ini',
          'progress': 99,
          'target': 10,
          'xp_reward': 20,
          'completed': true,
          'claimed_at': '2027-01-01T14:00:00Z',
        },
        {
          'id': 'daily_nobar_session',
          'group': 'daily',
          'period_key': '2027-01-01',
          'title': 'Nobar Bareng',
          'description': 'Nonton aktif 5 menit di room Nobar hari ini',
          'progress': 0,
          'target': 1,
          'xp_reward': 40,
          'completed': false,
        },
      ],
    }, userId: 'u_test');

    expect(snap.isMockData, isFalse);
    expect(snap.dailyTotal, 2);
    expect(snap.dailyDone, 1);
    expect(snap.missions.first.progress, 10);
    expect(snap.missions.first.ratio, 1.0);
    expect(snap.completedNow.single.dedupeKey, 'daily_watch_10m:2027-01-01');

    final cached = MissionsSnapshot.fromSupabaseJson(
      snap.toCacheJson(),
      userId: 'u_test',
    );
    expect(cached.missions.length, 2);
    expect(cached.dailyDone, 1);
  });

  test('MissionsNotifier.claimNotices dedupes mission notices per session', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(myMissionsProvider.notifier);
    const notice = CompletedMissionNotice(
      id: 'once_saved_5',
      group: MissionGroup.once,
      periodKey: 'once',
      title: 'Kolektor Awal',
      xpReward: 75,
    );
    expect(notifier.claimNotices(const [notice]).length, 1);
    expect(notifier.claimNotices(const [notice]), isEmpty);
  });

  testWidgets('MissionsPanel groups daily, weekly, and once missions cleanly', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MissionsPanel(snapshot: MissionsSnapshot.mockSnapshot()),
          ),
        ),
      ),
    );
    expect(find.text('Harian'), findsOneWidget);
    expect(find.text('Mingguan'), findsOneWidget);
    expect(find.text('Pencapaian'), findsOneWidget);
    expect(find.text('Nyalakan Api'), findsOneWidget);
    expect(find.text('Nobar Bareng'), findsOneWidget);
    expect(find.text('Selesai'), findsWidgets);
  });

  testWidgets('StreakDetailScreen switches cleanly between Peringkat and Misi', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: StreakDetailScreen())),
    );
    await tester.pumpAndSettle();

    expect(find.text('Leaderboard'), findsOneWidget);
    await tester.ensureVisible(find.text('Misi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Misi'));
    await tester.pumpAndSettle();

    expect(find.text('Harian'), findsOneWidget);
    expect(find.text('Nyalakan Api'), findsOneWidget);
  });

  testWidgets('notifyCompletedMissions merges multiple completed missions into one toast', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => notifyCompletedMissions(context, const [
                CompletedMissionNotice(
                  id: 'm1',
                  group: MissionGroup.daily,
                  periodKey: '2027-01-01',
                  title: 'Satu',
                  xpReward: 20,
                ),
                CompletedMissionNotice(
                  id: 'm2',
                  group: MissionGroup.once,
                  periodKey: 'once',
                  title: 'Dua',
                  xpReward: 75,
                ),
              ]),
              child: const Text('Trigger'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Trigger'));
    await tester.pump();

    expect(find.text('2 misi selesai'), findsOneWidget);
    expect(find.text('+95 XP masuk ke levelmu'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  test('MissionsNotifier guards ABA UID switch and resets notice dedupe', () async {
    final repo = _ControlledMissionsRepo();
    User? currentUser = _TestUser('uA');
    final container = ProviderContainer(
      overrides: [
        streakRepositoryProvider.overrideWithValue(repo),
        profileUserProvider.overrideWith((ref) => currentUser),
      ],
    );
    addTearDown(container.dispose);

    final sub = container.listen(myMissionsProvider, (_, _) {});
    addTearDown(sub.close);
    final notifier = container.read(myMissionsProvider.notifier);

    const notice = CompletedMissionNotice(
      id: 'daily_watch_10m',
      group: MissionGroup.daily,
      periodKey: '2027-01-01',
      title: 'Nyalakan Api',
      xpReward: 20,
    );
    expect(notifier.claimNotices(const [notice]).length, 1);
    expect(notifier.claimNotices(const [notice]), isEmpty);

    // Start in-flight refresh for uA, switch A -> null -> A, then resolve stale response.
    final staleFuture = notifier.refresh();
    final staleCompleter = repo.pending.last;
    currentUser = null;
    container.invalidate(profileUserProvider);
    await Future<void>.delayed(Duration.zero);
    currentUser = _TestUser('uA');
    container.invalidate(profileUserProvider);
    await Future<void>.delayed(Duration.zero);

    expect(notifier.claimNotices(const [notice]).length, 1);

    staleCompleter.complete((
      const MissionsSnapshot(userId: 'uA', missions: <MissionItem>[]),
      null,
    ));
    expect(await staleFuture, isNull);
  });

  testWidgets('StreakDetailScreen Misi tab fits 320px at 200% text scale', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2.0),
            ),
            child: child!,
          ),
          home: const StreakDetailScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Misi'));
    await tester.tap(find.text('Misi'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Harian'), findsOneWidget);
  });
}
