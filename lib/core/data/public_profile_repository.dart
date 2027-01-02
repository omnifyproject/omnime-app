import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/public_profile_models.dart';
import 'supabase_client_helper.dart';

final class PublicProfileException implements Exception {
  const PublicProfileException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// Manages text-only `public_profiles` and optional WebP media uploads via R2 Worker.
class PublicProfileRepository {
  PublicProfileRepository({
    String? supabaseUrl,
    String? supabaseAnonKey,
    String? mediaUploadUrl,
    Dio? dio,
    FirebaseIdTokenProvider? tokenProvider,
  }) : _supabaseUrl = normalizeHttpsBaseUrl(supabaseUrl ?? _envSupabaseUrl),
       _supabaseAnonKey = (supabaseAnonKey ?? _envSupabaseAnonKey).trim(),
       _mediaUploadUrl = normalizeHttpsBaseUrl(
         mediaUploadUrl ?? _envMediaUploadUrl,
       ),
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 20),
               validateStatus: (status) => status != null && status < 600,
             ),
           ),
       _tokenProvider = tokenProvider ?? defaultFirebaseIdTokenProvider;

  static const String _envSupabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _envSupabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
  );
  static const String _envMediaUploadUrl = String.fromEnvironment(
    'MEDIA_UPLOAD_URL',
  );
  static const String _envMediaPublicBaseUrl = String.fromEnvironment(
    'MEDIA_PUBLIC_BASE_URL',
  );

  static const int maxBannerBytes = 512000; // 500 KB
  static const int maxAvatarBytes = 153600; // 150 KB

  final String _supabaseUrl;
  final String _supabaseAnonKey;
  final String _mediaUploadUrl;
  final Dio _dio;
  final FirebaseIdTokenProvider _tokenProvider;

  bool get isSupabaseConfigured =>
      _supabaseUrl.isNotEmpty && _supabaseAnonKey.isNotEmpty;

  bool get isMediaUploadConfigured => _mediaUploadUrl.isNotEmpty;

  Future<Response<dynamic>> _authedRequest(
    Future<Response<dynamic>> Function(String token) send,
  ) async {
    final res = await sendAuthedSupabaseRequest(
      tokenProvider: _tokenProvider,
      send: send,
    );
    if (res == null) {
      throw const PublicProfileException('Silakan masuk akun terlebih dahulu.');
    }
    return res;
  }

  Map<String, String> _supabaseHeaders(String token, {String? prefer}) =>
      buildSupabaseHeaders(
        anonKey: _supabaseAnonKey,
        token: token,
        prefer: prefer,
      );

  static String _cacheKeyFor(String uid) =>
      accountCacheKey('omnime_public_profile_v1', uid);

  Future<PublicProfile?> readCachedProfile(String userId) async {
    final cleanId = userId.trim();
    if (cleanId.isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKeyFor(cleanId));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final parsed = PublicProfile.fromSupabaseJson(asStringMap(decoded));
      return parsed.userId == cleanId ? parsed : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeCachedProfile(PublicProfile profile) async {
    final cleanId = profile.userId.trim();
    if (cleanId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = profile.toUpsertPayload()
        ..['banner_blocked'] = profile.bannerBlocked
        ..['updated_at'] = profile.updatedAt?.toIso8601String();
      await prefs.setString(_cacheKeyFor(cleanId), jsonEncode(payload));
    } catch (_) {}
  }

  /// Returns `null` if unconfigured, missing, or private to another user.
  Future<PublicProfile?> fetchProfile(String userId) async {
    final cleanId = userId.trim();
    if (cleanId.isEmpty || !isSupabaseConfigured) return null;
    final res = await _authedRequest(
      (token) => _dio.get<dynamic>(
        '$_supabaseUrl/rest/v1/public_profiles',
        queryParameters: <String, String>{
          'select':
              'user_id,display_name,avatar_url,banner_ref,banner_blocked,bio,is_public,favorite_picks,updated_at',
          'user_id': 'eq.$cleanId',
          'limit': '1',
        },
        options: Options(headers: _supabaseHeaders(token)),
      ),
    );
    final status = res.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      throw PublicProfileException(
        'Gagal memuat profil publik.',
        statusCode: status,
      );
    }
    final data = res.data;
    if (data is List && data.isNotEmpty && data.first is Map) {
      final parsed = PublicProfile.fromSupabaseJson(
        asStringMap(data.first as Map),
      );
      await writeCachedProfile(parsed);
      return parsed;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cacheKeyFor(cleanId));
    } catch (_) {}
    return null;
  }

  Future<PublicProfile> saveProfile(PublicProfile profile) async {
    if (!isSupabaseConfigured) {
      throw const PublicProfileException('Supabase belum dikonfigurasi.');
    }
    final payload = profile.toUpsertPayload();
    final res = await _authedRequest(
      (token) => _dio.post<dynamic>(
        '$_supabaseUrl/rest/v1/public_profiles',
        queryParameters: const <String, String>{'on_conflict': 'user_id'},
        data: payload,
        options: Options(
          headers: _supabaseHeaders(
            token,
            prefer: 'resolution=merge-duplicates,return=representation',
          ),
        ),
      ),
    );
    final status = res.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      throw PublicProfileException(
        status == 403
            ? 'Tidak punya izin menyimpan profil ini.'
            : 'Gagal menyimpan pengaturan profil publik.',
        statusCode: status,
      );
    }
    final data = res.data;
    PublicProfile saved = profile;
    if (data is List && data.isNotEmpty && data.first is Map) {
      saved = PublicProfile.fromSupabaseJson(asStringMap(data.first as Map));
    } else if (data is Map) {
      saved = PublicProfile.fromSupabaseJson(asStringMap(data));
    }
    await writeCachedProfile(saved);
    return saved;
  }

  static final RegExp _googleAvatarHostRe = RegExp(
    r'^lh\d+\.googleusercontent\.com$',
  );

  static String? _hostOf(String? rawUrl) {
    final normalized = normalizeHttpsBaseUrl(rawUrl ?? '');
    if (normalized.isEmpty) return null;
    final host = Uri.tryParse(normalized)?.host.toLowerCase();
    return (host != null && host.isNotEmpty) ? host : null;
  }

  /// Accepts `/media/avatars/` only from the configured upload Worker host and
  /// `/avatars/` from the configured public media host (or any non-Google host
  /// when `MEDIA_PUBLIC_BASE_URL` is unset, preserving custom domains).
  static bool isManagedAvatarUrl(
    String? raw, {
    String? mediaUploadUrl,
    String? mediaPublicBaseUrl,
  }) {
    final url = sanitizePublicHttpsUrl(raw);
    if (url == null) return false;
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    if (_googleAvatarHostRe.hasMatch(host) ||
        host == 'googleusercontent.com' ||
        host.endsWith('.googleusercontent.com')) {
      return false;
    }
    if (uri.path.startsWith('/media/avatars/')) {
      final uploadHost = _hostOf(mediaUploadUrl ?? _envMediaUploadUrl);
      return uploadHost != null && host == uploadHost;
    }
    if (uri.path.startsWith('/avatars/')) {
      final publicHost = _hostOf(mediaPublicBaseUrl ?? _envMediaPublicBaseUrl);
      return publicHost == null || host == publicHost;
    }
    return false;
  }

  static bool isValidWebp(Uint8List bytes) {
    if (bytes.lengthInBytes < 20) return false;
    final riff = String.fromCharCodes(bytes.sublist(0, 4));
    final webp = String.fromCharCodes(bytes.sublist(8, 12));
    if (riff != 'RIFF' || webp != 'WEBP') return false;
    final view = ByteData.sublistView(bytes);
    if (view.getUint32(4, Endian.little) + 8 != bytes.lengthInBytes) {
      return false;
    }
    final first = String.fromCharCodes(bytes.sublist(12, 16));
    if (first != 'VP8 ' && first != 'VP8L' && first != 'VP8X') return false;
    var offset = 12;
    var hasImageChunk = false;
    while (offset < bytes.lengthInBytes) {
      if (offset + 8 > bytes.lengthInBytes) return false;
      final tag = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final size = view.getUint32(offset + 4, Endian.little);
      final dataStart = offset + 8;
      final padded = size + (size & 1);
      if (dataStart + padded > bytes.lengthInBytes) return false;
      if (tag == 'ANIM' || tag == 'ANMF') return false;
      if (tag == 'VP8X') {
        if (offset != 12 || size != 10 || (bytes[dataStart] & 0x02) != 0) {
          return false;
        }
      } else if (tag == 'VP8 ' || tag == 'VP8L') {
        hasImageChunk = true;
      }
      offset = dataStart + padded;
    }
    return hasImageChunk;
  }

  /// Max 500 KB static WebP.
  Future<String> uploadBannerWebp(Uint8List webpBytes) =>
      _uploadWebp(
        path: '/banner',
        bytes: webpBytes,
        maxBytes: maxBannerBytes,
        label: 'banner',
        limitLabel: '500 KB',
      );

  /// Max 150 KB static WebP.
  Future<String> uploadAvatarWebp(Uint8List webpBytes) =>
      _uploadWebp(
        path: '/avatar',
        bytes: webpBytes,
        maxBytes: maxAvatarBytes,
        label: 'foto profil',
        limitLabel: '150 KB',
      );

  Future<String> _uploadWebp({
    required String path,
    required Uint8List bytes,
    required int maxBytes,
    required String label,
    required String limitLabel,
  }) async {
    if (!isMediaUploadConfigured) {
      throw PublicProfileException('Upload $label belum diaktifkan.');
    }
    if (bytes.isEmpty || bytes.lengthInBytes > maxBytes) {
      throw PublicProfileException(
        'Ukuran $label melebihi batas $limitLabel.',
      );
    }
    if (!isValidWebp(bytes)) {
      throw const PublicProfileException(
        'Format gambar harus WebP statis yang valid.',
      );
    }

    final res = await _authedRequest(
      (token) => _dio.post<dynamic>(
        '$_mediaUploadUrl$path',
        data: Stream<List<int>>.fromIterable(<List<int>>[bytes]),
        options: Options(
          headers: <String, String>{
            'Authorization': 'Bearer $token',
            'Content-Type': 'image/webp',
            'Content-Length': bytes.lengthInBytes.toString(),
          },
        ),
      ),
    );
    final status = res.statusCode ?? 0;
    if (status == 429) {
      final retryAfter = res.headers.value('retry-after');
      final wait = retryAfter != null && retryAfter.isNotEmpty
          ? ' ($retryAfter detik)'
          : '';
      throw PublicProfileException(
        'Terlalu cepat mengganti $label. Coba lagi sebentar$wait.',
        statusCode: status,
      );
    }
    if (status == 413) {
      throw PublicProfileException(
        'Ukuran $label melebihi batas $limitLabel.',
        statusCode: 413,
      );
    }
    if (status < 200 || status >= 300) {
      throw PublicProfileException(
        'Gagal mengunggah $label. Coba lagi nanti.',
        statusCode: status,
      );
    }
    final data = res.data;
    final url = data is Map ? sanitizePublicHttpsUrl(data['url']?.toString()) : null;
    if (url == null) {
      throw PublicProfileException('Respons upload $label tidak valid.');
    }
    return url;
  }

  /// No-op when `MEDIA_UPLOAD_URL` is unset.
  Future<void> deleteBanner() => _deleteAsset('/banner', 'banner');

  /// No-op when `MEDIA_UPLOAD_URL` is unset.
  Future<void> deleteAvatar() => _deleteAsset('/avatar', 'foto profil');

  Future<void> _deleteAsset(String path, String label) async {
    if (!isMediaUploadConfigured) return;
    final res = await _authedRequest(
      (token) => _dio.delete<dynamic>(
        '$_mediaUploadUrl$path',
        options: Options(
          headers: <String, String>{'Authorization': 'Bearer $token'},
        ),
      ),
    );
    final status = res.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      throw PublicProfileException(
        'Gagal menghapus $label dari penyimpanan.',
        statusCode: status,
      );
    }
  }
}
