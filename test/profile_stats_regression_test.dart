import 'dart:async';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/core/auth/auth_service.dart';
import 'package:omnime/core/data/firestore_watch_archive.dart';
import 'package:omnime/core/data/streak_repository.dart';
import 'package:omnime/core/security/network_security_guard.dart';
import 'package:omnime/core/data/supabase_watch_store.dart';
import 'package:omnime/core/data/user_profile_repository.dart';
import 'package:omnime/core/models/user_profile_models.dart';
import 'package:omnime/features/profile/profile_view.dart';
import 'package:omnime/features/profile/providers/profile_providers.dart';
import 'package:omnime/features/profile/services/watch_stats_service.dart';
import 'package:omnime/features/profile/widgets/profile_refresh.dart';
import 'package:omnime/features/streak/models/mission_models.dart';
import 'package:omnime/features/streak/models/streak_models.dart';
import 'package:omnime/features/streak/providers/streak_providers.dart';
import 'package:omnime/features/streak/widgets/streak_flame.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Account extends Fake implements User {
  _Account(this.uid);
  @override
  final String uid;
  @override
  Future<void> reload() async {}
  @override
  String? get email => null;
  @override
  String? get displayName => null;
  @override
  String? get photoURL => null;
}

class _ProfileRepository extends UserProfileRepository {
  @override
  Stream<UserProfileStats?> watchUserStats(String uid) => uid == 'first'
      ? Stream.value(
          const UserProfileStats(
            uid: 'first',
            displayName: '',
            email: '',
            favoriteGenre: 'Comedy',
          ),
        )
      : const Stream.empty();

  @override
  Stream<List<WatchHistoryEntry>> watchHistory(String uid) =>
      uid == 'first' ? Stream.value([episode(0, 1, 0)]) : const Stream.empty();
}

WatchHistoryEntry episode(int series, int number, int time) {
  return WatchHistoryEntry(
    id: 'series_${series}_ep_$number',
    animeId: 'series_$series',
    title: 'Series $series',
    episodeNumber: number,
    episodeLabel: 'EP $number',
    watchedMinutes: 1,
    watchedAt: DateTime.fromMillisecondsSinceEpoch(time),
  );
}

