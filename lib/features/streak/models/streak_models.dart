import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/public_profile_models.dart';
import 'mission_models.dart';

const int kStreakMaxLevel = 9999;
const int kStreakDailyTargetMinutes = 10;
const int kStreakRestoresMax = 5;
const int kStreakLevelCapStart = 91;
const int kStreakLevelCapXp = 73575;
const int kStreakFlatXpPerLevel = 1500;

const List<(int days, String title, int xpReward)> kStreakMilestoneDefs = [
  (7, '7 Hari', 100),
  (14, '14 Hari', 250),
  (30, '30 Hari', 600),
  (60, '60 Hari', 1200),
  (100, '100 Hari', 2500),
  (180, '6 Bulan', 4000),
  (365, '1 Tahun', 10000),
];

/// Returns XP required to advance from [level] to [level] + 1 (0 at max level).
int xpForNextLevel(int level) {
  if (level >= kStreakMaxLevel) return 0;
  final safe = level < 1 ? 1 : level;
  final raw = 150 + 15 * (safe - 1);
  return raw > kStreakFlatXpPerLevel ? kStreakFlatXpPerLevel : raw;
}

/// Returns cumulative XP required to reach [level] starting from level 1.
int cumulativeXpForLevel(int level) {
  final safe = level.clamp(1, kStreakMaxLevel);
  if (safe <= kStreakLevelCapStart) {
    final k = safe - 1;
    return (15 * k * k + 285 * k) ~/ 2;
  }
  return kStreakLevelCapXp + (safe - kStreakLevelCapStart) * kStreakFlatXpPerLevel;
}

/// Computes level in O(1) from [totalXp], matching Postgres `level_from_total_xp`.
int levelFromTotalXp(int totalXp) {
  final xp = totalXp < 0 ? 0 : totalXp;
  if (xp >= kStreakLevelCapXp) {
    final extra = (xp - kStreakLevelCapXp) ~/ kStreakFlatXpPerLevel;
    return (kStreakLevelCapStart + extra).clamp(1, kStreakMaxLevel);
  }
  var lvl =
      (((-285.0 + math.sqrt(81225.0 + 120.0 * xp.toDouble())) / 30.0).floor() +
              1)
          .clamp(1, kStreakLevelCapStart);
  while (lvl < kStreakLevelCapStart && cumulativeXpForLevel(lvl + 1) <= xp) {
    lvl++;
  }
  while (lvl > 1 && cumulativeXpForLevel(lvl) > xp) {
    lvl--;
  }
  return lvl;
}

enum StreakDayStatus {
  active,
  freeze,
  missed,
  upcoming,
  todayPending,
  todayActive,
}

StreakDayStatus _parseDayStatus(String? raw) => switch (raw) {
  'active' => StreakDayStatus.active,
  'freeze' => StreakDayStatus.freeze,
  'upcoming' => StreakDayStatus.upcoming,
  'todayPending' => StreakDayStatus.todayPending,
  'todayActive' => StreakDayStatus.todayActive,
  _ => StreakDayStatus.missed,
};

String _dayStatusName(StreakDayStatus status) => status.name;

class StreakDayRecord {
  const StreakDayRecord({
    required this.date,
    required this.status,
    this.minutesWatched = 0,
    this.episodesCompleted = 0,
  });

  final DateTime date;
  final StreakDayStatus status;
  final int minutesWatched;
  final int episodesCompleted;

  bool get isLit =>
      status == StreakDayStatus.active || status == StreakDayStatus.todayActive;

