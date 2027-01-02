import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/data/streak_repository.dart';
import '../../../core/widgets/omnime_toast.dart';
import '../../profile/providers/profile_providers.dart';
import '../models/mission_models.dart';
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
  int _gen = 0;

  @override
  Future<StreakState?> build() async {
    final user = ref.watch(profileUserProvider);
    if (_activeUid != user?.uid) {
      _activeUid = user?.uid;
      _lastSequence = 0;
      _notifiedLitDayWib = null;
      _gen++;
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
    final gen = _gen;
    try {
      final fetched = await repo.fetchMyStreak(user.uid);
      if (gen != _gen || ref.read(profileUserProvider)?.uid != user.uid) {
        return null;
      }
      final merged = fetched.copyWith(igniteSequence: _lastSequence);
      state = AsyncData(merged);
      return merged;
    } catch (error, stack) {
      if (gen != _gen || ref.read(profileUserProvider)?.uid != user.uid) {
        return null;
      }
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
    final gen = _gen;
    try {
      final updated = await repo.recordWatchMinutes(user.uid, deltaMinutes);
      if (gen != _gen || ref.read(profileUserProvider)?.uid != user.uid) {
        return null;
      }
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
    final gen = _gen;
    final updated = await repo.restoreMyStreak(user.uid);
    if (gen != _gen || ref.read(profileUserProvider)?.uid != user.uid) {
      return null;
    }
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

final cachedMyMissionsProvider = FutureProvider<MissionsSnapshot?>((ref) async {
  final user = ref.watch(profileUserProvider);
  if (user == null) return null;
  return ref.watch(streakRepositoryProvider).readCachedMissions(user.uid);
});

class MissionsNotifier extends AsyncNotifier<MissionsSnapshot?> {
  String? _activeUid;
  final Set<String> _shownNoticeKeys = <String>{};
  int _gen = 0;

  @override
  Future<MissionsSnapshot?> build() async {
    final user = ref.watch(profileUserProvider);
    if (_activeUid != user?.uid) {
      _activeUid = user?.uid;
      _shownNoticeKeys.clear();
      _gen++;
    }
    if (user == null) return null;
    final repo = ref.watch(streakRepositoryProvider);
    if (!repo.isSupabaseConfigured) return null;
    final gen = _gen;
    final (snapshot, streak) = await repo.fetchMyMissions(user.uid);
    if (gen != _gen || ref.read(profileUserProvider)?.uid != user.uid) {
      return null;
    }
    if (streak != null) {
      ref.read(myStreakProvider.notifier).applyServerState(streak);
    }
    return snapshot;
  }

  /// Filters out missions already notified in this session for the active account.
  List<CompletedMissionNotice> claimNotices(
    List<CompletedMissionNotice> raw,
  ) {
    final fresh = <CompletedMissionNotice>[];
    for (final item in raw) {
      if (item.id.isEmpty || !_shownNoticeKeys.add(item.dedupeKey)) continue;
      fresh.add(item);
    }
    return fresh;
  }

  Future<MissionsSnapshot?> refresh() async {
    final user = ref.read(profileUserProvider);
    final repo = ref.read(streakRepositoryProvider);
    if (user == null || !repo.isSupabaseConfigured) {
      state = const AsyncData(null);
      return null;
    }
    final gen = _gen;
    try {
      final (snapshot, streak) = await repo.fetchMyMissions(user.uid);
      if (gen != _gen || ref.read(profileUserProvider)?.uid != user.uid) {
        return null;
      }
      if (streak != null) {
        ref.read(myStreakProvider.notifier).applyServerState(streak);
      }
      state = AsyncData(snapshot);
      return snapshot;
    } catch (error, stack) {
      if (gen != _gen || ref.read(profileUserProvider)?.uid != user.uid) {
        return null;
      }
      if (!state.hasValue) {
        state = AsyncError(error, stack);
      }
      return state.valueOrNull;
    }
  }
}

final myMissionsProvider =
    AsyncNotifierProvider<MissionsNotifier, MissionsSnapshot?>(
      MissionsNotifier.new,
    );

/// Returns live missions when signed in and configured, falling back to cache or mock preview.
final activeMissionsProvider = Provider<MissionsSnapshot>((ref) {
  final user = ref.watch(profileUserProvider);
  final repoConfigured = ref.watch(streakRepositoryProvider).isSupabaseConfigured;
  if (user != null && repoConfigured) {
    final remote = ref.watch(myMissionsProvider).unwrapPrevious().valueOrNull;
    if (remote != null && remote.userId == user.uid) return remote;
    final cached = ref.watch(cachedMyMissionsProvider).valueOrNull;
    if (cached != null && cached.userId == user.uid) return cached;
    return MissionsSnapshot(
      userId: user.uid,
      missions: const <MissionItem>[],
      isMockData: false,
    );
  }
  return MissionsSnapshot.mockSnapshot();
});

/// Shows a single Liquid Glass toast summarizing newly auto-claimed missions.
void notifyCompletedMissions(
  BuildContext context,
  List<CompletedMissionNotice> completed,
) {
  if (completed.isEmpty) return;
  if (completed.length == 1) {
    final m = completed.first;
    showOmnimeToast(
      context,
      message: 'Misi selesai · ${m.title}',
      subtitle: '+${m.xpReward} XP masuk ke levelmu',
      icon: LucideIcons.trophy,
      tone: OmnimeToastTone.success,
    );
    return;
  }
  final totalXp = completed.fold<int>(0, (sum, m) => sum + m.xpReward);
  showOmnimeToast(
    context,
    message: '${completed.length} misi selesai',
    subtitle: '+$totalXp XP masuk ke levelmu',
    icon: LucideIcons.trophy,
    tone: OmnimeToastTone.success,
  );
}

/// Applies a streak tick, notifies completed missions (or daily ignition), and refreshes missions.
void handleStreakTickUpdate(
  BuildContext context, {
  required MyStreakNotifier streakNotifier,
  required MissionsNotifier missionsNotifier,
  required StreakState updated,
}) {
  if (!context.mounted) return;
  streakNotifier.applyServerState(updated);
  final freshMissions = missionsNotifier.claimNotices(
    updated.completedMissions,
  );
  if (freshMissions.isNotEmpty) {
    notifyCompletedMissions(context, freshMissions);
    unawaited(missionsNotifier.refresh());
  } else if (updated.justLitToday &&
      streakNotifier.claimLitToast(updated.todayWib)) {
    final subtitle = updated.xpGained > 0
        ? '+${updated.xpGained} XP · ${updated.currentStreak} hari'
        : 'Streak ${updated.currentStreak} hari';
    showOmnimeToast(
      context,
      message: 'Api hari ini menyala',
      subtitle: subtitle,
      icon: LucideIcons.flame,
    );
  }
}

/// Refreshes missions after an action that can unlock rewards (e.g. bookmarking).
Future<void> refreshAndNotifyMissions(
  BuildContext context,
  WidgetRef ref,
) async {
  final missionsNotifier = ref.read(myMissionsProvider.notifier);
  final refreshed = await missionsNotifier.refresh();
  if (!context.mounted || refreshed == null) return;
  final fresh = missionsNotifier.claimNotices(refreshed.completedNow);
  notifyCompletedMissions(context, fresh);
}

/// Fetches the live leaderboard from Supabase, falling back to demo entries when unconfigured.
final leaderboardProvider =
    FutureProvider.family<LeaderboardSnapshot, LeaderboardMetric>((
      ref,
      metric,
    ) async {
      final user = ref.watch(profileUserProvider);
      final repo = ref.watch(streakRepositoryProvider);
      if (user != null && repo.isSupabaseConfigured) {
        return repo.fetchLeaderboard(metric, cacheKey: user.uid);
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
        viewerUid: user?.uid,
      );
    });
