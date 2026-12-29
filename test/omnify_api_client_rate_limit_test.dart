import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/core/auth/auth_service.dart';
import 'package:omnime/core/network/omnify_api_client.dart';
import 'package:omnime/core/security/network_security_guard.dart';

class _FakeUser extends Fake implements User {
  _FakeUser(this.uid);
  @override
  final String uid;
}

class _FakeAuthService extends Fake implements AuthService {
  _FakeAuthService(this._uid);
  String? _uid;

  set uid(String? value) => _uid = value;

  @override
  User? get currentUser => _uid == null ? null : _FakeUser(_uid!);

  @override
  bool get isFirebaseReady => false;

  @override
  Future<String?> getIdToken({bool forceRefresh = false}) async => 'fake-jwt';
}

class _QueueAdapter implements HttpClientAdapter {
  _QueueAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<String> paths = <String>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    paths.add(options.path);
    return handler(options);
  }
}

void main() {
  test('parseRetryAfterSeconds parses integer, HTTP-date, fallback, and clamps [1, 900]', () {
    final now = DateTime.utc(2026, 12, 27, 12, 0, 0);
    expect(parseRetryAfterSeconds('45', now: now), 45);
    expect(parseRetryAfterSeconds('0', now: now), 1);
    expect(parseRetryAfterSeconds('-10', now: now), 1);
    expect(parseRetryAfterSeconds('99999', now: now), 900);
    expect(parseRetryAfterSeconds(null, now: now, defaultSeconds: 60), 60);
    expect(parseRetryAfterSeconds('not-a-date', now: now, defaultSeconds: 30), 30);

    final httpDate = HttpDate.format(now.add(const Duration(seconds: 120)));
    expect(parseRetryAfterSeconds(httpDate, now: now), 120);

    final farFutureDate = HttpDate.format(now.add(const Duration(hours: 5)));
    expect(parseRetryAfterSeconds(farFutureDate, now: now), 900);
  });

  test('formatRateLimitMessage formats seconds and minutes naturally', () {
    expect(
      formatRateLimitMessage(15),
      'Terlalu banyak permintaan. Coba lagi dalam 15 detik.',
    );
    expect(
      formatRateLimitMessage(61),
      'Terlalu banyak permintaan. Coba lagi dalam 2 menit.',
    );
    expect(
      formatRateLimitMessage(900),
      'Terlalu banyak permintaan. Coba lagi dalam 15 menit.',
    );
  });

  test('RateLimitCooldownGate resets on expiry or UID switch', () {
    final gate = RateLimitCooldownGate();
    final t0 = DateTime.utc(2026, 12, 27, 12, 0, 0);
    gate.record(uid: 'user-a', retryAfterSeconds: 60, now: t0);

    expect(
      gate.remainingSecondsFor('user-a', now: t0.add(const Duration(seconds: 20))),
      40,
    );
    expect(
      gate.remainingSecondsFor('user-a', now: t0.add(const Duration(seconds: 61))),
      isNull,
    );

    gate.record(uid: 'user-a', retryAfterSeconds: 300, now: t0);
    expect(gate.remainingSecondsFor('user-b', now: t0), isNull);
    expect(gate.remainingSecondsFor('user-a', now: t0), isNull);
  });

  test('regular 429 never retries and does not block unrelated endpoints', () async {
    final auth = _FakeAuthService('uid-1');
    final gate = RateLimitCooldownGate();
    final dio = Dio(BaseOptions(baseUrl: 'https://api.example.com'));
    final adapter = _QueueAdapter((options) async {
      if (options.path == '/anime/search') {
        return ResponseBody.fromString(
          jsonEncode(<String, dynamic>{
            'error': <String, dynamic>{'code': 'RATE_LIMITED'},
          }),
          429,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>['application/json'],
            'retry-after': <String>['25'],
          },
        );
      }
      return ResponseBody.fromString(
        '{"ok":true}',
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['application/json'],
        },
      );
    });
    dio.httpClientAdapter = adapter;
    dio.interceptors.add(
      createOmnifyAuthInterceptor(
        authService: auth,
        dio: dio,
        cooldownGate: gate,
        ensureSafe: () async => const NetworkSecurityStatus(),
      ),
    );

    DioException? caught;
    try {
      await dio.get<dynamic>('/anime/search');
    } on DioException catch (e) {
      caught = e;
    }
    expect(caught, isNotNull);
    final rateErr = extractRateLimitException(caught);
    expect(rateErr, isNotNull);
    expect(rateErr!.isAccountCooldown, isFalse);
    expect(rateErr.retryAfterSeconds, 25);
    expect(adapter.paths, <String>['/anime/search']);

    final ok = await dio.get<dynamic>('/anime/latest');
    expect(ok.statusCode, 200);
    expect(adapter.paths, <String>['/anime/search', '/anime/latest']);
  });

  test('USER_TEMP_BANNED 429 gates same UID and clears on account switch', () async {
    final auth = _FakeAuthService('uid-a');
    final gate = RateLimitCooldownGate();
    final dio = Dio(BaseOptions(baseUrl: 'https://api.example.com'));
    final adapter = _QueueAdapter((options) async {
      if (options.path == '/comic/read') {
        return ResponseBody.fromString(
          jsonEncode(<String, dynamic>{
            'error': <String, dynamic>{'code': 'USER_TEMP_BANNED'},
          }),
          429,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>['application/json'],
            'retry-after': <String>['180'],
          },
        );
      }
      return ResponseBody.fromString(
        '{"ok":true}',
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['application/json'],
        },
      );
    });
    dio.httpClientAdapter = adapter;
    dio.interceptors.add(
      createOmnifyAuthInterceptor(
        authService: auth,
        dio: dio,
        cooldownGate: gate,
        ensureSafe: () async => const NetworkSecurityStatus(),
      ),
    );

    await expectLater(
      dio.get<dynamic>('/comic/read'),
      throwsA(isA<DioException>().having(
        (e) => extractRateLimitException(e)?.isAccountCooldown,
        'isAccountCooldown',
        isTrue,
      )),
    );

    // Same UID is blocked locally before reaching network adapter.
    await expectLater(
      dio.get<dynamic>('/anime/latest'),
      throwsA(isA<DioException>().having(
        (e) => extractRateLimitException(e)?.isAccountCooldown,
        'isAccountCooldown',
        isTrue,
      )),
    );
    expect(adapter.paths, <String>['/comic/read']);

    // Different UID bypasses the cleared cooldown cleanly.
    auth.uid = 'uid-b';
    final ok = await dio.get<dynamic>('/anime/latest');
    expect(ok.statusCode, 200);
    expect(adapter.paths, <String>['/comic/read', '/anime/latest']);
  });
}
