import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/core/data/omnify_repository.dart';
import 'package:omnime/core/network/omnify_api_client.dart';
import 'package:omnime/features/settings/providers/settings_providers.dart';

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);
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
  test('fetchSearchSuggestions rethrows 429 without falling back to /anime/search', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://api.example.com'));
    final adapter = _RecordingAdapter((options) async {
      return ResponseBody.fromString(
        jsonEncode(<String, dynamic>{'error': <String, dynamic>{'code': 'RATE_LIMITED'}}),
        429,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['application/json'],
          'retry-after': <String>['30'],
        },
      );
    });
    dio.httpClientAdapter = adapter;
    dio.interceptors.add(
      InterceptorsWrapper(
        onError: (e, handler) {
          if (e.response?.statusCode == 429) {
            final err = RateLimitException(
              retryAfterSeconds: 30,
              isAccountCooldown: false,
              message: formatRateLimitMessage(30),
            );
            return handler.next(e.copyWith(error: err, message: err.message));
          }
          handler.next(e);
        },
      ),
    );

    final repo = OmnifyRepository(dio);
    await expectLater(
      repo.fetchSearchSuggestions(query: 'naruto'),
      throwsA(isA<DioException>().having(
        (e) => extractRateLimitException(e)?.retryAfterSeconds,
        'retryAfterSeconds',
        30,
      )),
    );
    expect(adapter.paths, <String>['/anime/suggest']);
  });

  test('searchAnime rethrows 429 without falling back to /anime/genre/:slug', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://api.example.com'));
    final adapter = _RecordingAdapter((options) async {
      return ResponseBody.fromString(
        '{}',
        429,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>['application/json'],
        },
      );
    });
    dio.httpClientAdapter = adapter;
    final repo = OmnifyRepository(dio);
    await expectLater(
      repo.searchAnime(query: 'action', genre: 'Action'),
      throwsA(isA<DioException>()),
    );
    expect(adapter.paths, <String>['/anime/search']);
  });

  test('fetchSearchSuggestions propagates CancelToken cancellation cleanly', () async {
    final dio = Dio(BaseOptions(baseUrl: 'https://api.example.com'));
    final token = CancelToken();
    token.cancel('superseded');
    final adapter = _RecordingAdapter((options) async {
      return ResponseBody.fromString('{}', 200);
    });
    dio.httpClientAdapter = adapter;
    final repo = OmnifyRepository(dio);

    await expectLater(
      repo.fetchSearchSuggestions(query: 'bleach', cancelToken: token),
      throwsA(isA<DioException>().having(CancelToken.isCancel, 'isCancel', isTrue)),
    );
    expect(adapter.paths, isEmpty);
  });

  test('exact DefaultVideoQuality label match ignores unknown labels', () {
    DefaultVideoQuality? matchLabel(String raw) {
      final norm = raw.trim().toLowerCase();
      return DefaultVideoQuality.values
          .where((v) => v.label.toLowerCase() == norm)
          .firstOrNull;
    }

    expect(matchLabel('720p'), DefaultVideoQuality.p720);
    expect(matchLabel('1080P'), DefaultVideoQuality.p1080);
    expect(matchLabel('Auto'), DefaultVideoQuality.auto);
    expect(matchLabel('540p'), isNull);
  });
}
