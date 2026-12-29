import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/auth/auth_service.dart';
import '../../../core/data/user_profile_repository.dart';
import '../../../core/models/user_profile_models.dart';
import '../../../core/network/network_status_provider.dart';

enum CloudSyncPhase { idle, syncing, synced, pending, offline, error }

class CloudSyncState {
  const CloudSyncState({
    this.phase = CloudSyncPhase.idle,
    this.lastSyncedAt,
    this.pendingCount = 0,
  });

  final CloudSyncPhase phase;
  final DateTime? lastSyncedAt;
  final int pendingCount;

  CloudSyncState copyWith({
    CloudSyncPhase? phase,
    DateTime? lastSyncedAt,
    int? pendingCount,
  }) {
    return CloudSyncState(
      phase: phase ?? this.phase,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      pendingCount: pendingCount ?? this.pendingCount,
    );
  }
}

/// Formats last cloud sync timestamp concisely in Indonesian.
String formatRelativeSyncTime(DateTime? timestamp, {DateTime? now}) {
  if (timestamp == null) return '';
  final refNow = now ?? DateTime.now();
  final diff = refNow.difference(timestamp);
  if (diff.inSeconds < 45) return 'Baru saja';
  if (diff.inMinutes < 60) return '${diff.inMinutes} mnt lalu';
  if (diff.inHours < 24) return '${diff.inHours} jam lalu';
  final d = timestamp.day.toString().padLeft(2, '0');
  final m = timestamp.month.toString().padLeft(2, '0');
  return '$d/$m';
}

class CloudSyncNotifier extends Notifier<CloudSyncState> {
  static String _lastSyncKeyFor(String uid) =>
      'omnime_last_synced_ms_v1_${base64Url.encode(utf8.encode(uid))}';

  @override
  CloudSyncState build() {
    final uid = ref.watch(_profileUidProvider);
    final isOffline = ref.watch(isOfflineProvider);
    if (uid == null) return const CloudSyncState();
    unawaited(_hydrate(uid, isOffline: isOffline));
    return CloudSyncState(
      phase: isOffline ? CloudSyncPhase.offline : CloudSyncPhase.idle,
    );
  }

  Future<void> _hydrate(String uid, {required bool isOffline}) async {
    DateTime? lastSynced;
    var pending = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      final ms = prefs.getInt(_lastSyncKeyFor(uid));
      if (ms != null && ms > 0) {
        lastSynced = DateTime.fromMillisecondsSinceEpoch(ms);
      }
    } catch (_) {}
    try {
      pending = await ref
          .read(userProfileRepositoryProvider)
          .countPendingCompletions(uid);
    } catch (_) {}
    if (ref.read(_profileUidProvider) != uid) return;
    if (state.phase == CloudSyncPhase.syncing) return;
    state = CloudSyncState(
      phase: isOffline
          ? CloudSyncPhase.offline
          : (pending > 0
              ? CloudSyncPhase.pending
              : (lastSynced != null
                  ? CloudSyncPhase.synced
                  : CloudSyncPhase.idle)),
      lastSyncedAt: lastSynced,
      pendingCount: pending,
    );
  }

  Future<({bool ok, bool offline, int pendingCount})> syncNow() async {
    if (state.phase == CloudSyncPhase.syncing) {
      return (ok: false, offline: false, pendingCount: state.pendingCount);
    }
    final user = ref.read(profileUserProvider);
    if (user == null) {
      return (ok: false, offline: false, pendingCount: 0);
    }
    final uid = user.uid;
    if (ref.read(isOfflineProvider)) {
      state = state.copyWith(phase: CloudSyncPhase.offline);
      return (ok: false, offline: true, pendingCount: state.pendingCount);
    }

    state = state.copyWith(phase: CloudSyncPhase.syncing);
    final repo = ref.read(userProfileRepositoryProvider);
    try {
      await Future.wait<void>([
        repo
            .ensureUserDocument(user)
            .timeout(const Duration(seconds: 8))
            .catchError((_) {}),
        repo
            .flushPendingCompletions(uid)
            .timeout(const Duration(seconds: 4))
            .catchError((_) {}),
        repo.refreshWatchData(uid).timeout(const Duration(seconds: 12)),
      ]);
      final pending = await repo.countPendingCompletions(uid);
      if (ref.read(_profileUidProvider) != uid) {
        return (ok: false, offline: false, pendingCount: pending);
      }
      final now = DateTime.now();
      if (pending == 0) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setInt(_lastSyncKeyFor(uid), now.millisecondsSinceEpoch);
        } catch (_) {}
      }
      state = CloudSyncState(
        phase: pending > 0 ? CloudSyncPhase.pending : CloudSyncPhase.synced,
        lastSyncedAt: pending == 0 ? now : state.lastSyncedAt,
        pendingCount: pending,
      );
      return (ok: pending == 0, offline: false, pendingCount: pending);
    } catch (_) {
      final pending = await repo.countPendingCompletions(uid);
      if (ref.read(_profileUidProvider) == uid) {
        state = state.copyWith(
          phase: CloudSyncPhase.error,
          pendingCount: pending,
        );
      }
      return (ok: false, offline: false, pendingCount: pending);
    }
  }
}

