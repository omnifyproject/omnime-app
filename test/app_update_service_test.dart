import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/core/services/app_update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StableReleaseAdapter implements HttpClientAdapter {
  static const apkUrl =
      'https://github.com/omnifyproject/omnime-app/releases/download/v1.0.4/Omnime-v1.0.4.apk';

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    expect(options.uri.toString(), AppUpdateService.latestReleaseApiUrl);
    return ResponseBody.fromString(
      jsonEncode({
        'tag_name': 'v1.0.4',
        'prerelease': false,
        'assets': [
          {'name': 'Omnime-v1.0.4.apk', 'browser_download_url': apkUrl},
        ],
      }),
      200,
      headers: {Headers.contentTypeHeader: ['application/json']},
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test('UPD-01 the update check offers the matching stable APK to a beta', () async {
    const channel = MethodChannel('com.omnifylabs.anime.app/device_controls');
    final messenger = binding.defaultBinaryMessenger;
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getAppVersion');
      return {'version': '1.0.4-beta.1', 'buildNumber': '7'};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final result = await AppUpdateService.checkForUpdate(
      manual: true,
      releaseAdapter: _StableReleaseAdapter(),
    );

    expect(result.status, AppUpdateCheckStatus.updateAvailable);
    expect(result.currentVersion, '1.0.4-beta.1');
    expect(result.info?.latestVersion, '1.0.4');
    expect(result.info?.isDirectApk, isTrue);
    expect(result.info?.downloadUrl, _StableReleaseAdapter.apkUrl);
  });

  group('AppUpdateService.isNewerVersion', () {
    test('UPD-01 stable outranks the same base beta while metadata does not', () {
      expect(AppUpdateService.isNewerVersion('v1.0.4', '1.0.4-beta.1+7'), isTrue);
      expect(AppUpdateService.isNewerVersion('1.0.4-beta.1', '1.0.4'), isFalse);
      expect(AppUpdateService.isNewerVersion('1.0.4-beta.10', '1.0.4-beta.2'), isTrue);
      expect(AppUpdateService.isNewerVersion('1.0.4+9', '1.0.4+2'), isFalse);
      expect(AppUpdateService.isNewerVersion('1.0.4', 'build-unknown'), isFalse);
      expect(AppUpdateService.isNewerVersion('1.0.4-..', '1.0.3'), isFalse);
    });

    test('detects newer patch, minor, and major versions', () {
      expect(AppUpdateService.isNewerVersion('v1.0.3', '1.0.2'), isTrue);
      expect(AppUpdateService.isNewerVersion('1.1.0', '1.0.9'), isTrue);
      expect(AppUpdateService.isNewerVersion('v2.0.0', '1.9.9'), isTrue);
      expect(AppUpdateService.isNewerVersion('v1.0.10', '1.0.2'), isTrue);
    });

    test(
      'returns false for equal or older versions and ignores build suffixes',
      () {
        expect(AppUpdateService.isNewerVersion('v1.0.3', '1.0.3'), isFalse);
        expect(AppUpdateService.isNewerVersion('v1.0.3', '1.0.3+4'), isFalse);
        expect(AppUpdateService.isNewerVersion('v1.0.2', '1.0.2'), isFalse);
        expect(AppUpdateService.isNewerVersion('v1.0.2', '1.0.2+3'), isFalse);
        expect(AppUpdateService.isNewerVersion('v1.0.1', '1.0.2'), isFalse);
        expect(AppUpdateService.isNewerVersion('0.9.9', '1.0.0'), isFalse);
      },
    );
  });

  group('AppUpdateService.isAllowedReleaseUrl', () {
    test('accepts official GitHub release and asset URLs', () {
      expect(
        AppUpdateService.isAllowedReleaseUrl(
          'https://github.com/omnifyproject/omnime-app/releases/download/v1.0.3/Omnime-v1.0.3.apk',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isAllowedReleaseUrl(
          'https://github.com/omnifyproject/omnime-app/releases/tag/v1.0.3',
        ),
        isTrue,
      );
    });

    test('rejects unscoped CDN, wrong port and unrelated repository paths', () {
      for (final url in [
        'https://objects.githubusercontent.com/github-production-release-asset-2e65be/abc/Omnime-v1.0.3.apk',
        'https://release-assets.githubusercontent.com/foreign/app.apk',
        'https://github.com:8443/omnifyproject/omnime-app/releases/tag/v1.0.3',
        'https://github.com/omnifyproject/omnime-app/issues/1',
        'https://github.com/omnifyproject/omnime-app/releases/download/v1.0.3/page.html',
      ]) {
        expect(AppUpdateService.isAllowedReleaseUrl(url), isFalse, reason: url);
      }
    });

    test('APK must belong to the requested release tag', () {
      const url =
          'https://github.com/omnifyproject/omnime-app/releases/download/v1.0.3/Omnime-v1.0.3.apk';
      expect(
        AppUpdateService.isAllowedReleaseUrl(url, apkTag: 'v1.0.3'),
        isTrue,
      );
      expect(
        AppUpdateService.isAllowedReleaseUrl(url, apkTag: 'v1.0.4'),
        isFalse,
      );
    });

    test('rejects non-HTTPS, foreign repos, and untrusted domains', () {
      expect(
        AppUpdateService.isAllowedReleaseUrl(
          'http://github.com/omnifyproject/omnime-app/releases/tag/v1.0.3',
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isAllowedReleaseUrl(
          'https://github.com/attacker/evil-app/releases/download/v1.0.3/evil.apk',
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isAllowedReleaseUrl('https://evil.example/Omnime.apk'),
        isFalse,
      );
      expect(
        AppUpdateService.isAllowedReleaseUrl('javascript:alert(1)'),
        isFalse,
      );
    });
  });
}
