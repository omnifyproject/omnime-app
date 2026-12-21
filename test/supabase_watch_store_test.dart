import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omnime/core/data/supabase_watch_store.dart';
import 'package:omnime/core/data/user_profile_repository.dart';
import 'package:omnime/core/models/anime_models.dart';
import 'package:omnime/core/models/user_profile_models.dart';

class _MockPostgrestAdapter implements HttpClientAdapter {
  _MockPostgrestAdapter(this.handler);

  final ({int statusCode, Object? body}) Function(RequestOptions options)
      handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final result = handler(options);
    final bytes = result.body == null
        ? Uint8List(0)
        : Uint8List.fromList(utf8.encode(jsonEncode(result.body)));
    return ResponseBody.fromBytes(
      bytes,
      result.statusCode,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('isConfigured rejects empty or cleartext http:// URLs', () {
    expect(
      SupabaseWatchStore(baseUrl: '', anonKey: 'k').isConfigured,
      isFalse,
    );
    expect(
      SupabaseWatchStore(
        baseUrl: 'http://demo.supabase.co',
        anonKey: 'anon-key',
      ).isConfigured,
      isFalse,
    );
    expect(
      SupabaseWatchStore(
        baseUrl: 'https://demo.supabase.co/',
        anonKey: 'anon-key',
      ).isConfigured,
      isTrue,
    );
    expect(SupabaseWatchStore.fromEnvironment(), isNull);
  });

  test('sanitizeHttpsUrl blocks data:image, base64, http://, whitespace, and >512 chars', () {
    expect(
      SupabaseWatchStore.sanitizeHttpsUrl('https://anime.omnifylabs.sbs/proxy/image/abc123'),
      'https://anime.omnifylabs.sbs/proxy/image/abc123',
    );
    expect(
      SupabaseWatchStore.sanitizeHttpsUrl('data:image/png;base64,iVBORw0KGgo='),
      isNull,
    );
    expect(
      SupabaseWatchStore.sanitizeHttpsUrl('http://insecure.example.com/p.jpg'),
      isNull,
    );
    expect(
      SupabaseWatchStore.sanitizeHttpsUrl('https://example.com/has space.jpg'),
      isNull,
    );
    expect(
      SupabaseWatchStore.sanitizeHttpsUrl('https://example.com/${'a' * 520}'),
      isNull,
    );
  });

  test('retries once with forceRefresh=true on HTTP 401 and sends Firebase Bearer JWT', () async {
    var tokenCalls = 0;
    final adapter = _MockPostgrestAdapter((opts) {
      if (opts.headers['Authorization'] == 'Bearer expired-jwt') {
        return (statusCode: 401, body: <String, dynamic>{'message': 'JWT expired'});
      }
      return (
        statusCode: 200,
        body: <Map<String, dynamic>>[
          <String, dynamic>{
            'anime_id': 'frieren',
            'title': 'Sousou no Frieren',
            'poster_url': 'https://anime.omnifylabs.sbs/proxy/image/frieren',
            'type': 'TV',
            'status': 'Completed',
            'rating': '9.1',
            'genres': <String>['Adventure', 'Fantasy'],
            'views': 12000,
            'current_episode': 28,
            'saved_at': '2026-12-21T10:00:00Z',
          },
        ],
      );
    });
    final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
      ..httpClientAdapter = adapter;

    final store = SupabaseWatchStore(
      baseUrl: 'https://demo.supabase.co',
      anonKey: 'sb_publishable_demo',
      dio: dio,
      tokenProvider: ({bool forceRefresh = false}) async {
        tokenCalls++;
        return forceRefresh ? 'fresh-jwt' : 'expired-jwt';
      },
    );

    final items = await store.refreshSavedAnime('uid-1');
    expect(tokenCalls, 2);
    expect(adapter.requests.length, 2);
    expect(adapter.requests[0].headers['apikey'], 'sb_publishable_demo');
    expect(adapter.requests[0].headers['Authorization'], 'Bearer expired-jwt');
    expect(adapter.requests[1].headers['Authorization'], 'Bearer fresh-jwt');
    expect(items, hasLength(1));
    expect(items.first.id, 'frieren');
    expect(items.first.title, 'Sousou no Frieren');
    expect(items.first.genres, <String>['Adventure', 'Fantasy']);
  });

  test('UserProfileRepository routes saved, progress, and history to SupabaseWatchStore and strips data:image URLs', () async {
    final savedRows = <Map<String, dynamic>>[];
    final progressRows = <Map<String, dynamic>>[];
    final historyRows = <Map<String, dynamic>>[];

    final adapter = _MockPostgrestAdapter((opts) {
      final path = opts.uri.path;
      if (path.endsWith('/saved_anime')) {
        if (opts.method == 'GET') {
          return (statusCode: 200, body: savedRows);
        }
        if (opts.method == 'POST') {
          final body = Map<String, dynamic>.from(opts.data as Map);
          savedRows.removeWhere((r) => r['anime_id'] == body['anime_id']);
          savedRows.add(body);
          return (statusCode: 201, body: null);
        }
        if (opts.method == 'DELETE') {
          final animeFilter = opts.queryParameters['anime_id']?.toString();
          if (animeFilter != null && animeFilter.startsWith('eq.')) {
            savedRows.removeWhere((r) => r['anime_id'] == animeFilter.substring(3));
          } else {
            savedRows.clear();
          }
          return (statusCode: 204, body: null);
        }
      }
      if (path.endsWith('/watch_progress')) {
        if (opts.method == 'GET') {
          return (statusCode: 200, body: progressRows);
        }
        if (opts.method == 'POST') {
          final body = Map<String, dynamic>.from(opts.data as Map);
          progressRows.removeWhere((r) => r['anime_id'] == body['anime_id']);
          progressRows.add(body);
          return (statusCode: 201, body: null);
        }
        if (opts.method == 'DELETE') {
          final animeFilter = opts.queryParameters['anime_id']?.toString();
          if (animeFilter != null && animeFilter.startsWith('eq.')) {
            progressRows.removeWhere((r) => r['anime_id'] == animeFilter.substring(3));
          } else {
            progressRows.clear();
          }
          return (statusCode: 204, body: null);
        }
      }
      if (path.endsWith('/watch_history')) {
        if (opts.method == 'GET') {
          return (statusCode: 200, body: historyRows);
        }
        if (opts.method == 'POST') {
          final body = Map<String, dynamic>.from(opts.data as Map);
          historyRows.removeWhere((r) => r['entry_id'] == body['entry_id']);
          historyRows.add(body);
          return (statusCode: 201, body: null);
        }
        if (opts.method == 'DELETE') {
          historyRows.clear();
          return (statusCode: 204, body: null);
        }
      }
      return (statusCode: 404, body: null);
    });

    final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
      ..httpClientAdapter = adapter;
    final store = SupabaseWatchStore(
      baseUrl: 'https://demo.supabase.co',
      anonKey: 'sb_publishable_demo',
      dio: dio,
      tokenProvider: ({bool forceRefresh = false}) async => 'valid-firebase-jwt',
    );
    final repo = UserProfileRepository(supabaseStore: store);
    expect(repo.usesSupabaseWatchStore, isTrue);

    // 1. Toggle saved anime with a forbidden data:image poster -> must be stripped to null
    final added = await repo.toggleSavedAnime(
      'uid-1',
      const AnimeItem(
        id: 'dandadan',
        title: 'Dandadan',
        posterUrl: 'data:image/jpeg;base64,/9j/4AAQSkZJRg==',
        type: 'TV',
        status: 'Ongoing',
        rating: '8.7',
        genres: <String>['Action'],
      ),
    );
    expect(added, isTrue);
    expect(savedRows, hasLength(1));
    expect(savedRows.first['poster_url'], isNull);

    // Toggle again -> removes
    final removed = await repo.toggleSavedAnime(
      'uid-1',
      const AnimeItem(id: 'dandadan', title: 'Dandadan'),
    );
    expect(removed, isFalse);
    expect(savedRows, isEmpty);

    // 2. Save watch progress -> stored in Supabase
    await repo.saveWatchProgress(
      uid: 'uid-1',
      entry: WatchProgressEntry(
        animeId: 'dandadan',
        title: 'Dandadan',
        posterUrl: 'https://anime.omnifylabs.sbs/proxy/image/ddd',
        bannerUrl: 'data:image/png;base64,AAAA',
        episodeNumber: 3,
        episodeLabel: 'EP 3',
        positionSeconds: 420,
        durationSeconds: 1440,
        updatedAt: DateTime.now(),
      ),
    );
    expect(progressRows, hasLength(1));
    expect(progressRows.first['poster_url'], 'https://anime.omnifylabs.sbs/proxy/image/ddd');
    expect(progressRows.first['banner_url'], isNull);
    expect(progressRows.first['position_seconds'], 420);

    // 3. Record completed episode -> writes watch_history & deletes active watch_progress
    await repo.recordCompletedEpisode(
      uid: 'uid-1',
      animeId: 'dandadan',
      title: 'Dandadan',
      posterUrl: 'https://anime.omnifylabs.sbs/proxy/image/ddd',
      episodeNumber: 3,
      episodeLabel: 'Ep 3',
      watchedMinutes: 24,
    );
    expect(historyRows, hasLength(1));
    expect(historyRows.first['entry_id'], 'dandadan_ep_3');
    expect(progressRows, isEmpty);

    // 4. Stream emits current history
    final emitted = await repo.watchHistory('uid-1').first;
    expect(emitted, hasLength(1));
    expect(emitted.first.animeId, 'dandadan');
    expect(emitted.first.episodeNumber, 3);
  });

  test('batch importers use ignore-duplicates and sanitize poster URLs for Firestore migration', () async {
    final postedHeaders = <String>[];
    final postedSaved = <Map<String, dynamic>>[];

    final adapter = _MockPostgrestAdapter((opts) {
      if (opts.method == 'POST' && opts.uri.path.endsWith('/saved_anime')) {
        postedHeaders.add(opts.headers['Prefer']?.toString() ?? '');
        for (final row in (opts.data as List<dynamic>)) {
          postedSaved.add(Map<String, dynamic>.from(row as Map));
        }
        return (statusCode: 201, body: null);
      }
      if (opts.method == 'GET' && opts.uri.path.endsWith('/saved_anime')) {
        return (statusCode: 200, body: postedSaved);
      }
      return (statusCode: 200, body: <dynamic>[]);
    });

    final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
      ..httpClientAdapter = adapter;
    final store = SupabaseWatchStore(
      baseUrl: 'https://demo.supabase.co',
      anonKey: 'sb_publishable_demo',
      dio: dio,
      tokenProvider: ({bool forceRefresh = false}) async => 'valid-jwt',
    );

    await store.importSavedAnime('uid-1', <SavedAnimeEntry>[
      SavedAnimeEntry(
        id: 'legacy-1',
        title: 'Legacy Anime',
        posterUrl: 'https://anime.omnifylabs.sbs/proxy/image/legacy1',
        savedAt: DateTime.utc(2026, 12, 1),
      ),
      SavedAnimeEntry(
        id: 'legacy-2',
        title: 'Bad Image Anime',
        posterUrl: 'data:image/png;base64,AAAA',
        savedAt: DateTime.utc(2026, 12, 2),
      ),
    ]);

    expect(postedHeaders, contains('resolution=ignore-duplicates,return=minimal'));
    expect(postedSaved, hasLength(2));
    expect(postedSaved[0]['poster_url'], 'https://anime.omnifylabs.sbs/proxy/image/legacy1');
    expect(postedSaved[1]['poster_url'], isNull);
  });

  test('batch importers throw on non-2xx so migration flag is never latched on failure', () async {
    final adapter = _MockPostgrestAdapter((_) => (statusCode: 500, body: null));
    final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
      ..httpClientAdapter = adapter;
    final store = SupabaseWatchStore(
      baseUrl: 'https://demo.supabase.co',
      anonKey: 'sb_publishable_demo',
      dio: dio,
      tokenProvider: ({bool forceRefresh = false}) async => 'valid-jwt',
    );

    await expectLater(
      store.importSavedAnime('uid-1', <SavedAnimeEntry>[
        SavedAnimeEntry(
          id: 'legacy-1',
          title: 'Legacy Anime',
          savedAt: DateTime.utc(2026, 12, 1),
        ),
      ]),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      store.importWatchProgress('uid-1', <WatchProgressEntry>[
        WatchProgressEntry(
          animeId: 'legacy-1',
          title: 'Legacy Anime',
          episodeNumber: 1,
          episodeLabel: 'EP 1',
          positionSeconds: 120,
          durationSeconds: 1440,
          updatedAt: DateTime.utc(2026, 12, 1),
        ),
      ]),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      store.importWatchHistory('uid-1', <WatchHistoryEntry>[
        WatchHistoryEntry(
          id: 'legacy-1_ep_1',
          animeId: 'legacy-1',
          title: 'Legacy Anime',
          episodeNumber: 1,
          episodeLabel: 'Ep 1',
          watchedMinutes: 24,
          watchedAt: DateTime.utc(2026, 12, 1),
        ),
      ]),
      throwsA(isA<StateError>()),
    );
  });
}
