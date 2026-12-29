import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../models/anime_models.dart';
import '../models/user_profile_models.dart';
import 'firestore_watch_archive.dart';
import 'supabase_watch_store.dart';
import 'watch_completion_outbox.dart';

class WatchPlayback {
  WatchPlayback._(this.uid, this.animeId, this.episode, this.previousId);

  final String uid;
  final String animeId;
  final int episode;
  final String? previousId;
  final String id = WatchCompletion.newOperationId();

  int? _revision;
  int _generation = 0;
  bool _fromSupabase = false;
  late final Future<void> _started;
  Future<void> _writes = Future<void>.value();

  bool matches(String uid, String animeId, int episode) =>
      this.uid == uid &&
      this.animeId == UserProfileRepository.safeDocId(animeId) &&
      this.episode == episode;
}

/// Firestore owns profile metadata and uncut watch accounts. Enrolled watch
/// accounts switch to Supabase only after their server checkpoint is ready.
class UserProfileRepository {
  UserProfileRepository({
    this._firestore,
    this._watchArchive,
    SupabaseWatchStore? supabaseStore,
    WatchCompletionOutbox? completionOutbox,
  }) : _supabase = supabaseStore ?? SupabaseWatchStore.fromEnvironment(),
       _completionOutbox = completionOutbox ?? WatchCompletionOutbox();

  final FirebaseFirestore? _firestore;
  FirestoreWatchArchive? _watchArchive;
  final SupabaseWatchStore? _supabase;
  final WatchCompletionOutbox _completionOutbox;
  final _completionFlushes = <String, Future<void>>{};
  final Set<String> _verifiedUserDocs = <String>{};
  final _watchRoutes = <String, Future<SupabaseWatchStore?>>{};
  final _watchRouteExpiry = <String, DateTime>{};
  final _watchRouteChanges = <String, StreamController<void>>{};

  // User-document checks and retries can finish out of order. Only the newest
  // request may change the shared progress document for a given account/title.
  final _latestProgressWrite =
      <(String, String), ({Object nonce, int episode, String? playback})>{};

  bool get isReady => _firestore != null || Firebase.apps.isNotEmpty;

  FirebaseFirestore? get _db =>
      _firestore ?? (isReady ? FirebaseFirestore.instance : null);

  DocumentReference<Map<String, dynamic>>? _userDoc(String uid) =>
      _db?.collection('users').doc(uid);

  CollectionReference<Map<String, dynamic>>? _savedCol(String uid) =>
      _userDoc(uid)?.collection('saved');

  CollectionReference<Map<String, dynamic>>? _progressCol(String uid) =>
      _userDoc(uid)?.collection('watch_progress');

  CollectionReference<Map<String, dynamic>>? _historyCol(String uid) =>
      _userDoc(uid)?.collection('watch_history');

  DocumentReference<Map<String, dynamic>>? _historyState(String uid) =>
      _userDoc(uid)?.collection('watch_history_state').doc('clear');

  int _historyGeneration(DocumentSnapshot<Map<String, dynamic>>? snapshot) =>
      snapshot?.data()?['generation'] as int? ?? 0;

  /// Sanitizes an anime/document identifier so `/` or `..` can never create
  /// multi-segment Firestore paths or throw `ArgumentError`.
  static String safeDocId(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final sanitized = trimmed
        .replaceAll('/', '_')
        .replaceAll('..', '_')
        .replaceAll(RegExp(r'\s+'), '_');
    return sanitized.length > 200 ? sanitized.substring(0, 200) : sanitized;
  }

  static String _clampRequiredText(String? raw, int maxLen, String fallback) {
    final trimmed = raw?.trim() ?? '';
    final effective = trimmed.isEmpty ? fallback : trimmed;
    return effective.length > maxLen
        ? effective.substring(0, maxLen)
        : effective;
  }

  /// Ensures URLs written to Firestore strictly use HTTPS without whitespace
  /// (matching `firestore.rules` `isValidUrl` and Android `cleartextTrafficPermitted="false"`).
  static String? _sanitizeHttpsUrl(String? rawUrl) {
    final trimmed = rawUrl?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (trimmed.length > 2048 || trimmed.contains(RegExp(r'\s'))) return null;
    if (!trimmed.startsWith('https://')) return null;
    return trimmed;
  }

