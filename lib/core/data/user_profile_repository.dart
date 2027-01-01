import 'dart:async';

import '../../features/profile/services/watch_stats_service.dart';
import '../../features/streak/models/mission_models.dart';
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

/// Supabase-backed repository for watch data, bookmarks, history, and profile
/// aggregate stats. Optionally migrates legacy Firestore data once via pure
/// HTTPS REST when `ENABLE_LEGACY_FIRESTORE_MIGRATION=true`.
class UserProfileRepository {
  UserProfileRepository({
    this._watchArchive,
    SupabaseWatchStore? supabaseStore,
    WatchCompletionOutbox? completionOutbox,
    this._enableLegacyFirestoreMigration = _envLegacyFirestoreMigration,
  }) : _supabase = supabaseStore ?? SupabaseWatchStore.fromEnvironment(),
       _completionOutbox = completionOutbox ?? WatchCompletionOutbox();

  static const bool _envLegacyFirestoreMigration = bool.fromEnvironment(
    'ENABLE_LEGACY_FIRESTORE_MIGRATION',
  );

  static const int maxSavedAnimeItems = 100;
  static const int maxContinueWatchingItems = 10;
  static const int maxWatchHistoryItems = 60;

  FirestoreWatchArchive? _watchArchive;
  final SupabaseWatchStore? _supabase;
  final WatchCompletionOutbox _completionOutbox;
  final bool _enableLegacyFirestoreMigration;

  final _completionFlushes = <String, Future<void>>{};
  final _readyUids = <String>{};
  final _migrationTasks = <String, Future<SupabaseWatchStore?>>{};

  // Concurrent retries can finish out of order; only the newest request may
  // mutate the shared progress row for a given account/title.
  final _latestProgressWrite =
      <(String, String), ({Object nonce, int episode, String? playback})>{};

  bool get isReady => _supabase?.isConfigured ?? false;

  /// Sanitizes an anime identifier into a safe bounded document/row ID.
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

  static String? _sanitizeHttpsUrl(String? rawUrl) {
    final trimmed = rawUrl?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (trimmed.length > 2048 || trimmed.contains(RegExp(r'\s'))) return null;
    if (!trimmed.startsWith('https://')) return null;
    return trimmed;
  }

  Future<SupabaseWatchStore?> _ensureStoreReady(String uid) async {
    final sb = _supabase;
    if (sb == null || !sb.isConfigured || uid.trim().isEmpty) return null;
    if (_readyUids.contains(uid)) return sb;
    final task = _migrationTasks.putIfAbsent(uid, () => _resolveStore(uid, sb));
    try {
      return await task;
    } finally {
      if (identical(_migrationTasks[uid], task)) {
        _migrationTasks.remove(uid);
      }
    }
  }

