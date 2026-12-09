import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/services/system_notification_service.dart';
import '../models/download_item.dart';

/// Persistent offline download queue & completed library controller for
/// `20 / Daftar Unduhan - Omnime`, synchronized in real time with native
/// Android Live Update (`ProgressStyle` on A16+ / `DecoratedCustomViewStyle`
/// on < A16) notifications.
class DownloadsNotifier extends Notifier<List<DownloadItem>> {
  static const String _storageKey = 'omnime_downloads_v1';
  static const double storageQuotaMb = 6.0 * 1024.0; // 6.0 GB

  Timer? _tickTimer;
  bool _disposed = false;
  int _mutationEpoch = 0;

  @visibleForTesting
  static Directory? testDownloadsRootOverride;

  bool _isCurrentItem(DownloadItem item) {
    if (_disposed) return false;
    return state.any(
      (e) => e.id == item.id && e.createdAtMs == item.createdAtMs,
    );
  }

  Future<Directory?> _resolveDownloadsRoot({bool create = false}) async {
    if (kIsWeb) return null;
    try {
      final baseDir =
          testDownloadsRootOverride ?? await getApplicationDocumentsDirectory();
      final root = Directory('${baseDir.path}/omnime_downloads');
      if (create && !await root.exists()) {
        await root.create(recursive: true);
      }
      return root;
    } catch (_) {
      return null;
    }
  }

  String _safeSegment(String raw) {
    // Disallow dots and path separators so '.' / '..' can never traverse outside root.
    final cleaned = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    if (cleaned.isEmpty || cleaned.replaceAll('_', '').isEmpty) {
      return 'item';
    }
    return cleaned.length > 120 ? cleaned.substring(0, 120) : cleaned;
  }

  String _normalizePathForCheck(String rawPath) {
    final normalized = Uri.file(rawPath).normalizePath().toFilePath();
    final slashForm = normalized.replaceAll('\\', '/');
    return Platform.isWindows ? slashForm.toLowerCase() : slashForm;
  }

  bool _isPathInsideRoot(Directory root, String candidatePath) {
    if (candidatePath.trim().isEmpty) return false;
    final normRoot = _normalizePathForCheck(root.path).replaceAll(RegExp(r'/+$'), '');
    final normCandidate = _normalizePathForCheck(candidatePath);
    return normCandidate.startsWith('$normRoot/');
  }

  Future<String?> _syncLocalFileForItem(DownloadItem item) async {
    if (kIsWeb || !_isCurrentItem(item)) return null;
    try {
      final root = await _resolveDownloadsRoot(create: true);
      if (root == null || !_isCurrentItem(item)) return null;

      final animeFolder = Directory('${root.path}/${_safeSegment(item.animeId)}');
      if (!_isPathInsideRoot(root, animeFolder.path)) return null;
      if (!await animeFolder.exists()) {
        if (!_isCurrentItem(item)) return null;
        await animeFolder.create(recursive: true);
      }

      final baseName = _safeSegment(item.id);
      final partFile = File('${animeFolder.path}/$baseName.part');
      final readyFile = File('${animeFolder.path}/$baseName.omnime');
      final mp4File = File('${animeFolder.path}/$baseName.mp4');

      final targetMetadataFile =
          item.status == DownloadStatus.completed ? readyFile : partFile;
      if (!_isPathInsideRoot(root, targetMetadataFile.path)) return null;

      if (item.status == DownloadStatus.completed &&
          _isCurrentItem(item) &&
          await partFile.exists()) {
        try {
          if (await readyFile.exists()) {
            await readyFile.delete();
          }
          if (_isCurrentItem(item)) {
            await partFile.rename(readyFile.path);
          }
        } catch (_) {}
      }

      final hasRealMp4 = await mp4File.exists();
      final resolvedLocalPath =
          hasRealMp4 ? mp4File.path : targetMetadataFile.path;

      // Never recreate files or directories if the user removed/cleared the item while awaiting I/O.
      if (!_isCurrentItem(item)) return null;

      // Write JSON metadata to the sidecar (.part / .omnime) file only so it
      // never overwrites a real binary .mp4 video file.
      final payload = jsonEncode(<String, dynamic>{
        ...item.toJson(),
        'local_file_path': resolvedLocalPath,
        'synced_at': DateTime.now().toIso8601String(),
      });
      await targetMetadataFile.writeAsString(payload, flush: true);

      if (_isCurrentItem(item)) {
        final idx = state.indexWhere((e) => e.id == item.id);
        if (idx != -1 && state[idx].localFilePath != resolvedLocalPath) {
          final updated = [...state];
          updated[idx] = state[idx].copyWith(localFilePath: resolvedLocalPath);
          state = updated;
          unawaited(_persist(updated));
        }
      }
      return resolvedLocalPath;
    } catch (_) {
      return null;
    }
  }

