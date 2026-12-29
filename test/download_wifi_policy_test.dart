import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/features/downloads/models/download_item.dart';
import 'package:omnime/features/downloads/providers/downloads_providers.dart';
import 'package:omnime/features/settings/providers/settings_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DownloadsNotifier.testConnectivityChecker = null;
  });

  tearDown(() {
    DownloadsNotifier.testConnectivityChecker = null;
  });

  test('isUnmeteredWifi accepts only wifi and ethernet', () {
    expect(isUnmeteredWifi(const [ConnectivityResult.wifi]), isTrue);
    expect(isUnmeteredWifi(const [ConnectivityResult.ethernet]), isTrue);
    expect(isUnmeteredWifi(const [ConnectivityResult.wifi, ConnectivityResult.vpn]), isTrue);
    expect(isUnmeteredWifi(const [ConnectivityResult.mobile]), isFalse);
    expect(isUnmeteredWifi(const [ConnectivityResult.mobile, ConnectivityResult.vpn]), isFalse);
    expect(isUnmeteredWifi(const [ConnectivityResult.vpn]), isFalse);
    expect(isUnmeteredWifi(const [ConnectivityResult.none]), isFalse);
    expect(isUnmeteredWifi(const <ConnectivityResult>[]), isFalse);
  });

  test('DownloadItem waitingForWifi round-trips JSON and distinguishes failed items', () {
    const waiting = DownloadItem(
      id: 'a_ep_1',
      animeId: 'a',
      animeTitle: 'Anime A',
      episodeNumber: 1,
      qualityLabel: '720p',
      totalMb: 120,
      downloadedMb: 20,
      status: DownloadStatus.paused,
      createdAtMs: 100,
      waitingForWifi: true,
      errorMessage: kWaitingForWifiMessage,
    );
    expect(waiting.isFailed, isFalse);
    final restoredWaiting = DownloadItem.fromJson(waiting.toJson());
    expect(restoredWaiting.waitingForWifi, isTrue);
    expect(restoredWaiting.isFailed, isFalse);

    const failed = DownloadItem(
      id: 'b_ep_2',
      animeId: 'b',
      animeTitle: 'Anime B',
      episodeNumber: 2,
      qualityLabel: '720p',
      totalMb: 120,
      downloadedMb: 10,
      status: DownloadStatus.paused,
      createdAtMs: 101,
      errorMessage: 'Koneksi terputus',
    );
    expect(failed.isFailed, isTrue);
    final failedJson = failed.toJson();
    expect(failedJson.containsKey('waiting_for_wifi'), isFalse);
  });

  test('wifi-only policy pauses on mobile, blocks retryAllFailed, and resumes on wifi', () async {
    var results = <ConnectivityResult>[ConnectivityResult.mobile];
    DownloadsNotifier.testConnectivityChecker = () async => results;

    final container = ProviderContainer();
    addTearDown(container.dispose);

    // Ensure wifiOnlyDownload is true and connectivity check finishes.
    expect(container.read(appSettingsProvider).wifiOnlyDownload, isTrue);
    container.read(downloadsProvider);
    await Future<void>.delayed(Duration.zero);

    final notifier = container.read(downloadsProvider.notifier);
    final queued = notifier.enqueue(
      animeId: 'one-piece',
      animeTitle: 'One Piece',
      episodeNumber: 1,
      qualityLabel: '720p',
      totalMb: 100,
    );
    expect(queued, isTrue);

    var items = container.read(downloadsProvider);
    expect(items.single.status, DownloadStatus.paused);
    expect(items.single.waitingForWifi, isTrue);
    expect(items.single.errorMessage, kWaitingForWifiMessage);

    final blocked = await notifier.retryAllFailed();
    expect(blocked.resumed, 0);
    expect(blocked.blockedByWifi, 1);

    // Switching back to Wi-Fi resumes items that were waiting for Wi-Fi.
    results = <ConnectivityResult>[ConnectivityResult.wifi];
    notifier.handleConnectivityChange(results);
    items = container.read(downloadsProvider);
    expect(items.single.status, DownloadStatus.downloading);
    expect(items.single.waitingForWifi, isFalse);

    // Dropping back to mobile pauses active download again without error flag.
    results = <ConnectivityResult>[ConnectivityResult.mobile];
    notifier.handleConnectivityChange(results);
    items = container.read(downloadsProvider);
    expect(items.single.status, DownloadStatus.paused);
    expect(items.single.waitingForWifi, isTrue);
    expect(items.single.isFailed, isFalse);
  });
}