  Future<SupabaseWatchStore> _resolveStore(
    String uid,
    SupabaseWatchStore sb,
  ) async {
    var state = await sb.readMigration(uid);
    Map<String, dynamic>? legacyUserDoc;
    var didImport = false;

    if (state == null) {
      if (!_enableLegacyFirestoreMigration) {
        state = await sb.claimMigration(uid, wantsImport: false);
      } else {
        final archive = _watchArchive ??= FirestoreWatchArchive.forDefaultApp();
        if (archive == null) {
          throw StateError('Legacy Firestore archive is unavailable');
        } else {
          legacyUserDoc = await archive.readUserDoc(uid);
          var hasLegacy = legacyUserDoc != null;
          if (!hasLegacy) {
            for (final col in const [
              'saved',
              'watch_progress',
              'watch_history',
            ]) {
              final probe = await archive.page(uid, col, after: null, limit: 1);
              if (probe.isNotEmpty) {
                hasLegacy = true;
                break;
              }
            }
          }
          state = await sb.claimMigration(uid, wantsImport: hasLegacy);
        }
      }
    }

    if (state.status == 'paused') {
      throw StateError('Watch migration is paused');
    }

    const collections = ['saved', 'watch_progress', 'watch_history'];
    const pageSize = 100;
    while (!state!.isReady) {
      if (state.status != 'importing') {
        throw StateError('Watch migration is paused');
      }
      final archive = _enableLegacyFirestoreMigration
          ? (_watchArchive ??= FirestoreWatchArchive.forDefaultApp())
          : null;
      if (archive == null) {
        throw StateError(
          'Legacy Firestore migration is disabled in this build',
        );
      }
      didImport = true;
      final collection = collections.firstWhere(
        (name) => !state!.finished.contains(name),
      );
      final cursor = state.cursors[collection];
      final page = await archive.page(
        uid,
        collection,
        after: cursor,
        limit: pageSize,
      );
      final List<Object> entries = switch (collection) {
        'saved' =>
          page
              .map((row) => SavedAnimeEntry.fromLegacyMap(row.id, row.data))
              .toList(),
        'watch_progress' =>
          page
              .map((row) => WatchProgressEntry.fromLegacyMap(row.id, row.data))
              .toList(),
        _ =>
          page
              .map((row) => WatchHistoryEntry.fromLegacyMap(row.id, row.data))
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

    if (didImport) {
      legacyUserDoc ??= await (_watchArchive ??=
              FirestoreWatchArchive.forDefaultApp())
          ?.readUserDoc(uid)
          .catchError((Object _) => null);
      final rawCounts = legacyUserDoc?['genreCounts'];
      if (rawCounts is Map && rawCounts.isNotEmpty) {
        final ranked = rawCounts.entries
            .where((e) => e.value is num && (e.value as num) > 0)
            .toList()
          ..sort((a, b) => (b.value as num).compareTo(a.value as num));
        final topGenres = ranked
            .map((e) => e.key.toString().trim())
            .where((g) => g.isNotEmpty && g.length <= 64)
            .take(10)
            .toList(growable: false);
        if (topGenres.isNotEmpty) {
          await sb
              .recordWatchedGenres(uid, topGenres)
              .catchError((Object _) {});
        }
      }
    }

    _readyUids.add(uid);
    return sb;
  }

  Stream<List<T>> _watchList<T>(
    String uid,
    Stream<List<T>> Function(SupabaseWatchStore) onSupabase,
  ) {
    final sb = _supabase;
    if (sb == null || !sb.isConfigured || uid.trim().isEmpty) {
      return Stream<List<T>>.value(List<T>.empty());
    }
    return Stream.multi((sink) {
      StreamSubscription<List<T>>? rows;
      Timer? retry;
      var cancelled = false;

      Future<void> bind() async {
        retry?.cancel();
        await rows?.cancel();
        if (cancelled) return;
        try {
          final store = await _ensureStoreReady(uid);
          if (cancelled) return;
          if (store == null) {
            sink.add(List<T>.empty());
            return;
          }
          rows = onSupabase(store).listen(
            sink.add,
            onError: sink.addError,
          );
        } catch (error, stack) {
          if (cancelled) return;
          sink.addError(error, stack);
          retry = Timer(const Duration(seconds: 10), () => unawaited(bind()));
        }
      }

      unawaited(bind());
      sink.onCancel = () async {
        cancelled = true;
        retry?.cancel();
        await rows?.cancel();
      };
    });
  }

  /// Streams owner aggregate profile stats from Supabase `get_my_profile_stats`.
  Stream<UserProfileStats?> watchUserStats(String uid) {
    final sb = _supabase;
    if (sb == null || !sb.isConfigured || uid.trim().isEmpty) {
      return Stream<UserProfileStats?>.value(null);
    }
    return sb.watchProfileStats(uid);
  }

  Future<void> refreshProfileStats(String uid) async {
    final sb = _supabase;
    if (sb == null || !sb.isConfigured || uid.trim().isEmpty) return;
    await sb.fetchProfileStats(uid);
  }

  /// Streams bookmarked anime from Supabase `public.saved_anime`.
  Stream<List<SavedAnimeEntry>> watchSavedAnime(String uid) =>
      _watchList(uid, (store) => store.watchSavedAnime(uid));

  /// Streams active continue-watching items from Supabase `public.watch_progress`.
  Stream<List<WatchProgressEntry>> watchContinueWatching(String uid) =>
      _watchList(uid, (store) => store.watchContinueWatching(uid));

  /// Streams completed watch history from Supabase `public.watch_history`.
  Stream<List<WatchHistoryEntry>> watchHistory(String uid) =>
      _watchList(uid, (store) => store.watchHistory(uid));

  Future<void> refreshWatchData(String uid) async {
    unawaited(flushPendingCompletions(uid));
    final store = await _ensureStoreReady(uid);
    if (store == null) return;
    await Future.wait([
      store.refreshSavedAnime(uid),
      store.refreshContinueWatching(uid),
      store.refreshWatchHistory(uid),
      store.fetchProfileStats(uid).catchError((Object _) => null),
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
    final sb = await _ensureStoreReady(uid);
    if (sb == null) return false;
    return sb.toggleSavedAnime(uid, item, docId: docId);
  }

  Future<void> removeSavedAnime(String uid, String animeId) async {
    final docId = safeDocId(animeId);
    if (docId.isEmpty) return;
    final sb = await _ensureStoreReady(uid);
    if (sb == null) return;
    await sb.removeSavedAnime(uid, docId);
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
        final store = await _ensureStoreReady(uid);
        if (store != null) {
          final state = await store.readPlaybackState(uid, docId);
          playback._revision = state.revision;
          playback._generation = state.generation;
          playback._fromSupabase = true;
        }
      } catch (_) {
        // Never fetch a replacement revision when a delayed checkpoint retries.
      }
    }();
    return playback;
  }

  /// Saves active playback progress to Supabase `public.watch_progress`.
  Future<void> saveWatchProgress({
    required String uid,
    required WatchProgressEntry entry,
    WatchPlayback? playback,
  }) async {
    unawaited(flushPendingCompletions(uid));
    final docId = safeDocId(entry.animeId);
    if (docId.isEmpty ||
        (playback != null &&
            !playback.matches(uid, docId, entry.episodeNumber))) {
      return;
    }
    final key = (uid, docId);
    final token = _latestProgressWrite[key] = (
      nonce: Object(),
      episode: entry.episodeNumber,
      playback: playback?.id,
    );
    try {
      final sb = await _ensureStoreReady(uid);
      if (sb == null) return;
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
    } finally {
      if (_latestProgressWrite[key] == token) _latestProgressWrite.remove(key);
    }
  }

  /// Records completion immediately or queues it durably in the local outbox.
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

  List<CompletedMissionNotice> takeCompletionMissions(String uid) =>
      _supabase?.takeCompletionMissions(uid) ??
      const <CompletedMissionNotice>[];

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
          break;
        }
      }
    } catch (_) {
      // Leave the outbox intact if device storage is temporarily unavailable.
    }
  }

  Future<void> _commitCompletion(WatchCompletion event) async {
    final sb = await _ensureStoreReady(event.uid);
    if (sb == null) {
      throw StateError('Watch completion store unavailable');
    }
    final applied = await sb.recordCompletedEpisode(
      uid: event.uid,
      docId: event.animeId,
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
    unawaited(sb.fetchProfileStats(event.uid).catchError((Object _) => null));
  }

  Future<void> clearWatchHistory(String uid) async {
    await LocalWatchBackup.clearAllForUid(uid);
    final sb = await _ensureStoreReady(uid);
    if (sb == null) return;
    await sb.clearWatchHistory(uid);
  }

  void resetSessionCaches(String uid) {
    final cleanId = uid.trim();
    if (cleanId.isEmpty) return;
    _readyUids.remove(cleanId);
    _supabase?.clearMemoryCaches(cleanId);
  }

  Future<void> clearSavedAnime(String uid) async {
    final sb = await _ensureStoreReady(uid);
    if (sb == null) return;
    await sb.clearSavedAnime(uid);
  }

  /// Records watched anime genres into Supabase `public.user_stats`.
  Future<void> recordWatchedGenres({
    required String uid,
    required Iterable<String> genres,
  }) async {
    final sb = _supabase;
    if (sb == null || !sb.isConfigured || uid.trim().isEmpty) return;
    try {
      await sb.recordWatchedGenres(uid, genres);
    } catch (_) {
      // Best-effort sync; never interrupt video playback.
    }
  }
}
