import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/streak/models/mission_models.dart';
import '../../features/streak/models/streak_models.dart';
import 'supabase_client_helper.dart';

final class StreakSyncException implements Exception {
  const StreakSyncException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class StreakRepository {
  StreakRepository({
    String? supabaseUrl,
    String? supabaseAnonKey,
    Dio? dio,
    FirebaseIdTokenProvider? tokenProvider,
  }) : _supabaseUrl = normalizeHttpsBaseUrl(supabaseUrl ?? _envSupabaseUrl),
       _supabaseAnonKey = (supabaseAnonKey ?? _envSupabaseAnonKey).trim(),
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 15),
               validateStatus: (status) => status != null && status < 600,
             ),
           ),
       _tokenProvider = tokenProvider ?? defaultFirebaseIdTokenProvider;

  static const String _envSupabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _envSupabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
  );

  final String _supabaseUrl;
  final String _supabaseAnonKey;
  final Dio _dio;
  final FirebaseIdTokenProvider _tokenProvider;
  final Map<
    (String, LeaderboardMetric, int),
    ({LeaderboardSnapshot data, DateTime cachedAt})
  >
  _leaderboardCache = {};

  static const Duration leaderboardCacheTtl = Duration(minutes: 5);

  void invalidateLeaderboardCache([String? cacheKey]) {
    if (cacheKey == null) {
      _leaderboardCache.clear();
      return;
    }
    _leaderboardCache.removeWhere((k, _) => k.$1 == cacheKey);
  }

  Future<StreakState> _applySlimOrFetch(
    String cleanId,
    Map<String, dynamic> map,
  ) async {
    if (map['slim'] == true) {
      final base = await readCachedStreak(cleanId);
      final merged = base?.mergeSlimTick(map);
      if (merged != null && map['just_lit_today'] != true) {
        await writeCachedStreak(merged);
        return merged;
      }
      final notices = <CompletedMissionNotice>[
        if (map['completed_missions'] is List)
          for (final item in map['completed_missions'] as List)
            if (item is Map)
              CompletedMissionNotice.fromJson(
                item.map((k, v) => MapEntry(k.toString(), v)),
              ),
      ];
      try {
        final full = await fetchMyStreak(cleanId);
        return full.copyWith(
          justLitToday: map['just_lit_today'] == true,
          xpGained: (map['xp_gained'] as num?)?.toInt() ?? 0,
          minutesCredited: (map['minutes_credited'] as num?)?.toInt() ?? 0,
          completedMissions: notices,
        );
      } catch (_) {
        // The write RPC already succeeded; return a fallback so callers never replay credited minutes.
        final fallback =
            merged ??
            StreakState.fromSupabaseJson(<String, dynamic>{
              'user_id': cleanId,
            }).copyWith(isMockData: false);
        return fallback.copyWith(
          currentStreak:
              (map['current_streak'] as num?)?.toInt() ??
              fallback.currentStreak,
          longestStreak:
              (map['longest_streak'] as num?)?.toInt() ??
              fallback.longestStreak,
          totalXp: (map['total_xp'] as num?)?.toInt() ?? fallback.totalXp,
          level: (map['level'] as num?)?.toInt() ?? fallback.level,
          isLitToday: map['just_lit_today'] == true || fallback.isLitToday,
          justLitToday: map['just_lit_today'] == true,
          xpGained: (map['xp_gained'] as num?)?.toInt() ?? 0,
          minutesCredited: (map['minutes_credited'] as num?)?.toInt() ?? 0,
          completedMissions: notices,
        );
      }
    }
    final parsed = StreakState.fromSupabaseJson(map);
    await writeCachedStreak(parsed);
    return parsed;
  }

  bool get isSupabaseConfigured =>
      _supabaseUrl.isNotEmpty && _supabaseAnonKey.isNotEmpty;

  Future<Response<dynamic>> _authedRequest(
    Future<Response<dynamic>> Function(String token) send,
  ) async {
    final res = await sendAuthedSupabaseRequest(
      tokenProvider: _tokenProvider,
      send: send,
    );
    if (res == null) {
      throw const StreakSyncException('Silakan masuk akun terlebih dahulu.');
    }
    return res;
  }

  Map<String, String> _headers(String token) =>
      buildSupabaseHeaders(anonKey: _supabaseAnonKey, token: token);

  Future<Map<String, dynamic>> _postRpc(
    String rpc,
    Map<String, dynamic> data,
    String errorMessage,
  ) async {
    final res = await _authedRequest(
      (token) => _dio.post<dynamic>(
        '$_supabaseUrl/rest/v1/rpc/$rpc',
        data: data,
        options: Options(headers: _headers(token)),
      ),
    );
    final status = res.statusCode ?? 0;
    if (status < 200 || status >= 300 || res.data is! Map) {
      throw StreakSyncException(errorMessage, statusCode: status);
    }
    return asStringMap(res.data as Map);
  }

  static String _cacheKeyFor(String uid) =>
      'omnime_streak_v1_${base64Url.encode(utf8.encode(uid))}';

  static String _litSeenKeyFor(String uid) =>
      'omnime_streak_lit_seen_v1_${base64Url.encode(utf8.encode(uid))}';

  static String _missionsCacheKeyFor(String uid) =>
      'omnime_missions_v1_${base64Url.encode(utf8.encode(uid))}';

  Future<bool> hasSeenLitOverlay(String uid, String todayWib) async {
    final cleanId = uid.trim();
    final day = todayWib.trim();
    if (cleanId.isEmpty || day.isEmpty) return true;
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_litSeenKeyFor(cleanId)) == day;
    } catch (_) {
      return true;
    }
  }

  Future<void> markSeenLitOverlay(String uid, String todayWib) async {
    final cleanId = uid.trim();
    final day = todayWib.trim();
    if (cleanId.isEmpty || day.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_litSeenKeyFor(cleanId), day);
    } catch (_) {}
  }

  Future<StreakState?> readCachedStreak(String uid) async {
    final cleanId = uid.trim();
    if (cleanId.isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKeyFor(cleanId));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final parsed = StreakState.fromSupabaseJson(
        decoded.map((k, v) => MapEntry(k.toString(), v)),
      );
      return parsed.userId == cleanId ? parsed : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeCachedStreak(StreakState state) async {
    final cleanId = state.userId?.trim() ?? '';
    if (cleanId.isEmpty || state.isMockData) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cacheKeyFor(cleanId),
        jsonEncode(state.toCacheJson()),
      );
    } catch (_) {}
  }

  Future<StreakState> fetchMyStreak(String uid) async {
    final cleanId = uid.trim();
    if (cleanId.isEmpty || !isSupabaseConfigured) {
      throw const StreakSyncException('Supabase belum dikonfigurasi.');
    }
    final parsed = StreakState.fromSupabaseJson(
      await _postRpc('get_my_streak_state', {'p_uid': cleanId}, 'Gagal memuat data streak.'),
    );
    await writeCachedStreak(parsed);
    return parsed;
  }

  Future<StreakState> recordWatchMinutes(String uid, int deltaMinutes) async {
    final cleanId = uid.trim();
    final safeDelta = deltaMinutes.clamp(1, 5);
    if (cleanId.isEmpty || !isSupabaseConfigured) {
      throw const StreakSyncException('Supabase belum dikonfigurasi.');
    }
    final map = await _postRpc(
      'record_watch_minutes',
      {'p_uid': cleanId, 'p_delta_minutes': safeDelta, 'p_slim': true},
      'Gagal menyinkronkan menit tonton.',
    );
    return _applySlimOrFetch(cleanId, map);
  }

  Future<StreakState> restoreMyStreak(String uid) async {
    final cleanId = uid.trim();
    if (cleanId.isEmpty || !isSupabaseConfigured) {
      throw const StreakSyncException('Supabase belum dikonfigurasi.');
    }
    final parsed = StreakState.fromSupabaseJson(
      await _postRpc('restore_my_streak', {'p_uid': cleanId}, 'Gagal memulihkan streak.'),
    );
    invalidateLeaderboardCache(cleanId);
    await writeCachedStreak(parsed);
    return parsed;
  }

  Future<LeaderboardSnapshot> fetchLeaderboard(
    LeaderboardMetric metric, {
    int limit = 50,
    String? cacheKey,
    bool forceRefresh = false,
  }) async {
    if (!isSupabaseConfigured) {
      throw const StreakSyncException('Supabase belum dikonfigurasi.');
    }
    final safeLimit = limit.clamp(1, 50);
    final key = cacheKey != null ? (cacheKey, metric, safeLimit) : null;
    if (!forceRefresh && key != null) {
      final hit = _leaderboardCache[key];
      if (hit != null &&
          DateTime.now().difference(hit.cachedAt) < leaderboardCacheTtl) {
        return hit.data;
      }
    }
    final map = await _postRpc(
      'get_leaderboard',
      {
        'p_metric': metric == LeaderboardMetric.level ? 'level' : 'streak',
        'p_limit': safeLimit,
      },
      'Gagal memuat leaderboard.',
    );
    final snapshot = LeaderboardSnapshot.fromSupabaseJson(
      map,
      metric,
      viewerUid: cacheKey,
    );
    if (key != null) {
      _leaderboardCache[key] = (data: snapshot, cachedAt: DateTime.now());
    }
    return snapshot;
  }

  Future<PublicUserStats?> fetchPublicUserStats(String userId) async {
    final cleanId = userId.trim();
    if (cleanId.isEmpty || !isSupabaseConfigured) return null;
    final res = await _authedRequest(
      (token) => _dio.post<dynamic>(
        '$_supabaseUrl/rest/v1/rpc/get_public_user_stats',
        data: <String, dynamic>{'p_uid': cleanId},
        options: Options(headers: _headers(token)),
      ),
    );
    final status = res.statusCode ?? 0;
    if (status < 200 || status >= 300 || res.data is! Map) return null;
    return PublicUserStats.fromSupabaseJson(
      (res.data as Map).map((k, v) => MapEntry(k.toString(), v)),
    );
  }

  Future<MissionsSnapshot?> readCachedMissions(String uid) async {
    final cleanId = uid.trim();
    if (cleanId.isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_missionsCacheKeyFor(cleanId));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final parsed = MissionsSnapshot.fromSupabaseJson(
        decoded.map((k, v) => MapEntry(k.toString(), v)),
        userId: cleanId,
      );
      return parsed.userId == cleanId ? parsed : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeCachedMissions(MissionsSnapshot snapshot) async {
    final cleanId = snapshot.userId?.trim() ?? '';
    if (cleanId.isEmpty || snapshot.isMockData) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _missionsCacheKeyFor(cleanId),
        jsonEncode(snapshot.toCacheJson()),
      );
    } catch (_) {}
  }

  Future<(MissionsSnapshot, StreakState?)> fetchMyMissions(String uid) async {
    final cleanId = uid.trim();
    if (cleanId.isEmpty || !isSupabaseConfigured) {
      throw const StreakSyncException('Supabase belum dikonfigurasi.');
    }
    final map = await _postRpc(
      'get_my_missions',
      {'p_uid': cleanId},
      'Gagal memuat daftar misi.',
    );
    final snapshot = MissionsSnapshot.fromSupabaseJson(map, userId: cleanId);
    final rawStreak = map['streak'];
    final streak = rawStreak is Map
        ? StreakState.fromSupabaseJson(asStringMap(rawStreak))
        : null;
    await writeCachedMissions(snapshot);
    if (streak != null) await writeCachedStreak(streak);
    return (snapshot, streak);
  }

  Future<StreakState> recordNobarActivity({
    required String uid,
    required int deltaMinutes,
    required String roomCode,
    required bool isHost,
  }) async {
    final cleanId = uid.trim();
    final safeRoom = roomCode.trim().toUpperCase();
    final safeDelta = deltaMinutes.clamp(1, 5);
    if (cleanId.isEmpty || safeRoom.isEmpty || !isSupabaseConfigured) {
      throw const StreakSyncException('Supabase belum dikonfigurasi.');
    }
    final map = await _postRpc(
      'record_nobar_activity',
      {
        'p_uid': cleanId,
        'p_delta_minutes': safeDelta,
        'p_room_code': safeRoom,
        'p_is_host': isHost,
        'p_slim': true,
      },
      'Gagal menyinkronkan aktivitas Nobar.',
    );
    return _applySlimOrFetch(cleanId, map);
  }
}
