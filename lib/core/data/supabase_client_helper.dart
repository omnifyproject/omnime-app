import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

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

/// Sends an authenticated request and retries once with a refreshed token on 401.
/// Returns `null` when no token is available.
Future<Response<dynamic>?> sendAuthedSupabaseRequest({
  required FirebaseIdTokenProvider tokenProvider,
  required Future<Response<dynamic>> Function(String token) send,
}) async {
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
