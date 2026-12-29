import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Metadata for a newer Omnime release published on GitHub Releases.
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.tagName,
    required this.releaseTitle,
    required this.releaseNotes,
    required this.downloadUrl,
    required this.isDirectApk,
    this.apkFileName,
    this.apkSizeBytes,
  });

  final String currentVersion;
  final String latestVersion;
  final String tagName;
  final String releaseTitle;
  final String releaseNotes;
  final String downloadUrl;
  final bool isDirectApk;
  final String? apkFileName;
  final int? apkSizeBytes;

  String? get formattedApkSize {
    final bytes = apkSizeBytes;
    if (bytes == null || bytes <= 0) return null;
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}

enum AppUpdateCheckStatus {
  updateAvailable,
  upToDate,
  throttledOrSkipped,
  failed,
}

class AppUpdateCheckResult {
  const AppUpdateCheckResult({
    required this.status,
    this.info,
    this.currentVersion,
    this.errorMessage,
  });

  final AppUpdateCheckStatus status;
  final AppUpdateInfo? info;
  final String? currentVersion;
  final String? errorMessage;
}

class AppReleaseNotesResult {
  const AppReleaseNotesResult({
    required this.version,
    required this.notes,
    this.fromCache = false,
  });

  final String version;
  final String notes;
  final bool fromCache;
}

/// Checks `github.com/omnifyproject/omnime-app` Releases for newer APK builds.
class AppUpdateService {
  AppUpdateService._();

  static const String _repoOwner = 'omnifyproject';
  static const String _repoName = 'omnime-app';
  static const String latestReleaseApiUrl =
      'https://api.github.com/repos/$_repoOwner/$_repoName/releases/latest';
  static const String _kLastCheckedMsKey = 'omnime_update_last_checked_ms_v1';
  static const String _kSkippedTagKey = 'omnime_update_skipped_tag_v1';
  static const String _kReleaseNotesCachePrefix = 'omnime_release_notes_cache_v1_';
  static const Duration _autoCheckCooldown = Duration(hours: 6);
  static const MethodChannel _deviceControlsChannel = MethodChannel(
    'com.omnifylabs.anime.app/device_controls',
  );

  // Keep Android build numbers out of release precedence.
  static final _semanticVersion = RegExp(
    r'^[vV]?(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})'
    r'(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$',
  );
  static final _leadingZero = RegExp(r'^0\d+$');

  static Version? _parseVersion(String label) {
    final match = _semanticVersion.firstMatch(label.trim());
    if (match == null) return null;
    final pre = match[4];
    if (pre != null && pre.split('.').any(_leadingZero.hasMatch)) return null;
    return Version(
      int.parse(match[1]!), int.parse(match[2]!), int.parse(match[3]!), pre: pre,
    );
  }

  @visibleForTesting
  static bool isNewerVersion(String candidate, String current) {
    final next = _parseVersion(candidate);
    final installed = _parseVersion(current);
    return next != null && installed != null && next.compareTo(installed) > 0;
  }

  static final _versionTag = RegExp(
    r'^[vV]?\d{1,9}\.\d{1,9}\.\d{1,9}(?:\+\d+)?$',
  );

