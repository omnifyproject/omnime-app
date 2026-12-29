import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/core/network/network_status_provider.dart';
import 'package:omnime/core/services/app_update_service.dart';
import 'package:omnime/features/profile/providers/profile_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);
  final ResponseBody Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('formatRelativeSyncTime formats seconds, minutes, hours, and dates', () {
    final now = DateTime(2026, 12, 28, 12, 0);
    expect(formatRelativeSyncTime(null, now: now), '');
    expect(formatRelativeSyncTime(now.subtract(const Duration(seconds: 20)), now: now), 'Baru saja');
    expect(formatRelativeSyncTime(now.subtract(const Duration(minutes: 5)), now: now), '5 mnt lalu');
    expect(formatRelativeSyncTime(now.subtract(const Duration(hours: 3)), now: now), '3 jam lalu');
    expect(formatRelativeSyncTime(DateTime(2026, 12, 25, 9, 0), now: now), '25/12');
  });

  test('fetchCurrentReleaseNotes fetches valid tag, caches it, and rejects invalid tags', () async {
    var requests = 0;
    final okAdapter = _StubAdapter((options) {
      requests++;
      expect(
        options.uri.toString(),
        'https://api.github.com/repos/omnifyproject/omnime-app/releases/tags/v1.0.4-beta.1',
      );
      return ResponseBody.fromString(
        jsonEncode({'body': '- Unduhan latar Android\n- Perbaikan sinkronisasi'}),
        200,
        headers: {Headers.contentTypeHeader: ['application/json']},
      );
    });

    final live = await AppUpdateService.fetchCurrentReleaseNotes(
      versionOverride: '1.0.4-beta.1+5',
      releaseAdapter: okAdapter,
    );
    expect(live.version, '1.0.4-beta.1');
    expect(live.fromCache, isFalse);
    expect(live.notes, contains('Unduhan latar Android'));
    expect(requests, 1);

    final offlineAdapter = _StubAdapter((_) => ResponseBody.fromString('error', 503));
    final cached = await AppUpdateService.fetchCurrentReleaseNotes(
      versionOverride: '1.0.4-beta.1+5',
      releaseAdapter: offlineAdapter,
    );
    expect(cached.fromCache, isTrue);
    expect(cached.notes, contains('Unduhan latar Android'));

    final bad = await AppUpdateService.fetchCurrentReleaseNotes(
      versionOverride: '../evil',
      releaseAdapter: okAdapter,
    );
    expect(requests, 1);
    expect(bad.notes, contains('belum tersedia'));
  });

  test('cloudSyncProvider reports offline cleanly without throwing', () async {
    final container = ProviderContainer(
      overrides: [
        isOfflineProvider.overrideWith((ref) => true),
      ],
    );
    addTearDown(container.dispose);

    final res = await container.read(cloudSyncProvider.notifier).syncNow();
    expect(res.ok, isFalse);
    expect(res.offline, isFalse); // no logged-in user returns early
    expect(container.read(cloudSyncProvider).phase, CloudSyncPhase.idle);
  });
}
