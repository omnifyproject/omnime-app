import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/streak/models/mission_models.dart';
import '../models/anime_models.dart';
import '../models/user_profile_models.dart';
import 'supabase_client_helper.dart';

class WatchMigrationState {
  WatchMigrationState(Map<String, dynamic> data)
    : status = data['status'] as String,
      cursors = (data['cursors'] as Map).cast<String, String?>(),
      finished = (data['finished'] as List).cast<String>().toSet();

  final String status;
  final Map<String, String?> cursors;
  final Set<String> finished;

  bool get isReady => status == 'ready';
}

final class WatchSyncException<T> implements Exception {
  const WatchSyncException(this.uid, this.collection, this.status, this.cached);

  final String uid;
  final String collection;
  final int? status;
  final List<T>? cached;

  @override
  String toString() =>
      'Watch sync failed for $collection (${status ?? 'unavailable'})';
}

/// Lightweight PostgREST client for high-frequency user watch data
/// (`saved_anime`, `watch_progress`, `watch_history`) stored in Supabase
/// Postgres and authenticated with Firebase Auth ID Tokens (Supabase
/// Third-Party Auth).
///
/// Strict No-Image Policy:
/// - Never uploads images or uses Supabase Storage.
/// - `poster_url` and `banner_url` are strictly validated to be short HTTPS
///   URLs (`<= 512` chars, no whitespace, no `data:`/base64).
class SupabaseWatchStore {
  SupabaseWatchStore({
    required String baseUrl,
    required String anonKey,
    Dio? dio,
    FirebaseIdTokenProvider? tokenProvider,
  }) : _baseUrl = normalizeHttpsBaseUrl(baseUrl),
       _anonKey = anonKey.trim(),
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

  static const String _envUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _envAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  void clearMemoryCaches([String? uid]) {
    if (uid == null || uid.trim().isEmpty) {
      _savedCache.clear();
      _progressCache.clear();
      _historyCache.clear();
      _statsCache.clear();
      _completionMissions.clear();
      return;
    }
    final cleanId = uid.trim();
    _savedCache.remove(cleanId);
    _progressCache.remove(cleanId);
    _historyCache.remove(cleanId);
    _statsCache.remove(cleanId);
    _completionMissions.remove(cleanId);
  }

  static const int maxSavedAnimeItems = 100;
  static const int maxContinueWatchingItems = 10;
  static const int maxWatchHistoryItems = 60;
  static const int maxPosterUrlLength = 512;

  final String _baseUrl;
  final String _anonKey;
  final Dio _dio;
  final FirebaseIdTokenProvider _tokenProvider;

  final Map<String, List<SavedAnimeEntry>> _savedCache =
      <String, List<SavedAnimeEntry>>{};
  final Map<String, StreamController<List<SavedAnimeEntry>>> _savedControllers =
      <String, StreamController<List<SavedAnimeEntry>>>{};

  final Map<String, List<WatchProgressEntry>> _progressCache =
      <String, List<WatchProgressEntry>>{};
  final _progressGeneration = <String, Object>{};
  final Map<String, StreamController<List<WatchProgressEntry>>>
  _progressControllers = <String, StreamController<List<WatchProgressEntry>>>{};

  final _historyClearMarkers = <String, Object>{};
  final Map<String, List<WatchHistoryEntry>> _historyCache =
      <String, List<WatchHistoryEntry>>{};
  final Map<String, StreamController<List<WatchHistoryEntry>>>
  _historyControllers = <String, StreamController<List<WatchHistoryEntry>>>{};
  final Map<String, List<CompletedMissionNotice>> _completionMissions =
      <String, List<CompletedMissionNotice>>{};
  final Map<String, UserProfileStats> _statsCache =
      <String, UserProfileStats>{};
  final Map<String, StreamController<UserProfileStats?>> _statsControllers =
      <String, StreamController<UserProfileStats?>>{};

  static String _statsCacheKeyFor(String uid) =>
      'omnime_profile_stats_v1_${base64Url.encode(utf8.encode(uid))}';

