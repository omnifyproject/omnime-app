import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/core/auth/auth_service.dart';
import 'package:omnime/core/data/user_profile_repository.dart';
import 'package:omnime/core/models/user_profile_models.dart';
import 'package:omnime/features/profile/profile_view.dart';
import 'package:omnime/features/profile/providers/profile_providers.dart';
import 'package:omnime/features/profile/services/watch_stats_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _Data = Map<String, dynamic>;

class _Account extends Fake implements User {
  _Account(this.uid);
  @override
  final String uid;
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
      await user.update(tx.pending);
      return result;
    }
    throw StateError('Transaction failed to commit');
  }

  @override
  WriteBatch batch() => _Batch();

  @override
  CollectionReference<_Data> collection(String path) {
    expect(path, 'users');
    return _Collection(user);
  }
}

class _Transaction extends Fake implements Transaction {
  _Transaction(this.user);
  final _UserDocument user;
  late final int readVersion;
  late final Map<Object, Object?> pending;

  @override
  Future<DocumentSnapshot<T>> get<T>(DocumentReference<T> doc) {
    expect(doc, same(user));
    readVersion = user.updates.length;
    return doc.get();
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
    if (this.path != 'users') return _PlaybackDocument(this.path, user);
    expect(path, 'test-account');
    return user;
  }

  @override
  Query<_Data> orderBy(Object field, {bool descending = false}) => this;

  @override
  Query<_Data> limit(int length) => this;

  @override
  Stream<QuerySnapshot<_Data>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) {
    expect(path, 'watch_history');
    return Stream.value(_Snapshot());
  }
}

// ignore: subtype_of_sealed_class
class _UserDocument extends Fake implements DocumentReference<_Data> {
  final stored = <String, dynamic>{};
  final updates = <Map<Object, Object?>>[];
  final writes = <String>[];
  final reads = <Completer<void>>[];

  @override
  Future<DocumentSnapshot<_Data>> get([GetOptions? options]) async {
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
  _PlaybackDocument(this.path, this.user);
  @override
  final String path;
  final _UserDocument user;

  @override
  Future<void> set(_Data data, [SetOptions? options]) async {
    user.writes.add('set $path');
  }
}

class _Batch extends Fake implements WriteBatch {
  @override
  void set<T>(DocumentReference<T> doc, T data, [SetOptions? options]) {
    (doc as _PlaybackDocument).user.writes.add('set ${doc.path}');
  }

  @override
  void delete(DocumentReference<Object?> doc) {
    (doc as _PlaybackDocument).user.writes.add('delete ${doc.path}');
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
  final _Data fields;

  @override
  _Data data() => fields;

  @override
  bool get exists => true;
}

class _Snapshot extends Fake implements QuerySnapshot<_Data> {
  @override
  List<QueryDocumentSnapshot<_Data>> get docs => [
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
  setUp(() => SharedPreferences.setMockInitialValues({}));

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

  test('history keeps the older title behind 25 newer episodes', () async {
    final repo = UserProfileRepository(firestore: _Store());
    final entries = await repo.watchHistory('test-account').first;
    expect(entries.map((e) => e.id).toSet(), hasLength(26));
    expect(entries.first.episodeNumber, 25);
    expect(entries.last.title, 'Series 1');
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
