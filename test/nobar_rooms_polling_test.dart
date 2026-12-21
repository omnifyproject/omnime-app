import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:omnime/app.dart';
import 'package:omnime/features/nobar/models/nobar_models.dart';
import 'package:omnime/features/nobar/nobar_rooms_screen.dart';
import 'package:omnime/features/nobar/services/nobar_api_service.dart';

class _Rooms extends Fake implements NobarApiService {
  int calls = 0;
  Completer<void>? pending;

  @override
  Future<NobarRoomsListing> fetchPublicRooms({String? filter}) async {
    calls++;
    if (pending != null) await pending!.future;
    return NobarRoomsListing.fromJson({});
  }
}

void main() {
  testWidgets('polls only the visible room list while resumed', (tester) async {
    final api = _Rooms();
    final active = ValueNotifier(false);
    addTearDown(active.dispose);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => ValueListenableBuilder<bool>(
            valueListenable: active,
            builder: (_, visible, _) =>
                NobarRoomsScreen(isActive: visible, embeddedInShell: true),
          ),
        ),
        GoRoute(path: '/player', builder: (_, _) => const SizedBox()),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          nobarApiServiceProvider.overrideWithValue(api),
          goRouterProvider.overrideWithValue(router),
        ],
        child: const OmnimeApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 15));
    expect(api.calls, 0);
    active.value = true;
    await tester.pump();
    expect(api.calls, 1);
    await tester.pump(const Duration(seconds: 5));
    expect(api.calls, 2);
    router.push('/player');
    await tester.pump();
    await tester.pump(const Duration(seconds: 15));
    expect(api.calls, 2);
    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(api.calls, 3);
    final lifecycle = tester.binding.handleAppLifecycleStateChanged;
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 10));
    expect(api.calls, 3);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.resumed);
    await tester.pump();
    expect(api.calls, 4);
    active.value = false;
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
    expect(api.calls, 4);
    api.pending = Completer<void>();
    active.value = true;
    await tester.pump();
    await tester.pump(const Duration(seconds: 15));
    expect(api.calls, 5);
    api.pending!.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(api.calls, 6);
    await tester.pumpWidget(const SizedBox());
  });
}
