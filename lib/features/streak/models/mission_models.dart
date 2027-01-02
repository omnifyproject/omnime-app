import '../../../core/data/supabase_client_helper.dart';

enum MissionGroup { daily, weekly, once }

MissionGroup _parseMissionGroup(String? raw) => switch (raw) {
  'weekly' => MissionGroup.weekly,
  'once' => MissionGroup.once,
  _ => MissionGroup.daily,
};

class CompletedMissionNotice {
  const CompletedMissionNotice({
    required this.id,
    required this.group,
    required this.periodKey,
    required this.title,
    required this.xpReward,
  });

  final String id;
  final MissionGroup group;
  final String periodKey;
  final String title;
  final int xpReward;

  String get dedupeKey => '$id:$periodKey';

  factory CompletedMissionNotice.fromJson(Map<String, dynamic> json) {
    return CompletedMissionNotice(
      id: (json['id'] ?? '').toString(),
      group: _parseMissionGroup(json['group']?.toString()),
      periodKey: (json['period_key'] ?? '').toString(),
      title: (json['title'] ?? 'Misi').toString(),
      xpReward: ((json['xp_reward'] as num?)?.toInt() ?? 0).clamp(0, 10000),
    );
  }

  static List<CompletedMissionNotice> listFromJson(dynamic raw) =>
      <CompletedMissionNotice>[
        if (raw is List)
          for (final item in raw)
            if (item is Map)
              CompletedMissionNotice.fromJson(asStringMap(item)),
      ];
}

class MissionItem {
  const MissionItem({
    required this.id,
    required this.group,
    required this.periodKey,
    required this.title,
    required this.description,
    required this.progress,
    required this.target,
    required this.xpReward,
    required this.completed,
    this.claimedAt,
  });

  final String id;
  final MissionGroup group;
  final String periodKey;
  final String title;
  final String description;
  final int progress;
  final int target;
  final int xpReward;
  final bool completed;
  final DateTime? claimedAt;

  double get ratio =>
      target <= 0 ? 0.0 : (progress / target).clamp(0.0, 1.0);

  factory MissionItem.fromJson(Map<String, dynamic> json) {
    final target = ((json['target'] as num?)?.toInt() ?? 1).clamp(1, 100000);
    final rawProgress = (json['progress'] as num?)?.toInt() ?? 0;
    final rawClaimed = json['claimed_at']?.toString();
    return MissionItem(
      id: (json['id'] ?? '').toString(),
      group: _parseMissionGroup(json['group']?.toString()),
      periodKey: (json['period_key'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      progress: rawProgress.clamp(0, target),
      target: target,
      xpReward: ((json['xp_reward'] as num?)?.toInt() ?? 0).clamp(0, 10000),
      completed: json['completed'] == true,
      claimedAt: rawClaimed == null ? null : DateTime.tryParse(rawClaimed),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'group': group.name,
    'period_key': periodKey,
    'title': title,
    'description': description,
    'progress': progress,
    'target': target,
    'xp_reward': xpReward,
    'completed': completed,
    'claimed_at': claimedAt?.toUtc().toIso8601String(),
  };
}

class MissionsSnapshot {
  const MissionsSnapshot({
    this.userId,
    this.todayWib,
    this.weekStartWib,
    required this.missions,
    this.completedNow = const <CompletedMissionNotice>[],
    this.isMockData = false,
  });

  final String? userId;
  final String? todayWib;
  final String? weekStartWib;
  final List<MissionItem> missions;
  final List<CompletedMissionNotice> completedNow;
  final bool isMockData;

  List<MissionItem> byGroup(MissionGroup group) =>
      missions.where((m) => m.group == group).toList(growable: false);

  int get dailyDone => byGroup(MissionGroup.daily).where((m) => m.completed).length;
  int get dailyTotal => byGroup(MissionGroup.daily).length;

  factory MissionsSnapshot.fromSupabaseJson(
    Map<String, dynamic> json, {
    String? userId,
  }) {
    final rawMissions = json['missions'];
    final rawCompleted = json['completed_missions'];
    return MissionsSnapshot(
      userId: userId ?? json['user_id']?.toString(),
      todayWib: json['today_wib']?.toString(),
      weekStartWib: json['week_start_wib']?.toString(),
      missions: <MissionItem>[
        if (rawMissions is List)
          for (final item in rawMissions)
            if (item is Map) MissionItem.fromJson(asStringMap(item)),
      ],
      completedNow: CompletedMissionNotice.listFromJson(rawCompleted),
      isMockData: false,
    );
  }

  Map<String, dynamic> toCacheJson() => <String, dynamic>{
    'user_id': userId,
    'today_wib': todayWib,
    'week_start_wib': weekStartWib,
    'missions': [for (final m in missions) m.toJson()],
  };

  static MissionsSnapshot mockSnapshot() => const MissionsSnapshot(
    todayWib: '2026-12-30',
    weekStartWib: '2026-12-28',
    isMockData: true,
    missions: <MissionItem>[
      MissionItem(
        id: 'daily_watch_10m',
        group: MissionGroup.daily,
        periodKey: '2026-12-30',
        title: 'Nyalakan Api',
        description: 'Nonton aktif 10 menit hari ini',
        progress: 6,
        target: 10,
        xpReward: 20,
        completed: false,
      ),
      MissionItem(
        id: 'daily_complete_1ep',
        group: MissionGroup.daily,
        periodKey: '2026-12-30',
        title: 'Tuntaskan Episode',
        description: 'Selesaikan 1 episode dengan checkpoint aktif',
        progress: 1,
        target: 1,
        xpReward: 30,
        completed: true,
      ),
      MissionItem(
        id: 'daily_nobar_session',
        group: MissionGroup.daily,
        periodKey: '2026-12-30',
        title: 'Nobar Bareng',
        description: 'Nonton aktif 5 menit di room Nobar hari ini',
        progress: 0,
        target: 1,
        xpReward: 40,
        completed: false,
      ),
      MissionItem(
        id: 'weekly_ep_5',
        group: MissionGroup.weekly,
        periodKey: '2026-12-28',
        title: 'Penjelajah Cerita',
        description: 'Selesaikan 5 episode unik minggu ini',
        progress: 3,
        target: 5,
        xpReward: 150,
        completed: false,
      ),
      MissionItem(
        id: 'once_profile_complete',
        group: MissionGroup.once,
        periodKey: 'once',
        title: 'Identitas Publik',
        description: 'Isi bio dan pilih minimal 1 anime favorit',
        progress: 1,
        target: 1,
        xpReward: 100,
        completed: true,
      ),
    ],
  );
}