void main() {
  setUp(() {
    StreakFlame.disableAmbientLoopForTesting = true;
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => StreakFlame.disableAmbientLoopForTesting = false);

  test(
    'without legacy flag, first access claims ready with zero Firestore calls',
    () async {
      var firestoreCalls = 0;
      Map<String, dynamic>? claimPayload;
      final sbDio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (req, handler) {
              final tail = req.uri.pathSegments.last;
              if (tail == 'watch_migration_state') {
                handler.resolve(
                  Response<dynamic>(requestOptions: req, statusCode: 200, data: null),
                );
                return;
              }
              if (tail == 'claim_watch_migration') {
                claimPayload = Map<String, dynamic>.from(req.data as Map);
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: req,
                    statusCode: 200,
                    data: {'status': 'ready', 'cursors': {}, 'finished': []},
                  ),
                );
                return;
              }
              handler.resolve(
                Response<dynamic>(requestOptions: req, statusCode: 200, data: []),
              );
            },
          ),
        );
      final fsDio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (req, handler) {
              firestoreCalls++;
              handler.resolve(
                Response<dynamic>(requestOptions: req, statusCode: 404),
              );
            },
          ),
        );
      final repo = UserProfileRepository(
        enableLegacyFirestoreMigration: false,
        watchArchive: FirestoreWatchArchive(
          projectId: 'dev-no-firestore',
          tokenFor: (_) async => 'fixture-token',
          dio: fsDio,
        ),
        supabaseStore: SupabaseWatchStore(
          baseUrl: 'https://fixture.example.org',
          anonKey: 'fixture-key',
          dio: sbDio,
          tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
        ),
      );

      final rows = await repo.watchSavedAnime('new-dev-uid').first;
      expect(rows, isEmpty);
      expect(firestoreCalls, 0);
      expect(claimPayload, {'p_uid': 'new-dev-uid', 'p_wants_import': false});
    },
  );

  test(
    'with legacy flag, Firestore 404 throws instead of latching ready',
    () async {
      Map<String, dynamic>? claimPayload;
      final sbDio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (req, handler) {
              final tail = req.uri.pathSegments.last;
              if (tail == 'watch_migration_state') {
                handler.resolve(
                  Response<dynamic>(requestOptions: req, statusCode: 200, data: null),
                );
                return;
              }
              if (tail == 'claim_watch_migration') {
                claimPayload = Map<String, dynamic>.from(req.data as Map);
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: req,
                    statusCode: 200,
                    data: {'status': 'ready', 'cursors': {}, 'finished': []},
                  ),
                );
                return;
              }
              handler.resolve(
                Response<dynamic>(requestOptions: req, statusCode: 200, data: []),
              );
            },
          ),
        );
      final fsDio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (req, handler) {
              handler.resolve(
                Response<dynamic>(requestOptions: req, statusCode: 404),
              );
            },
          ),
        );
      final repo = UserProfileRepository(
        enableLegacyFirestoreMigration: true,
        watchArchive: FirestoreWatchArchive(
          projectId: 'legacy-proj',
          tokenFor: (_) async => 'fixture-token',
          dio: fsDio,
        ),
        supabaseStore: SupabaseWatchStore(
          baseUrl: 'https://fixture.example.org',
          anonKey: 'fixture-key',
          dio: sbDio,
          tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
        ),
      );

      await expectLater(repo.watchHistory('empty-uid').first, throwsA(isA<StateError>()));
      expect(claimPayload, isNull);
    },
  );

  test(
    'with legacy flag, REST migrates saved rows and mapValue genreCounts once',
    () async {
      const uid = 'legacy-uid';
      final finished = <String>[];
      final imported = <Object?>[];
      List<dynamic>? seededGenres;
      Map<String, dynamic>? claimPayload;
      final sbDio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (req, handler) {
              final tail = req.uri.pathSegments.last;
              switch (tail) {
                case 'watch_migration_state':
                  handler.resolve(
                    Response<dynamic>(
                      requestOptions: req,
                      statusCode: 200,
                      data: null,
                    ),
                  );
                case 'claim_watch_migration':
                  claimPayload = Map<String, dynamic>.from(req.data as Map);
                  handler.resolve(
                    Response<dynamic>(
                      requestOptions: req,
                      statusCode: 200,
                      data: {
                        'status': 'importing',
                        'cursors': <String, String?>{},
                        'finished': <String>[],
                      },
                    ),
                  );
                case 'import_watch_page':
                  final page = req.data as Map;
                  imported.addAll(page['p_rows'] as List);
                  finished.add(page['p_collection'] as String);
                  handler.resolve(
                    Response<dynamic>(
                      requestOptions: req,
                      statusCode: 200,
                      data: {
                        'status': finished.length == 3 ? 'ready' : 'importing',
                        'cursors': <String, String?>{},
                        'finished': finished.toList(),
                      },
                    ),
                  );
                case 'record_watched_genres':
                  seededGenres = (req.data as Map)['p_genres'] as List<dynamic>;
                  handler.resolve(
                    Response<dynamic>(
                      requestOptions: req,
                      statusCode: 200,
                      data: {
                        'favorite_genre': 'Action',
                        'genre_counts': {'Action': 1, 'Drama': 1},
                      },
                    ),
                  );
                default:
                  handler.resolve(
                    Response<dynamic>(
                      requestOptions: req,
                      statusCode: 200,
                      data: [],
                    ),
                  );
              }
            },
          ),
        );
      final fsDio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (req, handler) {
              expect(req.uri.host, 'firestore.googleapis.com');
              expect(req.headers['Authorization'], 'Bearer fixture-token');
              if (req.method == 'GET') {
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: req,
                    statusCode: 200,
                    data: {
                      'fields': {
                        'genreCounts': {
                          'mapValue': {
                            'fields': {
                              'Drama': {'integerValue': '2'},
                              'Action': {'integerValue': '7'},
                            },
                          },
                        },
                      },
                    },
                  ),
                );
                return;
              }
              final query = (req.data as Map)['structuredQuery'] as Map;
              final collection = (query['from'] as List).single['collectionId'];
              handler.resolve(
                Response<List<dynamic>>(
                  requestOptions: req,
                  statusCode: 200,
                  data: [
                    if (collection == 'saved')
                      {
                        'document': {
                          'name':
                              'projects/demo-archive/databases/(default)/documents/users/$uid/saved/server-bookmark',
                          'fields': {
                            'title': {'stringValue': 'Saved Title'},
                            'savedAt': {
                              'timestampValue': '2026-05-01T12:00:00Z',
                            },
                          },
                        },
                      },
                    {'readTime': '2026-05-02T12:00:00Z'},
                  ],
                ),
              );
            },
          ),
        );
      final repo = UserProfileRepository(
        enableLegacyFirestoreMigration: true,
        supabaseStore: SupabaseWatchStore(
          baseUrl: 'https://test.invalid',
          anonKey: 'fixture-key',
          tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
          dio: sbDio,
        ),
        watchArchive: FirestoreWatchArchive(
          projectId: 'demo-archive',
          tokenFor: (account) async {
            expect(account, uid);
            return 'fixture-token';
          },
          dio: fsDio,
        ),
      );

      await repo.watchHistory(uid).first;
      expect(claimPayload, {'p_uid': uid, 'p_wants_import': true});
      expect(imported, contains(containsPair('anime_id', 'server-bookmark')));
      expect(seededGenres, ['Action', 'Drama']);
    },
  );

  test(
    'saveWatchProgress sends p_slim=true and rebuilds cached entry locally',
    () async {
      Map<String, dynamic>? sentPayload;
      final sbDio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (req, handler) {
              final tail = req.uri.pathSegments.last;
              if (tail == 'watch_migration_state') {
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: req,
                    statusCode: 200,
                    data: {'status': 'ready', 'cursors': {}, 'finished': []},
                  ),
                );
                return;
              }
              if (tail == 'save_watch_checkpoint') {
                sentPayload = Map<String, dynamic>.from(req.data as Map);
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: req,
                    statusCode: 200,
                    data: {
                      'revision': 42,
                      'updated_at': '2027-01-01T16:15:00Z',
                      'playback_id': 'pb_1',
                    },
                  ),
                );
                return;
              }
              handler.resolve(
                Response<dynamic>(requestOptions: req, statusCode: 200, data: []),
              );
            },
          ),
        );
      final store = SupabaseWatchStore(
        baseUrl: 'https://fixture.example.org',
        anonKey: 'fixture-key',
        dio: sbDio,
        tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
      );
      final rev = await store.saveWatchProgress(
        uid: 'u1',
        docId: 'show-1',
        entry: WatchProgressEntry(
          animeId: 'show-1',
          title: 'Show One',
          episodeNumber: 3,
          episodeLabel: 'EP 3',
          positionSeconds: 240,
          durationSeconds: 1440,
          updatedAt: DateTime.utc(2027, 1, 1, 16, 14),
        ),
        expectedRevision: 0,
        historyGeneration: 0,
      );
      expect(sentPayload?['p_slim'], isTrue);
      expect(rev, 42);
      final cached = await store.watchContinueWatching('u1').first;
      expect(cached.single.title, 'Show One');
      expect(cached.single.positionSeconds, 240);
      expect(cached.single.revision, 42);
    },
  );

  test('profile stats RPC parses and caches per account', () async {
    final sbDio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (req, handler) {
            expect(req.uri.pathSegments.last, 'get_my_profile_stats');
            handler.resolve(
              Response<dynamic>(
                requestOptions: req,
                statusCode: 200,
                data: {
                  'uid': 'u1',
                  'total_watch_minutes': 125,
                  'watched_count': 6,
                  'favorite_genre': 'Action',
                  'genre_counts': {'Action': 4, 'Drama': 1},
                  'updated_at': '2027-01-01T16:00:00Z',
                },
              ),
            );
          },
        ),
      );
    final store = SupabaseWatchStore(
      baseUrl: 'https://fixture.example.org',
      anonKey: 'fixture-key',
      dio: sbDio,
      tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
    );
    final fetched = await store.fetchProfileStats('u1');
    expect(fetched?.totalWatchMinutes, 125);
    expect(fetched?.watchedCount, 6);
    expect(fetched?.favoriteGenre, 'Action');
    expect(fetched?.genreCounts, {'Action': 4, 'Drama': 1});
    final cached = await store.readCachedProfileStats('u1');
    expect(cached?.watchedCount, 6);
  });

  test('unconfigured Supabase repo returns empty watch streams safely', () async {
    final repo = UserProfileRepository(
      supabaseStore: SupabaseWatchStore(baseUrl: '', anonKey: ''),
    );
    expect(repo.isReady, isFalse);
    expect(await repo.watchSavedAnime('u1').first, isEmpty);
    expect(await repo.watchContinueWatching('u1').first, isEmpty);
    expect(await repo.watchHistory('u1').first, isEmpty);
    expect(await repo.watchUserStats('u1').first, isNull);
  });

  testWidgets('SUP-08 pulling Profile refreshes all three Supabase lists', (
    tester,
  ) async {
    const tables = ['saved_anime', 'watch_progress', 'watch_history'];
    final reads = <String, int>{};
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            final tail = request.uri.pathSegments.last;
            if (tail == 'watch_migration_state') {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: request,
                  statusCode: 200,
                  data: {'status': 'ready', 'cursors': {}, 'finished': []},
                ),
              );
              return;
            }
            if (tail == 'get_my_profile_stats') {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: request,
                  statusCode: 200,
                  data: {
                    'uid': 'viewer',
                    'total_watch_minutes': 0,
                    'watched_count': 0,
                    'genre_counts': {},
                    'favorite_genre': null,
                  },
                ),
              );
              return;
            }
            expect(tables, contains(tail));
            expect(request.queryParameters['user_id'], 'eq.viewer');
            reads.update(tail, (previous) => previous + 1, ifAbsent: () => 1);
            handler.resolve(
              Response<dynamic>(
                requestOptions: request,
                statusCode: 200,
                data: [],
              ),
            );
          },
        ),
      );
    final repo = UserProfileRepository(
      supabaseStore: SupabaseWatchStore(
        baseUrl: 'https://fixture.example.org',
        anonKey: 'fixture-key',
        dio: dio,
        tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
      ),
    );
    NetworkSecurityService.setTestOverride(NetworkSecurityStatus.safe);
    addTearDown(() => NetworkSecurityService.setTestOverride(null));
    final user = _Account('viewer');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileUserProvider.overrideWithValue(user),
          userProfileRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          home: Scaffold(body: ProfileView(onRequestLogout: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(reads, {for (final table in tables) table: 1});
    final scroll = find.byType(CustomScrollView).first;
    final streak = find.text('6 hari beruntun');
    final initial = tester.getTopLeft(streak).dy;
    final gesture = await tester.startGesture(tester.getCenter(scroll));
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 200));
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.getTopLeft(streak).dy, greaterThan(initial));
    expect(
      tester.getBottomLeft(find.byType(FlexibleSpaceBar)).dy,
      closeTo(tester.getTopLeft(streak).dy - 16, 8),
    );
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 150));
    expect(streak, findsOneWidget);
    await tester.pumpAndSettle();
    expect(reads, {for (final table in tables) table: 2});
  });

  testWidgets(
    'private profile keeps its banner, controls and filters on a small screen',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var logout = false;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ProfileView(onRequestLogout: () => logout = true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(FlexibleSpaceBar), findsOneWidget);
      expect(find.byTooltip('Pengaturan'), findsOneWidget);
      expect(find.text('Akun Google'), findsOneWidget);
      expect(find.text('Belum ada'), findsOneWidget);
      final completed = tester.getTopLeft(find.text('Ep Selesai'));
      final genre = tester.getTopLeft(find.text('Genre Favorit'));
      expect(completed.dy, closeTo(genre.dy, 1));
      expect(completed.dx, lessThan(genre.dx));
      await tester.tap(find.text('Keluar'));
      expect(logout, isTrue);
      await tester.scrollUntilVisible(find.text('Riwayat'), 150);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Pengaturan').hitTestable(), findsNothing);
      await tester.tap(find.text('Riwayat'));
      await tester.pumpAndSettle();
      expect(find.text('Riwayat Tontonan'), findsOneWidget);
      expect(find.text('Daftar Tersimpan'), findsNothing);
      await tester.tap(find.text('Tersimpan (0)'));
      await tester.pumpAndSettle();
      expect(find.text('Daftar Tersimpan'), findsOneWidget);
      expect(find.text('Riwayat Tontonan'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('late completion preserves only active next-episode resumes', (
    tester,
  ) async {
    final history = StreamController<List<WatchHistoryEntry>>();
    addTearDown(history.close);
    final progress = [
      for (final (series, position) in [(0, 60), (1, 60), (2, 85), (3, 0)])
        WatchProgressEntry(
          animeId: 'series_$series',
          title: 'Series $series',
          episodeNumber: 2,
          episodeLabel: 'EP 2',
          positionSeconds: position,
          durationSeconds: 100,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(10),
        ),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          watchHistoryProvider.overrideWith((ref) => history.stream),
          continueWatchingProvider.overrideWith(
            (ref) => Stream.value(progress),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(body: ProfileView(onRequestLogout: () {})),
        ),
      ),
    );
    history.add([]);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Series 0 · Episode 2'), 200);
    await tester.pumpAndSettle();
    expect(find.text('Series 0 · Episode 2'), findsOneWidget);
    history.add([
      episode(0, 1, 14),
      episode(1, 2, 13),
      episode(2, 1, 12),
      episode(3, 1, 11),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Series 0 · Episode 2'), findsOneWidget);
    expect(find.textContaining('Lanjut di 1:00'), findsOneWidget);
    expect(find.text('Series 0 · EP 1'), findsNothing);
    expect(find.text('Series 1 · EP 2'), findsOneWidget);
    expect(find.text('Series 2 · EP 1'), findsOneWidget);
    expect(find.text('Series 3 · EP 1'), findsOneWidget);
  });

  testWidgets('episode total is independent of distinct title pages', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final history = [
      for (var n = 25; n > 0; n--) episode(0, n, n + 25),
      for (var n = 1; n <= 25; n++) episode(n, 1, 26 - n),
      episode(0, 1, 26),
    ];
    final progress = WatchProgressEntry(
      animeId: 'variant',
      title: 'The Series 0 (CN)',
      episodeNumber: 26,
      episodeLabel: 'EP 26',
      positionSeconds: 10,
      durationSeconds: 1200,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(51),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          watchHistoryProvider.overrideWith((ref) => Stream.value(history)),
          continueWatchingProvider.overrideWith(
            (ref) => Stream.value([progress]),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(body: ProfileView(onRequestLogout: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ep Selesai'), findsOneWidget);
    expect(find.text('50'), findsNWidgets(2));
    await tester.scrollUntilVisible(
      find.text('The Series 0 (CN) · Episode 26'),
      200,
    );
    await tester.pumpAndSettle();
    expect(find.text('The Series 0 (CN) · Episode 26'), findsOneWidget);
    expect(find.text('Series 0 · EP 25'), findsNothing);
    expect(find.text('Series 3 · EP 1'), findsOneWidget);
    expect(find.text('Series 4 · EP 1'), findsNothing);

    final all = find.text('Lihat semua riwayat (26)');
    await tester.ensureVisible(all);
    await tester.pumpAndSettle();
    await tester.tap(all);
    await tester.pumpAndSettle();
    expect(find.text('Series 24 · EP 1'), findsOneWidget);
    final oldest = find.text('Series 25 · EP 1');
    expect(oldest, findsNothing);
    await tester.scrollUntilVisible(oldest, 400);
    await tester.pumpAndSettle();
    expect(oldest, findsOneWidget);
  });

  test('server genres outrank any local tally', () {
    String favorite(Map<String, int> counts, String? favorite) {
      return WatchStatsService.computeFavoriteGenre(
        firestoreGenreCounts: counts,
        firestoreFavoriteGenre: favorite,
        localGenreCounts: const {'Drama': 100},
        savedItems: const [],
        historyItems: const [],
        continueItems: const [],
      );
    }

    expect(favorite({'Action': 2, 'Fantasy': 1}, null), 'Action');
    expect(favorite({}, 'Comedy'), 'Comedy');
    expect(favorite({}, null), 'Drama');
  });

  testWidgets('switching accounts hides old data before new streams emit', (
    tester,
  ) async {
    final auth = StreamController<User?>();
    addTearDown(auth.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateProvider.overrideWith((ref) => auth.stream),
          userProfileRepositoryProvider.overrideWithValue(_ProfileRepository()),
        ],
        child: MaterialApp(
          home: Scaffold(body: ProfileView(onRequestLogout: () {})),
        ),
      ),
    );
    auth.add(_Account('first'));
    await tester.pumpAndSettle();
    expect(find.text('Comedy'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Series 0 · EP 1'), 200);
    await tester.pumpAndSettle();
    expect(find.text('Series 0 · EP 1'), findsOneWidget);
    auth.add(_Account('second'));
    await tester.pumpAndSettle();
    expect(find.text('Comedy'), findsNothing);
    expect(find.text('Series 0 · EP 1'), findsNothing);
    await WatchStatsService.recordWatchedGenres('late', [
      'Drama',
    ], uid: 'first');
    await tester.pumpAndSettle();
    expect(find.text('Drama'), findsNothing);
    await WatchStatsService.recordWatchedGenres('late', [
      'Action',
    ], uid: 'second');
    await tester.pumpAndSettle();
    expect(find.text('Action'), findsOneWidget);
    auth.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Action'), findsNothing);
  });

  test('local cache and both session markers are scoped to the uid', () async {
    SharedPreferences.setMockInitialValues({
      'omnime_genre_watch_counts_v1': '{"Legacy":900}',
    });
    for (final uid in ['a', 'b']) {
      expect(WatchStatsService.markAnimeGenreSynced('title', uid: uid), isTrue);
      expect(
        WatchStatsService.markAnimeGenreSynced('title', uid: uid),
        isFalse,
      );
    }
    expect(WatchStatsService.markAnimeGenreSynced('title', uid: ''), isFalse);
    await Future.wait([
      WatchStatsService.recordWatchedGenres('title', ['Drama'], uid: 'a'),
      WatchStatsService.recordWatchedGenres('title', ['Comedy'], uid: 'b'),
      WatchStatsService.recordWatchedGenres('other', ['Drama'], uid: 'a'),
      WatchStatsService.recordWatchedGenres('title', ['Drama'], uid: 'b'),
      WatchStatsService.recordWatchedGenres('title', ['Drama'], uid: ''),
    ]);
    expect(await WatchStatsService.readLocalGenreCounts('a'), {'Drama': 2});
    expect(await WatchStatsService.readLocalGenreCounts('b'), {'Comedy': 1});
    expect(await WatchStatsService.readLocalGenreCounts(''), isEmpty);
    expect(await WatchStatsService.readLocalGenreCounts('c'), isEmpty);
  });

  test('LocalWatchBackup saves, reads, scopes by UID, and clears', () async {
    await LocalWatchBackup.save(
      uid: 'u1',
      animeId: 'show-1',
      episode: 3,
      positionSeconds: 185,
      durationSeconds: 1440,
    );
    final hit = await LocalWatchBackup.read('u1', 'show-1');
    expect(hit?.episode, 3);
    expect(hit?.positionSeconds, 185);
    expect(await LocalWatchBackup.read('u2', 'show-1'), isNull);
    await LocalWatchBackup.clear('u1', 'show-1');
    expect(await LocalWatchBackup.read('u1', 'show-1'), isNull);
  });

  test('StreakRepository uses p_slim ticks, merges base state, and caches leaderboard 5m', () async {
    final calls = <String>[];
    Map<String, dynamic>? lastMinPayload;
    Map<String, dynamic>? lastNobarPayload;
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (req, handler) {
            final rpc = req.uri.pathSegments.last;
            calls.add(rpc);
            if (rpc == 'record_watch_minutes') {
              lastMinPayload = Map<String, dynamic>.from(req.data as Map);
              handler.resolve(
                Response<dynamic>(
                  requestOptions: req,
                  statusCode: 200,
                  data: {
                    'slim': true,
                    'today_wib': '2027-01-01',
                    'current_streak': 3,
                    'longest_streak': 5,
                    'is_lit_today': true,
                    'minutes_today': 12,
                    'episodes_today': 1,
                    'total_xp': 220,
                    'level': 2,
                    'level_xp': 70,
                    'next_level_xp': 165,
                    'just_lit_today': false,
                    'xp_gained': 2,
                    'minutes_credited': 1,
                    'completed_missions': [],
                  },
                ),
              );
              return;
            }
            if (rpc == 'record_nobar_activity') {
              lastNobarPayload = Map<String, dynamic>.from(req.data as Map);
              handler.resolve(
                Response<dynamic>(
                  requestOptions: req,
                  statusCode: 200,
                  data: {
                    'slim': true,
                    'today_wib': '2027-01-02',
                    'current_streak': 4,
                    'longest_streak': 5,
                    'is_lit_today': false,
                    'minutes_today': 1,
                    'episodes_today': 0,
                    'total_xp': 222,
                    'level': 2,
                    'level_xp': 72,
                    'next_level_xp': 165,
                    'just_lit_today': false,
                    'xp_gained': 2,
                    'minutes_credited': 1,
                    'completed_missions': [],
                  },
                ),
              );
              return;
            }
            if (rpc == 'get_my_streak_state') {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: req,
                  statusCode: 200,
                  data: {
                    'user_id': 'u1',
                    'today_wib': '2027-01-02',
                    'week_start_wib': '2026-12-28',
                    'current_streak': 4,
                    'longest_streak': 5,
                    'is_lit_today': false,
                    'minutes_today': 1,
                    'episodes_today': 0,
                    'daily_target_minutes': 10,
                    'restores_left': 4,
                    'restores_max': 5,
                    'total_xp': 222,
                    'level': 2,
                    'level_xp': 72,
                    'next_level_xp': 165,
                    'claimed_milestones': [],
                    'week_days': [
                      for (var d = 28; d <= 31; d++)
                        {'date': '2026-12-$d', 'status': 'missed'},
                      {'date': '2027-01-01', 'status': 'active'},
                      {'date': '2027-01-02', 'status': 'todayPending'},
                      {'date': '2027-01-03', 'status': 'upcoming'},
                    ],
                  },
                ),
              );
              return;
            }
            handler.resolve(
              Response<dynamic>(
                requestOptions: req,
                statusCode: 200,
                data: {
                  'metric': 'streak',
                  'total_public': 0,
                  'my_is_public': false,
                  'entries': [],
                },
              ),
            );
          },
        ),
      );
    final repo = StreakRepository(
      supabaseUrl: 'https://fixture.example.org',
      supabaseAnonKey: 'fixture-key',
      dio: dio,
      tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
    );
    await repo.writeCachedStreak(
      StreakState.fromSupabaseJson({
        'user_id': 'u1',
        'today_wib': '2027-01-01',
        'week_start_wib': '2026-12-28',
        'current_streak': 3,
        'longest_streak': 5,
        'is_lit_today': true,
        'minutes_today': 11,
        'episodes_today': 1,
        'daily_target_minutes': 10,
        'restores_left': 4,
        'restores_max': 5,
        'total_xp': 218,
        'level': 2,
        'level_xp': 68,
        'next_level_xp': 165,
        'claimed_milestones': [7],
        'week_days': [
          for (var d = 28; d <= 31; d++)
            {'date': '2026-12-$d', 'status': 'missed'},
          {'date': '2027-01-01', 'status': 'todayActive'},
          {'date': '2027-01-02', 'status': 'upcoming'},
          {'date': '2027-01-03', 'status': 'upcoming'},
        ],
      }),
    );

    final merged = await repo.recordWatchMinutes('u1', 1);
    expect(lastMinPayload?['p_slim'], isTrue);
    expect(merged.minutesToday, 12);
    expect(merged.restoresLeft, 4);
    expect(merged.claimedMilestones, [7]);
    expect(merged.days, hasLength(7));
    expect(calls, ['record_watch_minutes']);

    final rolled = await repo.recordNobarActivity(
      uid: 'u1',
      deltaMinutes: 1,
      roomCode: 'RM1',
      isHost: true,
    );
    expect(lastNobarPayload?['p_slim'], isTrue);
    expect(rolled.todayWib, '2027-01-02');
    expect(calls, ['record_watch_minutes', 'record_nobar_activity', 'get_my_streak_state']);

    await repo.fetchLeaderboard(LeaderboardMetric.streak, cacheKey: 'u1');
    await repo.fetchLeaderboard(LeaderboardMetric.streak, cacheKey: 'u1');
    expect(calls.where((c) => c == 'get_leaderboard'), hasLength(1));
    repo.invalidateLeaderboardCache('u1');
    await repo.fetchLeaderboard(LeaderboardMetric.streak, cacheKey: 'u1');
    expect(calls.where((c) => c == 'get_leaderboard'), hasLength(2));
  });

  test('P0: slim tick returns fallback when follow-up full fetch fails', () async {
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (req, handler) {
            final rpc = req.uri.pathSegments.last;
            if (rpc == 'record_watch_minutes') {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: req,
                  statusCode: 200,
                  data: {
                    'slim': true,
                    'today_wib': '2027-01-01',
                    'current_streak': 2,
                    'longest_streak': 2,
                    'minutes_today': 10,
                    'minutes_credited': 1,
                    'xp_gained': 22,
                    'just_lit_today': true,
                    'total_xp': 22,
                    'level': 1,
                  },
                ),
              );
              return;
            }
            handler.resolve(
              Response<dynamic>(requestOptions: req, statusCode: 503, data: {}),
            );
          },
        ),
      );
    final repo = StreakRepository(
      supabaseUrl: 'https://fixture.example.org',
      supabaseAnonKey: 'fixture-key',
      dio: dio,
      tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
    );
    final state = await repo.recordWatchMinutes('u-slim-fallback', 1);
    expect(state.userId, 'u-slim-fallback');
    expect(state.minutesCredited, 1);
    expect(state.xpGained, 22);
    expect(state.justLitToday, isTrue);
    expect(state.isLitToday, isTrue);
  });

  test('P0: recordWatchedGenres throws on error and never writes zeroed cache', () async {
    var status = 500;
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (req, handler) {
            handler.resolve(
              Response<dynamic>(
                requestOptions: req,
                statusCode: status,
                data: status == 200
                    ? {
                        'genre_counts': {'Action': 3},
                        'favorite_genre': 'Action',
                      }
                    : null,
              ),
            );
          },
        ),
      );
    final store = SupabaseWatchStore(
      baseUrl: 'https://fixture.example.org',
      anonKey: 'fixture-key',
      dio: dio,
      tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
    );
    await expectLater(
      store.recordWatchedGenres('u-genre-cold', ['Action']),
      throwsA(isA<StateError>()),
    );
    status = 200;
    await store.recordWatchedGenres('u-genre-cold', ['Action']);
    expect(await store.readCachedProfileStats('u-genre-cold'), isNull);
  });

  testWidgets('ProfileView pull-to-refresh also refreshes missions', (
    tester,
  ) async {
    var missionFetches = 0;
    final repo = _CountingMissionsRepo(() {
      missionFetches++;
      return (
        const MissionsSnapshot(userId: 'refresh-u1', missions: <MissionItem>[]),
        null,
      );
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateProvider.overrideWith(
            (ref) => Stream<User?>.value(_Account('refresh-u1')),
          ),
          userProfileRepositoryProvider.overrideWithValue(_ProfileRepository()),
          streakRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          home: Scaffold(body: ProfileView(onRequestLogout: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final before = missionFetches;

    final refresh = tester.widget<ProfileRefresh>(
      find.byType(ProfileRefresh),
    );
    await refresh.onRefresh();
    await tester.pumpAndSettle();

    expect(missionFetches, greaterThan(before));
  });
}

class _CountingMissionsRepo extends StreakRepository {
  _CountingMissionsRepo(this._onFetchMissions)
    : super(
        supabaseUrl: 'https://fixture.example.org',
        supabaseAnonKey: 'fixture-key',
      );
  final (MissionsSnapshot, StreakState?) Function() _onFetchMissions;

  @override
  Future<(MissionsSnapshot, StreakState?)> fetchMyMissions(String uid) async =>
      _onFetchMissions();

  @override
  Future<StreakState> fetchMyStreak(String uid) async =>
      StreakState.fromSupabaseJson({'user_id': uid, 'today_wib': '2027-01-01'});

  @override
  Future<LeaderboardSnapshot> fetchLeaderboard(
    LeaderboardMetric metric, {
    int limit = 50,
    String? cacheKey,
    bool forceRefresh = false,
  }) async => LeaderboardSnapshot(
    metric: metric,
    entries: const <LeaderboardEntry>[],
    totalPublic: 0,
    viewerUid: cacheKey,
  );
}