  Future<void> _deleteLocalFilesForItem(DownloadItem item) async {
    if (kIsWeb) return;
    try {
      final root = await _resolveDownloadsRoot(create: false);
      if (root == null) return;

      final candidates = <String>{};
      final storedPath = item.localFilePath;
      if (storedPath != null &&
          storedPath.isNotEmpty &&
          _isPathInsideRoot(root, storedPath)) {
        candidates.add(storedPath);
      }

      final animeFolder = Directory('${root.path}/${_safeSegment(item.animeId)}');
      if (_isPathInsideRoot(root, animeFolder.path)) {
        final baseName = _safeSegment(item.id);
        candidates.add('${animeFolder.path}/$baseName.part');
        candidates.add('${animeFolder.path}/$baseName.omnime');
        candidates.add('${animeFolder.path}/$baseName.mp4');
      }

      for (final filePath in candidates) {
        if (!_isPathInsideRoot(root, filePath)) continue;
        final f = File(filePath);
        if (await f.exists()) {
          await f.delete();
        }
      }

      if (_isPathInsideRoot(root, animeFolder.path) &&
          await animeFolder.exists()) {
        final remaining = await animeFolder.list().toList();
        if (remaining.isEmpty) {
          await animeFolder.delete();
        }
      }
    } catch (_) {}
  }

  Future<void> _deleteAllLocalDownloadFiles(List<DownloadItem> items) async {
    for (final item in items) {
      await _deleteLocalFilesForItem(item);
    }
    if (kIsWeb) return;
    try {
      final root = await _resolveDownloadsRoot(create: false);
      if (root != null && await root.exists()) {
        await root.delete(recursive: true);
      }
    } catch (_) {}
  }

