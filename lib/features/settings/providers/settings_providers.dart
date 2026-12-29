import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/services/fcm_notification_service.dart';

const String kOmnifyApiPublicUrl = 'https://anime.omnifylabs.sbs/';
const MethodChannel _deviceControlsChannel =
    MethodChannel('com.omnifylabs.anime.app/device_controls');
const String _kCachedApiVersionKey = 'omnime_cached_api_version_v1';

/// Reads the installed app version dynamically from Android PackageInfo
/// (matches `version:` in `pubspec.yaml` without manual edits).
final appVersionProvider = FutureProvider<String>((ref) async {
  try {
    final result = await _deviceControlsChannel
        .invokeMapMethod<String, dynamic>('getAppVersion');
    final version = result?['version']?.toString().trim() ?? '';
    if (version.isNotEmpty) return version;
  } catch (_) {
    // Headless widget tests or unsupported platforms.
  }
  return '-';
});

/// Fetches the live API version from `https://anime.omnifylabs.sbs/` and
/// caches the last known value locally for offline display.
final apiVersionProvider = FutureProvider<String>((ref) async {
  SharedPreferences? prefs;
  try {
    prefs = await SharedPreferences.getInstance();
  } catch (_) {}

  try {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
        headers: const <String, String>{'Accept': 'application/json'},
      ),
    );
    final response = await dio.get<dynamic>(kOmnifyApiPublicUrl);
    final body = response.data;
    if (body is Map) {
      final dataNode = body['data'];
      final rawVersion = (dataNode is Map ? dataNode['version'] : null) ??
          body['version'];
      final version = rawVersion?.toString().trim() ?? '';
      if (version.isNotEmpty) {
        final formatted = version.startsWith('v') ? version : 'v$version';
        try {
          await prefs?.setString(_kCachedApiVersionKey, formatted);
        } catch (_) {}
        return 'OmnifyAnime $formatted';
      }
    }
  } catch (_) {
    // Fall back to last cached API version when offline.
  }

  final cached = prefs?.getString(_kCachedApiVersionKey)?.trim() ?? '';
  if (cached.isNotEmpty) return 'OmnifyAnime $cached';
  return 'OmnifyAnime';
});

/// Opens an HTTPS URL in the user's external browser via native Android Intent.
Future<bool> openExternalHttpsUrl(String url) async {
  try {
    final opened = await _deviceControlsChannel.invokeMethod<bool>(
      'openExternalUrl',
      <String, dynamic>{'url': url},
    );
    return opened ?? false;
  } catch (_) {
    return false;
  }
}

enum DefaultVideoQuality {
  auto('Auto', 'Sesuaikan otomatis dengan kecepatan jaringan', null),
  p1080('1080p', 'Full HD · Tajam untuk layar besar & Wi-Fi', 1080),
  p720('720p', 'HD · Seimbang antara kualitas dan kuota', 720),
  p480('480p', 'SD · Hemat kuota seluler', 480),
  p360('360p', 'Ultra hemat · Lancar di jaringan lambat', 360);

  const DefaultVideoQuality(
    this.label,
    this.description,
    this.targetHeight,
  );

  final String label;
  final String description;
  final int? targetHeight;

  static DefaultVideoQuality fromName(String? raw) {
    for (final v in values) {
      if (v.name == raw || v.label == raw) return v;
    }
    return DefaultVideoQuality.auto;
  }
}

enum ScheduleTimezoneOption {
  wib('WIB · UTC+7', 'Waktu Indonesia Barat (Jakarta, Bandung, Surabaya)', 'WIB', 0),
  wita('WITA · UTC+8', 'Waktu Indonesia Tengah (Bali, Makassar, Balikpapan)', 'WITA', 1),
  wit('WIT · UTC+9', 'Waktu Indonesia Timur (Jayapura, Ambon)', 'WIT', 2),
  jst('JST · UTC+9', 'Waktu Tayang Jepang (Tokyo)', 'JST', 2);

  const ScheduleTimezoneOption(
    this.label,
    this.description,
    this.shortCode,
    this.hourOffsetFromWib,
  );

  final String label;
  final String description;
  final String shortCode;
  final int hourOffsetFromWib;

  static ScheduleTimezoneOption fromName(String? raw) {
    for (final v in values) {
      if (v.name == raw || v.label == raw) return v;
    }
    return ScheduleTimezoneOption.wib;
  }
}

class AppSettingsState {
  const AppSettingsState({
    this.defaultQuality = DefaultVideoQuality.auto,
    this.autoNextEpisode = true,
    this.wifiOnlyDownload = true,
    this.timezone = ScheduleTimezoneOption.wib,
    this.quietHoursEnabled = false,
    this.quietHoursStartHour = 23,
    this.quietHoursEndHour = 7,
  });

  final DefaultVideoQuality defaultQuality;
  final bool autoNextEpisode;
  final bool wifiOnlyDownload;
  final ScheduleTimezoneOption timezone;
  final bool quietHoursEnabled;
  final int quietHoursStartHour;
  final int quietHoursEndHour;

