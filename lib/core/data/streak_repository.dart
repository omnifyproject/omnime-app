import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  static String _cacheKeyFor(String uid) =>
      'omnime_streak_v1_${base64Url.encode(utf8.encode(uid))}';

  static String _litSeenKeyFor(String uid) =>
      'omnime_streak_lit_seen_v1_${base64Url.encode(utf8.encode(uid))}';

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
    final res = await _authedRequest(
      (token) => _dio.post<dynamic>(
        '$_supabaseUrl/rest/v1/rpc/get_my_streak_state',
        data: <String, dynamic>{'p_uid': cleanId},
        options: Options(headers: _headers(token)),
      ),
    );
    final status = res.statusCode ?? 0;
    if (status < 200 || status >= 300 || res.data is! Map) {
      throw StreakSyncException(
        'Gagal memuat data streak.',
        statusCode: status,
      );
    }
    final parsed = StreakState.fromSupabaseJson(
      (res.data as Map).map((k, v) => MapEntry(k.toString(), v)),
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
    final res = await _authedRequest(
      (token) => _dio.post<dynamic>(
        '$_supabaseUrl/rest/v1/rpc/record_watch_minutes',
        data: <String, dynamic>{
          'p_uid': cleanId,
          'p_delta_minutes': safeDelta,
        },
        options: Options(headers: _headers(token)),
      ),
    );
    final status = res.statusCode ?? 0;
    if (status < 200 || status >= 300 || res.data is! Map) {
      throw StreakSyncException(
        'Gagal menyinkronkan menit tonton.',
        statusCode: status,
      );
    }
    final parsed = StreakState.fromSupabaseJson(
      (res.data as Map).map((k, v) => MapEntry(k.toString(), v)),
    );
    await writeCachedStreak(parsed);
    return parsed;
  }

  Future<StreakState> restoreMyStreak(String uid) async {
    final cleanId = uid.trim();
    if (cleanId.isEmpty || !isSupabaseConfigured) {
      throw const StreakSyncException('Supabase belum dikonfigurasi.');
    }
    final res = await _authedRequest(
      (token) => _dio.post<dynamic>(
        '$_supabaseUrl/rest/v1/rpc/restore_my_streak',
        data: <String, dynamic>{'p_uid': cleanId},
        options: Options(headers: _headers(token)),
      ),
    );
    final status = res.statusCode ?? 0;
    if (status < 200 || status >= 300 || res.data is! Map) {
      throw StreakSyncException(
        'Gagal memulihkan streak.',
        statusCode: status,
      );
    }
    final parsed = StreakState.fromSupabaseJson(
      (res.data as Map).map((k, v) => MapEntry(k.toString(), v)),
    );
    await writeCachedStreak(parsed);
    return parsed;
  }

  Future<LeaderboardSnapshot> fetchLeaderboard(
    LeaderboardMetric metric, {
    int limit = 50,
  }) async {
    if (!isSupabaseConfigured) {
      throw const StreakSyncException('Supabase belum dikonfigurasi.');
    }
    final res = await _authedRequest(
      (token) => _dio.post<dynamic>(
        '$_supabaseUrl/rest/v1/rpc/get_leaderboard',
        data: <String, dynamic>{
          'p_metric': metric == LeaderboardMetric.level ? 'level' : 'streak',
          'p_limit': limit.clamp(1, 50),
        },
        options: Options(headers: _headers(token)),
      ),
    );
    final status = res.statusCode ?? 0;
    if (status < 200 || status >= 300 || res.data is! Map) {
      throw StreakSyncException(
        'Gagal memuat leaderboard.',
        statusCode: status,
      );
    }
    return LeaderboardSnapshot.fromSupabaseJson(
      (res.data as Map).map((k, v) => MapEntry(k.toString(), v)),
      metric,
    );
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
}
