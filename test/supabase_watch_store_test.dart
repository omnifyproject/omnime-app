import 'dart:async';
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
  test(
    'SUP-09 a failed Supabase read emits an error, then a successful empty list',
    () async {
      for (final table in ['saved_anime', 'watch_progress', 'watch_history']) {
        var online = false;
        final adapter = _MockPostgrestAdapter(
          (request) => (
            statusCode: online ? 200 : 503,
            body: online ? <Object>[] : {'error': 'upstream unavailable'},
          ),
        );
        final store = SupabaseWatchStore(
          baseUrl: 'https://fixture.example.org',
          anonKey: 'fixture-key',
          dio: Dio(BaseOptions(validateStatus: (_) => true))
            ..httpClientAdapter = adapter,
          tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
        );
        final (
          Stream<List<Object>> stream,
          Future<List<Object>> Function() refresh,
        ) = switch (table) {
          'saved_anime' => (
            store.watchSavedAnime('viewer'),
            () => store.refreshSavedAnime('viewer'),
          ),
          'watch_progress' => (
            store.watchContinueWatching('viewer'),
            () => store.refreshContinueWatching('viewer'),
          ),
          _ => (
            store.watchHistory('viewer'),
            () => store.refreshWatchHistory('viewer'),
          ),
        };
        final first = Completer<Object>();
        final changes = <Object>[];
        void record(Object event) {
          changes.add(event);
          if (!first.isCompleted) first.complete(event);
        }

        final sub = stream.listen(record, onError: record);
        try {
          expect(
            await first.future.timeout(const Duration(seconds: 2)),
            isA<Exception>(),
            reason: table,
          );
          online = true;
          expect(await refresh(), isEmpty);
          await Future<void>.delayed(Duration.zero);
          expect(changes, [isA<Exception>(), isEmpty], reason: table);
        } finally {
          await sub.cancel();
        }
      }
    },
  );

  test(
    'SUP-09 a timeout preserves the last bookmark list for the same account',
    () async {
      var timedOut = false;
      final requests = _MockPostgrestAdapter((request) {
        if (timedOut) {
          throw DioException(
            requestOptions: request,
            type: DioExceptionType.receiveTimeout,
          );
        }
        return (
          statusCode: 200,
          body: [
            {'anime_id': 'saved-title'},
          ],
        );
      });
      final store = SupabaseWatchStore(
        baseUrl: 'https://fixture.example.org',
        anonKey: 'fixture-key',
        dio: Dio()..httpClientAdapter = requests,
        tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
      );
      expect(
        (await store.refreshSavedAnime('viewer')).single.id,
        'saved-title',
      );
      timedOut = true;
      await expectLater(
        store.refreshSavedAnime('viewer'),
        throwsA(
          isA<WatchSyncException<SavedAnimeEntry>>()
              .having((error) => error.uid, 'account', 'viewer')
              .having(
                (error) => error.cached?.single.id,
                'cached title',
                'saved-title',
              ),
        ),
      );
    },
  );

  test('isConfigured rejects empty or cleartext http:// URLs', () {
    expect(SupabaseWatchStore(baseUrl: '', anonKey: 'k').isConfigured, isFalse);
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

  test(
    'sanitizeHttpsUrl blocks data:image, base64, http://, whitespace, and >512 chars',
    () {
      expect(
        SupabaseWatchStore.sanitizeHttpsUrl(
          'https://anime.omnifylabs.sbs/proxy/image/abc123',
        ),
        'https://anime.omnifylabs.sbs/proxy/image/abc123',
      );
      expect(
        SupabaseWatchStore.sanitizeHttpsUrl(
          'data:image/png;base64,iVBORw0KGgo=',
        ),
        isNull,
      );
      expect(
        SupabaseWatchStore.sanitizeHttpsUrl(
          'http://insecure.example.com/p.jpg',
        ),
        isNull,
      );
      expect(
        SupabaseWatchStore.sanitizeHttpsUrl(
          'https://example.com/has space.jpg',
        ),
        isNull,
      );
      expect(
        SupabaseWatchStore.sanitizeHttpsUrl('https://example.com/${'a' * 520}'),
        isNull,
      );
    },
  );

  test(
    'retries once with forceRefresh=true on HTTP 401 and sends Firebase Bearer JWT',
    () async {
      var tokenCalls = 0;
      final adapter = _MockPostgrestAdapter((opts) {
        if (opts.headers['Authorization'] == 'Bearer expired-jwt') {
          return (
            statusCode: 401,
            body: <String, dynamic>{'message': 'JWT expired'},
          );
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
      expect(
        adapter.requests[0].headers['Authorization'],
        'Bearer expired-jwt',
      );
      expect(adapter.requests[1].headers['Authorization'], 'Bearer fresh-jwt');
      expect(items, hasLength(1));
      expect(items.first.id, 'frieren');
      expect(items.first.title, 'Sousou no Frieren');
      expect(items.first.genres, <String>['Adventure', 'Fantasy']);
    },
  );

  test(
    'UserProfileRepository routes saved, progress, and history to SupabaseWatchStore and strips data:image URLs',
    () async {
      final savedRows = <Map<String, dynamic>>[];
      final progressRows = <Map<String, dynamic>>[];
      final historyRows = <Map<String, dynamic>>[];

      final adapter = _MockPostgrestAdapter((opts) {
        final path = opts.uri.path;
        if (path.endsWith('/rpc/watch_migration_state')) {
          return (
            statusCode: 200,
            body: {'status': 'ready', 'cursors': {}, 'finished': []},
          );
        }
        if (path.endsWith('/rpc/watch_playback_state')) {
          return (
            statusCode: 200,
            body: {'revision': 0, 'history_generation': 0},
          );
        }
        if (path.endsWith('/rpc/save_watch_checkpoint')) {
          final payload = opts.data as Map;
          final row = <String, dynamic>{
            ...Map<String, dynamic>.from(payload['p_entry'] as Map),
            'revision': 1,
            'updated_at': DateTime.now().toIso8601String(),
            'is_active': true,
          };
          progressRows.add(row);
          return (statusCode: 200, body: row);
        }
        if (path.endsWith('/rpc/complete_watch_episode')) {
          final payload = opts.data as Map;
          final row = Map<String, dynamic>.from(payload['p_entry'] as Map);
          historyRows.add(row);
          final revision = payload['p_expected_revision'];
          progressRows.removeWhere(
            (p) =>
                p['anime_id'] == row['anime_id'] &&
                p['episode_number'] == row['episode_number'] &&
                p['revision'] == revision,
          );
          return (
            statusCode: 200,
            body: {'applied': true, 'retired_revision': revision},
          );
        }
        if (path.endsWith('/rpc/set_watch_bookmark')) {
          final args = opts.data as Map;
          final id = args['p_anime_id'];
          savedRows.removeWhere((row) => row['anime_id'] == id);
          if (args['p_entry'] case final Map row) {
            savedRows.add({...Map<String, dynamic>.from(row), 'anime_id': id});
          }
          return (statusCode: 204, body: null);
        }
        if (path.endsWith('/saved_anime') && opts.method == 'GET') {
          final id = opts.queryParameters['anime_id'];
          return (
            statusCode: 200,
            body: savedRows
                .where((row) => id == null || id == 'eq.${row['anime_id']}')
                .toList(),
          );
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
              progressRows.removeWhere(
                (r) => r['anime_id'] == animeFilter.substring(3),
              );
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
        tokenProvider: ({bool forceRefresh = false}) async =>
            'valid-firebase-jwt',
      );
      final repo = UserProfileRepository(supabaseStore: store);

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

      final playback = repo.startWatchPlayback(
        uid: 'uid-1',
        animeId: 'dandadan',
        episode: 3,
      );
      // 2. Save watch progress -> stored in Supabase
      await repo.saveWatchProgress(
        playback: playback,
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
      expect(
        progressRows.first['poster_url'],
        'https://anime.omnifylabs.sbs/proxy/image/ddd',
      );
      expect(progressRows.first['banner_url'], isNull);
      expect(progressRows.first['position_seconds'], 420);

      // 3. Record completed episode -> writes watch_history & deletes active watch_progress
      await repo.recordCompletedEpisode(
        playback: playback,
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
    },
  );

  test(
    'checkpoint never adopts a newer revision from a lookup or display refresh',
    () async {
      final adapter = _MockPostgrestAdapter((request) {
        if (request.path.endsWith('/watch_migration_state')) {
          return (
            statusCode: 200,
            body: {'status': 'ready', 'cursors': {}, 'finished': []},
          );
        }
        if (request.method == 'GET') {
          return (
            statusCode: 200,
            body: [
              {
                'anime_id': 'show',
                'episode_number': 2,
                'position_seconds': 420,
                'revision': 12,
              },
            ],
          );
        }
        return (statusCode: 200, body: null);
      });
      final store = SupabaseWatchStore(
        baseUrl: 'https://test.invalid',
        anonKey: 'fixture-key',
        dio: Dio()..httpClientAdapter = adapter,
        tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
      );
      final repo = UserProfileRepository(supabaseStore: store);
      await repo.saveWatchProgress(
        uid: 'viewer',
        entry: WatchProgressEntry(
          animeId: 'show',
          title: 'Show',
          episodeNumber: 1,
          episodeLabel: 'EP 1',
          positionSeconds: 180,
          durationSeconds: 1200,
          updatedAt: DateTime.utc(2026),
          revision: 11,
        ),
      );
      final checkpoint = adapter.requests.singleWhere(
        (request) => request.path.endsWith('/save_watch_checkpoint'),
      );
      expect((checkpoint.data as Map)['p_expected_revision'], 11);
    },
  );

  test(
    'migration sends every entry in a page, carries its cursor, and strips data images',
    () async {
      final adapter = _MockPostgrestAdapter((opts) {
        expect(opts.uri.path, '/rest/v1/rpc/import_watch_page');
        final page = opts.data as Map;
        expect(page['p_cursor'], 'doc-100');
        expect(page['p_next_cursor'], 'doc-160');
        expect(page['p_done'], isTrue);
        final rows = page['p_rows'] as List;
        expect(rows, hasLength(60));
        expect((rows.last as Map)['position_seconds'], 120);
        expect((rows.last as Map)['poster_url'], isNull);
        return (
          statusCode: 200,
          body: {
            'status': 'importing',
            'cursors': {'watch_progress': 'doc-160'},
            'finished': ['watch_progress'],
          },
        );
      });
      final store = SupabaseWatchStore(
        baseUrl: 'https://demo.supabase.co',
        anonKey: 'sb_publishable_demo',
        dio: Dio()..httpClientAdapter = adapter,
        tokenProvider: ({forceRefresh = false}) async => 'fixture-token',
      );
      final state = await store.importPage(
        'uid-1',
        'watch_progress',
        cursor: 'doc-100',
        nextCursor: 'doc-160',
        done: true,
        entries: [
          for (var i = 101; i <= 160; i++)
            WatchProgressEntry(
              animeId: 'doc-$i',
              title: 'Show',
              episodeNumber: 1,
              episodeLabel: 'EP 1',
              positionSeconds: 120,
              durationSeconds: 240,
              posterUrl: 'data:image/png;base64,AAAA',
              updatedAt: DateTime(2026),
            ),
        ],
      );
      expect(state.finished, {'watch_progress'});
      expect(state.cursors['watch_progress'], 'doc-160');
    },
  );

  test(
    'migration page failure is surfaced instead of recording progress locally',
    () async {
      final adapter = _MockPostgrestAdapter(
        (_) => (statusCode: 503, body: null),
      );
      final store = SupabaseWatchStore(
        baseUrl: 'https://demo.supabase.co',
        anonKey: 'sb_publishable_demo',
        dio: Dio(BaseOptions(validateStatus: (_) => true))
          ..httpClientAdapter = adapter,
        tokenProvider: ({forceRefresh = false}) async => 'fixture-token',
      );
      await expectLater(
        store.importPage(
          'uid-1',
          'watch_history',
          cursor: null,
          nextCursor: null,
          done: true,
          entries: [],
        ),
        throwsStateError,
      );
      expect(adapter.requests, hasLength(1));
    },
  );
}