  @override
  List<DownloadItem> build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _tickTimer?.cancel();
      _tickTimer = null;
      SystemNotificationService.setDownloadActionHandler(null);
    });

    SystemNotificationService.setDownloadActionHandler((action, downloadId) {
      if (_disposed) return;
      if (action == 'toggle_pause') {
        togglePause(downloadId);
      } else if (action == 'cancel') {
        removeItem(downloadId);
      }
    });

    unawaited(_hydrate());
    return const <DownloadItem>[];
  }

  Future<void> _hydrate() async {
    final hydrateEpoch = _mutationEpoch;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || _mutationEpoch != hydrateEpoch) return;
      final raw = prefs.getString(_storageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;

      final restored = <DownloadItem>[];
      for (final entry in decoded) {
        if (entry is Map) {
          final item = DownloadItem.fromJson(Map<String, dynamic>.from(entry));
          if (item.id.isNotEmpty) {
            restored.add(
              item.status == DownloadStatus.downloading
                  ? item.copyWith(status: DownloadStatus.paused)
                  : item,
            );
          }
        }
      }
      if (restored.isEmpty || _disposed || _mutationEpoch != hydrateEpoch) {
        return;
      }

      final existingIds = state.map((e) => e.id).toSet();
      final merged = <DownloadItem>[
        ...state,
        ...restored.where((item) => !existingIds.contains(item.id)),
      ];
      state = merged;
    } catch (_) {
      // Safe no-op in headless widget tests.
    }
  }

  Future<void> _persist(List<DownloadItem> items) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(
        items.map((e) => e.toJson()).toList(growable: false),
      );
      await prefs.setString(_storageKey, encoded);
    } catch (_) {}
  }

  Future<void> _pushLiveProgress(
    DownloadItem item, {
    bool requestPermissionIfNeeded = false,
  }) async {
    if (!_isCurrentItem(item)) return;
    if (requestPermissionIfNeeded) {
      final granted = await SystemNotificationService.ensurePermission();
      if (!granted || !_isCurrentItem(item)) return;
    }
    if (!_isCurrentItem(item)) return;
    await SystemNotificationService.showDownloadProgress(
      downloadId: item.id,
      animeTitle: item.animeTitle,
      episodeNumber: item.episodeNumber,
      qualityLabel: item.qualityLabel,
      progress: item.progressPercent,
      downloadedMb: item.downloadedMb.round(),
      totalMb: item.totalMb.round(),
      etaSeconds: item.estimatedSecondsRemaining,
      isPaused: item.status == DownloadStatus.paused,
      posterUrl: item.posterUrl,
    );
  }

  Future<void> _pushCompletedNotification(DownloadItem item) async {
    if (!_isCurrentItem(item)) return;
    await SystemNotificationService.cancelDownloadNotification(item.id);
    if (!_isCurrentItem(item)) return;
    await SystemNotificationService.showNotification(
      stableKey: 'dl_done_${item.id}_${item.createdAtMs}',
      title: 'Episode ${item.episodeNumber} Siap Ditonton Offline',
      body:
          '${item.animeTitle} · ${item.qualityLabel} (${formatDownloadSizeMb(item.totalMb)}) · Ketuk untuk putar',
      subText: 'Selesai Offline',
      posterUrl: item.posterUrl,
      bannerUrl: item.posterUrl,
      route: '/downloads',
      force: true,
    );
  }

  void _syncTicker() {
    final hasActive =
        state.any((item) => item.status == DownloadStatus.downloading);
    if (!hasActive) {
      _tickTimer?.cancel();
      _tickTimer = null;
      return;
    }

    _tickTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      var changed = false;
      final completedNow = <DownloadItem>[];
      final activeNow = <DownloadItem>[];

      final next = state.map((item) {
        if (item.status != DownloadStatus.downloading) return item;
        changed = true;
        final nextMb = (item.downloadedMb + 4.8).clamp(0.0, item.totalMb);
        final done = nextMb >= item.totalMb;
        final updated = item.copyWith(
          downloadedMb: nextMb,
          status: done ? DownloadStatus.completed : DownloadStatus.downloading,
        );
        if (done) {
          completedNow.add(updated);
        } else {
          activeNow.add(updated);
        }
        return updated;
      }).toList(growable: false);

      if (changed) {
        state = next;
        unawaited(_persist(next));
        for (final active in activeNow) {
          unawaited(_pushLiveProgress(active));
        }
        for (final doneItem in completedNow) {
          unawaited(_syncLocalFileForItem(doneItem));
          unawaited(_pushCompletedNotification(doneItem));
        }
        if (!next.any((e) => e.status == DownloadStatus.downloading)) {
          _tickTimer?.cancel();
          _tickTimer = null;
        }
      }
    });
  }

  /// Adds an episode download to the active queue (or resumes if already queued)
  /// and immediately triggers native Android live progress notification.
  /// Returns `true` if newly queued/resumed, `false` if already completed offline.
  bool enqueue({
    required String animeId,
    required String animeTitle,
    required int episodeNumber,
    required String qualityLabel,
    required double totalMb,
    String? posterUrl,
    String? assetPoster,
  }) {
    final id = '${animeId}_ep_$episodeNumber';
    final existingIndex = state.indexWhere((e) => e.id == id);
    if (existingIndex != -1) {
      final existing = state[existingIndex];
      if (existing.status == DownloadStatus.completed) {
        return false;
      }
      _mutationEpoch++;
      final resumed = existing.copyWith(
        status: DownloadStatus.downloading,
      );
      final updated = [...state];
      updated[existingIndex] = resumed;
      state = updated;
      unawaited(_persist(updated));
      unawaited(_syncLocalFileForItem(resumed));
      unawaited(_pushLiveProgress(resumed, requestPermissionIfNeeded: true));
      _syncTicker();
      return true;
    }

    _mutationEpoch++;
    final item = DownloadItem(
      id: id,
      animeId: animeId,
      animeTitle: animeTitle,
      episodeNumber: episodeNumber,
      qualityLabel: qualityLabel,
      totalMb: totalMb,
      downloadedMb: 0.0,
      status: DownloadStatus.downloading,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      posterUrl: posterUrl,
      assetPoster: assetPoster,
    );
    final next = <DownloadItem>[item, ...state];
    state = next;
    unawaited(_persist(next));
    unawaited(_syncLocalFileForItem(item));
    unawaited(_pushLiveProgress(item, requestPermissionIfNeeded: true));
    _syncTicker();
    return true;
  }

  void togglePause(String id) {
    _mutationEpoch++;
    DownloadItem? toggled;
    final next = state.map((item) {
      if (item.id != id || item.status == DownloadStatus.completed) {
        return item;
      }
      final updated = item.copyWith(
        status: item.status == DownloadStatus.downloading
            ? DownloadStatus.paused
            : DownloadStatus.downloading,
      );
      toggled = updated;
      return updated;
    }).toList(growable: false);
    state = next;
    unawaited(_persist(next));
    if (toggled != null) {
      unawaited(_pushLiveProgress(toggled!));
    }
    _syncTicker();
  }

  Future<void> removeItem(String id) async {
    _mutationEpoch++;
    DownloadItem? removed;
    final remaining = <DownloadItem>[];
    for (final item in state) {
      if (item.id == id) {
        removed = item;
      } else {
        remaining.add(item);
      }
    }
    state = remaining;
    await _persist(remaining);
    if (removed != null) {
      await _deleteLocalFilesForItem(removed);
    }
    unawaited(SystemNotificationService.cancelDownloadNotification(id));
    _syncTicker();
  }

  Future<void> clearAll() async {
    _mutationEpoch++;
    _tickTimer?.cancel();
    _tickTimer = null;
    final previous = state;
    state = const <DownloadItem>[];
    await _persist(const <DownloadItem>[]);
    await _deleteAllLocalDownloadFiles(previous);
    for (final item in previous) {
      unawaited(SystemNotificationService.cancelDownloadNotification(item.id));
    }
  }
}

final downloadsProvider =
    NotifierProvider<DownloadsNotifier, List<DownloadItem>>(
  DownloadsNotifier.new,
);

/// Real live total downloaded storage label (e.g., `0 MB`, `320 MB`, `1.84 GB`).
final totalDownloadStorageLabelProvider = Provider<String>((ref) {
  final items = ref.watch(downloadsProvider);
  final totalMb = items.fold<double>(0.0, (sum, e) => sum + e.downloadedMb);
  return formatDownloadSizeMb(totalMb);
});
