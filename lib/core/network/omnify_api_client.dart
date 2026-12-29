import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_service.dart';
import '../config/app_config.dart';
import '../security/network_security_guard.dart';

const int kMinRetryAfterSeconds = 1;
const int kMaxRetryAfterSeconds = 900;
const int kDefaultRateLimitSeconds = 60;
const int kDefaultAccountCooldownSeconds = 900;

final class RateLimitException implements Exception {
  const RateLimitException({
    required this.retryAfterSeconds,
    required this.isAccountCooldown,
    required this.message,
  });

  final int retryAfterSeconds;
  final bool isAccountCooldown;
  final String message;

  @override
  String toString() => message;
}

/// Parses RFC 9110 Retry-After (seconds or HTTP-date) and clamps to [1, 900]s
/// so a malformed or oversized header cannot lock the app out indefinitely.
int parseRetryAfterSeconds(
  String? raw, {
  DateTime? now,
  int defaultSeconds = kDefaultRateLimitSeconds,
}) {
  final fallback = defaultSeconds.clamp(
    kMinRetryAfterSeconds,
    kMaxRetryAfterSeconds,
  );
  final trimmed = raw?.trim() ?? '';
  if (trimmed.isEmpty) return fallback;

  final asInt = int.tryParse(trimmed);
  if (asInt != null) {
    return asInt.clamp(kMinRetryAfterSeconds, kMaxRetryAfterSeconds);
  }

  try {
    final target = HttpDate.parse(trimmed);
    final diff = target.difference(now ?? DateTime.now()).inSeconds;
    return diff.clamp(kMinRetryAfterSeconds, kMaxRetryAfterSeconds);
  } on HttpException {
    return fallback;
  } on FormatException {
    return fallback;
  }
}

String formatRateLimitMessage(int retryAfterSeconds) {
  final safe = retryAfterSeconds.clamp(
    kMinRetryAfterSeconds,
    kMaxRetryAfterSeconds,
  );
  if (safe < 60) {
    return 'Terlalu banyak permintaan. Coba lagi dalam $safe detik.';
  }
  final minutes = (safe / 60).ceil();
  return 'Terlalu banyak permintaan. Coba lagi dalam $minutes menit.';
}

RateLimitException? extractRateLimitException(Object? error) {
  if (error is RateLimitException) return error;
  if (error is DioException && error.error is RateLimitException) {
    return error.error as RateLimitException;
  }
  return null;
}

bool isAccountCooldownResponse(dynamic responseData) {
  if (responseData is! Map) return false;
  final errorNode = responseData['error'];
  if (errorNode is Map) {
    return errorNode['code']?.toString().trim() == 'USER_TEMP_BANNED';
  }
  return responseData['code']?.toString().trim() == 'USER_TEMP_BANNED';
}

/// UID-scoped cooldown gate for `USER_TEMP_BANNED` responses.
/// Regular endpoint 429s never arm this gate so other endpoints stay usable.
class RateLimitCooldownGate {
  String? _uid;
  DateTime? _until;

  void record({
    required String? uid,
    required int retryAfterSeconds,
    DateTime? now,
  }) {
    final safe = retryAfterSeconds.clamp(
      kMinRetryAfterSeconds,
      kMaxRetryAfterSeconds,
    );
    _uid = uid;
    _until = (now ?? DateTime.now()).add(Duration(seconds: safe));
  }

  void clear() {
    _uid = null;
    _until = null;
  }

  int? remainingSecondsFor(String? currentUid, {DateTime? now}) {
    final until = _until;
    if (until == null) return null;
    if (currentUid != _uid) {
      clear();
      return null;
    }
    final remaining = until.difference(now ?? DateTime.now()).inSeconds;
    if (remaining <= 0) {
      clear();
      return null;
    }
    return remaining.clamp(kMinRetryAfterSeconds, kMaxRetryAfterSeconds);
  }
}

