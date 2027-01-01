import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/core/auth/auth_service.dart';
import 'package:omnime/core/data/firestore_watch_archive.dart';
import 'package:omnime/core/data/supabase_watch_store.dart';
import 'package:omnime/core/data/user_profile_repository.dart';
import 'package:omnime/core/data/watch_completion_outbox.dart';
import 'package:omnime/core/models/user_profile_models.dart';
import 'package:omnime/features/profile/profile_view.dart';
import 'package:omnime/features/profile/providers/profile_providers.dart';
import 'package:omnime/features/profile/services/watch_stats_service.dart';
import 'package:omnime/features/streak/widgets/streak_flame.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _Data = Map<String, dynamic>;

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
  Future<void> ensureUserDocument(User user) async {}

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

// Test doubles only: FlutterFire seals references and snapshots, but its public
// API returns these exact types. No Firebase app or native channel is initialized.
class _Store extends Fake implements FirebaseFirestore {
  final user = _UserDocument();
  int attempts = 0;
  bool loseNextAck = false;

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    for (var i = 0; i < maxAttempts; i++) {
      attempts++;
      final tx = _Transaction(user);
      final result = await transactionHandler(tx);
      if (tx.readVersion != user.updates.length) continue;
      for (final write in tx.writes) {
        write();
      }
      if (tx.pending case final patch?) await user.update(patch);
      if (loseNextAck) {
        loseNextAck = false;
        throw StateError('Commit acknowledgment lost');
      }
      return result;
    }
    throw StateError('Transaction failed to commit');
  }

  @override
  WriteBatch batch() => _Batch();

  @override
  CollectionReference<_Data> collection(String path) {
    expect(path, anyOf('users', 'watch_store_cutovers'));
    return _Collection(user, path);
  }
}

class _Transaction extends Fake implements Transaction {
  _Transaction(this.user) : readVersion = user.updates.length;
  final _UserDocument user;
  int readVersion;
  Map<Object, Object?>? pending;
  final writes = <void Function()>[];

  @override
  Future<DocumentSnapshot<T>> get<T>(DocumentReference<T> doc) {
    if (identical(doc, user)) readVersion = user.updates.length;
    return doc.get();
  }

  @override
  Transaction set<T>(DocumentReference<T> doc, T data, [SetOptions? options]) {
    writes.add(() => (doc as _PlaybackDocument).applySet(data as _Data));
    return this;
  }

  @override
  Transaction delete(DocumentReference<Object?> doc) {
    writes.add(() => (doc as _PlaybackDocument).applyDelete());
    return this;
  }

  @override
  Transaction update(
    DocumentReference<Object?> doc,
    Map<Object, Object?> data,
  ) {
    expect(doc, same(user));
    pending = data;
    return this;
  }
}

// ignore: subtype_of_sealed_class
class _Collection extends Fake implements CollectionReference<_Data> {
  _Collection(this.user, [this.path = 'users']);
  final _UserDocument user;
  @override
  final String path;

  @override
  DocumentReference<_Data> doc([String? path]) {
    if (this.path != 'users') return _PlaybackDocument(this.path, path!, user);
    expect(path, 'test-account');
    return user;
  }

  @override
  Query<_Data> orderBy(Object field, {bool descending = false}) => this;

  @override
  Query<_Data> limit(int length) => this;

  @override
  Query<_Data> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) => this;

  @override
  Future<QuerySnapshot<_Data>> get([GetOptions? options]) async {
    user.queryReads.add(path);
    return _Snapshot(empty: true);
  }

  @override
  Stream<QuerySnapshot<_Data>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) {
    return Stream.value(_Snapshot(empty: path != 'watch_history'));
  }
}

// ignore: subtype_of_sealed_class
class _UserDocument extends Fake implements DocumentReference<_Data> {
  final docReads = <String>[];
  final queryReads = <String>[];
  final stored = <String, dynamic>{};
  final updates = <Map<Object, Object?>>[];
  final writes = <String>[];
  final playback = <(String, String), _Data>{};
  final reads = <Completer<void>>[];
  final fences = StreamController<DocumentSnapshot<_Data>>.broadcast();