  String get quietHoursLabel =>
      '${quietHoursStartHour.toString().padLeft(2, '0')}:00–${quietHoursEndHour.toString().padLeft(2, '0')}:00';

  AppSettingsState copyWith({
    DefaultVideoQuality? defaultQuality,
    bool? autoNextEpisode,
    bool? wifiOnlyDownload,
    ScheduleTimezoneOption? timezone,
    bool? quietHoursEnabled,
    int? quietHoursStartHour,
    int? quietHoursEndHour,
  }) {
    return AppSettingsState(
      defaultQuality: defaultQuality ?? this.defaultQuality,
      autoNextEpisode: autoNextEpisode ?? this.autoNextEpisode,
      wifiOnlyDownload: wifiOnlyDownload ?? this.wifiOnlyDownload,
      timezone: timezone ?? this.timezone,
      quietHoursEnabled: quietHoursEnabled ?? this.quietHoursEnabled,
      quietHoursStartHour: (quietHoursStartHour ?? this.quietHoursStartHour).clamp(0, 23),
      quietHoursEndHour: (quietHoursEndHour ?? this.quietHoursEndHour).clamp(0, 23),
    );
  }
}

/// Persistent preferences controller for `15 / Pengaturan Aplikasi - Omnime`.
class AppSettingsNotifier extends Notifier<AppSettingsState> {
  static const String _keyQuality = 'omnime_pref_default_quality_v1';
  static const String _keyAutoNext = 'omnime_pref_auto_next_v1';
  static const String _keyWifiOnly = 'omnime_pref_wifi_only_dl_v1';
  static const String _keyTimezone = 'omnime_pref_timezone_v1';

  @override
  AppSettingsState build() {
    unawaited(_hydrate());
    return const AppSettingsState();
  }

  Future<void> _hydrate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final quality = DefaultVideoQuality.fromName(prefs.getString(_keyQuality));
      final autoNext = prefs.getBool(_keyAutoNext) ?? true;
      final wifiOnly = prefs.getBool(_keyWifiOnly) ?? true;
      final tz = ScheduleTimezoneOption.fromName(prefs.getString(_keyTimezone));
      final quietEnabled = prefs.getBool(kQuietHoursEnabledPrefKey) ?? false;
      final quietStart = (prefs.getInt(kQuietHoursStartPrefKey) ?? 23).clamp(0, 23);
      final quietEnd = (prefs.getInt(kQuietHoursEndPrefKey) ?? 7).clamp(0, 23);
      state = AppSettingsState(
        defaultQuality: quality,
        autoNextEpisode: autoNext,
        wifiOnlyDownload: wifiOnly,
        timezone: tz,
        quietHoursEnabled: quietEnabled,
        quietHoursStartHour: quietStart,
        quietHoursEndHour: quietEnd,
      );
    } catch (_) {
      // Safe no-op in headless widget tests.
    }
  }

  Future<void> setDefaultQuality(DefaultVideoQuality quality) async {
    state = state.copyWith(defaultQuality: quality);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyQuality, quality.name);
    } catch (_) {}
  }

  Future<void> setAutoNextEpisode(bool enabled) async {
    state = state.copyWith(autoNextEpisode: enabled);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyAutoNext, enabled);
    } catch (_) {}
  }

  Future<void> setWifiOnlyDownload(bool enabled) async {
    state = state.copyWith(wifiOnlyDownload: enabled);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyWifiOnly, enabled);
    } catch (_) {}
  }

  Future<void> setTimezone(ScheduleTimezoneOption tz) async {
    state = state.copyWith(timezone: tz);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyTimezone, tz.name);
    } catch (_) {}
  }

  Future<void> setQuietHours({
    bool? enabled,
    int? startHour,
    int? endHour,
  }) async {
    final next = state.copyWith(
      quietHoursEnabled: enabled,
      quietHoursStartHour: startHour,
      quietHoursEndHour: endHour,
    );
    state = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kQuietHoursEnabledPrefKey, next.quietHoursEnabled);
      await prefs.setInt(kQuietHoursStartPrefKey, next.quietHoursStartHour);
      await prefs.setInt(kQuietHoursEndPrefKey, next.quietHoursEndHour);
    } catch (_) {}
  }

  Future<void> resetAllPreferences() async {
    state = const AppSettingsState();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_keyQuality);
      await prefs.remove(_keyAutoNext);
      await prefs.remove(_keyWifiOnly);
      await prefs.remove(_keyTimezone);
      await prefs.remove(kQuietHoursEnabledPrefKey);
      await prefs.remove(kQuietHoursStartPrefKey);
      await prefs.remove(kQuietHoursEndPrefKey);
    } catch (_) {}
  }
}

final appSettingsProvider =
    NotifierProvider<AppSettingsNotifier, AppSettingsState>(
  AppSettingsNotifier.new,
);
