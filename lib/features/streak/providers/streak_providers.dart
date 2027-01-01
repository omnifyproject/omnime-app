import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/data/streak_repository.dart';
import '../../profile/providers/profile_providers.dart';
import '../models/streak_models.dart';

final streakRepositoryProvider = Provider<StreakRepository>((ref) {
  return StreakRepository();
});

final cachedMyStreakProvider = FutureProvider<StreakState?>((ref) async {
  final user = ref.watch(profileUserProvider);
  if (user == null) return null;
  return ref.watch(streakRepositoryProvider).readCachedStreak(user.uid);
});

class MyStreakNotifier extends AsyncNotifier<StreakState?> {
  String? _activeUid;
  int _lastSequence = 0;
  String? _notifiedLitDayWib;

  @override
  Future<StreakState?> build() async {
    final user = ref.watch(profileUserProvider);
    if (_activeUid != user?.uid) {
      _activeUid = user?.uid;
      _lastSequence = 0;
      _notifiedLitDayWib = null;
    }
    if (user == null) return null;
    final repo = ref.watch(streakRepositoryProvider);
    if (!repo.isSupabaseConfigured) return null;
    return repo.fetchMyStreak(user.uid);
  }

  /// Ensures the daily flame toast shows at most once per WIB date per session.
  bool claimLitToast(String? todayWib) {
    final day = todayWib?.trim();
    if (day == null || day.isEmpty || _notifiedLitDayWib == day) return false;
    _notifiedLitDayWib = day;
    return true;
  }

  Future<StreakState?> refresh() async {
    final user = ref.read(profileUserProvider);
    final repo = ref.read(streakRepositoryProvider);
    if (user == null || !repo.isSupabaseConfigured) {
      state = const AsyncData(null);
      return null;
    }
    try {
      final fetched = await repo.fetchMyStreak(user.uid);
      if (ref.read(profileUserProvider)?.uid != user.uid) return null;
      final merged = fetched.copyWith(igniteSequence: _lastSequence);
      state = AsyncData(merged);
      return merged;
    } catch (error, stack) {
      if (ref.read(profileUserProvider)?.uid != user.uid) return null;
      if (!state.hasValue) {
        state = AsyncError(error, stack);
      }
      return state.valueOrNull;
    }
  }

  Future<StreakState?> recordMinutes(int deltaMinutes) async {
    final user = ref.read(profileUserProvider);
    final repo = ref.read(streakRepositoryProvider);
    if (user == null || !repo.isSupabaseConfigured || deltaMinutes <= 0) {
      return null;
    }
    try {
      final updated = await repo.recordWatchMinutes(user.uid, deltaMinutes);
      if (ref.read(profileUserProvider)?.uid != user.uid) return null;
      if (updated.justLitToday) _lastSequence++;
      final merged = updated.copyWith(igniteSequence: _lastSequence);
      state = AsyncData(merged);
      return merged;
    } catch (_) {
      return null;
    }
  }

  Future<StreakState?> restoreStreak() async {
    final user = ref.read(profileUserProvider);
    final repo = ref.read(streakRepositoryProvider);
    if (user == null || !repo.isSupabaseConfigured) {
      return null;
    }
    final updated = await repo.restoreMyStreak(user.uid);
    if (ref.read(profileUserProvider)?.uid != user.uid) return null;
    if (updated.restored) _lastSequence++;
    final merged = updated.copyWith(igniteSequence: _lastSequence);
    state = AsyncData(merged);
    return merged;
  }

  /// Merges a fresh server state returned outside this notifier (e.g. from PiP).
  void applyServerState(StreakState updated) {
    final user = ref.read(profileUserProvider);
    if (user == null || updated.isMockData || updated.userId != user.uid) {
      return;
    }
    if (updated.justLitToday) _lastSequence++;
    state = AsyncData(updated.copyWith(igniteSequence: _lastSequence));
  }

  void replayFlame() {
    final current = state.valueOrNull;
    if (current == null || !current.isLitToday) return;
    _lastSequence++;
    state = AsyncData(current.copyWith(igniteSequence: _lastSequence));
  }
}

final myStreakProvider = AsyncNotifierProvider<MyStreakNotifier, StreakState?>(
  MyStreakNotifier.new,
);

/// Returns live streak state when signed in and configured, falling back to cache or mock preview.
final activeStreakProvider = Provider<StreakState>((ref) {
  final user = ref.watch(profileUserProvider);
  final repoConfigured = ref.watch(streakRepositoryProvider).isSupabaseConfigured;
  if (user != null && repoConfigured) {
    final remote = ref.watch(myStreakProvider).unwrapPrevious().valueOrNull;
    if (remote != null && remote.userId == user.uid) return remote;
    final cached = ref.watch(cachedMyStreakProvider).valueOrNull;
    if (cached != null && cached.userId == user.uid) return cached;
    return StreakState(
      userId: user.uid,
      currentStreak: 0,
      longestStreak: 0,
      isLitToday: false,
      minutesToday: 0,
      dailyTargetMinutes: kStreakDailyTargetMinutes,
      freezesLeft: kStreakRestoresMax,
      freezesMax: kStreakRestoresMax,
      restoresLeft: kStreakRestoresMax,
      restoresMax: kStreakRestoresMax,
      level: 1,
      currentXp: 0,
      nextLevelXp: xpForNextLevel(1),
      days: const <StreakDayRecord>[],
      milestones: [
        for (final (d, title, reward) in kStreakMilestoneDefs)
          StreakMilestone(days: d, title: title, xpReward: reward, unlocked: false),
      ],
      isMockData: false,
    );
  }
  return ref.watch(mockStreakProvider);
});

final publicUserStatsProvider =
    FutureProvider.family<PublicUserStats?, String>((ref, userId) async {
      final cleanId = userId.trim();
      if (cleanId.isEmpty) return null;
      final repo = ref.watch(streakRepositoryProvider);
      if (!repo.isSupabaseConfigured) return null;
      return repo.fetchPublicUserStats(cleanId);
    });

/// Fetches the live leaderboard from Supabase, falling back to demo entries when unconfigured.
final leaderboardProvider =
    FutureProvider.family<LeaderboardSnapshot, LeaderboardMetric>((
      ref,
      metric,
    ) async {
      final user = ref.watch(profileUserProvider);
      final repo = ref.watch(streakRepositoryProvider);
      if (user != null && repo.isSupabaseConfigured) {
        return repo.fetchLeaderboard(metric);
      }
      final entries = ref.watch(mockLeaderboardProvider(metric));
      final pos = entries.indexWhere((e) => e.isCurrentUser);
      return LeaderboardSnapshot(
        metric: metric,
        entries: entries,
        totalPublic: entries.length,
        myRank: pos >= 0 ? pos + 1 : null,
        myIsPublic: true,
        isMockData: true,
      );
    });