  @override
  Future<DocumentSnapshot<_Data>> get([GetOptions? options]) async {
    docReads.add('profile');
    if (reads.isNotEmpty) await reads.removeAt(0).future;
    return _ExistingUser({...stored});
  }

  @override
  Future<void> update(Map<Object, Object?> data) async {
    updates.add(data);
    stored.addAll(data.cast<String, dynamic>());
  }

  @override
  CollectionReference<_Data> collection(String path) => _Collection(this, path);
}

// ignore: subtype_of_sealed_class
class _PlaybackDocument extends Fake implements DocumentReference<_Data> {
  _PlaybackDocument(this.path, this.id, this.user);
  @override
  final String path;
  @override
  final String id;
  final _UserDocument user;

  @override
  Future<DocumentSnapshot<_Data>> get([GetOptions? options]) async {
    user.docReads.add(path);
    return _ExistingUser(user.playback[(path, id)]);
  }

  @override
  Stream<DocumentSnapshot<_Data>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) => user.fences.stream;

  @override
  Future<void> set(_Data data, [SetOptions? options]) async => applySet(data);

  void applySet(_Data data) {
    if (path != 'watch_completion_receipts') user.writes.add('set $path');
    user.playback[(path, id)] = {
      ...data,
      if (path == 'watch_history_state' && data['clearedAt'] is FieldValue)
        'clearedAt': Timestamp.fromDate(DateTime.utc(2026, 5, 1)),
    };
  }

  void applyDelete() {
    user.writes.add('delete $path');
    user.playback.remove((path, id));
  }
}

class _Batch extends Fake implements WriteBatch {
  @override
  void set<T>(DocumentReference<T> doc, T data, [SetOptions? options]) {
    (doc as _PlaybackDocument).applySet(data as _Data);
  }

  @override
  void delete(DocumentReference<Object?> doc) {
    (doc as _PlaybackDocument).applyDelete();
  }

  @override
  void update<T>(DocumentReference<T> doc, T data) {
    (doc as _UserDocument).updates.add(data as _Data);
  }

  @override
  Future<void> commit() async {}
}

// ignore: subtype_of_sealed_class
class _ExistingUser extends Fake implements DocumentSnapshot<_Data> {
  _ExistingUser(this.fields);
  final _Data? fields;

  @override
  _Data? data() => fields;
  @override
  SnapshotMetadata get metadata => _ServerMetadata();

  @override
  bool get exists => fields != null;
}

class _ServerMetadata extends Fake implements SnapshotMetadata {
  @override
  bool get hasPendingWrites => false;
  @override
  bool get isFromCache => false;
}

class _Snapshot extends Fake implements QuerySnapshot<_Data> {
  _Snapshot({this.empty = false});
  final bool empty;

  @override
  SnapshotMetadata get metadata => _ServerMetadata();

  @override
  List<QueryDocumentSnapshot<_Data>> get docs => empty
      ? []
      : [
          _EpisodeDocument(episode(1, 1, 0)),
          for (var i = 1; i <= 25; i++) _EpisodeDocument(episode(0, i, i)),
        ];
}

// ignore: subtype_of_sealed_class
class _EpisodeDocument extends Fake implements QueryDocumentSnapshot<_Data> {
  _EpisodeDocument(this.entry);
  final WatchHistoryEntry entry;

  @override
  String get id => entry.id;

