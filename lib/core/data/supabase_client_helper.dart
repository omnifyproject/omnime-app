import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../security/network_security_guard.dart';

typedef FirebaseIdTokenProvider = Future<String?> Function({bool forceRefresh});

/// Accepts only `https://` base URLs with a valid host and trims trailing slashes.
String normalizeHttpsBaseUrl(String raw) {
  final trimmed = raw.trim().replaceAll(RegExp(r'/+$'), '');
  if (trimmed.isEmpty || !trimmed.startsWith('https://')) return '';
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasAuthority || uri.host.isEmpty) return '';
  return trimmed;
}

Future<String?> defaultFirebaseIdTokenProvider({
  bool forceRefresh = false,
}) async {
  if (Firebase.apps.isEmpty) return null;
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return null;
  return user.getIdToken(forceRefresh);
}

Map<String, String> buildSupabaseHeaders({
  required String anonKey,
  required String token,
  String? accept,
  bool includeContentType = true,
  String? prefer,
}) => <String, String>{
  'apikey': anonKey,
  'Authorization': 'Bearer $token',
  'Accept': ?accept,
  if (includeContentType) 'Content-Type': 'application/json',
  'Prefer': ?prefer,
};

Map<String, dynamic> asStringMap(Map<dynamic, dynamic> raw) =>
    raw.map((k, v) => MapEntry(k.toString(), v));

String encodeAccountKey(String uid) => base64Url.encode(utf8.encode(uid.trim()));

String accountCacheKey(String prefix, String uid) =>
    '${prefix}_${encodeAccountKey(uid)}';

/// Rejects non-HTTPS, >512 chars, whitespace, and control chars to match Postgres `CHECK`s.
String? sanitizeWatchHttpsUrl(String? rawUrl, {int maxLen = 512}) {
  final trimmed = rawUrl?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  if (trimmed.length > maxLen ||
      trimmed.contains(RegExp(r'\s')) ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(trimmed)) {
    return null;
  }
  if (!trimmed.startsWith('https://')) return null;
  return trimmed;
}

String clampRequiredText(String? raw, int maxLen, String fallback) {
  final trimmed = raw?.trim() ?? '';
  final effective = trimmed.isEmpty ? fallback : trimmed;
  return effective.length > maxLen ? effective.substring(0, maxLen) : effective;
}

String? clampNullableText(String? raw, int maxLen) {
  final trimmed = raw?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed.length > maxLen ? trimmed.substring(0, maxLen) : trimmed;
}

List<String> sanitizeGenres(Iterable<String> raw) {
  final out = <String>[];
  for (final entry in raw) {
    final clean = entry.trim();
    if (clean.isEmpty) continue;
    out.add(clean.length > 64 ? clean.substring(0, 64) : clean);
    if (out.length >= 20) break;
  }
  return out;
}

/// Sends an authenticated request and retries once with a refreshed token on 401.
/// Returns `null` when no token is available.
Future<Response<dynamic>?> sendAuthedSupabaseRequest({
  required FirebaseIdTokenProvider tokenProvider,
  required Future<Response<dynamic>> Function(String token) send,
}) async {
  final sec = await NetworkSecurityService.ensureSafe();
  if (sec.isBlocked) {
    throw StateError('Koneksi diblokir saat VPN atau proxy aktif.');
  }
  final token = (await tokenProvider())?.trim();
  if (token == null || token.isEmpty) return null;
  final res = await send(token);
  if (res.statusCode == 401) {
    final refreshed = (await tokenProvider(forceRefresh: true))?.trim();
    if (refreshed != null && refreshed.isNotEmpty && refreshed != token) {
      return send(refreshed);
    }
  }
  return res;
}