  factory StreakDayRecord.fromJson(Map<String, dynamic> json) {
    final rawDate = (json['date'] ?? '').toString();
    final parsed = DateTime.tryParse(rawDate) ?? DateTime.now();
    return StreakDayRecord(
      date: DateTime(parsed.year, parsed.month, parsed.day),
      status: _parseDayStatus(json['status']?.toString()),
      minutesWatched: (json['minutes_watched'] as num?)?.toInt() ?? 0,
      episodesCompleted: (json['episodes_completed'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return <String, dynamic>{
      'date': '$y-$m-$d',
      'status': _dayStatusName(status),
      'minutes_watched': minutesWatched,
      'episodes_completed': episodesCompleted,
    };
  }

  StreakDayRecord copyWith({
    StreakDayStatus? status,
    int? minutesWatched,
    int? episodesCompleted,
  }) {
    return StreakDayRecord(
      date: date,
      status: status ?? this.status,
      minutesWatched: minutesWatched ?? this.minutesWatched,
      episodesCompleted: episodesCompleted ?? this.episodesCompleted,
    );
  }
}

enum LeaderboardMetric { streak, level }

class LeaderboardEntry {
  const LeaderboardEntry({
    required this.id,
    required this.name,
    required this.initials,
    required this.avatarColorValue,
    required this.avatarEndColorValue,
    required this.streakDays,
    required this.level,
    required this.xp,
    this.rank = 0,
    this.longestStreak = 0,
    this.avatarUrl,
    this.bannerRef,
    this.rankChange = 0,
    this.isCurrentUser = false,
    this.isRemote = false,
  });

  final String id;
  final String name;
  final String initials;
  final int avatarColorValue;
  final int avatarEndColorValue;
  final int streakDays;
  final int level;
  final int xp;
  final int rank;
  final int longestStreak;
  final String? avatarUrl;
  final String? bannerRef;
  final int rankChange;
  final bool isCurrentUser;
  final bool isRemote;

  factory LeaderboardEntry.fromSupabaseJson(Map<String, dynamic> json) {
    final name = (json['display_name'] ?? 'Pengguna Omnime').toString().trim();
    final safeName = name.isEmpty ? 'Pengguna Omnime' : name;
    final parts = safeName.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    final initials = parts.length >= 2
        ? '${parts[0][0]}${parts[1][0]}'.toUpperCase()
        : safeName.substring(0, safeName.length >= 2 ? 2 : 1).toUpperCase();
    final avatarUrl = sanitizePublicHttpsUrl(json['avatar_url']?.toString());
    final rawBanner = json['banner_ref']?.toString().trim();
    final bannerRef = (rawBanner != null && rawBanner.isNotEmpty)
        ? rawBanner
        : null;
    final xp = ((json['total_xp'] as num?)?.toInt() ?? 0).clamp(0, 1000000000);
    final rawLevel = (json['level'] as num?)?.toInt();
    return LeaderboardEntry(
      id: (json['user_id'] ?? '').toString(),
      name: safeName,
      initials: initials,
      avatarColorValue: 0xFF0057FF,
      avatarEndColorValue: 0xFF0A2A66,
      streakDays: ((json['current_streak'] as num?)?.toInt() ?? 0).clamp(
        0,
        1000000,
      ),
      longestStreak: ((json['longest_streak'] as num?)?.toInt() ?? 0).clamp(
        0,
        1000000,
      ),
      level: (rawLevel != null && rawLevel >= 1)
          ? rawLevel.clamp(1, kStreakMaxLevel)
          : levelFromTotalXp(xp),
      xp: xp,
      rank: ((json['rank'] as num?)?.toInt() ?? 0).clamp(0, 10000000),
      avatarUrl: avatarUrl,
      bannerRef: bannerRef,
      isCurrentUser: json['is_current_user'] == true,
      isRemote: true,
    );
  }
}

class LeaderboardSnapshot {
  const LeaderboardSnapshot({
    required this.metric,
    required this.entries,
    required this.totalPublic,
    this.myRank,
    this.myEntry,
    this.myIsPublic = true,
    this.isMockData = false,
    this.viewerUid,
  });

  final LeaderboardMetric metric;
  final List<LeaderboardEntry> entries;
  final int totalPublic;
  final int? myRank;
  final LeaderboardEntry? myEntry;
  final bool myIsPublic;
  final bool isMockData;
  final String? viewerUid;

  factory LeaderboardSnapshot.fromSupabaseJson(
    Map<String, dynamic> json,
    LeaderboardMetric fallbackMetric, {
    String? viewerUid,
  }) {
    final metric = json['metric'] == 'level'
        ? LeaderboardMetric.level
        : (json['metric'] == 'streak'
              ? LeaderboardMetric.streak
              : fallbackMetric);
    final rawEntries = json['entries'];
    final entries = <LeaderboardEntry>[
      if (rawEntries is List)
        for (final item in rawEntries)
          if (item is Map)
            LeaderboardEntry.fromSupabaseJson(
              item.map((k, v) => MapEntry(k.toString(), v)),
            ),
    ];
    final rawRank = (json['my_rank'] as num?)?.toInt();
    final rawMyEntry = json['my_entry'];
    final myEntry = rawMyEntry is Map
        ? LeaderboardEntry.fromSupabaseJson(
            rawMyEntry.map((k, v) => MapEntry(k.toString(), v)),
          )
        : null;
    return LeaderboardSnapshot(
      metric: metric,
      entries: entries,
      totalPublic: ((json['total_public'] as num?)?.toInt() ?? entries.length)
          .clamp(0, 10000000),
      myRank: (rawRank != null && rawRank > 0) ? rawRank : null,
      myEntry: myEntry,
      myIsPublic: json['my_is_public'] == true,
      isMockData: false,
      viewerUid: viewerUid,
    );
  }
}

class StreakMilestone {
  const StreakMilestone({
    required this.days,
    required this.title,
    required this.xpReward,
    required this.unlocked,
  });

  final int days;
  final String title;
  final int xpReward;
  final bool unlocked;

  StreakMilestone copyWith({bool? unlocked}) {
    return StreakMilestone(
      days: days,
      title: title,
      xpReward: xpReward,
      unlocked: unlocked ?? this.unlocked,
    );
  }
}

class PublicUserStats {
  const PublicUserStats({
    required this.userId,
    required this.totalXp,
    required this.level,
    required this.currentStreak,
    required this.longestStreak,
  });

  final String userId;
  final int totalXp;
  final int level;
  final int currentStreak;
  final int longestStreak;

  factory PublicUserStats.fromSupabaseJson(Map<String, dynamic> json) {
    final xp = (json['total_xp'] as num?)?.toInt() ?? 0;
    final rawLevel = (json['level'] as num?)?.toInt();
    return PublicUserStats(
      userId: (json['user_id'] ?? '').toString(),
      totalXp: xp < 0 ? 0 : xp,
      level: (rawLevel != null && rawLevel >= 1)
          ? rawLevel.clamp(1, kStreakMaxLevel)
          : levelFromTotalXp(xp),
      currentStreak: ((json['current_streak'] as num?)?.toInt() ?? 0).clamp(
        0,
        1000000,
      ),
      longestStreak: ((json['longest_streak'] as num?)?.toInt() ?? 0).clamp(
        0,
        1000000,
      ),
    );
  }
}

class StreakState {
  const StreakState({
    required this.currentStreak,
    required this.longestStreak,
    required this.isLitToday,
    required this.minutesToday,
    required this.dailyTargetMinutes,
    required this.freezesLeft,
    required this.freezesMax,
    required this.level,
    required this.currentXp,
    required this.nextLevelXp,
    required this.days,
    required this.milestones,
    int? restoresLeft,
    int? restoresMax,
    this.canRestore = false,
    this.recoverableStreak = 0,
    this.restoreMonthWib,
    this.restored = false,
    this.totalXp = 0,
    this.episodesToday = 0,
    this.claimedMilestones = const <int>[],
    this.todayWib,
    this.weekStartWib,
    this.userId,
    this.igniteSequence = 0,
    this.justLitToday = false,
    this.xpGained = 0,
    this.minutesCredited = 0,
    this.completedMissions = const <CompletedMissionNotice>[],
    this.isMockData = true,
  }) : restoresLeft = restoresLeft ?? freezesLeft,
       restoresMax = restoresMax ?? freezesMax;

  final int currentStreak;
  final int longestStreak;
  final bool isLitToday;
  final int minutesToday;
  final int dailyTargetMinutes;
  final int freezesLeft;
  final int freezesMax;
  final int restoresLeft;
  final int restoresMax;
  final bool canRestore;
  final int recoverableStreak;
  final String? restoreMonthWib;
  final bool restored;
  final int level;
  final int currentXp;
  final int nextLevelXp;
  final int totalXp;
  final int episodesToday;
  final List<int> claimedMilestones;
  final String? todayWib;
  final String? weekStartWib;
  final String? userId;
  final List<StreakDayRecord> days;
  final List<StreakMilestone> milestones;
  final int igniteSequence;
  final bool justLitToday;
  final int xpGained;
  final int minutesCredited;
  final List<CompletedMissionNotice> completedMissions;
  final bool isMockData;

  bool get isMaxLevel => level >= kStreakMaxLevel;

  double get xpProgress => isMaxLevel
      ? 1.0
      : (nextLevelXp <= 0 ? 0.0 : (currentXp / nextLevelXp).clamp(0.0, 1.0));

  int get xpPercent => (xpProgress * 100).round();

  int get minutesRemaining =>
      (dailyTargetMinutes - minutesToday).clamp(0, dailyTargetMinutes);

  List<StreakDayRecord> get currentWeekDays {
    if (!isMockData && days.length == 7) {
      return days;
    }
    final wib = DateTime.now().toUtc().add(const Duration(hours: 7));
    final today = DateTime(wib.year, wib.month, wib.day);
    final anchor = isMockData
        ? DateTime(2026, 12, 28)
        : today.subtract(Duration(days: today.weekday - DateTime.monday));
    return List<StreakDayRecord>.generate(7, (i) {
      final target = anchor.add(Duration(days: i));
      for (final d in days) {
        if (d.date.year == target.year &&
            d.date.month == target.month &&
            d.date.day == target.day) {
          return d;
        }
      }
      final status = !isMockData
          ? (target == today
                ? StreakDayStatus.todayPending
                : (target.isBefore(today)
                      ? StreakDayStatus.missed
                      : StreakDayStatus.upcoming))
          : StreakDayStatus.upcoming;
      return StreakDayRecord(date: target, status: status);
    });
  }

  factory StreakState.fromSupabaseJson(Map<String, dynamic> json) {
    final totalXp = ((json['total_xp'] as num?)?.toInt() ?? 0).clamp(
      0,
      1000000000,
    );
    final rawLevel = (json['level'] as num?)?.toInt();
    final level = (rawLevel != null && rawLevel >= 1)
        ? rawLevel.clamp(1, kStreakMaxLevel)
        : levelFromTotalXp(totalXp);
    final nextXp =
        (json['next_level_xp'] as num?)?.toInt() ?? xpForNextLevel(level);
    final levelXp =
        (json['level_xp'] as num?)?.toInt() ??
        (totalXp - cumulativeXpForLevel(level)).clamp(0, totalXp);
    final currentStreak = ((json['current_streak'] as num?)?.toInt() ?? 0)
        .clamp(0, 1000000);
    final longestStreak = ((json['longest_streak'] as num?)?.toInt() ?? 0)
        .clamp(0, 1000000);

    final rawClaimed = json['claimed_milestones'];
    final claimed = <int>[
      if (rawClaimed is List)
        for (final item in rawClaimed)
          if (item is num) item.toInt(),
    ];

    final rawWeek = json['week_days'];
    final weekDays = <StreakDayRecord>[
      if (rawWeek is List)
        for (final item in rawWeek)
          if (item is Map)
            StreakDayRecord.fromJson(
              item.map((k, v) => MapEntry(k.toString(), v)),
            ),
    ];

    final milestones = [
      for (final (days, title, xpReward) in kStreakMilestoneDefs)
        StreakMilestone(
          days: days,
          title: title,
          xpReward: xpReward,
          unlocked: claimed.contains(days) || currentStreak >= days,
        ),
    ];

    return StreakState(
      userId: json['user_id']?.toString(),
      todayWib: json['today_wib']?.toString(),
      weekStartWib: json['week_start_wib']?.toString(),
      currentStreak: currentStreak,
      longestStreak: longestStreak,
      isLitToday: json['is_lit_today'] == true,
      minutesToday: ((json['minutes_today'] as num?)?.toInt() ?? 0).clamp(
        0,
        1440,
      ),
      episodesToday: ((json['episodes_today'] as num?)?.toInt() ?? 0).clamp(
        0,
        1000,
      ),
      dailyTargetMinutes:
          ((json['daily_target_minutes'] as num?)?.toInt() ??
                  kStreakDailyTargetMinutes)
              .clamp(1, 120),
      freezesLeft:
          ((json['restores_left'] ?? json['freezes_left']) as num?)?.toInt()
              .clamp(0, kStreakRestoresMax) ??
          kStreakRestoresMax,
      freezesMax:
          ((json['restores_max'] ?? json['freezes_max']) as num?)?.toInt()
              .clamp(1, kStreakRestoresMax) ??
          kStreakRestoresMax,
      restoresLeft:
          ((json['restores_left'] ?? json['freezes_left']) as num?)?.toInt()
              .clamp(0, kStreakRestoresMax) ??
          kStreakRestoresMax,
      restoresMax:
          ((json['restores_max'] ?? json['freezes_max']) as num?)?.toInt()
              .clamp(1, kStreakRestoresMax) ??
          kStreakRestoresMax,
      canRestore: json['can_restore'] == true,
      recoverableStreak: ((json['recoverable_streak'] as num?)?.toInt() ?? 0)
          .clamp(0, 1000000),
      restoreMonthWib: json['restore_month_wib']?.toString(),
      restored: json['restored'] == true,
      totalXp: totalXp,
      level: level,
      currentXp: levelXp < 0 ? 0 : levelXp,
      nextLevelXp: nextXp < 0 ? 0 : nextXp,
      claimedMilestones: claimed,
      days: weekDays,
      milestones: milestones,
      justLitToday: json['just_lit_today'] == true,
      xpGained: (json['xp_gained'] as num?)?.toInt() ?? 0,
      minutesCredited: (json['minutes_credited'] as num?)?.toInt() ?? 0,
      completedMissions: <CompletedMissionNotice>[
        if (json['completed_missions'] is List)
          for (final item in json['completed_missions'] as List)
            if (item is Map)
              CompletedMissionNotice.fromJson(
                item.map((k, v) => MapEntry(k.toString(), v)),
              ),
      ],
      isMockData: false,
    );
  }

  Map<String, dynamic> toCacheJson() => <String, dynamic>{
    'user_id': userId,
    'today_wib': todayWib,
    'week_start_wib': weekStartWib,
    'current_streak': currentStreak,
    'longest_streak': longestStreak,
    'is_lit_today': isLitToday,
    'minutes_today': minutesToday,
    'episodes_today': episodesToday,
    'daily_target_minutes': dailyTargetMinutes,
    'freezes_left': restoresLeft,
    'freezes_max': restoresMax,
    'restores_left': restoresLeft,
    'restores_max': restoresMax,
    'can_restore': canRestore,
    'recoverable_streak': recoverableStreak,
    'restore_month_wib': restoreMonthWib,
    'total_xp': totalXp,
    'level': level,
    'level_xp': currentXp,
    'next_level_xp': nextLevelXp,
    'claimed_milestones': claimedMilestones,
    'week_days': [for (final d in days) d.toJson()],
  };

  StreakState copyWith({
    int? currentStreak,
    int? longestStreak,
    bool? isLitToday,
    int? minutesToday,
    int? dailyTargetMinutes,
    int? freezesLeft,
    int? freezesMax,
    int? restoresLeft,
    int? restoresMax,
    bool? canRestore,
    int? recoverableStreak,
    String? restoreMonthWib,
    bool? restored,
    int? level,
    int? currentXp,
    int? nextLevelXp,
    int? totalXp,
    int? episodesToday,
    List<int>? claimedMilestones,
    List<StreakDayRecord>? days,
    List<StreakMilestone>? milestones,
    int? igniteSequence,
    bool? justLitToday,
    int? xpGained,
    int? minutesCredited,
    List<CompletedMissionNotice>? completedMissions,
    bool? isMockData,
  }) {
    return StreakState(
      userId: userId,
      todayWib: todayWib,
      weekStartWib: weekStartWib,
      currentStreak: currentStreak ?? this.currentStreak,
      longestStreak: longestStreak ?? this.longestStreak,
      isLitToday: isLitToday ?? this.isLitToday,
      minutesToday: minutesToday ?? this.minutesToday,
      dailyTargetMinutes: dailyTargetMinutes ?? this.dailyTargetMinutes,
      freezesLeft: restoresLeft ?? freezesLeft ?? this.freezesLeft,
      freezesMax: restoresMax ?? freezesMax ?? this.freezesMax,
      restoresLeft: restoresLeft ?? freezesLeft ?? this.restoresLeft,
      restoresMax: restoresMax ?? freezesMax ?? this.restoresMax,
      canRestore: canRestore ?? this.canRestore,
      recoverableStreak: recoverableStreak ?? this.recoverableStreak,
      restoreMonthWib: restoreMonthWib ?? this.restoreMonthWib,
      restored: restored ?? this.restored,
      totalXp: totalXp ?? this.totalXp,
      level: level ?? this.level,
      currentXp: currentXp ?? this.currentXp,
      nextLevelXp: nextLevelXp ?? this.nextLevelXp,
      episodesToday: episodesToday ?? this.episodesToday,
      claimedMilestones: claimedMilestones ?? this.claimedMilestones,
      days: days ?? this.days,
      milestones: milestones ?? this.milestones,
      igniteSequence: igniteSequence ?? this.igniteSequence,
      justLitToday: justLitToday ?? this.justLitToday,
      xpGained: xpGained ?? this.xpGained,
      minutesCredited: minutesCredited ?? this.minutesCredited,
      completedMissions: completedMissions ?? this.completedMissions,
      isMockData: isMockData ?? this.isMockData,
    );
  }

  /// Merges a compact `p_slim: true` server tick response into this state,
  /// preserving `week_days`, `claimed_milestones`, and restore counters.
  /// Returns `null` when [todayWib] rolled over or no full base state exists.
  StreakState? mergeSlimTick(Map<String, dynamic> json) {
    final nextDay = json['today_wib']?.toString().trim() ?? '';
    if (isMockData ||
        todayWib == null ||
        todayWib!.isEmpty ||
        nextDay.isEmpty ||
        nextDay != todayWib ||
        days.length != 7) {
      return null;
    }
    final nextLit = json['is_lit_today'] == true;
    final nextMinutes =
        ((json['minutes_today'] as num?)?.toInt() ?? minutesToday).clamp(
          0,
          1440,
        );
    final nextEpisodes =
        ((json['episodes_today'] as num?)?.toInt() ?? episodesToday).clamp(
          0,
          1000,
        );
    final nextStreak =
        ((json['current_streak'] as num?)?.toInt() ?? currentStreak).clamp(
          0,
          1000000,
        );
    final nextLongest =
        ((json['longest_streak'] as num?)?.toInt() ?? longestStreak).clamp(
          0,
          1000000,
        );
    final nextTotalXp = ((json['total_xp'] as num?)?.toInt() ?? totalXp).clamp(
      0,
      1000000000,
    );
    final rawLevel = (json['level'] as num?)?.toInt();
    final nextLevel = (rawLevel != null && rawLevel >= 1)
        ? rawLevel.clamp(1, kStreakMaxLevel)
        : levelFromTotalXp(nextTotalXp);
    final nextLevelXp =
        ((json['level_xp'] as num?)?.toInt() ??
                (nextTotalXp - cumulativeXpForLevel(nextLevel)))
            .clamp(0, nextTotalXp);
    final nextNeededXp =
        ((json['next_level_xp'] as num?)?.toInt() ?? xpForNextLevel(nextLevel))
            .clamp(0, 1000000);
    final updatedDays = [
      for (final d in days)
        if (d.status == StreakDayStatus.todayPending ||
            d.status == StreakDayStatus.todayActive)
          d.copyWith(
            status: nextLit
                ? StreakDayStatus.todayActive
                : StreakDayStatus.todayPending,
            minutesWatched: nextMinutes,
            episodesCompleted: nextEpisodes,
          )
        else
          d,
    ];
    final updatedMilestones = [
      for (final m in milestones)
        m.copyWith(unlocked: m.unlocked || nextStreak >= m.days),
    ];
    return copyWith(
      currentStreak: nextStreak,
      longestStreak: nextLongest,
      isLitToday: nextLit,
      minutesToday: nextMinutes,
      episodesToday: nextEpisodes,
      totalXp: nextTotalXp,
      level: nextLevel,
      currentXp: nextLevelXp,
      nextLevelXp: nextNeededXp,
      days: updatedDays,
      milestones: updatedMilestones,
      justLitToday: json['just_lit_today'] == true,
      xpGained: (json['xp_gained'] as num?)?.toInt() ?? 0,
      minutesCredited: (json['minutes_credited'] as num?)?.toInt() ?? 0,
      completedMissions: <CompletedMissionNotice>[
        if (json['completed_missions'] is List)
          for (final item in json['completed_missions'] as List)
            if (item is Map)
              CompletedMissionNotice.fromJson(
                item.map((k, v) => MapEntry(k.toString(), v)),
              ),
      ],
    );
  }

  static StreakState buildInitialMock({bool litToday = false}) {
    final activeDates = <int>{
      1, 2, 3, 4, 6, 7, 8, 9, 10, 12, 13, 14, 15, 16, 17, 18, 20, 21, 22, 24,
      25, 26, 27, 28, 29,
    };
    const freezeDate = 19;
    const todayDate = 30;

    final days = List<StreakDayRecord>.generate(31, (idx) {
      final day = idx + 1;
      final date = DateTime(2026, 12, day);
      if (day == todayDate) {
        return StreakDayRecord(
          date: date,
          status: litToday
              ? StreakDayStatus.todayActive
              : StreakDayStatus.todayPending,
          minutesWatched: litToday ? 14 : 3,
          episodesCompleted: litToday ? 1 : 0,
        );
      }
      if (day > todayDate) {
        return StreakDayRecord(date: date, status: StreakDayStatus.upcoming);
      }
      if (day == freezeDate) {
        return StreakDayRecord(date: date, status: StreakDayStatus.freeze);
      }
      if (activeDates.contains(day)) {
        return StreakDayRecord(
          date: date,
          status: StreakDayStatus.active,
          minutesWatched: 12 + (day * 7) % 35,
          episodesCompleted: 1 + day % 3,
        );
      }
      return StreakDayRecord(date: date, status: StreakDayStatus.missed);
    });

    final streakCount = litToday ? 7 : 6;
    const baseXp = 1420;
    final xp = litToday ? baseXp + 170 : baseXp;
    final level = levelFromTotalXp(xp);
    final levelXp = xp - cumulativeXpForLevel(level);
    final nextXp = xpForNextLevel(level);

    return StreakState(
      currentStreak: streakCount,
      longestStreak: 19,
      isLitToday: litToday,
      minutesToday: litToday ? 14 : 3,
      dailyTargetMinutes: kStreakDailyTargetMinutes,
      freezesLeft: kStreakRestoresMax,
      freezesMax: kStreakRestoresMax,
      restoresLeft: kStreakRestoresMax,
      restoresMax: kStreakRestoresMax,
      totalXp: xp,
      level: level,
      currentXp: levelXp,
      nextLevelXp: nextXp,
      days: days,
      milestones: [
        for (final (d, title, reward) in kStreakMilestoneDefs)
          StreakMilestone(
            days: d,
            title: title,
            xpReward: reward,
            unlocked: streakCount >= d,
          ),
      ],
    );
  }
}

class MockStreakNotifier extends Notifier<StreakState> {
  @override
  StreakState build() => StreakState.buildInitialMock(litToday: false);

  /// Triggers today's streak ignition preview without persisting to Supabase.
  void igniteToday() {
    if (state.isLitToday) {
      state = state.copyWith(igniteSequence: state.igniteSequence + 1);
      return;
    }

    final nextStreak = state.currentStreak + 1;
    final nextLongest =
        nextStreak > state.longestStreak ? nextStreak : state.longestStreak;
    final nextTotalXp = state.totalXp + 170;
    final nextLevel = levelFromTotalXp(nextTotalXp);
    final updatedDays = state.days
        .map((d) {
          if (d.status == StreakDayStatus.todayPending) {
            return d.copyWith(
              status: StreakDayStatus.todayActive,
              minutesWatched: d.minutesWatched < 10 ? 14 : d.minutesWatched,
              episodesCompleted: d.episodesCompleted < 1
                  ? 1
                  : d.episodesCompleted,
            );
          }
          return d;
        })
        .toList(growable: false);
    final updatedMilestones = state.milestones
        .map((m) => m.copyWith(unlocked: m.unlocked || nextStreak >= m.days))
        .toList(growable: false);

    state = state.copyWith(
      currentStreak: nextStreak,
      longestStreak: nextLongest,
      isLitToday: true,
      minutesToday: state.minutesToday < 10 ? 14 : state.minutesToday,
      totalXp: nextTotalXp,
      level: nextLevel,
      currentXp: nextTotalXp - cumulativeXpForLevel(nextLevel),
      nextLevelXp: xpForNextLevel(nextLevel),
      days: updatedDays,
      milestones: updatedMilestones,
      igniteSequence: state.igniteSequence + 1,
    );
  }

  void resetDemo() {
    state = StreakState.buildInitialMock(litToday: false).copyWith(
      igniteSequence: state.igniteSequence,
    );
  }
}

final mockStreakProvider = NotifierProvider<MockStreakNotifier, StreakState>(
  MockStreakNotifier.new,
);

/// Demo leaderboard entries ordered dynamically by [LeaderboardMetric].
final mockLeaderboardProvider =
    Provider.family<List<LeaderboardEntry>, LeaderboardMetric>((ref, metric) {
      final me = ref.watch(mockStreakProvider);
      final entries = <LeaderboardEntry>[
        const LeaderboardEntry(
          id: 'u1',
          name: 'Raka Pratama',
          initials: 'RP',
          avatarColorValue: 0xFFEA580C,
          avatarEndColorValue: 0xFF9A3412,
          streakDays: 42,
          level: 24,
          xp: 9420,
          rankChange: 0,
        ),
        const LeaderboardEntry(
          id: 'u2',
          name: 'Nadia Kusuma',
          initials: 'NK',
          avatarColorValue: 0xFF0284C7,
          avatarEndColorValue: 0xFF1E3A8A,
          streakDays: 36,
          level: 25,
          xp: 9810,
          rankChange: 1,
        ),
        const LeaderboardEntry(
          id: 'u3',
          name: 'Dimas Arya',
          initials: 'DA',
          avatarColorValue: 0xFFD97706,
          avatarEndColorValue: 0xFF78350F,
          streakDays: 31,
          level: 19,
          xp: 7340,
          rankChange: -1,
        ),
        const LeaderboardEntry(
          id: 'u4',
          name: 'Salsa Wijaya',
          initials: 'SW',
          avatarColorValue: 0xFF0D9488,
          avatarEndColorValue: 0xFF115E59,
          streakDays: 25,
          level: 18,
          xp: 6810,
          rankChange: 2,
        ),
        const LeaderboardEntry(
          id: 'u5',
          name: 'Bagas Mahendra',
          initials: 'BM',
          avatarColorValue: 0xFF4F46E5,
          avatarEndColorValue: 0xFF312E81,
          streakDays: 21,
          level: 16,
          xp: 5900,
          rankChange: 0,
        ),
        const LeaderboardEntry(
          id: 'u6',
          name: 'Kira Tanaka',
          initials: 'KT',
          avatarColorValue: 0xFFE11D48,
          avatarEndColorValue: 0xFF881337,
          streakDays: 18,
          level: 15,
          xp: 5120,
          rankChange: -1,
        ),
        const LeaderboardEntry(
          id: 'u7',
          name: 'Fajar Nugroho',
          initials: 'FN',
          avatarColorValue: 0xFF059669,
          avatarEndColorValue: 0xFF064E3B,
          streakDays: 14,
          level: 14,
          xp: 4480,
          rankChange: 3,
        ),
        const LeaderboardEntry(
          id: 'u8',
          name: 'Alya Putri',
          initials: 'AP',
          avatarColorValue: 0xFF7C3AED,
          avatarEndColorValue: 0xFF4C1D95,
          streakDays: 11,
          level: 13,
          xp: 3890,
          rankChange: 0,
        ),
        LeaderboardEntry(
          id: 'me',
          name: 'IdlerSMP',
          initials: 'I',
          avatarColorValue: 0xFF0057FF,
          avatarEndColorValue: 0xFF0A2A66,
          streakDays: me.currentStreak,
          level: me.level,
          xp: me.totalXp,
          rankChange: me.isLitToday ? 2 : 0,
          isCurrentUser: true,
        ),
      ];

      entries.sort((a, b) {
        if (metric == LeaderboardMetric.streak) {
          final byStreak = b.streakDays.compareTo(a.streakDays);
          if (byStreak != 0) return byStreak;
          return b.xp.compareTo(a.xp);
        }
        final byLevel = b.level.compareTo(a.level);
        if (byLevel != 0) return byLevel;
        return b.xp.compareTo(a.xp);
      });

      return entries;
    });