  static bool isAllowedReleaseUrl(String rawUrl, {String? apkTag}) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'github.com' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return false;
    }
    const prefix = '/$_repoOwner/$_repoName/releases/';
    if (!uri.path.startsWith(prefix)) return false;
    final pieces = uri.path.substring(prefix.length).split('/');
    if (pieces.length == 1) return apkTag == null && pieces.first == 'latest';
    if (!_versionTag.hasMatch(pieces[1])) return false;
    if (pieces.first == 'tag') return apkTag == null && pieces.length == 2;
    return pieces.first == 'download' &&
        pieces.length == 3 &&
        (apkTag == null || pieces[1] == apkTag) &&
        RegExp(
          r'^[a-z0-9_.+-]+\.apk$',
          caseSensitive: false,
        ).hasMatch(pieces.last);
  }

  static Future<String?> readInstalledVersion() async {
    try {
      final result = await _deviceControlsChannel
          .invokeMapMethod<String, dynamic>('getAppVersion');
      final version = result?['version']?.toString().trim() ?? '';
      return version.isNotEmpty ? version : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> skipVersionTag(String tagName) async {
    final clean = tagName.trim();
    if (clean.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kSkippedTagKey, clean);
    } catch (_) {}
  }

  static String _normalizeVersionLabel(String raw) {
    var clean = raw.trim();
    if (clean.startsWith('v') || clean.startsWith('V')) {
      clean = clean.substring(1);
    }
    final plusIdx = clean.indexOf('+');
    if (plusIdx >= 0) clean = clean.substring(0, plusIdx);
    return clean;
  }

  static String _cleanReleaseNotes(String rawBody) {
    final lines = rawBody
        .replaceAll('\r\n', '\n')
        .split('\n')
        .map((l) => l.trimRight())
        .toList();
    final cleaned = lines.join('\n').trim();
    if (cleaned.isEmpty) {
      return 'Peningkatan stabilitas, perbaikan bug, dan optimalisasi performa Omnime.';
    }
    return cleaned.length > 2200
        ? '${cleaned.substring(0, 2200).trimRight()}…'
        : cleaned;
  }

  static final _releaseNotesTag = RegExp(
    r'^v(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})'
    r'(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$',
  );

  /// Fetches release notes for the currently installed app version from GitHub
  /// Releases, falling back to cached notes or an honest unavailable message.
  static Future<AppReleaseNotesResult> fetchCurrentReleaseNotes({
    String? versionOverride,
    HttpClientAdapter? releaseAdapter,
  }) async {
    final currentRaw = versionOverride?.trim().isNotEmpty == true
        ? versionOverride!.trim()
        : await readInstalledVersion();
    final versionLabel = (currentRaw == null || currentRaw.isEmpty)
        ? '-'
        : _normalizeVersionLabel(currentRaw);
    final tag = 'v$versionLabel';
    if (versionLabel == '-' || !_releaseNotesTag.hasMatch(tag)) {
      return AppReleaseNotesResult(
        version: versionLabel,
        notes: 'Catatan rilis untuk versi ini belum tersedia.',
      );
    }

    SharedPreferences? prefs;
    String? cached;
    try {
      prefs = await SharedPreferences.getInstance();
      cached = prefs.getString('$_kReleaseNotesCachePrefix$tag')?.trim();
    } catch (_) {}

    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 6),
        headers: const <String, String>{
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'Omnime-App',
        },
      ),
    );
    if (releaseAdapter != null) dio.httpClientAdapter = releaseAdapter;
    try {
      final url =
          'https://api.github.com/repos/$_repoOwner/$_repoName/releases/tags/$tag';
      final response = await dio.get<dynamic>(url);
      final data = response.data;
      if (data is Map) {
        final rawBody = data['body']?.toString().trim() ?? '';
        if (rawBody.isNotEmpty) {
          final cleaned = _cleanReleaseNotes(rawBody);
          try {
            await prefs?.setString('$_kReleaseNotesCachePrefix$tag', cleaned);
          } catch (_) {}
          return AppReleaseNotesResult(
            version: versionLabel,
            notes: cleaned,
          );
        }
      }
    } catch (_) {
      // Fall back to local cache or unavailable message when offline/unpublished.
    } finally {
      dio.close();
    }

    if (cached != null && cached.isNotEmpty) {
      return AppReleaseNotesResult(
        version: versionLabel,
        notes: cached,
        fromCache: true,
      );
    }
    return AppReleaseNotesResult(
      version: versionLabel,
      notes: 'Catatan rilis untuk v$versionLabel belum tersedia. Periksa koneksi internet lalu coba lagi.',
    );
  }

  /// Checks GitHub Releases for a newer version.
  ///
  /// When [manual] is false, enforces a 6-hour cooldown and respects the
  /// user's "Lewati versi ini" choice.
  static Future<AppUpdateCheckResult> checkForUpdate({
    bool manual = false,
    HttpClientAdapter? releaseAdapter,
  }) async {
    final currentRaw = await readInstalledVersion();
    if (currentRaw == null || currentRaw.isEmpty) {
      return const AppUpdateCheckResult(
        status: AppUpdateCheckStatus.failed,
        errorMessage: 'Versi aplikasi tidak dapat dibaca.',
      );
    }
    final currentVersion = _normalizeVersionLabel(currentRaw);
    final installedVersion = _parseVersion(currentRaw);
    if (installedVersion == null) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.failed,
        currentVersion: currentVersion,
        errorMessage: 'Format versi aplikasi tidak valid.',
      );
    }

    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}

    if (!manual && prefs != null) {
      final lastMs = prefs.getInt(_kLastCheckedMsKey) ?? 0;
      if (lastMs > 0) {
        final elapsed = DateTime.now().millisecondsSinceEpoch - lastMs;
        if (elapsed >= 0 && elapsed < _autoCheckCooldown.inMilliseconds) {
          return AppUpdateCheckResult(
            status: AppUpdateCheckStatus.throttledOrSkipped,
            currentVersion: currentVersion,
          );
        }
      }
    }

    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 6),
        headers: const <String, String>{
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'Omnime-App',
        },
      ),
    );
    if (releaseAdapter != null) dio.httpClientAdapter = releaseAdapter;
    try {
      final response = await dio.get<dynamic>(latestReleaseApiUrl);
      final data = response.data;
      if (data is! Map) {
        return AppUpdateCheckResult(
          status: AppUpdateCheckStatus.failed,
          currentVersion: currentVersion,
          errorMessage: 'Format respon pembaruan tidak valid.',
        );
      }

      final tagName = data['tag_name']?.toString().trim() ?? '';
      final releaseVersion = _parseVersion(tagName);
      if (releaseVersion == null || !_versionTag.hasMatch(tagName) || data['prerelease'] == true) {
        return AppUpdateCheckResult(
          status: AppUpdateCheckStatus.failed,
          currentVersion: currentVersion,
          errorMessage: 'Tag versi pembaruan tidak valid.',
        );
      }

      try {
        await prefs?.setInt(
          _kLastCheckedMsKey,
          DateTime.now().millisecondsSinceEpoch,
        );
      } catch (_) {}

      if (releaseVersion.compareTo(installedVersion) <= 0) {
        return AppUpdateCheckResult(
          status: AppUpdateCheckStatus.upToDate,
          currentVersion: currentVersion,
        );
      }

      if (!manual && prefs != null) {
        final skipped = prefs.getString(_kSkippedTagKey)?.trim() ?? '';
        if (skipped.isNotEmpty && skipped == tagName) {
          return AppUpdateCheckResult(
            status: AppUpdateCheckStatus.throttledOrSkipped,
            currentVersion: currentVersion,
          );
        }
      }

      String? apkUrl;
      String? apkName;
      int? apkSize;
      final assets = data['assets'];
      if (assets is List) {
        for (final item in assets) {
          if (item is! Map) continue;
          final name = item['name']?.toString().trim() ?? '';
          final url = item['browser_download_url']?.toString().trim() ?? '';
          if (name.toLowerCase().endsWith('.apk') &&
              isAllowedReleaseUrl(url, apkTag: tagName)) {
            apkUrl = url;
            apkName = name;
            apkSize = (item['size'] as num?)?.toInt();
            break;
          }
        }
      }

      final htmlUrl = data['html_url']?.toString().trim() ?? '';
      final resolvedUrl =
          apkUrl ??
          (isAllowedReleaseUrl(htmlUrl)
              ? htmlUrl
              : 'https://github.com/$_repoOwner/$_repoName/releases/latest');

      final rawTitle = data['name']?.toString().trim() ?? '';
      final rawBody = data['body']?.toString() ?? '';

      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.updateAvailable,
        currentVersion: currentVersion,
        info: AppUpdateInfo(
          currentVersion: currentVersion,
          latestVersion: _normalizeVersionLabel(tagName),
          tagName: tagName,
          releaseTitle: rawTitle.isNotEmpty
              ? rawTitle
              : 'Omnime $tagName Tersedia',
          releaseNotes: _cleanReleaseNotes(rawBody),
          downloadUrl: resolvedUrl,
          isDirectApk: apkUrl != null,
          apkFileName: apkName,
          apkSizeBytes: apkSize,
        ),
      );
    } catch (_) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.failed,
        currentVersion: currentVersion,
        errorMessage: 'Gagal memeriksa pembaruan. Periksa koneksi internetmu.',
      );
    } finally {
      dio.close();
    }
  }
}
