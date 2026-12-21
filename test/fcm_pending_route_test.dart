import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:omnime/app.dart';
import 'package:omnime/core/auth/auth_service.dart';
import 'package:omnime/core/services/fcm_notification_service.dart';
import 'package:omnime/features/auth/welcome_splash_screen.dart';

class _User extends Fake implements User {}

class _Auth extends Fake implements AuthService {
  final changes = StreamController<User?>.broadcast();

  @override
  bool get isFirebaseReady => true;

  @override
  User? currentUser;

  @override
  Stream<User?> authStateChanges() => changes.stream;
}

class _RoutesOnly extends RouterDelegate<RouteMatchList> with ChangeNotifier {
  _RoutesOnly(this.delegate);

  final GoRouterDelegate delegate;

  @override
  RouteMatchList get currentConfiguration => delegate.currentConfiguration;

  @override
  Future<void> setNewRoutePath(RouteMatchList configuration) =>
      delegate.setNewRoutePath(configuration);

  @override
  Future<bool> popRoute() => delegate.popRoute();

  @override
  Widget build(BuildContext context) => const SizedBox();
}

const _channel = MethodChannel('com.omnifylabs.anime.app/notifications');

Future<void> _tap(WidgetTester tester, String route) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(MethodCall('onOpenRoute', route)),
    null,
  );
}

Future<GoRouter> _mount(WidgetTester tester, _Auth auth) async {
  final container = ProviderContainer(
    overrides: [authServiceProvider.overrideWithValue(auth)],
  );
  addTearDown(auth.changes.close);
  addTearDown(container.dispose);
  final router = container.read(goRouterProvider);
  addTearDown(router.dispose);
  final delegate = _RoutesOnly(router.routerDelegate);
  addTearDown(delegate.dispose);
  await tester.pumpWidget(
    WidgetsApp.router(
      color: const Color(0xff000000),
      routeInformationProvider: router.routeInformationProvider,
      routeInformationParser: router.routeInformationParser,
      routerDelegate: delegate,
    ),
  );
  return router;
}