  @override
  _Data data() => {
    'animeId': entry.animeId,
    'title': entry.title,
    'episodeNumber': entry.episodeNumber,
    'watchedAt': Timestamp.fromDate(entry.watchedAt),
  };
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
    'QTA-01 measures SDK operations for 30 checkpoints without collection scans',
    () async {
      for (final hybrid in [false, true]) {
        const uid = 'test-account';
        final mode = hybrid ? 'hybrid' : 'legacy';
        final db = _Store();
        db.user.stored.addAll({'displayName': 'Pengguna Omnime', 'email': ''});
        var checkpointWrites = 0;
        var historyWrites = 0;
        if (hybrid) {
          db.user.playback[('watch_store_cutovers', uid)] = {'enabled': true};
        }
        final dio = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (request, handler) {
                final table = request.uri.pathSegments.last;
                final args = request.data as Map;
                final data = switch (table) {
                  'watch_migration_state' => {
                    'status': 'ready',
                    'cursors': <String, String?>{},
                    'finished': <String>[],
                  },
                  'watch_playback_state' => {
                    'revision': 0,
                    'history_generation': 0,
                  },
                  'save_watch_checkpoint' => {
                    ...args['p_entry'] as Map,
                    'revision': ++checkpointWrites,
                  },
                  'complete_watch_episode' => {
                    'applied': ++historyWrites > 0,
                    'retired_revision': checkpointWrites,
                  },
                  _ => throw StateError('Unexpected RPC: $table'),
                };
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: request,
                    statusCode: 200,
                    data: data,
                  ),
                );
              },
            ),
          );
        final root = await Directory.systemTemp.createTemp(
          'omnime-watch-usage-',
        );
        addTearDown(() => root.delete(recursive: true));
        final repo = UserProfileRepository(
          firestore: db,
          completionOutbox: WatchCompletionOutbox(
            rootDirectory: () async => root,
          ),
          supabaseStore: hybrid
              ? SupabaseWatchStore(
                  baseUrl: 'https://fixture.example.org',
                  anonKey: 'fixture-key',
                  dio: dio,
                  tokenProvider: ({bool forceRefresh = false}) async =>
                      'fixture-token',
                )
              : null,
        );
        await repo.ensureUserDocument(_Account(uid));
        final playback = repo.startWatchPlayback(
          uid: uid,
          animeId: 'show',
          episode: 1,
        );
        for (var i = 0; i < 30; i++) {
          await repo.saveWatchProgress(
            uid: uid,
            playback: playback,
            deltaWatchedMinutes: 1,
            entry: WatchProgressEntry(
              animeId: 'show',
              title: 'Show',
              episodeNumber: 1,
              episodeLabel: 'EP 1',
              durationSeconds: 1000,
              positionSeconds: i * 10,
              updatedAt: DateTime.utc(2025),
            ),
          );
        }
        await repo.recordCompletedEpisode(
          uid: uid,
          animeId: 'show',
          title: 'Show',
          episodeNumber: 1,
          episodeLabel: 'EP 1',
          playback: playback,
          watchedMinutes: 1,
        );
        await repo.flushPendingCompletions(uid);
        expect(db.user.queryReads, isEmpty);
        expect(
          db.user.writes.where((x) => x == 'set watch_progress'),
          hasLength(hybrid ? 0 : 30),
        );
        expect(
          db.user.writes.where((x) => x == 'set watch_history'),
          hasLength(hybrid ? 0 : 1),
        );
        expect(db.user.updates, hasLength(31));
        expect(checkpointWrites, hybrid ? 30 : 0);
        expect(historyWrites, hybrid ? 1 : 0);
        // SDK-level counts exclude listener delivery and are not billing numbers.
        debugPrintSynchronously(
          'QTA-01 $mode: document reads=${db.user.docReads.length}, collection queries=${db.user.queryReads.length}, '
          'watch rows=${db.user.writes.length}, stats writes=${db.user.updates.length}',
        );
      }
    },
  );

  test(
    'QTA-01 a checkpoint does not read the Firestore archive before cutover is ready',
    () async {
      const uid = 'test-account';
      final db = _Store();
      db.user.playback[('watch_store_cutovers', uid)] = {'enabled': true};
      var archiveReads = 0;
      final archiveDio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (req, handler) {
              archiveReads++;
              handler.resolve(
                Response<List<dynamic>>(
                  requestOptions: req,
                  statusCode: 200,
                  data: [
                    {'readTime': '2026-05-01T12:00:00Z'},
                  ],
                ),
              );
            },
          ),
        );
      final supabaseDio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (req, handler) {
              final endpoint = req.uri.pathSegments.last;
              final data = switch (endpoint) {
                'watch_migration_state' => {
                  'status': 'importing',
                  'cursors': <String, String?>{},
                  'finished': <String>[],
                },
                'import_watch_page' => {
                  'status': 'ready',
                  'cursors': <String, String?>{},
                  'finished': <String>[],
                },
                'save_watch_checkpoint' => {
                  ...(req.data as Map)['p_entry'] as Map,
                  'revision': 1,
                },
                _ => throw StateError('Unexpected RPC: $endpoint'),
              };
              handler.resolve(
                Response<dynamic>(
                  requestOptions: req,
                  statusCode: 200,
                  data: data,
                ),
              );
            },
          ),
        );
      final repo = UserProfileRepository(
        firestore: db,
        watchArchive: FirestoreWatchArchive(
          projectId: 'demo-watch',
          databaseId: '(default)',
          tokenFor: (_) async => 'fixture-token',
          dio: archiveDio,
        ),
        supabaseStore: SupabaseWatchStore(
          baseUrl: 'https://fixture.example.org',
          anonKey: 'fixture-key',
          dio: supabaseDio,
          tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
        ),
      );
      final result = await repo
          .saveWatchProgress(
            uid: uid,
            entry: WatchProgressEntry(
              animeId: 'show',
              title: 'Show',
              episodeNumber: 1,
              episodeLabel: 'EP 1',
              durationSeconds: 100,
              positionSeconds: 30,
              updatedAt: DateTime.utc(2025),
            ),
          )
          .then<Object?>((_) => null, onError: (Object error) => error);
      expect(archiveReads, 0);
      expect(db.user.writes, isEmpty);
      expect(result, isA<StateError>());
    },
  );

  testWidgets('SUP-08 pulling Profile refreshes all three Supabase lists', (
    tester,
  ) async {
    const tables = ['saved_anime', 'watch_progress', 'watch_history'];
    final reads = <String, int>{};
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            final table = request.uri.pathSegments.last;
            expect(tables, contains(table));
            expect(request.queryParameters['user_id'], 'eq.viewer');
            reads.update(table, (previous) => previous + 1, ifAbsent: () => 1);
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
    expect(tester.getBottomLeft(find.byType(FlexibleSpaceBar)).dy, closeTo(tester.getTopLeft(streak).dy-16, 8));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 150));
    expect(streak, findsOneWidget);
    await tester.pumpAndSettle();
    expect(reads, {for (final table in tables) table: 2});
  });

  test(
    'failed account lookup retains minutes for the next successful checkpoint',
    () async {
      final store = _Store();
      final repo = UserProfileRepository(firestore: store);
      final buffer = WatchMinuteBuffer();
      final lookup = Completer<void>();
      store.user.reads.add(lookup);
      Future<void> send(int n) =>
          repo.addWatchMinutes(uid: 'test-account', deltaWatchedMinutes: n);
      final writing = buffer.flush('test-account', 3, send);
      lookup.completeError(StateError('unavailable'));
      await writing;
      expect(store.user.updates, isEmpty);
      await buffer.flush('test-account', 0, send);
      expect(
        store.user.updates.single['totalWatchMinutes'],
        FieldValue.increment(3),
      );
      expect(store.user.writes, isEmpty);
    },
  );

  test('extra minutes only increment the account timer', () async {
    final store = _Store();
    final repo = UserProfileRepository(firestore: store);
    for (final minutes in [-1, 0, 3, 1500]) {
      await repo.addWatchMinutes(
        uid: 'test-account',
        deltaWatchedMinutes: minutes,
      );
    }
    expect(store.user.updates, hasLength(2));
    expect(store.user.writes, isEmpty);
    for (final update in store.user.updates) {
      expect(update.keys, unorderedEquals(['totalWatchMinutes', 'updatedAt']));
    }
    expect(store.user.updates.map((u) => u['totalWatchMinutes']), [
      FieldValue.increment(3),
      FieldValue.increment(1440),
    ]);
  });

  for (final completingFirst in [false, true]) {
    final operation = completingFirst ? 'completion' : 'save';
    test('a delayed $operation cannot undo a newer write', () async {
      final store = _Store();
      store.user.playback[('watch_progress', 'series')] = {
        'episodeNumber': 1,
        'updatedAt': Timestamp.fromDate(DateTime(2025)),
      };
      final repo = UserProfileRepository(firestore: store);
      final gate = Completer<void>();
      store.user.reads.add(gate);
      Future<void> progress() => repo.saveWatchProgress(
        uid: 'test-account',
        deltaWatchedMinutes: 1,
        entry: WatchProgressEntry(
          animeId: 'series',
          title: 'Series',
          episodeNumber: completingFirst ? 2 : 1,
          episodeLabel: 'Episode',
          positionSeconds: 60,
          durationSeconds: 1200,
          updatedAt: DateTime(2026),
        ),
      );
      Future<void> complete() => repo.recordCompletedEpisode(
        uid: 'test-account',
        animeId: 'series',
        title: 'Series',
        episodeNumber: 1,
        episodeLabel: 'EP 1',
      );

      final delayed = completingFirst ? complete() : progress();
      await (completingFirst ? progress() : complete());
      gate.complete();
      await delayed;
      expect(
        store.user.writes,
        completingFirst
            ? ['set watch_progress', 'set watch_history']
            : ['set watch_history', 'delete watch_progress'],
      );
      expect(store.user.updates, hasLength(2));
      expect(
        store.user.updates.where((u) => u.containsKey('watchedCount')),
        hasLength(1),
      );
    });
  }

  test(
    'retry after Firestore commits without an acknowledgment does not count twice',
    () async {
      final tmp = await Directory.systemTemp.createTemp('omnime-receipt-test');
      addTearDown(() => tmp.delete(recursive: true));
      final db = _Store()..loseNextAck = true;
      UserProfileRepository open() => UserProfileRepository(
        firestore: db,
        completionOutbox: WatchCompletionOutbox(rootDirectory: () async => tmp),
      );
      final repo = open();
      await repo.recordCompletedEpisode(
        uid: 'test-account',
        animeId: 'series',
        title: 'Series',
        episodeNumber: 1,
        episodeLabel: 'EP 1',
        watchedMinutes: 2,
        deferSync: true,
      );
      await repo.flushPendingCompletions('test-account');
      expect(db.user.updates, hasLength(1));
      await open().flushPendingCompletions('test-account');
      expect(db.user.updates, hasLength(1));
      expect(db.user.writes, ['set watch_history']);
      expect(
        await WatchCompletionOutbox(
          rootDirectory: () async => tmp,
        ).pending('test-account'),
        isEmpty,
      );
    },
  );

  test(
    'an enrolled account never falls back to Firestore without Supabase config',
    () async {
      final store = _Store();
      store.user.playback[('watch_store_cutovers', 'test-account')] = {
        'enabled': true,
      };
      final repo = UserProfileRepository(firestore: store);
      await expectLater(
        repo.watchHistory('test-account').first,
        throwsStateError,
      );
      await expectLater(
        repo.clearWatchHistory('test-account'),
        throwsStateError,
      );
      expect(store.user.writes, isEmpty);
    },
  );

  test('migration imports a server row hidden by a local pending delete', () async {
    const uid = 'test-account';
    final firestore = _Store();
    firestore.user.playback[('watch_store_cutovers', uid)] = {'enabled': true};
    final finished = <String>[];
    final imported = <Object?>[];
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          if (request.path.endsWith('/import_watch_page')) {
            final page = request.data as Map;
            imported.addAll(page['p_rows'] as List);
            finished.add(page['p_collection'] as String);
          }
          handler.resolve(
            Response<dynamic>(
              requestOptions: request,
              statusCode: 200,
              data: request.method == 'GET'
                  ? []
                  : {
                      'status': finished.length == 3 ? 'ready' : 'importing',
                      'cursors': <String, String?>{},
                      'finished': finished.toList(),
                    },
            ),
          );
        },
      ),
    );
    final supabase = SupabaseWatchStore(
      baseUrl: 'https://test.invalid',
      anonKey: 'fixture-key',
      tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
      dio: dio,
    );
    final read = Dio();
    read.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          expect(request.uri.host, 'firestore.googleapis.com');
          expect(request.headers['Authorization'], 'Bearer fixture-token');
          expect(
            request.uri.path,
            '/v1/projects/demo-archive/databases/(default)/documents/users/test-account:runQuery',
          );
          final query = (request.data as Map)['structuredQuery'] as Map;
          final collection = (query['from'] as List).single['collectionId'];
          expect(
            (query['orderBy'] as List).single['field']['fieldPath'],
            '__name__',
          );
          handler.resolve(
            Response<List<dynamic>>(
              requestOptions: request,
              statusCode: 200,
              data: [
                if (collection == 'saved')
                  {
                    'document': {
                      'name':
                          'projects/demo-archive/databases/(default)/documents/users/test-account/saved/server-bookmark',
                      'fields': {
                        'title': {'stringValue': 'Saved Title'},
                        'savedAt': {'timestampValue': '2026-05-01T12:00:00Z'},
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
      firestore: firestore,
      supabaseStore: supabase,
      watchArchive: FirestoreWatchArchive(
        projectId: 'demo-archive',
        databaseId: '(default)',
        tokenFor: (account) async {
          expect(account, uid);
          return 'fixture-token';
        },
        dio: read,
      ),
    );
    await repo.watchHistory(uid).first;
    expect(imported, contains(containsPair('anime_id', 'server-bookmark')));
  });

  test(
    'open watch lists switch after the account cutover is confirmed',
    () async {
      const uid = 'test-account';
      final firestore = _Store();
      addTearDown(firestore.user.fences.close);
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              final Object data = switch (request.uri.path.split('/').last) {
                'watch_migration_state' => {
                  'status': 'ready',
                  'cursors': <String, String?>{},
                  'finished': <String>[],
                },
                'saved_anime' => [
                  {'anime_id': 'new-saved'},
                ],
                'watch_progress' => [
                  {'anime_id': 'new-progress', 'revision': 21},
                ],
                'watch_history' => [
                  {'entry_id': 'new-history', 'anime_id': 'new-anime'},
                ],
                _ => throw StateError(
                  'Unexpected request: ${request.uri.path}',
                ),
              };
              handler.resolve(
                Response<dynamic>(
                  requestOptions: request,
                  statusCode: 200,
                  data: data,
                ),
              );
            },
          ),
        );
      final repo = UserProfileRepository(
        firestore: firestore,
        supabaseStore: SupabaseWatchStore(
          baseUrl: 'https://test.invalid',
          anonKey: 'fixture-key',
          dio: dio,
          tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
        ),
      );
      final saved = StreamIterator(repo.watchSavedAnime(uid));
      final progress = StreamIterator(repo.watchContinueWatching(uid));
      final history = StreamIterator(repo.watchHistory(uid));
      addTearDown(saved.cancel);
      addTearDown(progress.cancel);
      addTearDown(history.cancel);
      expect(
        await Future.wait([
          saved.moveNext(),
          progress.moveNext(),
          history.moveNext(),
        ]),
        everyElement(isTrue),
      );
      expect(saved.current, isEmpty);
      expect(progress.current, isEmpty);
      expect(history.current, isNotEmpty);

      firestore.user.playback[('watch_store_cutovers', uid)] = {
        'enabled': true,
      };
      firestore.user.fences.add(_ExistingUser({'enabled': true}));
      expect(
        await Future.wait([
          saved.moveNext(),
          progress.moveNext(),
          history.moveNext(),
        ]).timeout(const Duration(seconds: 2)),
        everyElement(isTrue),
      );
      expect(saved.current.single.id, 'new-saved');
      expect(progress.current.single.animeId, 'new-progress');
      expect(history.current.single.id, 'new-history');
    },
  );

  test(
    'cleared Firestore history does not reappear when another outbox replays',
    () async {
      const uid = 'test-account';
      final folder = await Directory.systemTemp.createTemp(
        'watch-history-generation-',
      );
      addTearDown(() => folder.delete(recursive: true));
      final outbox = WatchCompletionOutbox(rootDirectory: () async => folder);
      final firestore = _Store();
      final clearingDevice = UserProfileRepository(firestore: firestore);
      final offlineDevice = UserProfileRepository(
        firestore: firestore,
        completionOutbox: outbox,
      );
      await outbox.enqueue(
        WatchCompletion(
          uid: uid,
          animeId: 'show',
          title: 'Show',
          posterUrl: null,
          episode: 1,
          label: 'EP 1',
          minutes: 1,
          completedAt: DateTime.utc(2026),
          progressRevision: null,
        ),
      );
      await clearingDevice.clearWatchHistory(uid);
      await offlineDevice.flushPendingCompletions(uid);
      expect(firestore.user.playback[('watch_history', 'show_ep_1')], isNull);
      expect(await outbox.pending(uid), isEmpty);
    },
  );

  test('history keeps the older title behind 25 newer episodes', () async {
    final repo = UserProfileRepository(firestore: _Store());
    final entries = await repo.watchHistory('test-account').first;
    expect(entries.map((e) => e.id).toSet(), hasLength(26));
    expect(entries.first.episodeNumber, 25);
    expect(entries.last.title, 'Series 1');
  });

  testWidgets('private profile keeps its banner, controls and filters on a small screen', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var logout = false;
    await tester.pumpWidget(ProviderScope(child: MaterialApp(
      home: Scaffold(body: ProfileView(onRequestLogout: () => logout = true)),
    )));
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
    await tester.tap(find.text('Riwayat'));
    await tester.pumpAndSettle();
    expect(find.text('Riwayat Tontonan'), findsOneWidget);
    expect(find.byTooltip('Pengaturan').hitTestable(), findsNothing);
    expect(find.text('Daftar Tersimpan'), findsNothing);
    await tester.tap(find.text('Tersimpan (0)'));
    await tester.pumpAndSettle();
    expect(find.text('Daftar Tersimpan'), findsOneWidget);
    expect(find.text('Riwayat Tontonan'), findsNothing);
    expect(tester.takeException(), isNull);
  });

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
    await tester.scrollUntilVisible(find.text('The Series 0 (CN) · Episode 26'), 200);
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

  test('concurrent genre writes retry and recompute the favorite', () async {
    final store = _Store();
    store.user.stored['genreCounts'] = {'Action': 3, 'Drama': 2};
    await Future.wait([
      for (final genre in ['Comedy', 'Fantasy'])
        UserProfileRepository(
          firestore: store,
        ).recordWatchedGenres(uid: 'test-account', genres: ['Drama', genre]),
    ]);
    expect(store.user.stored['genreCounts'], {
      'Action': 3,
      'Drama': 4,
      'Comedy': 1,
      'Fantasy': 1,
    });
    expect(store.user.stored['favoriteGenre'], 'Drama');
    expect(store.attempts, 3);
    expect(store.user.updates, hasLength(2));
  });

  test('genre sync ignores malformed entries and keeps the top 40', () async {
    final store = _Store();
    store.user.stored['genreCounts'] = {
      for (var i = 1; i <= 40; i++) 'Genre $i': i,
      '   ': 90,
      'x' * 65: 91,
      42: 92,
      'Missing': null,
      'Invalid': '93',
      'Not finite': double.nan,
      'Infinite': double.infinity,
    };
    await UserProfileRepository(firestore: store).recordWatchedGenres(
      uid: 'test-account',
      genres: [' Genre 40 ', 'New', 'New'],
    );
    expect(store.user.updates, hasLength(1));
    expect(store.user.stored['genreCounts'], {
      for (var i = 2; i < 40; i++) 'Genre $i': i,
      'Genre 40': 41,
      'New': 2,
    });
    expect(store.user.stored['favoriteGenre'], 'Genre 40');
    expect(store.user.stored['updatedAt'], FieldValue.serverTimestamp());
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
}
