import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/features/profile/services/watch_stats_service.dart';

void main() {
  test(
    'after a rejected write retry only the same account and never double count',
    () async {
      final queue = WatchMinuteBuffer();
      final saved = <int>[];
      final gate = Completer<void>();
      final first = queue.flush('a', 2, (minutes) async {
        expect(minutes, 2);
        await gate.future;
        throw StateError('permission-denied');
      });
      await queue.flush('a', 1, (_) async => fail('overlapping write'));
      await queue.flush('b', 1, (minutes) async => saved.add(minutes));
      gate.complete();
      await first;
      await queue.flush('a', 0, (minutes) async => saved.add(minutes));
      await queue.flush('a', 0, (_) async => fail('duplicate'));
      expect(saved, [1, 3]);
    },
  );

  test(
    'minutes arriving during a successful flush are sent as a separate bounded batch',
    () async {
      final queue = WatchMinuteBuffer();
      final saved = <int>[];
      final gate = Completer<void>();
      final first = queue.flush('a', 1441, (minutes) async {
        saved.add(minutes);
        await gate.future;
      });
      await queue.flush('a', 1, (_) async => fail('overlapping write'));
      gate.complete();
      await first;
      expect(saved, [1440, 2]);
    },
  );
}