final cloudSyncProvider =
    NotifierProvider<CloudSyncNotifier, CloudSyncState>(
  CloudSyncNotifier.new,
);

final userProfileRepositoryProvider = Provider<UserProfileRepository>((ref) {
  return UserProfileRepository();
});

final profileUserProvider = Provider<User?>((ref) {
  final auth = ref.watch(authStateProvider).unwrapPrevious();
  return auth.isLoading
      ? ref.read(authServiceProvider).currentUser
      : auth.valueOrNull;
});

final _profileUidProvider = Provider<String?>((ref) {
  return ref.watch(profileUserProvider)?.uid;
});

/// Ensures the user's Firestore profile document exists whenever a Google session is active.
final userProfileBootstrapProvider = FutureProvider<void>((ref) async {
  final user = ref.watch(profileUserProvider);
  if (user == null) return;
  await ref.read(userProfileRepositoryProvider).ensureUserDocument(user);
});

final userProfileStatsProvider = StreamProvider<UserProfileStats?>((ref) {
  final uid = ref.watch(_profileUidProvider);
  if (uid == null) return Stream<UserProfileStats?>.value(null);
  ref.watch(userProfileBootstrapProvider);
  return ref.watch(userProfileRepositoryProvider).watchUserStats(uid);
});

final savedAnimeProvider = StreamProvider<List<SavedAnimeEntry>>((ref) {
  final uid = ref.watch(_profileUidProvider);
  if (uid == null) {
    return Stream<List<SavedAnimeEntry>>.value(const <SavedAnimeEntry>[]);
  }
  return ref.watch(userProfileRepositoryProvider).watchSavedAnime(uid);
});

final continueWatchingProvider = StreamProvider<List<WatchProgressEntry>>((ref) {
  final uid = ref.watch(_profileUidProvider);
  if (uid == null) {
    return Stream<List<WatchProgressEntry>>.value(
      const <WatchProgressEntry>[],
    );
  }
  return ref.watch(userProfileRepositoryProvider).watchContinueWatching(uid);
});

final watchHistoryProvider = StreamProvider<List<WatchHistoryEntry>>((ref) {
  final uid = ref.watch(_profileUidProvider);
  if (uid == null) {
    return Stream<List<WatchHistoryEntry>>.value(const <WatchHistoryEntry>[]);
  }
  return ref.watch(userProfileRepositoryProvider).watchHistory(uid);
});

final isAnimeSavedProvider = Provider.family<bool, String>((ref, animeId) {
  final saved = ref.watch(savedAnimeProvider).unwrapPrevious().valueOrNull ??
      const <SavedAnimeEntry>[];
  return saved.any((item) => item.id == animeId);
});