/// Creates a Dio interceptor handling 401 JWT refresh (once) and 429/Retry-After
/// without auto-retrying rate-limited responses.
InterceptorsWrapper createOmnifyAuthInterceptor({
  required AuthService authService,
  required Dio dio,
  required RateLimitCooldownGate cooldownGate,
  Future<NetworkSecurityStatus> Function()? ensureSafe,
}) {
  final checkSafe = ensureSafe ?? NetworkSecurityService.ensureSafe;
  return InterceptorsWrapper(
    onRequest: (options, handler) async {
      final targetUri = options.uri;
      if (targetUri.scheme.toLowerCase() != 'https' ||
          targetUri.host.trim().isEmpty) {
        return handler.reject(
          DioException(
            requestOptions: options,
            type: DioExceptionType.cancel,
            message: 'Koneksi API harus menggunakan HTTPS.',
          ),
        );
      }
      final security = await checkSafe();
      if (security.isBlocked) {
        return handler.reject(
          DioException(
            requestOptions: options,
            type: DioExceptionType.cancel,
            error: NetworkSecurityBlockedException(security),
            message: security.title,
          ),
        );
      }
      final activeUid = authService.currentUser?.uid;
      final remaining = cooldownGate.remainingSecondsFor(activeUid);
      if (remaining != null) {
        final rateLimitErr = RateLimitException(
          retryAfterSeconds: remaining,
          isAccountCooldown: true,
          message: formatRateLimitMessage(remaining),
        );
        return handler.reject(
          DioException(
            requestOptions: options,
            type: DioExceptionType.cancel,
            error: rateLimitErr,
            message: rateLimitErr.message,
          ),
        );
      }
      final jwt = await authService.getIdToken();
      if (authService.isFirebaseReady && (jwt == null || jwt.isEmpty)) {
        return handler.reject(
          DioException(
            requestOptions: options,
            type: DioExceptionType.cancel,
            message: 'Sesi Google diperlukan sebelum mengakses API.',
          ),
        );
      }
      if (AppConfig.isApiConfigured) {
        options.headers['X-App-Id'] = AppConfig.omnifyAppId;
      }
      if (jwt != null && jwt.isNotEmpty) {
        options.headers['Authorization'] = 'Bearer $jwt';
      }
      handler.next(options);
    },
    onError: (error, handler) async {
      final statusCode = error.response?.statusCode;
      if (statusCode == 429) {
        final isCooldown = isAccountCooldownResponse(error.response?.data);
        final retryAfter = parseRetryAfterSeconds(
          error.response?.headers.value('retry-after'),
          defaultSeconds: isCooldown
              ? kDefaultAccountCooldownSeconds
              : kDefaultRateLimitSeconds,
        );
        if (isCooldown) {
          cooldownGate.record(
            uid: authService.currentUser?.uid,
            retryAfterSeconds: retryAfter,
          );
        }
        final rateLimitErr = RateLimitException(
          retryAfterSeconds: retryAfter,
          isAccountCooldown: isCooldown,
          message: formatRateLimitMessage(retryAfter),
        );
        return handler.next(
          error.copyWith(
            error: rateLimitErr,
            message: rateLimitErr.message,
          ),
        );
      }

      final request = error.requestOptions;
      final isUnauthorized = statusCode == 401;
      final alreadyRetried = request.extra['_jwtRetried'] == true;

      if (isUnauthorized && !alreadyRetried) {
        final freshToken = await authService.getIdToken(forceRefresh: true);
        if (freshToken != null && freshToken.isNotEmpty) {
          request.extra['_jwtRetried'] = true;
          request.headers['Authorization'] = 'Bearer $freshToken';
          try {
            final retried = await dio.fetch<dynamic>(request);
            return handler.resolve(retried);
          } on DioException catch (retryError) {
            return handler.next(retryError);
          }
        }
      }
      handler.next(error);
    },
  );
}

/// Creates the Dio client wired for Omnify Anime Option 3 auth:
/// - `X-App-Id`: public client identifier issued by `@omnifylabs1_bot`
/// - `Authorization: Bearer <Firebase JWT>`: verified by `omnify-anime` JWKS
/// - Anti-Proxy / Anti-VPN: forces DIRECT sockets and rejects requests while
///   any VPN, Proxy, or traffic-capture tunnel (e.g. Reqable) is active.
final omnifyDioProvider = Provider<Dio>((ref) {
  final authService = ref.watch(authServiceProvider);
  final cooldownGate = RateLimitCooldownGate();

  final dio = Dio(
    BaseOptions(
      baseUrl: AppConfig.omnifyBaseUrl,
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 18),
      headers: const <String, String>{
        'Accept': 'application/json',
      },
    ),
  );

  if (!kIsWeb) {
    final adapter = dio.httpClientAdapter;
    if (adapter is IOHttpClientAdapter) {
      adapter.createHttpClient = () {
        final client = HttpClient();
        // Force direct connections, bypassing any OS HTTP/HTTPS proxy.
        client.findProxy = (_) => 'DIRECT';
        client.maxConnectionsPerHost = 12;
        // Keep sockets warm longer so a paused→resume action reuses the TLS
        // session instead of paying a fresh ~75ms handshake per request.
        client.idleTimeout = const Duration(seconds: 90);
        client.connectionTimeout = const Duration(seconds: 8);
        return client;
      };
    }
  }

  dio.interceptors.add(
    createOmnifyAuthInterceptor(
      authService: authService,
      dio: dio,
      cooldownGate: cooldownGate,
    ),
  );

  return dio;
});