  /// Ensures `users/{uid}` exists and keeps basic Google profile metadata fresh.
  Future<void> ensureUserDocument(User user) async {
    final docRef = _userDoc(user.uid);
    if (docRef == null) return;
    unawaited(flushPendingCompletions(user.uid));

    final photo = _sanitizeHttpsUrl(normalizeGooglePhotoUrl(user.photoURL));
    final displayName = _clampRequiredText(
      user.displayName,
      120,
      'Pengguna Omnime',
    );
    final email = user.email?.trim() ?? '';

    try {
      final snap = await docRef.get();
      if (!snap.exists) {
        await docRef.set(<String, dynamic>{
          'uid': user.uid,
          'displayName': displayName,
          'email': email,
          'photoUrl': photo,
          'provider': 'google',
          'totalWatchMinutes': 0,
          'watchedCount': 0,
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else {
        final existing = snap.data() ?? const <String, dynamic>{};
        final unchanged =
            existing['displayName'] == displayName &&
            existing['email'] == email &&
            existing['photoUrl'] == photo;
        if (!unchanged) {
          await docRef.set(<String, dynamic>{
            'uid': user.uid,
            'displayName': displayName,
            'email': email,
            'photoUrl': photo,
            'provider': 'google',
            'updatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
        }
      }
      _verifiedUserDocs.add(user.uid);
    } catch (_) {
      // Gracefully ignore if offline or Firestore rules/database are still being provisioned.
    }
  }

  DocumentReference<Map<String, dynamic>>? _watchFence(String uid) =>
      _db?.collection('watch_store_cutovers').doc(uid);

  void _invalidateWatchRoute(String uid) {
    _watchRoutes.remove(uid);
    _watchRouteExpiry.remove(uid);
  }

  Future<SupabaseWatchStore?> _watchStoreFor(
    String uid, {
    bool importIfNeeded = false,
  }) {
    if (_watchRouteExpiry[uid]?.isBefore(DateTime.now()) ?? false) {
      _invalidateWatchRoute(uid);
    }
    final cached = _watchRoutes[uid];
    if (cached != null) return cached;
    final resolving = _resolveWatchStore(uid, importIfNeeded: importIfNeeded);
    _watchRoutes[uid] = resolving;
    unawaited(
      resolving.then(
        (_) {
          if (identical(_watchRoutes[uid], resolving)) {
            _watchRouteExpiry[uid] = DateTime.now().add(
              const Duration(minutes: 2),
            );
          }
        },
        onError: (Object _) {
          if (identical(_watchRoutes[uid], resolving)) {
            _invalidateWatchRoute(uid);
          }
        },
      ),
    );
    return resolving;
  }

  Stream<void> _watchRouteChangesFor(String uid) {
    return _watchRouteChanges.putIfAbsent(uid, () {
      StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? subscription;
      bool? confirmedFence;
      late final StreamController<void> changes;
      changes = StreamController<void>.broadcast(
        onListen: () {
          subscription = _watchFence(uid)
              ?.snapshots(includeMetadataChanges: true)
              .listen((snapshot) {
                if (snapshot.metadata.isFromCache ||
                    snapshot.metadata.hasPendingWrites ||
                    snapshot.exists == confirmedFence) {
                  return;
                }
                confirmedFence = snapshot.exists;
                _invalidateWatchRoute(uid);
                changes.add(null);
              }, onError: changes.addError);
        },
        onCancel: () {
          _watchRouteChanges.remove(uid);
          unawaited(subscription?.cancel());
        },
      );
      return changes;
    }).stream;
  }

  Stream<List<T>> _watchList<T>(
    String uid,
    Stream<List<T>> Function(SupabaseWatchStore) onSupabase,
    Stream<List<T>> Function() onFirestore,
  ) {
    return Stream.multi((sink) {
      StreamSubscription<List<T>>? rows;
      Timer? retry;
      var binding = 0;
      bool cancelled = false;
      Future<void> bind() async {
        final attempt = ++binding;
        retry?.cancel();
        await rows?.cancel();
        if (cancelled || attempt != binding) return;
        try {
          final store = await _watchStoreFor(uid, importIfNeeded: true);
          if (cancelled || attempt != binding) return;
          rows =
              (store != null && store.isConfigured
                      ? onSupabase(store)
                      : onFirestore())
                  .listen(
                    (value) {
                      if (attempt == binding) sink.add(value);
                    },
                    onError: (Object error, StackTrace stack) {
                      if (attempt == binding) sink.addError(error, stack);
                    },
                  );
        } catch (error, stack) {
          if (cancelled || attempt != binding) return;
          sink.addError(error, stack);
          retry = Timer(const Duration(seconds: 10), () => unawaited(bind()));
        }
      }

      final route = _watchRouteChangesFor(
        uid,
      ).listen((_) => unawaited(bind()), onError: sink.addError);
      unawaited(bind());
      sink.onCancel = () async {
        cancelled = true;
        ++binding;
        retry?.cancel();
        await route.cancel();
        await rows?.cancel();
      };
    });
  }

  Future<SupabaseWatchStore?> _resolveWatchStore(
    String uid, {
    required bool importIfNeeded,
  }) async {
    final db = _db;
    if (db == null) return _supabase;
    final fence = await _watchFence(
      uid,
    )!.get(const GetOptions(source: Source.server));
    if (!fence.exists) return null;
    final sb = _supabase;
    if (sb == null || !sb.isConfigured) {
      throw StateError('This build does not support the account watch store');
    }

    var state = await sb.readMigration(uid);
    if (!state.isReady) {
      if (!importIfNeeded)
        throw StateError('Watch data import has not completed');
      final history = await _historyState(
        uid,
      )!.get(const GetOptions(source: Source.server));
      if (history.metadata.hasPendingWrites ||
          history.data()?['clearing'] == true) {
        throw StateError(
          'Finish clearing legacy history before importing watch data',
        );
      }
    }
    const collections = ['saved', 'watch_progress', 'watch_history'];
    const pageSize = 100;
    while (!state.isReady) {
      if (state.status != 'importing') {
        throw StateError('Watch migration is paused');
      }
      final collection = collections.firstWhere(
        (name) => !state.finished.contains(name),
      );
      final cursor = state.cursors[collection];
      // Source.server still overlays this device's pending writes on query results.
      final archive = _watchArchive ??= FirestoreWatchArchive.forDatabase(db);
      final page = await archive.page(
        uid,
        collection,
        after: cursor,
        limit: pageSize,
      );
      final List<Object> entries = switch (collection) {
        'saved' =>
          page
              .map((row) => SavedAnimeEntry.fromFirestoreData(row.id, row.data))
              .toList(),
        'watch_progress' =>
          page
              .map(
                (row) => WatchProgressEntry.fromFirestoreData(row.id, row.data),
              )
              .toList(),
        _ =>
          page
              .map(
                (row) => WatchHistoryEntry.fromFirestoreData(row.id, row.data),
              )
              .toList(),
      };
      final next = await sb.importPage(
        uid,
        collection,
        cursor: cursor,
        nextCursor: page.lastOrNull?.id ?? cursor,
        done: page.length < pageSize,
        entries: entries,
      );
      if (!next.isReady &&
          next.status == 'importing' &&
          !next.finished.contains(collection) &&
          next.cursors[collection] == cursor) {
        throw StateError('Watch migration did not acknowledge its page');
      }
      state = next;
    }
    return sb;
  }

  Future<bool> _ensureUserDocExistsForCounterUpdate(String uid) async {
    if (_verifiedUserDocs.contains(uid)) return true;
    final docRef = _userDoc(uid);
    if (docRef == null) return false;
    try {
      final snap = await docRef.get();
      if (snap.exists) {
        _verifiedUserDocs.add(uid);
        return true;
      }
      final currentUser = isReady ? FirebaseAuth.instance.currentUser : null;
      final matchesAuth = currentUser != null && currentUser.uid == uid;
      final displayName = matchesAuth
          ? _clampRequiredText(currentUser.displayName, 120, 'Pengguna Omnime')
          : 'Pengguna Omnime';
      final email = matchesAuth ? (currentUser.email?.trim() ?? '') : '';
      final photo = matchesAuth
          ? _sanitizeHttpsUrl(normalizeGooglePhotoUrl(currentUser.photoURL))
          : null;
      await docRef.set(<String, dynamic>{
        'uid': uid,
        'displayName': displayName,
        'email': email,
        'photoUrl': photo,
        'provider': 'google',
        'totalWatchMinutes': 0,
        'watchedCount': 0,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      _verifiedUserDocs.add(uid);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Real-time stream of aggregate user stats from `users/{uid}`.
  Stream<UserProfileStats?> watchUserStats(String uid) {
    final docRef = _userDoc(uid);
    if (docRef == null) return Stream<UserProfileStats?>.value(null);

    return docRef
        .snapshots()
        .map(
          (snap) => snap.exists ? UserProfileStats.fromFirestore(snap) : null,
        )
        .handleError((_) {});
  }

  static const int maxSavedAnimeItems = 100;
  static const int maxContinueWatchingItems = 10;
  static const int maxWatchHistoryItems = 60;

  /// Real-time stream of bookmarked anime from `users/{uid}/saved`
  /// (or Supabase `public.saved_anime` when configured).
  Stream<List<SavedAnimeEntry>> watchSavedAnime(String uid) => _watchList(
    uid,
    (store) => store.watchSavedAnime(uid),
    () => _watchSavedAnimeInFirestore(uid),
  );

  Stream<List<SavedAnimeEntry>> _watchSavedAnimeInFirestore(String uid) async* {
    final col = _savedCol(uid);
    if (col == null) {
      yield const <SavedAnimeEntry>[];
      return;
    }

    yield* col
        .orderBy('savedAt', descending: true)
        .limit(maxSavedAnimeItems)
        .snapshots()
        .map((snapshot) {
          final list = snapshot.docs
              .map(SavedAnimeEntry.fromFirestore)
              .toList(growable: false);
          list.sort((a, b) => b.savedAt.compareTo(a.savedAt));
          return list;
        })
        .handleError((_) {});
  }

  /// Real-time stream of continue-watching items from `users/{uid}/watch_progress`
  /// (or Supabase `public.watch_progress` when configured), capped to 10 titles.
  Stream<List<WatchProgressEntry>> watchContinueWatching(String uid) =>
      _watchList(
        uid,
        (store) => store.watchContinueWatching(uid),
        () => _watchContinueWatchingInFirestore(uid),
      );

  Stream<List<WatchProgressEntry>> _watchContinueWatchingInFirestore(
    String uid,
  ) async* {
    final col = _progressCol(uid);
    if (col == null) {
      yield const <WatchProgressEntry>[];
      return;
    }

    yield* col
        .orderBy('updatedAt', descending: true)
        .limit(maxContinueWatchingItems)
        .snapshots()
        .map((snapshot) {
          final list = snapshot.docs
              .map(WatchProgressEntry.fromFirestore)
              .toList(growable: false);
          list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
          return list.take(maxContinueWatchingItems).toList(growable: false);
        })
        .handleError((_) {});
  }

  /// Real-time stream of completed watch history from `users/{uid}/watch_history`
  /// (or Supabase `public.watch_history` when configured).
  Stream<List<WatchHistoryEntry>> watchHistory(String uid) => _watchList(
    uid,
    (store) => store.watchHistory(uid),
    () => _watchHistoryInFirestore(uid),
  );

  Stream<List<WatchHistoryEntry>> _watchHistoryInFirestore(String uid) async* {
    final col = _historyCol(uid);
    if (col == null) {
      yield const <WatchHistoryEntry>[];
      return;
    }

    yield* col
        .orderBy('watchedAt', descending: true)
        .limit(maxWatchHistoryItems)
        .snapshots()
        .map((snapshot) {
          final list = snapshot.docs
              .map(WatchHistoryEntry.fromFirestore)
              .toList(growable: false);
          list.sort((a, b) => b.watchedAt.compareTo(a.watchedAt));
          return list;
        })
        .handleError((_) {});
  }

  /// Toggles an anime inside `users/{uid}/saved/{animeId}`
  /// (or Supabase `public.saved_anime` when configured).
  /// Returns `true` if now saved, `false` if removed.
  Future<void> refreshWatchData(String uid) async {
    // Run outbox flush without blocking UI list refresh if local storage is slow.
    unawaited(flushPendingCompletions(uid));
    final store = await _watchStoreFor(uid, importIfNeeded: true);
    if (store == null || !store.isConfigured) return;
    await Future.wait([
      store.refreshSavedAnime(uid),
      store.refreshContinueWatching(uid),
      store.refreshWatchHistory(uid),
    ]);
  }

  Future<int> countPendingCompletions(String uid) async {
    if (uid.trim().isEmpty) return 0;
    try {
      final pending = await _completionOutbox.pending(uid);
      return pending.length;
    } catch (_) {
      return 0;
    }
  }

  Future<bool> toggleSavedAnime(String uid, AnimeItem item) async {
    final docId = safeDocId(item.id);
    if (docId.isEmpty) return false;
    final sb = await _watchStoreFor(uid);
    if (sb != null && sb.isConfigured) {
      return sb.toggleSavedAnime(uid, item, docId: docId);
    }
    final col = _savedCol(uid);
    if (col == null) return false;

    final docRef = col.doc(docId);
    final snap = await docRef.get();
    if (snap.exists) {
      await docRef.delete();
      return false;
    }

    final entry = SavedAnimeEntry.fromAnimeItem(item);
    final data = entry.toFirestore()
      ..['id'] = docId
      ..['posterUrl'] = _sanitizeHttpsUrl(entry.posterUrl);
    await docRef.set(data);
    return true;
  }

  Future<void> removeSavedAnime(String uid, String animeId) async {
    final docId = safeDocId(animeId);
    if (docId.isEmpty) return;
    final sb = await _watchStoreFor(uid);
    if (sb != null && sb.isConfigured) {
      await sb.removeSavedAnime(uid, docId);
      return;
    }
    final col = _savedCol(uid);
    if (col == null) return;
    await col.doc(docId).delete();
  }

  /// Minutes earned after completion must not recreate active progress.
  Future<void> addWatchMinutes({
    required String uid,
    required int deltaWatchedMinutes,
  }) async {
    final delta = deltaWatchedMinutes.clamp(0, 1440);
    if (delta == 0 || uid.trim().isEmpty) return;
    final userDoc = _userDoc(uid);
    if (userDoc == null || !await _ensureUserDocExistsForCounterUpdate(uid)) {
      throw StateError('Watch counter unavailable');
    }
    final update = <String, dynamic>{
      'totalWatchMinutes': FieldValue.increment(delta),
      'updatedAt': FieldValue.serverTimestamp(),
    };
    try {
      await userDoc.update(update);
    } on FirebaseException catch (e) {
      if (e.code != 'not-found') rethrow;
      _verifiedUserDocs.remove(uid);
      if (!await _ensureUserDocExistsForCounterUpdate(uid)) rethrow;
      await userDoc.update(update);
    }
  }

  WatchPlayback startWatchPlayback({
    required String uid,
    required String animeId,
    required int episode,
    WatchPlayback? previous,
  }) {
    final docId = safeDocId(animeId);
    final playback = WatchPlayback._(
      uid,
      docId,
      episode,
      previous?.uid == uid && previous?.animeId == docId ? previous?.id : null,
    );
    playback._started = () async {
      try {
        final store = await _watchStoreFor(uid);
        if (store != null && store.isConfigured) {
          playback._fromSupabase = true;
          final state = await store.readPlaybackState(uid, docId);
          playback._revision = state.revision;
          playback._generation = state.generation;
        } else {
          final state = await _historyState(
            uid,
          )?.get(const GetOptions(source: Source.server));
          playback._generation = _historyGeneration(state);
        }
      } catch (_) {
        // Never fetch a replacement revision when a delayed checkpoint retries.
      }
    }();
    return playback;
  }

  /// Saves active playback progress to `users/{uid}/watch_progress/{animeId}`
  /// and optionally increments aggregate `totalWatchMinutes` on `users/{uid}`.
  Future<void> saveWatchProgress({
    required String uid,
    required WatchProgressEntry entry,
    int deltaWatchedMinutes = 0,
    WatchPlayback? playback,
  }) async {
    unawaited(flushPendingCompletions(uid));
    final docId = safeDocId(entry.animeId);
    if (docId.isEmpty ||
        (playback != null &&
            !playback.matches(uid, docId, entry.episodeNumber))) {
      return;
    }
    final safeDelta = deltaWatchedMinutes.clamp(0, 1440);
    final key = (uid, docId);
    final token = _latestProgressWrite[key] = (
      nonce: Object(),
      episode: entry.episodeNumber,
      playback: playback?.id,
    );
    try {
      final sb = await _watchStoreFor(uid);
      if (sb != null && sb.isConfigured) {
        Future<void> save() async {
          await playback?._started;
          if (_latestProgressWrite[key] != token) return;
          final revision = await sb.saveWatchProgress(
            uid: uid,
            docId: docId,
            entry: entry,
            expectedRevision: playback?._revision ?? entry.revision ?? 0,
            historyGeneration: playback?._fromSupabase == true
                ? playback!._generation
                : 0,
            playbackId: playback?.id,
            previousPlaybackId: playback?.previousId,
          );
          if (playback != null && revision != null) {
            playback._revision = revision;
          }
        }

        if (playback == null) {
          await save();
        } else {
          final write = playback._writes.then((_) => save());
          playback._writes = write.catchError((Object _) {});
          await write;
        }
        if (safeDelta > 0) {
          await addWatchMinutes(
            uid: uid,
            deltaWatchedMinutes: safeDelta,
          ).catchError((Object _) {});
        }
        return;
      }

      final db = _db;
      final col = _progressCol(uid);
      final userDoc = _userDoc(uid);
      if (col == null) return;

      final safeDuration = entry.durationSeconds.clamp(1, 86400);
      final safePosition = entry.positionSeconds.clamp(0, safeDuration);
      final safeEp = entry.episodeNumber.clamp(0, 100000);
      final progressData = entry.toFirestore()
        ..['animeId'] = docId
        ..['title'] = _clampRequiredText(entry.title, 300, 'Tanpa Judul')
        ..['posterUrl'] = _sanitizeHttpsUrl(entry.posterUrl)
        ..['bannerUrl'] = _sanitizeHttpsUrl(entry.bannerUrl)
        ..['episodeNumber'] = safeEp
        ..['episodeLabel'] = _clampRequiredText(
          entry.episodeLabel,
          100,
          safeEp > 0 ? 'EP $safeEp' : 'Movie',
        )
        ..['durationSeconds'] = safeDuration
        ..['positionSeconds'] = safePosition;

      if (safeDelta > 0 && db != null && userDoc != null) {
        for (var attempt = 0; attempt < 2; attempt++) {
          final ready = await _ensureUserDocExistsForCounterUpdate(uid);
          if (_latestProgressWrite[key] != token) {
            if (ready) {
              await addWatchMinutes(uid: uid, deltaWatchedMinutes: safeDelta);
            }
            return;
          }
          if (!ready) break;
          try {
            final batch = db.batch();
            batch.set(col.doc(docId), progressData);
            batch.update(userDoc, <String, dynamic>{
              'totalWatchMinutes': FieldValue.increment(safeDelta),
              'updatedAt': FieldValue.serverTimestamp(),
            });
            await batch.commit();
            return;
          } on FirebaseException catch (e) {
            if (attempt != 0 || e.code != 'not-found') rethrow;
            _verifiedUserDocs.remove(uid);
          }
        }
      }
      if (_latestProgressWrite[key] == token) {
        await col.doc(docId).set(progressData);
      }
    } finally {
      if (_latestProgressWrite[key] == token) _latestProgressWrite.remove(key);
    }
  }

  /// Records completion immediately or queues it durably for the playback path.
  Future<void> recordCompletedEpisode({
    required String uid,
    required String animeId,
    required String title,
    String? posterUrl,
    required int episodeNumber,
    required String episodeLabel,
    int watchedMinutes = 24,
    bool deferSync = false,
    WatchPlayback? playback,
  }) async {
    final docId = safeDocId(animeId);
    if (docId.isEmpty || uid.isEmpty) return;
    final episode = episodeNumber.clamp(0, 100000);
    if (playback != null && !playback.matches(uid, docId, episode)) return;
    final event = WatchCompletion(
      uid: uid,
      animeId: docId,
      title: _clampRequiredText(title, 300, 'Tanpa Judul'),
      posterUrl: _sanitizeHttpsUrl(posterUrl),
      episode: episode,
      label: _clampRequiredText(
        episodeLabel,
        100,
        episode > 0 ? 'EP $episode' : 'Movie',
      ),
      minutes: watchedMinutes.clamp(0, 1440),
      completedAt: DateTime.now().toUtc(),
      id: playback?.id,
      progressRevision: playback?._revision,
      historyGeneration: playback?._generation ?? 0,
      fromSupabase: playback?._fromSupabase ?? false,
    );
    if (deferSync) {
      await _completionOutbox.enqueue(event);
      unawaited(flushPendingCompletions(uid));
    } else {
      await _commitCompletion(event);
    }
  }

  Future<void> flushPendingCompletions(String uid) async {
    if (uid.isEmpty) return;
    final pending = _completionFlushes.putIfAbsent(
      uid,
      () => _flushCompletions(uid),
    );
    try {
      await pending;
    } finally {
      if (identical(_completionFlushes[uid], pending)) {
        _completionFlushes.remove(uid);
      }
    }
  }

  Future<void> _flushCompletions(String uid) async {
    try {
      for (final event in await _completionOutbox.pending(uid)) {
        try {
          await _commitCompletion(event);
          await _completionOutbox.acknowledge(event);
        } catch (_) {
          // Durable events are retried on the next checkpoint or sign-in.
          break;
        }
      }
    } catch (_) {
      // Leave the outbox intact if device storage is temporarily unavailable.
    }
  }

  Future<void> _commitCompletion(WatchCompletion event) async {
    final uid = event.uid;
    final docId = event.animeId;
    final key = (uid, docId);
    final token = _latestProgressWrite[key];
    final sb = await _watchStoreFor(uid);
    final useSupabase = sb != null && sb.isConfigured;
    final historyState = _historyState(uid);
    if (useSupabase) {
      if (!event.fromSupabase && historyState != null) {
        final archived = await historyState.get(
          const GetOptions(source: Source.server),
        );
        if (_historyGeneration(archived) != event.historyGeneration) return;
      }
      final applied = await sb.recordCompletedEpisode(
        uid: uid,
        docId: docId,
        title: event.title,
        posterUrl: event.posterUrl,
        episodeNumber: event.episode,
        episodeLabel: event.label,
        watchedMinutes: event.minutes,
        operationId: event.id,
        completedAt: event.completedAt,
        progressRevision: event.progressRevision,
        historyGeneration: event.fromSupabase ? event.historyGeneration : 0,
      );
      if (!applied) return;
    } else if (event.fromSupabase) {
      throw StateError('Supabase completion cannot be replayed to Firestore');
    }
    final db = _db;
    final userDoc = _userDoc(uid);
    if (db == null || userDoc == null) {
      if (useSupabase) return;
      throw StateError('Watch completion store unavailable');
    }
    if (!await _ensureUserDocExistsForCounterUpdate(uid)) {
      throw StateError('Watch counter unavailable');
    }
    final receipt = userDoc
        .collection('watch_completion_receipts')
        .doc(event.id);
    final suffix = '_ep_${event.episode}';
    final historyId =
        '${docId.substring(0, docId.length.clamp(0, 200 - suffix.length))}$suffix';
    final history = userDoc.collection('watch_history').doc(historyId);
    final progress = userDoc.collection('watch_progress').doc(docId);
    await db.runTransaction((tx) async {
      if ((await tx.get(receipt)).exists) return;
      if (!useSupabase &&
          _historyGeneration(await tx.get(historyState!)) !=
              event.historyGeneration) {
        return;
      }
      final legacyHistory = useSupabase ? null : (await tx.get(history)).data();
      final legacyProgress = useSupabase
          ? null
          : (await tx.get(progress)).data();
      if (!useSupabase) {
        if (_latestProgressWrite[key] == token &&
            token?.episode == event.episode &&
            (token?.playback == null || token!.playback == event.id)) {
          _latestProgressWrite.remove(key);
        }
        final lastWatched = legacyHistory?['watchedAt'];
        if (lastWatched is! Timestamp ||
            !lastWatched.toDate().isAfter(event.completedAt)) {
          tx.set(history, <String, dynamic>{
            'animeId': docId,
            'title': event.title,
            'posterUrl': event.posterUrl,
            'episodeNumber': event.episode,
            'episodeLabel': event.label,
            'watchedMinutes': event.minutes,
            'watchedAt': FieldValue.serverTimestamp(),
          });
        }
        final updated = legacyProgress?['updatedAt'];
        if (legacyProgress?['episodeNumber'] == event.episode &&
            updated is Timestamp &&
            !updated.toDate().isAfter(event.completedAt)) {
          tx.delete(progress);
        }
      }
      tx.set(receipt, <String, dynamic>{
        'createdAt': FieldValue.serverTimestamp(),
      });
      tx.update(userDoc, <String, dynamic>{
        'watchedCount': FieldValue.increment(1),
        'totalWatchMinutes': FieldValue.increment(event.minutes),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// Deletes an arbitrarily large list of Firestore
  /// <= 450 operations so `WriteBatch`'s 500-op hard limit is never exceeded.
  Future<void> _deleteReferencesInChunks(
    FirebaseFirestore db,
    List<DocumentReference<Map<String, dynamic>>> refs,
  ) async {
    const chunkSize = 450;
    for (var i = 0; i < refs.length; i += chunkSize) {
      final end = (i + chunkSize < refs.length) ? i + chunkSize : refs.length;
      final batch = db.batch();
      for (var j = i; j < end; j++) {
        batch.delete(refs[j]);
      }
      await batch.commit();
    }
  }

  /// Clears both `watch_progress` and `watch_history` for the user.
  Future<void> clearWatchHistory(String uid) async {
    final sb = await _watchStoreFor(uid);
    if (sb != null && sb.isConfigured) {
      await sb.clearWatchHistory(uid);
      return;
    }
    final db = _db;
    final progressCol = _progressCol(uid);
    final historyCol = _historyCol(uid);
    if (db == null || progressCol == null || historyCol == null) return;

    final state = _historyState(uid)!;
    final generation = await db.runTransaction((tx) async {
      final next = _historyGeneration(await tx.get(state)) + 1;
      tx.set(state, {
        'generation': next,
        'clearing': true,
        'clearedAt': FieldValue.serverTimestamp(),
      });
      return next;
    });
    const server = GetOptions(source: Source.server);
    final cutoff = (await state.get(server)).data()!['clearedAt'] as Timestamp;
    for (final (collection, dateKey) in [
      (progressCol, 'updatedAt'),
      (historyCol, 'watchedAt'),
    ]) {
      final query = collection
          .where(dateKey, isLessThanOrEqualTo: cutoff)
          .limit(100);
      QueryDocumentSnapshot<Map<String, dynamic>>? cursor;
      while (true) {
        final page =
            await (cursor == null ? query : query.startAfterDocument(cursor))
                .get(server);
        if (page.docs.isEmpty) break;
        await db.runTransaction((tx) async {
          final rows = await Future.wait(
            page.docs.map((doc) => tx.get(doc.reference)),
          );
          for (final row in rows) {
            final date = row.data()?[dateKey];
            if (date is Timestamp && date.compareTo(cutoff) <= 0) {
              tx.delete(row.reference);
            }
          }
        });
        if (page.docs.length < 100) break;
        cursor = page.docs.last;
      }
    }
    await db.runTransaction((tx) async {
      final current = await tx.get(state);
      if (_historyGeneration(current) == generation) {
        tx.set(state, {...current.data()!, 'clearing': false});
      }
    });
  }

  /// Clears all bookmarked anime in `users/{uid}/saved`
  /// (or Supabase `public.saved_anime` when configured).
  Future<void> clearSavedAnime(String uid) async {
    final sb = await _watchStoreFor(uid);
    if (sb != null && sb.isConfigured) {
      await sb.clearSavedAnime(uid);
      return;
    }
    final db = _db;
    final savedCol = _savedCol(uid);
    if (db == null || savedCol == null) return;

    final snap = await savedCol.get();
    if (snap.docs.isEmpty) return;
    await _deleteReferencesInChunks(
      db,
      snap.docs.map((d) => d.reference).toList(growable: false),
    );
  }

  /// Records watched anime genres into `users/{uid}` (`genreCounts` + `favoriteGenre`)
  /// so favorite genre stays synced across devices via Cloud Firestore.
  Future<void> recordWatchedGenres({
    required String uid,
    required Iterable<String> genres,
  }) async {
    final db = _db;
    final userDoc = _userDoc(uid);
    if (db == null || userDoc == null) return;
    final cleanGenres = genres
        .map((g) => g.trim())
        .where((g) => g.isNotEmpty && g.length <= 64)
        .take(10)
        .toList(growable: false);
    if (cleanGenres.isEmpty) return;

    final ready = await _ensureUserDocExistsForCounterUpdate(uid);
    if (!ready) return;

    try {
      await db.runTransaction<void>((tx) async {
        final snap = await tx.get(userDoc);
        if (!snap.exists) return;
        final existing = snap.data()?['genreCounts'];
        final counts = <String, int>{};
        if (existing is Map) {
          existing.forEach((key, value) {
            if (key is! String || value is! num || !value.isFinite) return;
            final k = key.trim();
            final v = value.toInt();
            if (k.isNotEmpty && k.length <= 64 && v > 0) {
              counts[k] = v;
            }
          });
        }

        for (final genre in cleanGenres) {
          final count = counts[genre] ?? 0;
          if (count < 0x7fffffffffffffff) counts[genre] = count + 1;
        }

        // Keep map strictly bounded to 40 top genres (matching firestore.rules).
        final sorted = counts.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        final bounded = <String, int>{
          for (final entry in sorted.take(40)) entry.key: entry.value,
        };

        tx.update(userDoc, <String, dynamic>{
          'genreCounts': bounded,
          'favoriteGenre': sorted.first.key,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      });
    } catch (_) {
      // Best-effort sync; never interrupt video playback.
    }
  }
}
