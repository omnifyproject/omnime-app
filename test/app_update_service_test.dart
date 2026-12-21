import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/core/services/app_update_service.dart';

void main() {
  group('AppUpdateService.isNewerVersion', () {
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
