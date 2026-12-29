import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/app.dart';
import 'package:omnime/core/models/anime_models.dart';
import 'package:omnime/features/home/home_shell.dart';
import 'package:omnime/features/home/providers/home_providers.dart';
import 'package:omnime/features/notifications/models/notification_item.dart';
import 'package:omnime/features/notifications/notifications_view.dart';
import 'package:omnime/features/notifications/providers/notifications_providers.dart';
import 'package:omnime/features/schedule/schedule_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _UnavailableFeed extends HomeFeedNotifier {
  @override
  Future<HomeFeedData> build() async => throw StateError('Fixture feed 503');
}

const _reminder = OmnimeNotificationItem(
  id: 'fixture-schedule',
  category: NotificationCategory.scheduleReminder,
  title: 'Pengingat jadwal uji',
  body: 'Acara uji · Episode 3',
  timeLabel: '20:00 WIB',
  isToday: true,
  isUnread: true,
  isPrimaryAction: false,
  isSavedAnime: false,
);

void main() {
  Future<ProviderContainer> mount(
    WidgetTester tester, {
    required bool feedFails,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final previous = HomeShell.suppressFirstRunOnboarding;
    HomeShell.suppressFirstRunOnboarding = true;
    addTearDown(() => HomeShell.suppressFirstRunOnboarding = previous);
    final scope = ProviderContainer(
      overrides: [
        if (feedFails) homeFeedProvider.overrideWith(_UnavailableFeed.new),
        notificationItemsProvider.overrideWithValue([_reminder]),
      ],
    );
    addTearDown(scope.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: scope, child: const OmnimeApp()),
    );
    scope.read(goRouterProvider).go('/home');
    await tester.pumpAndSettle();
    return scope;
  }

  testWidgets(
    'NOT-01 the inbox opens during a feed failure and Jadwal selects the schedule tab',
    (tester) async {
      await mount(tester, feedFails: true);
      expect(find.byKey(const ValueKey('home_error')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('home_notif_bell')));
      await tester.pumpAndSettle();
      expect(find.byType(NotificationsView), findsOneWidget);
      await tester.tap(find.text(_reminder.title));
      await tester.pumpAndSettle();
      expect(find.byType(NotificationsView), findsNothing);
      expect(find.byType(ScheduleView), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('NOT-01 the GoRouter inbox route pops a schedule result', (
    tester,
  ) async {
    final scope = await mount(tester, feedFails: false);
    final router = scope.read(goRouterProvider);
    Object? result;
    router.push<Object?>('/notifications').then((value) => result = value);
    await tester.pumpAndSettle();
    await tester.tap(find.text(_reminder.title));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(NotificationsView), findsNothing);
    expect(result, 'open_schedule');
  });
}