  List<CompletedMissionNotice> takeCompletionMissions(String uid) =>
      _completionMissions.remove(uid) ?? const <CompletedMissionNotice>[];

  bool get isConfigured => _baseUrl.isNotEmpty && _anonKey.isNotEmpty;

  /// Creates a store from `--dart-define=SUPABASE_URL=...` and
  /// `--dart-define=SUPABASE_ANON_KEY=...`, or returns `null` if unconfigured.
  static SupabaseWatchStore? fromEnvironment() {
    final store = SupabaseWatchStore(baseUrl: _envUrl, anonKey: _envAnonKey);
    return store.isConfigured ? store : null;
  }

  /// Strict URL sanitizer matching Postgres `CHECK` constraints:
  /// only HTTPS URLs `<= 512` chars with zero whitespace (blocks `data:image`,
  /// base64 blobs, `http://`, and local paths).
  static String? sanitizeHttpsUrl(String? rawUrl) {
    final trimmed = rawUrl?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (trimmed.length > maxPosterUrlLength) return null;
    if (trimmed.contains(RegExp(r'\s'))) return null;
    if (!trimmed.startsWith('https://')) return null;
    return trimmed;
  }

  static String _clampRequiredText(String? raw, int maxLen, String fallback) {
    final trimmed = raw?.trim() ?? '';
    final effective = trimmed.isEmpty ? fallback : trimmed;
    return effective.length > maxLen
        ? effective.substring(0, maxLen)
        : effective;
  }

