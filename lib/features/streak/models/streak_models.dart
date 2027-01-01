import 'package:flutter_riverpod/flutter_riverpod.dart';

enum StreakDayStatus {
  active,
  freeze,
  missed,
  upcoming,
  todayPending,
  todayActive,
}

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
    required this.rankTitle,
    required this.streakDays,
    required this.level,
    required this.xp,
    this.rankChange = 0,
    this.isCurrentUser = false,
  });

  final String id;
  final String name;
  final String initials;
  final int avatarColorValue;
  final int avatarEndColorValue;
  final String rankTitle;
  final int streakDays;
  final int level;
  final int xp;
  final int rankChange;
  final bool isCurrentUser;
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
    required this.levelTitle,
    required this.currentXp,
    required this.nextLevelXp,
    required this.days,
    required this.milestones,
    this.igniteSequence = 0,
    this.isMockData = true,
  });

  final int currentStreak;
  final int longestStreak;
  final bool isLitToday;
  final int minutesToday;
  final int dailyTargetMinutes;
  final int freezesLeft;
  final int freezesMax;
  final int level;
  final String levelTitle;
  final int currentXp;
  final int nextLevelXp;
  final List<StreakDayRecord> days;
  final List<StreakMilestone> milestones;
  final int igniteSequence;
  final bool isMockData;

  double get xpProgress =>
      nextLevelXp <= 0 ? 0.0 : (currentXp / nextLevelXp).clamp(0.0, 1.0);

  int get xpPercent => (xpProgress * 100).round();

  int get minutesRemaining =>
      (dailyTargetMinutes - minutesToday).clamp(0, dailyTargetMinutes);

  /// Returns the 7 days of the current calendar week (Mon–Sun) ending at Dec 31 or Sun.
  List<StreakDayRecord> get currentWeekDays {
    final anchor = DateTime(2026, 12, 28); // Monday
    return List<StreakDayRecord>.generate(7, (i) {
      final target = anchor.add(Duration(days: i));
      for (final d in days) {
        if (d.date.year == target.year &&
            d.date.month == target.month &&
            d.date.day == target.day) {
          return d;
        }
      }
      return StreakDayRecord(
        date: target,
        status: StreakDayStatus.upcoming,
      );
    });
  }

  StreakState copyWith({
    int? currentStreak,
    int? longestStreak,
    bool? isLitToday,
    int? minutesToday,
    int? dailyTargetMinutes,
    int? freezesLeft,
    int? freezesMax,
    int? level,
    String? levelTitle,
    int? currentXp,
    int? nextLevelXp,
    List<StreakDayRecord>? days,
    List<StreakMilestone>? milestones,
    int? igniteSequence,
    bool? isMockData,
  }) {
    return StreakState(
      currentStreak: currentStreak ?? this.currentStreak,
      longestStreak: longestStreak ?? this.longestStreak,
      isLitToday: isLitToday ?? this.isLitToday,
      minutesToday: minutesToday ?? this.minutesToday,
      dailyTargetMinutes: dailyTargetMinutes ?? this.dailyTargetMinutes,
      freezesLeft: freezesLeft ?? this.freezesLeft,
      freezesMax: freezesMax ?? this.freezesMax,
      level: level ?? this.level,
      levelTitle: levelTitle ?? this.levelTitle,
      currentXp: currentXp ?? this.currentXp,
      nextLevelXp: nextLevelXp ?? this.nextLevelXp,
      days: days ?? this.days,
      milestones: milestones ?? this.milestones,
      igniteSequence: igniteSequence ?? this.igniteSequence,
      isMockData: isMockData ?? this.isMockData,
    );
  }

  static StreakState buildInitialMock({bool litToday = false}) {
    final activeDates = <int>{1, 2, 3, 4, 6, 7, 8, 9, 10, 12, 13, 14, 15, 16, 17, 18, 20, 21, 22, 24, 25, 26, 27, 28, 29};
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

    return StreakState(
      currentStreak: streakCount,
      longestStreak: 19,
      isLitToday: litToday,
      minutesToday: litToday ? 14 : 3,
      dailyTargetMinutes: 5,
      freezesLeft: 1,
      freezesMax: 1,
      level: 12,
      levelTitle: 'Otaku Veteran',
      currentXp: litToday ? 1520 : 1420,
      nextLevelXp: 2000,
      days: days,
      milestones: [
        StreakMilestone(
          days: 7,
          title: 'Api Pertama',
          xpReward: 100,
          unlocked: streakCount >= 7,
        ),
        StreakMilestone(
          days: 14,
          title: 'Dua Pekan Konsisten',
          xpReward: 250,
          unlocked: streakCount >= 14,
        ),
        StreakMilestone(
          days: 30,
          title: 'Penjaga Api Bulanan',
          xpReward: 600,
          unlocked: streakCount >= 30,
        ),
        StreakMilestone(
          days: 60,
          title: 'Maraton Legenda',
          xpReward: 1200,
          unlocked: streakCount >= 60,
        ),
      ],
    );
  }
}

class MockStreakNotifier extends Notifier<StreakState> {
  @override
  StreakState build() => StreakState.buildInitialMock(litToday: false);

  /// Triggers today's streak ignition animation using mock state.
  void igniteToday() {
    if (state.isLitToday) {
      // Replay the flare/spark burst without double-counting XP or days.
      state = state.copyWith(igniteSequence: state.igniteSequence + 1);
      return;
    }

    final nextStreak = state.currentStreak + 1;
    final nextLongest =
        nextStreak > state.longestStreak ? nextStreak : state.longestStreak;
    final nextXp = state.currentXp + 100;
    final updatedDays = state.days.map((d) {
      if (d.status == StreakDayStatus.todayPending) {
        return d.copyWith(
          status: StreakDayStatus.todayActive,
          minutesWatched: d.minutesWatched < 5 ? 14 : d.minutesWatched,
          episodesCompleted: d.episodesCompleted < 1 ? 1 : d.episodesCompleted,
        );
      }
      return d;
    }).toList(growable: false);
    final updatedMilestones = state.milestones
        .map((m) => m.copyWith(unlocked: m.unlocked || nextStreak >= m.days))
        .toList(growable: false);

    state = state.copyWith(
      currentStreak: nextStreak,
      longestStreak: nextLongest,
      isLitToday: true,
      minutesToday: state.minutesToday < 5 ? 14 : state.minutesToday,
      currentXp: nextXp,
      days: updatedDays,
      milestones: updatedMilestones,
      igniteSequence: state.igniteSequence + 1,
    );
  }

  /// Resets the mock preview back to pending so the ignition animation can be replayed.
  void resetDemo() {
    state = StreakState.buildInitialMock(litToday: false).copyWith(
      igniteSequence: state.igniteSequence,
    );
  }
}

final mockStreakProvider = NotifierProvider<MockStreakNotifier, StreakState>(
  MockStreakNotifier.new,
);

/// Mock leaderboard entries ordered dynamically by [LeaderboardMetric].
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
      rankTitle: 'Penjaga Api',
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
      rankTitle: 'Maraton Master',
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
      rankTitle: 'Suhu Anime',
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
      rankTitle: 'Kolektor Ep',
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
      rankTitle: 'Host Nobar',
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
      rankTitle: 'Penggemar Action',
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
      rankTitle: 'Penonton Rutin',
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
      rankTitle: 'Penonton Aktif',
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
      rankTitle: me.levelTitle,
      streakDays: me.currentStreak,
      level: me.level,
      xp: me.currentXp,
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
