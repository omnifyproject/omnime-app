import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omnime/core/services/system_notification_service.dart';
import 'package:omnime/features/downloads/models/download_item.dart';
import 'package:omnime/features/downloads/providers/downloads_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.omnifylabs.anime.app/notifications');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, (_) async => true);
    await SystemNotificationService.syncDownloadForegroundService(
      activeCount: 0,
    );
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test(
    'DL-01 retries the same download when promotion was not confirmed',
    () async {
      var starts = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'startDownloadForegroundService');
        return ++starts > 1;
      });
      Future<void> sync() =>
          SystemNotificationService.syncDownloadForegroundService(
            activeCount: 1,
            currentTitle: 'Episode 1',
          );
      await sync();
      await sync();
      await sync();
      expect(starts, 2);
    },
  );

  test(
    'DL-01 an older start acknowledgment cannot undo a later stop',
    () async {
      final pending = Completer<bool>();
      var starts = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'stopDownloadForegroundService') return true;
        starts++;
        return starts == 1 ? pending.future : true;
      });
      Future<void> sync() =>
          SystemNotificationService.syncDownloadForegroundService(
            activeCount: 1,
            currentTitle: 'Episode 2',
          );
      final first = sync();
      await SystemNotificationService.syncDownloadForegroundService(
        activeCount: 0,
      );
      pending.complete(true);
      await first;
      await sync();
      expect(starts, 2);
    },
  );

  for (final blockRoot in [true, false]) {
    test(
      'DL-03 pauses and stops the service when ${blockRoot ? 'root' : 'title'} folder cannot be created',
      () async {
        SharedPreferences.setMockInitialValues({});
        final folder = await Directory.systemTemp.createTemp(
          'omnime-folder-failure-',
        );
        addTearDown(() => folder.delete(recursive: true));
        DownloadsNotifier.testDownloadsRootOverride = folder;
        addTearDown(() => DownloadsNotifier.testDownloadsRootOverride = null);
        final root = '${folder.path}/omnime_downloads';
        await File(blockRoot ? root : '$root/show').create(recursive: true);

        final stopped = Completer<void>();
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'stopDownloadForegroundService' &&
              !stopped.isCompleted) {
            stopped.complete();
          }
          return true;
        });
        final scope = ProviderContainer();
        addTearDown(scope.dispose);
        final paused = Completer<DownloadItem>();
        scope.listen(downloadsProvider, (_, items) {
          if (items.isNotEmpty &&
              items.single.status == DownloadStatus.paused &&
              !paused.isCompleted) {
            paused.complete(items.single);
          }
        });
        expect(
          scope
              .read(downloadsProvider.notifier)
              .enqueue(
                animeId: 'show',
                animeTitle: 'Show',
                episodeNumber: 1,
                qualityLabel: '480p',
                totalMb: 1,
                directDownloadUrl: 'https://fixture.invalid/unused.mp4',
              ),
          isTrue,
        );
        final item = await paused.future.timeout(const Duration(seconds: 2));
        expect(item.errorMessage, contains('Folder unduhan tidak bisa dibuka'));
        await stopped.future.timeout(const Duration(seconds: 2));
      },
    );
  }
}