  static String? _clampNullableText(String? raw, int maxLen) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed.length > maxLen ? trimmed.substring(0, maxLen) : trimmed;
  }

  static List<String> _sanitizeGenres(Iterable<String> raw) {
    final out = <String>[];
    for (final entry in raw) {
      final clean = entry.trim();
      if (clean.isEmpty) continue;
      out.add(clean.length > 64 ? clean.substring(0, 64) : clean);
      if (out.length >= 20) break;
    }
    return out;
  }

  Future<Response<dynamic>?> _request(
    String method,
    String path, {
    Map<String, dynamic>? queryParameters,
    Object? data,
  }) {
    if (!isConfigured) return Future<Response<dynamic>?>.value(null);
    return sendAuthedSupabaseRequest(
      tokenProvider: _tokenProvider,
      send: (token) => _dio.request<dynamic>(
        '$_baseUrl/rest/v1/$path',
        data: data,
        queryParameters: queryParameters,
        options: Options(
          method: method,
          headers: buildSupabaseHeaders(
            anonKey: _anonKey,
            token: token,
            accept: 'application/json',
            includeContentType: data != null,
          ),
        ),
      ),
    );
  }

  bool _isOk(Response<dynamic>? res) =>
      res != null &&
      res.statusCode != null &&
      res.statusCode! >= 200 &&
      res.statusCode! < 300;

  // ---------------------------------------------------------------------------
  // Saved Anime (`public.saved_anime`)
  // ---------------------------------------------------------------------------

  Future<List<T>> _readList<T>(
    String uid,
    String table,
    Map<String, dynamic> query,
    List<T>? Function() cached,
    StreamController<List<T>> Function(String) controller,
    T Function(Map<String, dynamic>) decode,
    bool Function(T) hasId,
  ) async {
    int? status;
    try {
      final res = await _request('GET', table, queryParameters: query);
      status = res?.statusCode;
      if (_isOk(res) && res!.data is List) {
        return (res.data as List<dynamic>)
            .whereType<Map<dynamic, dynamic>>()
            .map(asStringMap)
            .map(decode)
            .where(hasId)
            .toList(growable: false);
      }
    } catch (error) {
      // A transport exception can include authorization headers.
      if (error is DioException) status = error.response?.statusCode;
    }
    final error = WatchSyncException(uid, table, status, cached());
    controller(uid).addError(error);
    throw error;
  }

  Stream<List<T>> _watchList<T>(
    List<T>? Function() cached,
    StreamController<List<T>> events,
    Future<List<T>> Function() refresh,
  ) => Stream<List<T>>.multi((sink) {
    final rows = cached();
    if (rows != null) sink.add(rows);
    final sub = events.stream.listen(sink.add, onError: sink.addError);
    sink.onCancel = sub.cancel;
    unawaited(refresh().then<void>((_) {}, onError: (Object _) {}));
  });

  StreamController<List<SavedAnimeEntry>> _savedControllerFor(String uid) =>
      _savedControllers.putIfAbsent(
        uid,
        () => StreamController<List<SavedAnimeEntry>>.broadcast(),
      );

  void _emitSaved(String uid, List<SavedAnimeEntry> items) {
    final sorted = List<SavedAnimeEntry>.from(items)
      ..sort((a, b) => b.savedAt.compareTo(a.savedAt));
    final bounded = sorted.take(maxSavedAnimeItems).toList(growable: false);
    _savedCache[uid] = bounded;
    final ctrl = _savedControllers[uid];
    if (ctrl != null && !ctrl.isClosed) {
      ctrl.add(bounded);
    }
  }

  Future<List<SavedAnimeEntry>> refreshSavedAnime(String uid) async {
    final snapshot = _savedCache[uid];
    final list = await _readList(
      uid,
      'saved_anime',
      <String, dynamic>{
        'select':
            'anime_id,title,poster_url,type,status,rating,genres,views,current_episode,saved_at',
        'user_id': 'eq.$uid',
        'order': 'saved_at.desc',
        'limit': '$maxSavedAnimeItems',
      },
      () => _savedCache[uid],
      _savedControllerFor,
      SavedAnimeEntry.fromSupabaseJson,
      (row) => row.id.isNotEmpty,
    );
    if (!identical(snapshot, _savedCache[uid])) {
      return _savedCache[uid] ?? const [];
    }
    _emitSaved(uid, list);
    return list;
  }

  Stream<List<SavedAnimeEntry>> watchSavedAnime(String uid) => _watchList(
    () => _savedCache[uid],
    _savedControllerFor(uid),
    () => refreshSavedAnime(uid),
  );

  Future<bool> toggleSavedAnime(
    String uid,
    AnimeItem item, {
    required String docId,
  }) async {
    if (docId.isEmpty) return false;
    final lookup = await _request(
      'GET',
      'saved_anime',
      queryParameters: {
        'select': 'anime_id',
        'user_id': 'eq.$uid',
        'anime_id': 'eq.$docId',
        'limit': '1',
      },
    );
    if (!_isOk(lookup) || lookup!.data is! List) {
      throw StateError('Could not read saved anime (${lookup?.statusCode})');
    }
    final alreadySaved = (lookup.data as List).isNotEmpty;
    if (alreadySaved) {
      await removeSavedAnime(uid, docId);
      return false;
    }

    final now = DateTime.now().toUtc();
    final safePoster = sanitizeHttpsUrl(item.posterUrl);
    final entry = SavedAnimeEntry(
      id: docId,
      title: _clampRequiredText(item.title, 300, 'Tanpa Judul'),
      posterUrl: safePoster,
      type: _clampRequiredText(item.type, 50, 'TV'),
      status: _clampRequiredText(item.status, 50, 'Ongoing'),
      rating: _clampNullableText(item.rating, 20),
      genres: _sanitizeGenres(item.genres),
      views: item.views.clamp(0, 2000000000),
      currentEpisode: item.currentEpisode?.clamp(0, 100000),
      savedAt: now.toLocal(),
    );

    await _setBookmark(uid, docId, _savedRow(entry));
    final existing = _savedCache[uid] ?? const <SavedAnimeEntry>[];
    _emitSaved(uid, [entry, ...existing.where((e) => e.id != docId)]);
    return true;
  }

  Future<void> _setBookmark(
    String uid,
    String docId,
    Map<String, dynamic>? entry,
  ) async {
    final res = await _request(
      'POST',
      'rpc/set_watch_bookmark',
      data: {'p_uid': uid, 'p_anime_id': docId, 'p_entry': entry},
    );
    if (!_isOk(res)) {
      throw StateError('Supabase bookmark write failed (${res?.statusCode})');
    }
  }

  Future<void> removeSavedAnime(String uid, String docId) async {
    if (docId.isEmpty) return;
    await _setBookmark(uid, docId, null);
    final cached = _savedCache[uid];
    if (cached != null) {
      _emitSaved(uid, cached.where((entry) => entry.id != docId).toList());
    }
  }

  Future<void> _clearCollection(String uid, String collection) async {
    final res = await _request(
      'POST',
      'rpc/clear_watch_collection',
      data: {'p_uid': uid, 'p_collection': collection},
    );
    if (!_isOk(res)) {
      throw StateError('Supabase watch clear failed (${res?.statusCode})');
    }
  }

  Future<void> clearSavedAnime(String uid) async {
    await _clearCollection(uid, 'saved');
    _emitSaved(uid, const <SavedAnimeEntry>[]);
  }

  // ---------------------------------------------------------------------------
  // Watch Progress (`public.watch_progress`)
  // ---------------------------------------------------------------------------

  StreamController<List<WatchProgressEntry>> _progressControllerFor(
    String uid,
  ) => _progressControllers.putIfAbsent(
    uid,
    () => StreamController<List<WatchProgressEntry>>.broadcast(),
  );

  void _emitProgress(String uid, List<WatchProgressEntry> items) {
    _progressGeneration[uid] = Object();
    final sorted = List<WatchProgressEntry>.from(items)
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final bounded = sorted
        .take(maxContinueWatchingItems)
        .toList(growable: false);
    _progressCache[uid] = bounded;
    final ctrl = _progressControllers[uid];
    if (ctrl != null && !ctrl.isClosed) {
      ctrl.add(bounded);
    }
  }

  Future<List<WatchProgressEntry>> refreshContinueWatching(String uid) async {
    final generation = _progressGeneration[uid];
    final list = await _readList(
      uid,
      'watch_progress',
      <String, dynamic>{
        'select':
            'anime_id,title,poster_url,banner_url,episode_number,episode_label,position_seconds,duration_seconds,updated_at,revision',
        'user_id': 'eq.$uid',
        'is_active': 'eq.true',
        'order': 'updated_at.desc',
        'limit': '$maxContinueWatchingItems',
      },
      () => _progressCache[uid],
      _progressControllerFor,
      WatchProgressEntry.fromSupabaseJson,
      (row) => row.animeId.isNotEmpty,
    );
    if (generation != _progressGeneration[uid]) {
      return _progressCache[uid] ?? const [];
    }
    _emitProgress(uid, list);
    return list;
  }

  Stream<List<WatchProgressEntry>> watchContinueWatching(String uid) =>
      _watchList(
        () => _progressCache[uid],
        _progressControllerFor(uid),
        () => refreshContinueWatching(uid),
      );

  Future<({int revision, int generation})> readPlaybackState(
    String uid,
    String docId,
  ) async {
    final response = await _request(
      'POST',
      'rpc/watch_playback_state',
      data: {'p_uid': uid, 'p_anime_id': docId},
    );
    if (!_isOk(response) || response!.data is! Map) {
      throw StateError(
        'Could not read watch playback state (${response?.statusCode})',
      );
    }
    final state = response.data as Map;
    return (
      revision: (state['revision'] as num?)?.toInt() ?? 0,
      generation: (state['history_generation'] as num?)?.toInt() ?? 0,
    );
  }

  Future<int?> saveWatchProgress({
    required String uid,
    required String docId,
    required WatchProgressEntry entry,
    required int expectedRevision,
    required int historyGeneration,
    String? playbackId,
    String? previousPlaybackId,
  }) async {
    if (docId.isEmpty) return null;
    final observed = _progressGeneration[uid];
    final res = await _request(
      'POST',
      'rpc/save_watch_checkpoint',
      data: {
        'p_uid': uid,
        'p_expected_revision': expectedRevision,
        'p_entry': {
          ..._progressRow(entry),
          'anime_id': docId,
          'history_generation': historyGeneration,
          'playback_id': ?playbackId,
          'previous_playback_id': ?previousPlaybackId,
        },
        'p_slim': true,
      },
    );
    if (!_isOk(res)) {
      throw StateError('Supabase watch checkpoint failed (${res?.statusCode})');
    }
    if (res!.data == null) {
      await refreshContinueWatching(uid);
      return null;
    }
    final payload = Map<String, dynamic>.from(res.data as Map);
    final duration = entry.durationSeconds.clamp(1, 86400);
    final episode = entry.episodeNumber.clamp(0, 100000);
    final saved = payload.containsKey('title')
        ? WatchProgressEntry.fromSupabaseJson(payload)
        : WatchProgressEntry(
            animeId: docId,
            title: _clampRequiredText(entry.title, 300, 'Tanpa Judul'),
            posterUrl: sanitizeHttpsUrl(entry.posterUrl),
            bannerUrl: sanitizeHttpsUrl(entry.bannerUrl),
            episodeNumber: episode,
            episodeLabel: _clampRequiredText(
              entry.episodeLabel,
              100,
              episode > 0 ? 'EP $episode' : 'Movie',
            ),
            positionSeconds: entry.positionSeconds.clamp(0, duration),
            durationSeconds: duration,
            updatedAt:
                DateTime.tryParse(payload['updated_at']?.toString() ?? '')
                    ?.toLocal() ??
                entry.updatedAt,
            revision: (payload['revision'] as num?)?.toInt(),
          );
    if (_progressGeneration[uid] != observed) {
      unawaited(
        refreshContinueWatching(uid).then<void>((_) {}, onError: (Object _) {}),
      );
      return saved.revision;
    }
    final current = _progressCache[uid] ?? const <WatchProgressEntry>[];
    if (current.any(
      (row) =>
          row.animeId == docId && (row.revision ?? 0) > (saved.revision ?? 0),
    )) {
      return saved.revision;
    }
    _emitProgress(uid, [
      saved,
      ...current.where((row) => row.animeId != docId),
    ]);
    return saved.revision;
  }

  // ---------------------------------------------------------------------------
  // Watch History (`public.watch_history`)
  // ---------------------------------------------------------------------------

  StreamController<List<WatchHistoryEntry>> _historyControllerFor(String uid) =>
      _historyControllers.putIfAbsent(
        uid,
        () => StreamController<List<WatchHistoryEntry>>.broadcast(),
      );

  void _emitHistory(String uid, List<WatchHistoryEntry> items) {
    final sorted = List<WatchHistoryEntry>.from(items)
      ..sort((a, b) => b.watchedAt.compareTo(a.watchedAt));
    final bounded = sorted.take(maxWatchHistoryItems).toList(growable: false);
    _historyCache[uid] = bounded;
    final ctrl = _historyControllers[uid];
    if (ctrl != null && !ctrl.isClosed) {
      ctrl.add(bounded);
    }
  }

  Future<List<WatchHistoryEntry>> refreshWatchHistory(String uid) async {
    final clearMarker = _historyClearMarkers[uid];
    final list = await _readList(
      uid,
      'watch_history',
      <String, dynamic>{
        'select':
            'entry_id,anime_id,title,poster_url,episode_number,episode_label,watched_minutes,watched_at',
        'user_id': 'eq.$uid',
        'order': 'watched_at.desc',
        'limit': '$maxWatchHistoryItems',
      },
      () => _historyCache[uid],
      _historyControllerFor,
      WatchHistoryEntry.fromSupabaseJson,
      (row) => row.id.isNotEmpty,
    );
    if (_historyClearMarkers[uid] != clearMarker) {
      return _historyCache[uid] ?? const [];
    }
    _emitHistory(uid, list);
    return list;
  }

  Stream<List<WatchHistoryEntry>> watchHistory(String uid) => _watchList(
    () => _historyCache[uid],
    _historyControllerFor(uid),
    () => refreshWatchHistory(uid),
  );

  Future<bool> recordCompletedEpisode({
    required String uid,
    required String docId,
    required String title,
    String? posterUrl,
    required int episodeNumber,
    required String episodeLabel,
    required int watchedMinutes,
    required String operationId,
    required DateTime completedAt,
    required int? progressRevision,
    required int historyGeneration,
  }) async {
    if (docId.isEmpty) return false;
    final clearMarker = _historyClearMarkers[uid];
    final now = completedAt.toUtc();
    final safeEp = episodeNumber.clamp(0, 100000);
    final safeMinutes = watchedMinutes.clamp(0, 1440);
    final rawEntryId = '${docId}_ep_$safeEp';
    final entryId = rawEntryId.length > 200
        ? rawEntryId.substring(0, 200)
        : rawEntryId;

    final entry = WatchHistoryEntry(
      id: entryId,
      animeId: docId,
      title: _clampRequiredText(title, 300, 'Tanpa Judul'),
      posterUrl: sanitizeHttpsUrl(posterUrl),
      episodeNumber: safeEp,
      episodeLabel: _clampRequiredText(
        episodeLabel,
        100,
        safeEp > 0 ? 'Ep $safeEp' : 'Movie',
      ),
      watchedMinutes: safeMinutes,
      watchedAt: now.toLocal(),
    );

    final res = await _request(
      'POST',
      'rpc/complete_watch_episode',
      data: {
        'p_uid': uid,
        'p_operation_id': operationId,
        'p_expected_revision': progressRevision,
        'p_entry': <String, dynamic>{
          'entry_id': entry.id,
          'anime_id': entry.animeId,
          'title': entry.title,
          'poster_url': entry.posterUrl,
          'episode_number': entry.episodeNumber,
          'episode_label': entry.episodeLabel,
          'watched_minutes': entry.watchedMinutes,
          'watched_at': now.toIso8601String(),
          'history_generation': historyGeneration,
        },
      },
    );
    if (!_isOk(res) ||
        res!.data is! Map ||
        (res.data as Map)['applied'] is! bool) {
      throw StateError(
        'Supabase episode completion failed (${res?.statusCode})',
      );
    }
    final result = res.data as Map;
    if (result['applied'] == false) {
      unawaited(
        refreshWatchHistory(uid).then<void>((_) {}, onError: (Object _) {}),
      );
      return false;
    }
    if (_historyClearMarkers[uid] != clearMarker) return true;

    final existing = _historyCache[uid] ?? const <WatchHistoryEntry>[];
    if (!existing.any(
      (row) => row.id == entryId && row.watchedAt.isAfter(entry.watchedAt),
    )) {
      _emitHistory(uid, [entry, ...existing.where((row) => row.id != entryId)]);
    }
    final retired = (result['retired_revision'] as num?)?.toInt();
    final rawStreak = result['streak'];
    final rawMissions = rawStreak is Map ? rawStreak['completed_missions'] : null;
    if (rawMissions is List && rawMissions.isNotEmpty) {
      final bucket = _completionMissions.putIfAbsent(
        uid,
        () => <CompletedMissionNotice>[],
      );
      for (final item in rawMissions) {
        if (item is Map) {
          bucket.add(
            CompletedMissionNotice.fromJson(
              item.map((k, v) => MapEntry(k.toString(), v)),
            ),
          );
        }
      }
      if (bucket.length > 30) {
        bucket.removeRange(0, bucket.length - 30);
      }
    }
    if (retired != null) {
      final progress = _progressCache[uid] ?? const <WatchProgressEntry>[];
      _emitProgress(
        uid,
        progress
            .where((row) => row.animeId != docId || row.revision != retired)
            .toList(),
      );
    }
    return true;
  }

  Future<void> clearWatchHistory(String uid) async {
    await _clearCollection(uid, 'history');
    _historyClearMarkers[uid] = Object();
    _emitProgress(uid, const <WatchProgressEntry>[]);
    _emitHistory(uid, const <WatchHistoryEntry>[]);
  }

  // ---------------------------------------------------------------------------
  // Profile Aggregate Stats (`public.user_stats` RPCs)
  // ---------------------------------------------------------------------------

  StreamController<UserProfileStats?> _statsControllerFor(String uid) =>
      _statsControllers.putIfAbsent(
        uid,
        () => StreamController<UserProfileStats?>.broadcast(),
      );

  Future<UserProfileStats?> readCachedProfileStats(String uid) async {
    final cleanId = uid.trim();
    if (cleanId.isEmpty) return null;
    final cached = _statsCache[cleanId];
    if (cached != null) return cached;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_statsCacheKeyFor(cleanId));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final parsed = UserProfileStats.fromSupabaseJson(
        asStringMap(decoded),
      );
      if (parsed.uid != cleanId) return null;
      _statsCache[cleanId] = parsed;
      return parsed;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCachedProfileStats(UserProfileStats stats) async {
    final cleanId = stats.uid.trim();
    if (cleanId.isEmpty) return;
    _statsCache[cleanId] = stats;
    final ctrl = _statsControllers[cleanId];
    if (ctrl != null && !ctrl.isClosed) {
      ctrl.add(stats);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _statsCacheKeyFor(cleanId),
        jsonEncode(stats.toCacheJson()),
      );
    } catch (_) {}
  }

  Future<UserProfileStats?> fetchProfileStats(String uid) async {
    final cleanId = uid.trim();
    if (cleanId.isEmpty || !isConfigured) return null;
    final res = await _request(
      'POST',
      'rpc/get_my_profile_stats',
      data: {'p_uid': cleanId},
    );
    if (!_isOk(res) || res!.data is! Map) {
      throw StateError('Supabase profile stats read failed (${res?.statusCode})');
    }
    final parsed = UserProfileStats.fromSupabaseJson(
      asStringMap(res.data as Map),
    );
    await _writeCachedProfileStats(parsed);
    return parsed;
  }

  Stream<UserProfileStats?> watchProfileStats(String uid) =>
      Stream<UserProfileStats?>.multi((sink) {
        final mem = _statsCache[uid];
        if (mem != null) sink.add(mem);
        final sub = _statsControllerFor(uid).stream.listen(
          sink.add,
          onError: sink.addError,
        );
        sink.onCancel = sub.cancel;
        unawaited(() async {
          if (mem == null) {
            final disk = await readCachedProfileStats(uid);
            if (disk != null && _statsCache[uid]?.uid == uid) {
              sink.add(disk);
            }
          }
          try {
            await fetchProfileStats(uid);
          } catch (_) {}
        }());
      });

  Future<void> recordWatchedGenres(
    String uid,
    Iterable<String> genres,
  ) async {
    final cleanId = uid.trim();
    if (cleanId.isEmpty || !isConfigured) return;
    final cleanGenres = genres
        .map((g) => g.trim())
        .where((g) => g.isNotEmpty && g.length <= 64)
        .toSet()
        .take(10)
        .toList(growable: false);
    if (cleanGenres.isEmpty) return;
    final res = await _request(
      'POST',
      'rpc/record_watched_genres',
      data: {'p_uid': cleanId, 'p_genres': cleanGenres},
    );
    if (!_isOk(res) || res!.data is! Map) {
      throw StateError(
        'record_watched_genres failed (${res?.statusCode})',
      );
    }
    final data = asStringMap(res.data as Map);
    final rawCounts = data['genre_counts'];
    final counts = <String, int>{};
    if (rawCounts is Map) {
      rawCounts.forEach((k, v) {
        final key = k.toString().trim();
        final val = v is num ? v.toInt() : 0;
        if (key.isNotEmpty && val > 0) counts[key] = val;
      });
    }
    final fav = (data['favorite_genre'] as String?)?.trim();
    final current = _statsCache[cleanId];
    if (current == null) return;
    final hasFav = fav != null && fav.isNotEmpty;
    await _writeCachedProfileStats(
      current.copyWith(
        genreCounts: counts,
        favoriteGenre: hasFav ? fav : null,
        clearFavoriteGenre: !hasFav,
        updatedAt: DateTime.now(),
      ),
    );
  }

  Future<WatchMigrationState?> readMigration(String uid) async {
    final res = await _request(
      'POST',
      'rpc/watch_migration_state',
      data: {'p_uid': uid},
    );
    if (!_isOk(res)) {
      throw StateError('Watch migration is not available (${res?.statusCode})');
    }
    if (res!.data == null) return null;
    if (res.data is! Map) {
      throw StateError('Watch migration returned invalid payload');
    }
    return WatchMigrationState(Map<String, dynamic>.from(res.data as Map));
  }

  Future<WatchMigrationState> claimMigration(
    String uid, {
    required bool wantsImport,
  }) async {
    final res = await _request(
      'POST',
      'rpc/claim_watch_migration',
      data: {'p_uid': uid, 'p_wants_import': wantsImport},
    );
    return _migrationResponse(res);
  }

  WatchMigrationState _migrationResponse(Response<dynamic>? res) {
    if (!_isOk(res) || res!.data is! Map) {
      throw StateError('Watch migration is not available (${res?.statusCode})');
    }
    return WatchMigrationState(Map<String, dynamic>.from(res.data as Map));
  }

  Future<WatchMigrationState> importPage(
    String uid,
    String collection, {
    required String? cursor,
    required String? nextCursor,
    required bool done,
    required List<Object> entries,
  }) async {
    final List<Map<String, dynamic>> rows = switch (collection) {
      'saved' => entries.cast<SavedAnimeEntry>().map(_savedRow).toList(),
      'watch_progress' =>
        entries.cast<WatchProgressEntry>().map(_progressRow).toList(),
      'watch_history' =>
        entries.cast<WatchHistoryEntry>().map(_historyRow).toList(),
      _ => throw ArgumentError.value(collection),
    };
    final res = await _request(
      'POST',
      'rpc/import_watch_page',
      data: {
        'p_uid': uid,
        'p_collection': collection,
        'p_cursor': cursor,
        'p_next_cursor': nextCursor,
        'p_done': done,
        'p_rows': rows,
      },
    );
    return _migrationResponse(res);
  }

  Map<String, dynamic> _savedRow(SavedAnimeEntry entry) => <String, dynamic>{
    'anime_id': entry.id,
    'title': _clampRequiredText(entry.title, 300, 'Tanpa Judul'),
    'poster_url': sanitizeHttpsUrl(entry.posterUrl),
    'type': _clampRequiredText(entry.type, 50, 'TV'),
    'status': _clampRequiredText(entry.status, 50, 'Ongoing'),
    'rating': _clampNullableText(entry.rating, 20),
    'genres': _sanitizeGenres(entry.genres),
    'views': entry.views.clamp(0, 2000000000),
    'current_episode': entry.currentEpisode?.clamp(0, 100000),
    'saved_at': entry.savedAt.toUtc().toIso8601String(),
  };

  Map<String, dynamic> _progressRow(WatchProgressEntry entry) {
    final duration = entry.durationSeconds.clamp(1, 86400);
    final episode = entry.episodeNumber.clamp(0, 100000);
    return <String, dynamic>{
      'anime_id': entry.animeId,
      'title': _clampRequiredText(entry.title, 300, 'Tanpa Judul'),
      'poster_url': sanitizeHttpsUrl(entry.posterUrl),
      'banner_url': sanitizeHttpsUrl(entry.bannerUrl),
      'episode_number': episode,
      'episode_label': _clampRequiredText(
        entry.episodeLabel,
        100,
        episode > 0 ? 'EP $episode' : 'Movie',
      ),
      'position_seconds': entry.positionSeconds.clamp(0, duration),
      'duration_seconds': duration,
      'updated_at': entry.updatedAt.toUtc().toIso8601String(),
    };
  }

  Map<String, dynamic> _historyRow(WatchHistoryEntry entry) {
    final episode = entry.episodeNumber.clamp(0, 100000);
    return <String, dynamic>{
      'entry_id': entry.id,
      'anime_id': entry.animeId,
      'title': _clampRequiredText(entry.title, 300, 'Tanpa Judul'),
      'poster_url': sanitizeHttpsUrl(entry.posterUrl),
      'episode_number': episode,
      'episode_label': _clampRequiredText(
        entry.episodeLabel,
        100,
        episode > 0 ? 'EP $episode' : 'Movie',
      ),
      'watched_minutes': entry.watchedMinutes.clamp(0, 1440),
      'watched_at': entry.watchedAt.toUtc().toIso8601String(),
    };
  }
}