void main() {
  testWidgets('room link without a session returns to the room list', (
    tester,
  ) async {
    final router = await _mount(tester, _Auth()..currentUser = _User());
    router.go('/nobar/room/ABC123');
    await tester.pump();
    await tester.pump();
    expect(router.state.uri.path, '/nobar');
  });

  testWidgets('late splash tap cannot reset the target to Home', (
    tester,
  ) async {
    final router = GoRouter(
      initialLocation: '/welcome',
      routes: [
        GoRoute(
          path: '/welcome',
          builder: (_, _) => const WelcomeSplashScreen(),
        ),
        GoRoute(path: '/home', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/latest', builder: (_, _) => const SizedBox()),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [goRouterProvider.overrideWithValue(router)],
        child: const OmnimeApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 2350));
    await tester.tap(find.byType(WelcomeSplashScreen));
    await tester.pump();
    router.push('/latest');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(router.state.uri.path, '/latest');
  });

  testWidgets('invalid FCM routes never open before or after login', (
    tester,
  ) async {
    const invalid = RemoteMessage(data: {'route': '/settings'});
    final auth = _Auth();
    FcmNotificationService.dispatchRouteFromMessage(invalid);
    final router = await _mount(tester, auth);
    auth.currentUser = _User();
    auth.changes.add(auth.currentUser);
    router.go('/home');
    await tester.pump();
    FcmNotificationService.dispatchRouteFromMessage(invalid);
    await tester.pump();
    expect(router.state.uri.path, '/home');
    expect(router.routerDelegate.currentConfiguration.matches, hasLength(1));
  });

  testWidgets('unexpected watch query cannot replace a pending episode', (
    tester,
  ) async {
    final auth = _Auth();
    final router = await _mount(tester, auth);
    await _tap(tester, '/watch/example?ep=3');
    await _tap(tester, '/watch/other?ep=abc');
    await _tap(tester, '/watch/other?ep=1&episodeId=unrelated');
    auth.currentUser = _User();
    auth.changes.add(auth.currentUser);
    router.go('/home');
    await tester.pump();
    await tester.pump();
    expect(router.state.uri.toString(), '/watch/example?ep=3');
  });

  testWidgets(
    'invalid cold route cannot discard a valid buffered notification',
    (tester) async {
      FcmNotificationService.dispatchRouteFromMessage(
        const RemoteMessage(data: {'route': '/latest'}),
      );
      for (final route in [
        '/watch/other?ep=xyz',
        '/watch/wrong/path',
        '/anime/%ZZ',
        '/watch/%2F',
      ]) {
        FcmNotificationService.dispatchRouteFromMessage(
          RemoteMessage(data: {'route': route}),
        );
      }
      final router = await _mount(tester, _Auth()..currentUser = _User());
      await tester.pump();
      await tester.pump();
      expect(router.state.uri.path, '/latest');
    },
  );

  const legacyRelease = {
    'stable_key': 'ep:frieren-s2:11',
    'anime_id': 'frieren-s2',
    'route': '/anime/frieren-s2',
    'episode': '11',
    'title': 'Frieren S2',
    'category': 'episode_release',
    'poster_url': 'https://cdn.example.com/frieren.jpg',
  };

  test('only matching episode releases upgrade a detail route', () {
    final routes = <String>[];
    FcmNotificationService.setOpenRouteHandler(routes.add);
    addTearDown(() => FcmNotificationService.setOpenRouteHandler(null));

    void check(Map<String, String> changes, String? expected) {
      routes.clear();
      FcmNotificationService.dispatchRouteFromMessage(
        RemoteMessage(data: {...legacyRelease, ...changes}),
      );
      expect(routes, [?expected], reason: '$changes');
    }

    const detail = '/anime/frieren-s2';
    check({'route': '/watch/frieren-s2?ep=11'}, '/watch/frieren-s2?ep=11');
    check({'route': '/watch/frieren-s2?ep=8'}, '/watch/frieren-s2?ep=8');
    check({'route': '/latest'}, '/latest');
    check({'anime_id': 'other'}, detail);
    check({'anime_id': ''}, detail);
    check({'category': 'unknown'}, detail);
    check({'category': 'episode_digest'}, detail);
    for (final episode in ['', '0', '-1', '+2', '0x10', '3.5', '100000']) {
      check({'episode': episode}, detail);
    }
    for (final route in [
      '/settings',
      '/anime/%2F',
      '/anime/%ZZ',
      '/anime/frieren-s2?ep=11',
      'https://example.com',
    ]) {
      check({'route': route}, null);
    }
    check({'anime_id': '../x', 'route': '/anime/..%2Fx'}, null);
    check({'episode': '00011'}, '/watch/frieren-s2?ep=11');
    check({
      'anime_id': 'show:2',
      'route': '/anime/show%3A2',
    }, '/watch/show%3A2?ep=11');
  });

  const taps = {
    '/watch/frieren-s2?ep=11': RemoteMessage(
      notification: RemoteNotification(
        title: 'Episode 11 sudah tayang',
        body: 'Frieren S2 · TV · Sub Indo',
      ),
      data: legacyRelease,
    ),
    '/watch/one-piece?ep=42': RemoteMessage(
      data: {
        'category': 'episode_release',
        'anime_id': 'one-piece',
        'episode': '42',
      },
    ),
    '/latest': RemoteMessage(
      data: {
        'stable_key': 'digest:ep:frieren-s2:11,ep:one-piece:42',
        'route': '/latest',
        'title': '2 Episode Baru Tayang',
        'category': 'episode_digest',
      },
    ),
  };

  for (final tap in taps.entries) {
    final target = tap.key;
    void tapFcm() => FcmNotificationService.dispatchRouteFromMessage(tap.value);

    testWidgets('$target opens once after onboarding', (tester) async {
      final auth = _Auth();
      final router = await _mount(tester, auth);
      final pushes = <String>[];
      router.routeInformationProvider.addListener(() {
        final info = router.routeInformationProvider.value;
        final state = info.state;
        if (state is RouteInformationState &&
            state.type == NavigatingType.push) {
          pushes.add(info.uri.toString());
        }
      });
      await _tap(tester, target);
      tapFcm();
      await _tap(tester, '/settings');
      await tester.pump();
      expect(router.state.uri.path, '/onboarding');

      auth.currentUser = _User();
      auth.changes.add(auth.currentUser);
      await tester.pump();
      for (final step in ['/slide', '/welcome']) {
        router.go(step);
        await tester.pump();
        expect(router.state.uri.path, step);
      }
      expect(pushes, isEmpty);
      router.go('/home');
      await tester.pump();
      await tester.pump();
      expect(router.state.uri.toString(), target);
      expect(router.routerDelegate.currentConfiguration.matches, hasLength(2));

      router.go('/home');
      auth.changes.add(auth.currentUser);
      await tester.pump();
      await tester.pump();
      expect(router.state.uri.path, '/home');
      expect(pushes, [target]);
    });

    testWidgets('cold $target waits for login', (tester) async {
      final auth = _Auth();
      tapFcm();
      final router = await _mount(tester, auth);
      await tester.pump();
      expect(router.state.uri.path, '/onboarding');
      auth.currentUser = _User();
      auth.changes.add(auth.currentUser);
      router.go('/home');
      await tester.pump();
      await tester.pump();
      expect(router.state.uri.toString(), target);
      expect(router.routerDelegate.currentConfiguration.matches, hasLength(2));
    });

    for (final cold in [true, false]) {
      final start = cold ? 'cold' : 'warm';
      testWidgets('$start $target opens once when signed in', (tester) async {
        final auth = _Auth()..currentUser = _User();
        if (cold) tapFcm();
        final router = await _mount(tester, auth);
        if (!cold) tapFcm();
        await tester.pump();
        await tester.pump();
        expect(router.state.uri.toString(), target);
        await _tap(tester, target);
        await tester.pump();
        await tester.pump();
        expect(
          router.routerDelegate.currentConfiguration.matches,
          hasLength(2),
        );
      });
    }
  }
}
