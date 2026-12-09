import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef DownloadNotifActionCallback = void Function(
  String action,
  String downloadId,
);
typedef PipNotifActionCallback = void Function(String action);
typedef OpenRouteCallback = void Function(String route);

/// Native Android system notification bridge:
/// - Episode releases & schedule reminders (`BigPictureStyle`, `IMPORTANCE_HIGH`)
/// - Live download progress:
///   - Android 16+ (API 36+): Live Updates with `Notification.ProgressStyle`
///   - Android < 16 (API 24..35): `Notification.DecoratedCustomViewStyle`
abstract final class SystemNotificationService {
  static const MethodChannel _channel =
      MethodChannel('com.omnifylabs.anime.app/notifications');
  static const String _pushedIdsKey = 'omnime_system_pushed_ids_v1';

  static bool _handlerAttached = false;
  static DownloadNotifActionCallback? _downloadActionCallback;
  static PipNotifActionCallback? _pipActionCallback;
  static OpenRouteCallback? _openRouteCallback;

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static void _ensureMethodCallHandler() {
    if (_handlerAttached) return;
    _handlerAttached = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onDownloadAction') {
        final args = call.arguments;
        if (args is Map) {
          final action = args['action']?.toString() ?? '';
          final downloadId = args['downloadId']?.toString() ?? '';
          if (action.isNotEmpty && downloadId.isNotEmpty) {
            _downloadActionCallback?.call(action, downloadId);
          }
        }
      } else if (call.method == 'onPipNotificationAction') {
        final action = call.arguments?.toString() ?? '';
        if (action.isNotEmpty) {
          _pipActionCallback?.call(action);
        }
      } else if (call.method == 'onOpenRoute') {
        final route = call.arguments?.toString() ?? '';
        if (route.isNotEmpty) {
          _openRouteCallback?.call(route);
        }
      }
    });
  }

  static void setDownloadActionHandler(DownloadNotifActionCallback? callback) {
    _downloadActionCallback = callback;
    if (callback != null) _ensureMethodCallHandler();
  }

  static void setPipActionHandler(PipNotifActionCallback? callback) {
    _pipActionCallback = callback;
    if (callback != null) _ensureMethodCallHandler();
  }

  static void setOpenRouteHandler(OpenRouteCallback? callback) {
    _openRouteCallback = callback;
    if (callback != null) _ensureMethodCallHandler();
  }

  static int notificationIdForKey(String key) {
    final hash = key.hashCode & 0x7FFFFFFF;
    return hash == 0 ? 2001 : (2000 + (hash % 50000));
  }

  static Future<bool> hasPermission() async {
    if (!_isAndroid) return false;
    try {
      final granted = await _channel.invokeMethod<bool>('hasPermission');
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestPermission() async {
    if (!_isAndroid) return false;
    try {
      final granted = await _channel.invokeMethod<bool>('requestPermission');
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Ensures notification permission (prompting on Android 13+ if needed).
  static Future<bool> ensurePermission() async {
    if (!_isAndroid) return false;
    if (await hasPermission()) return true;
    return requestPermission();
  }

  /// Posts or updates a native live download progress notification:
  /// - Android 16+ (API 36+): Live Updates with `Notification.ProgressStyle`
  /// - Android < 16: `Notification.DecoratedCustomViewStyle` custom RemoteViews
  static Future<bool> showDownloadProgress({
    required String downloadId,
    required String animeTitle,
    required int episodeNumber,
    required String qualityLabel,
    required int progress,
    required int downloadedMb,
    required int totalMb,
    required int etaSeconds,
    required bool isPaused,
    String? posterUrl,
  }) async {
    if (!_isAndroid) return false;
    _ensureMethodCallHandler();
    try {
      final id = notificationIdForKey('dl_$downloadId');
      final posted = await _channel.invokeMethod<bool>(
        'showDownloadProgress',
        <String, dynamic>{
          'id': id,
          'downloadId': downloadId,
          'animeTitle': animeTitle,
          'episodeNumber': episodeNumber,
          'qualityLabel': qualityLabel,
          'progress': progress.clamp(0, 100),
          'downloadedMb': downloadedMb,
          'totalMb': totalMb,
          'etaSeconds': etaSeconds,
          'isPaused': isPaused,
          if (posterUrl != null && posterUrl.trim().isNotEmpty)
            'posterUrl': posterUrl.trim(),
        },
      );
      return posted ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> cancelDownloadNotification(String downloadId) async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>(
        'cancelNotification',
        <String, dynamic>{'id': notificationIdForKey('dl_$downloadId')},
      );
    } catch (_) {}
  }

  /// Displays or updates an ongoing rich notification while Pop-up Layar (PiP)
  /// playback is active, letting users pause/resume, open the player, or stop PiP.
  static Future<bool> showPipNotification({
    required String animeId,
    required String animeTitle,
    required int episodeNumber,
    required bool isPlaying,
    String? posterUrl,
    String? bannerUrl,
  }) async {
    if (!_isAndroid) return false;
    _ensureMethodCallHandler();
    try {
      final posted = await _channel.invokeMethod<bool>(
        'showPipNotification',
        <String, dynamic>{
          'animeId': animeId,
          'animeTitle': animeTitle,
          'episodeNumber': episodeNumber > 0 ? episodeNumber : 1,
          'isPlaying': isPlaying,
          if (posterUrl != null && posterUrl.trim().isNotEmpty)
            'posterUrl': posterUrl.trim(),
          if (bannerUrl != null && bannerUrl.trim().isNotEmpty)
            'bannerUrl': bannerUrl.trim(),
        },
      );
      return posted ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> cancelPipNotification() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('cancelPipNotification');
    } catch (_) {}
  }

  static Future<bool> isNotificationPushed(String stableKey) async {
    if (!_isAndroid || stableKey.trim().isEmpty) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final pushed = prefs.getStringList(_pushedIdsKey) ?? const <String>[];
      return pushed.contains(stableKey);
    } catch (_) {
      return false;
    }
  }

  /// Posts a real Android heads-up status bar notification with monochrome
  /// Omnime icon, category subText, poster thumbnail, and 16:9 BigPicture banner.
  static Future<bool> showNotification({
    required String stableKey,
    required String title,
    required String body,
    String? subText,
    String? posterUrl,
    String? bannerUrl,
    String? route,
    bool force = false,
  }) async {
    if (!_isAndroid) return false;
    _ensureMethodCallHandler();

    try {
      if (!force) {
        final prefs = await SharedPreferences.getInstance();
        final pushed = (prefs.getStringList(_pushedIdsKey) ?? const <String>[])
            .toSet();
        if (pushed.contains(stableKey)) return false;
        pushed.add(stableKey);
        final list = pushed.toList(growable: false);
        await prefs.setStringList(
          _pushedIdsKey,
          list.length > 100 ? list.sublist(list.length - 100) : list,
        );
      }

      final id = stableKey.hashCode & 0x7FFFFFFF;
      final posted = await _channel.invokeMethod<bool>(
        'showNotification',
        <String, dynamic>{
          'id': id == 0 ? 1001 : id,
          'title': title,
          'body': body,
          if (subText != null && subText.trim().isNotEmpty) 'subText': subText,
          if (posterUrl != null && posterUrl.trim().isNotEmpty)
            'posterUrl': posterUrl.trim(),
          if (bannerUrl != null && bannerUrl.trim().isNotEmpty)
            'bannerUrl': bannerUrl.trim(),
          if (route != null && route.trim().isNotEmpty) 'route': route.trim(),
        },
      );
      return posted ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Clears active Omnime notifications from the Android notification tray.
  static Future<void> cancelAll() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('cancelAll');
    } catch (_) {}
  }
}
