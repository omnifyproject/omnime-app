import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:omnime/app.dart';
import 'package:omnime/core/auth/auth_service.dart';
import 'package:omnime/core/security/network_security_guard.dart';
import 'package:omnime/features/nobar/models/nobar_models.dart';
import 'package:omnime/features/nobar/nobar_player_screen.dart';
import 'package:omnime/features/nobar/services/nobar_playback.dart';
import 'package:omnime/features/nobar/services/nobar_socket_client.dart';
import 'package:omnime/features/player/models/stream_models.dart';
import 'package:omnime/features/player/providers/player_providers.dart';
import 'package:video_player/video_player.dart';

class _Auth extends Fake implements AuthService {
  int calls = 0;
  final token = Completer<String?>();
  @override
  Future<String?> getIdToken({bool forceRefresh = false}) {
    calls++;
    return token.future;
  }
}

class _Socket extends Fake implements NobarSocketClient {
  final bus = StreamController<NobarSocketEvent>.broadcast(sync: true);
  final sent = <(String, int, int?)>[];
  bool serverPlaying = false;
  double serverSpeed = 1;
  int closes = 0;
  @override
  Stream<NobarSocketEvent> get events => bus.stream;
  @override
  Future<void> ensureConnected() async {}
  @override
  void sendStatus({required String status, required String quality}) {}
  @override
  void sendSync({
    required String action,
    required int positionMs,
    int? durationMs,
    double? speed,
    int? episodeNumber,
  }) {
    sent.add((action, positionMs, episodeNumber));
    if (action == 'play' || action == 'episode') serverPlaying = true;
    if (action == 'pause') serverPlaying = false;
    if (speed != null) serverSpeed = speed;
  }

  @override
  void dispose() {
    closes++;
    bus.close();
  }

  void room({
    bool host = false,
    bool playing = false,
    int position = 0,
    double speed = 1,
    int episode = 1,
  }) {
    bus.add(
      NobarRoomStateEvent(
        youSub: 'me',
        isHost: host,
        serverTimeMs: 1,
        room: NobarRoomPreview.fromJson({
          'episodeNumber': episode,
          'isPlaying': playing,
          'positionMs': position,
          'speed': speed,
        }),
        participants: const [],
        messages: const [],
      ),
    );
  }

  void sync(
    int position, {
    bool playing = false,
    int episode = 1,
    double speed = 1,
  }) {
    bus.add(
      NobarSyncEvent(
        action: 'seek',
        isPlaying: playing,
        positionMs: position,
        durationMs: 0,
        speed: speed,
        episodeNumber: episode,
        serverTimeMs: 1,
      ),
    );
  }
}

class _Video extends VideoPlayerController {
  _Video() : super.networkUrl(Uri.parse('https://example.org/video.mp4'));
  int closes = 0;
  Completer<void>? waitSeek;
  Completer<void>? waitToggle;
  Duration? lastSeek;
  @override
  Future<void> initialize() async {
    value = value.copyWith(
      duration: const Duration(minutes: 20),
      isInitialized: true,
    );
  }

  @override
  Future<void> play() async {
    value = value.copyWith(isPlaying: true);
    if (waitToggle != null) await waitToggle!.future;
  }

  @override
  Future<void> pause() async {
    value = value.copyWith(isPlaying: false);
    if (waitToggle != null) await waitToggle!.future;
  }

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    value = value.copyWith(playbackSpeed: speed);
  }

  @override
  Future<void> seekTo(Duration position) async {
    lastSeek = position;
    if (waitSeek != null) await waitSeek!.future;
    value = value.copyWith(position: position);
  }

  @override
  Future<void> dispose() async {
    closes++;
    await super.dispose();
  }
}

const pip = FloatingPipSession(
  animeId: 'a',
  animeTitle: 'Test',
  episodeNumber: 1,
  isPlaying: false,
);

const media = EpisodeStreamData(
  episodeId: 'ep1',
  title: 'Test',
  servers: [
    StreamServerOption(
      id: '1',
      name: 'Video',
      shortLabel: 'V',
      subtitle: '',
      quality: '720p',
      url: 'https://example.org/video.mp4',
      isDirectVideo: true,
    ),
  ],
);

void main() {
  late _Socket ws;
  late NobarPlayback player;
  late List<_Video> videos;
  late Duration now;
  void create({
    bool host = false,
    Future<EpisodeStreamData> Function(int)? load,
  }) {
    ws = _Socket();
    videos = [];
    now = Duration.zero;
    player = NobarPlayback(
      socket: ws,
      initialRole: host ? NobarRole.host : NobarRole.guest,
      episode: 1,
      hostName: 'Host',
      loadStream: load ?? (_) async => media,
      now: () => now,
      createVideo: (_, _) {
        final video = _Video();
        videos.add(video);
        return video;
      },
    );
    addTearDown(player.dispose);
  }

  testWidgets('a pause immediately followed by play uses the last frame', (
    tester,
  ) async {
    create();
    ws.room();
    await player.reload();
    ws.sync(0);
    ws.sync(43000, playing: true);
    await tester.pump();
    expect(videos.single.value.position.inMilliseconds, 43000);
    expect(videos.single.value.isPlaying, isTrue);
  });

  testWidgets(
    'a cold host restores an existing paused room instead of starting at zero',
    (tester) async {
      create(host: true);
      ws.room(host: true, position: 38000);
      await player.reload();
      expect(ws.sent, [('pause', 38000, 1)]);
    },
  );

  testWidgets(
    'a guest catches up on resume without waiting for a new room snapshot',
    (tester) async {
      create();
      ws.room(position: 3000, playing: true, speed: 1.5);
      await player.reload();
      now = const Duration(seconds: 6);
      player.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      expect(videos.single.value.position.inMilliseconds, 12000);
      expect(ws.sent, isEmpty);
    },
  );

  testWidgets('a room play event cannot resume a network-blocked PiP guest', (
    tester,
  ) async {
    create();
    ws.room();
    await player.reload();
    final notifier = FloatingPipNotifier();
    addTearDown(notifier.dispose);
    notifier.enterPip(pip, nobar: player);
    addTearDown(() => NetworkSecurityService.setTestOverride(null));
    NetworkSecurityService.setTestOverride(
      const NetworkSecurityStatus(isBlocked: true),
    );
    ws.sync(1000, playing: true);
    await tester.pump();
    expect(videos.single.value.isPlaying, isFalse);
  });

  testWidgets(
    'fullscreen to PiP and back keeps the same socket, episode and host',
    (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      create();
      ws.room();
      await player.reload();
      final args = NobarPlayerArgs(
        roomCode: 'ABC123',
        animeId: 'a',
        animeTitle: 'Test',
        episodeNumber: 1,
        hostName: 'Host',
        initialRole: NobarRole.guest,
        privacy: NobarRoomPrivacy.publicRoom,
        adoptedPlayback: player,
      );
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const SizedBox()),
          GoRoute(
            path: '/nobar/room/:code',
            builder: (_, state) =>
                NobarPlayerScreen(args: state.extra! as NobarPlayerArgs),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [goRouterProvider.overrideWithValue(router)],
          child: const OmnimeApp(),
        ),
      );
      Future<void> transition() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
      }

      await transition();
      router.push('/nobar/room/ABC123', extra: args);
      await transition();
      expect(find.byType(NobarPlayerScreen), findsOneWidget);
      expect(router.canPop(), isTrue);
      await tester.tap(find.byIcon(LucideIcons.picture_in_picture_2).first);
      await tester.pump(const Duration(milliseconds: 350));
      await transition();
      expect(find.byIcon(LucideIcons.maximize_2), findsOneWidget);
      expect(find.byType(NobarPlayerScreen), findsNothing);
      ws.sync(17000, episode: 2);
      await tester.pump();
      ws.bus.add(
        const NobarHostTransferredEvent(
          hostSub: 'me',
          hostName: 'Me',
          systemMessage: null,
        ),
      );
      await tester.pump();
      expect(find.text('EP 2'), findsOneWidget);
      await tester.tap(find.byIcon(LucideIcons.maximize_2));
      await transition();
      final screen = tester.widget<NobarPlayerScreen>(
        find.byType(NobarPlayerScreen),
      );
      expect(screen.args.adoptedPlayback, same(player));
      expect(player.isHost, isTrue);
      expect(player.episode, 2);
      expect(player.controller!.value.position.inMilliseconds, 17000);
      expect(ws.closes, 0);
      expect(videos.first.closes, 1);
      router.pop();
      await transition();
      expect(ws.closes, 1);
      expect(videos.last.closes, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'resume and expand share a single connection attempt while auth is pending',
    (tester) async {
      NetworkSecurityService.setTestOverride(NetworkSecurityStatus.safe);
      addTearDown(() => NetworkSecurityService.setTestOverride(null));
      final auth = _Auth();
      final socket = NobarSocketClient(
        roomCode: 'ABC123',
        displayName: 'Host',
        initialQuality: '720p',
        authService: auth,
      );
      final first = socket.connect();
      await tester.pump();
      final second = socket.ensureConnected();
      await tester.pump();
      expect(auth.calls, 1);
      socket.dispose();
      auth.token.complete(null);
      await Future.wait([first, second]);
      await socket.ensureConnected();
      expect(auth.calls, 1);
    },
  );

  testWidgets(
    'host pause during a quality change survives the new controller',
    (tester) async {
      create(host: true);
      ws.room(host: true);
      await player.reload();
      await videos.single.seekTo(const Duration(seconds: 41));
      final swap = player.reload(quality: '720p');
      await player.toggle();
      await swap;
      expect(videos.last.value.isPlaying, isFalse);
      expect(videos.last.value.position.inSeconds, 41);
      expect(ws.sent.last, ('pause', 41000, 1));
    },
  );

  Future<void> duringAlignment(
    WidgetTester tester,
    Future<void> Function() act,
  ) async {
    create(host: true);
    ws.room(host: true, position: 41000, playing: true);
    await player.reload();
    ws.sent.clear();
    final swap = player.reload(quality: '720p');
    final gate = Completer<void>();
    videos.last.waitSeek = gate;
    await tester.pump();
    expect(videos.last.lastSeek, const Duration(seconds: 41));
    expect(player.controller, same(videos.first));
    await act();
    gate.complete();
    await swap;
    expect(player.controller, same(videos.last));
    expect(videos.first.closes, 1);
  }

  testWidgets('host pause during replacement seek prevents stale play', (
    tester,
  ) async {
    await duringAlignment(tester, () => player.toggle());
    expect(videos.last.value.isPlaying, isFalse);
    expect(videos.last.value.position.inSeconds, 41);
    expect(ws.sent, [('pause', 41000, 1), ('pause', 41000, 1)]);
  });

  testWidgets('host seek during replacement seek replaces the old target', (
    tester,
  ) async {
    await duringAlignment(
      tester,
      () => player.seek(const Duration(seconds: 83)),
    );
    expect(videos.last.value.position.inSeconds, 83);
    expect(videos.last.value.isPlaying, isTrue);
    expect(ws.sent, [('seek', 83000, 1), ('play', 83000, 1)]);
  });

  testWidgets('a superseded host seek cannot publish during replacement seek', (
    tester,
  ) async {
    await duringAlignment(tester, () async {
      final old = videos.first;
      final slow = Completer<void>();
      old.waitSeek = slow;
      final first = player.seek(const Duration(seconds: 55));
      old.waitSeek = null;
      await player.seek(const Duration(seconds: 83));
      slow.complete();
      await first;
    });
    expect(ws.sent, [('seek', 83000, 1), ('play', 83000, 1)]);
    expect(videos.last.value.position.inSeconds, 83);
  });

  testWidgets(
    'temporary host speed during replacement seek keeps the selected speed',
    (tester) async {
      await duringAlignment(tester, () => player.setSpeed(2, temporary: true));
      expect(videos.last.value.playbackSpeed, 2);
      expect(player.speed, 1);
      await player.setSpeed(player.speed);
      expect(videos.last.value.playbackSpeed, 1);
    },
  );

  for (final playing in [true, false]) {
    final action = playing ? 'pause' : 'play';
    for (final speedFirst in [true, false]) {
      testWidgets(
        'pending host $action survives speed and seek (speedFirst=$speedFirst)',
        (tester) async {
          create(host: true);
          ws.room(host: true, position: 41000, playing: playing);
          await player.reload();
          expect(ws.serverPlaying, playing);
          ws.sent.clear();
          final gate = Completer<void>();
          videos.single.waitToggle = gate;
          final toggle = player.toggle();
          if (speedFirst) {
            await player.setSpeed(1.5);
            await player.seek(const Duration(seconds: 83));
          } else {
            await player.seek(const Duration(seconds: 83));
            await player.setSpeed(1.5);
          }
          expect(ws.serverPlaying, !playing);
          expect(ws.sent.last.$2, 83000);
          expect(ws.serverSpeed, 1.5);
          gate.complete();
          await toggle;
          expect(ws.sent, [
            (action, speedFirst ? 41000 : 83000, 1),
            (speedFirst ? 'seek' : 'speed', 83000, 1),
          ]);
        },
      );
    }
  }

  testWidgets(
    'no seek or speed is sent before the room confirms host ownership',
    (tester) async {
      create(host: true);
      await player.reload();
      await player.seek(const Duration(seconds: 17));
      await player.setSpeed(1.5);
      expect(ws.sent, isEmpty);
      ws.room(host: true);
      expect(ws.sent, [('play', 17000, 1)]);
      await player.seek(const Duration(seconds: 28));
      await player.setSpeed(1);
      expect(ws.sent, [
        ('play', 17000, 1),
        ('seek', 28000, 1),
        ('speed', 28000, 1),
      ]);
      ws.room(position: 14000);
      await tester.pump();
      await player.seek(const Duration(seconds: 44));
      await player.setSpeed(2);
      expect(ws.sent.length, 3);
      expect(videos.single.value.position.inSeconds, 14);
      expect(videos.single.value.playbackSpeed, 1);
    },
  );

  for (final roomFirst in [true, false]) {
    testWidgets(
      'host sends once with roomFirst=$roomFirst and keeps pause on reconnect',
      (tester) async {
        create(host: true);
        if (roomFirst) ws.room(host: true);
        expect(ws.sent, isEmpty);
        await player.reload();
        if (!roomFirst) {
          expect(ws.sent, isEmpty);
          ws.room(host: true);
        }
        ws.room(host: true);
        expect(ws.sent, [('play', 0, 1)]);
        await player.toggle();
        ws.bus.add(const NobarPhaseEvent(NobarConnectionPhase.reconnecting));
        ws.room(host: true, playing: true);
        ws.room(host: true, playing: true);
        expect(ws.sent, [('play', 0, 1), ('pause', 0, 1), ('pause', 0, 1)]);
        expect(videos.single.value.isPlaying, isFalse);
      },
    );
  }
  testWidgets(
    'unconfirmed host paused before room state never announces play',
    (tester) async {
      create(host: true);
      await player.reload();
      await player.toggle();
      expect(ws.sent, isEmpty);
      ws.room(host: true);
      expect(ws.sent, [('pause', 0, 1)]);
    },
  );
  testWidgets(
    'guest snapshot overrides initial role and only projects time since receipt',
    (tester) async {
      create(host: true);
      ws.room(position: 10000, playing: true, speed: 1.5);
      now = const Duration(seconds: 4);
      await player.reload();
      expect(videos.single.value.position.inMilliseconds, 16000);
      expect(videos.single.value.playbackSpeed, 1.5);
      expect(ws.sent, isEmpty);
      ws.sync(32000);
      await tester.pump();
      final pending = player.reload();
      now += const Duration(seconds: 9);
      await pending;
      expect(videos.last.value.position.inMilliseconds, 32000);
      expect(videos.last.value.isPlaying, isFalse);
    },
  );
  testWidgets(
    'reload starts at live position unless superseded by newer sync',
    (tester) async {
      create();
      ws.room(playing: true, position: 10000);
      await player.reload();
      await videos.last.seekTo(const Duration(seconds: 90));
      final load = player.reload();
      now += const Duration(seconds: 3);
      await load;
      expect(videos.last.value.position.inMilliseconds, 93000);
      final again = player.reload();
      ws.sync(13000);
      await again;
      expect(videos.last.value.position.inMilliseconds, 13000);
      expect(videos.last.value.isPlaying, isFalse);
    },
  );
  testWidgets('late seek cannot resume playback after a newer pause', (
    tester,
  ) async {
    create();
    ws.room();
    await player.reload();
    final vc = videos.single;
    vc.waitSeek = Completer<void>();
    ws.sync(14000, playing: true);
    await tester.pump();
    ws.sync(3000);
    vc.waitSeek!.complete();
    await tester.pump();
    expect(vc.value.position.inMilliseconds, 3000);
    expect(vc.value.isPlaying, isFalse);
  });
  testWidgets(
    'PiP follows guest sync, blocks guest controls and publishes after transfer',
    (tester) async {
      create();
      final notifier = FloatingPipNotifier();
      addTearDown(notifier.dispose);
      ws.room();
      await player.reload();
      final vc = videos.single;
      notifier.enterPip(pip, nobar: player);
      ws.sync(11000, playing: true);
      await tester.pump();
      expect(vc.value.position.inMilliseconds, 11000);
      expect(vc.value.isPlaying, isTrue);
      notifier.togglePlayPause();
      await tester.pump();
      expect(vc.value.isPlaying, isTrue);
      expect(ws.sent, isEmpty);
      ws.bus.add(
        const NobarHostTransferredEvent(
          hostSub: 'me',
          hostName: 'Me',
          systemMessage: null,
        ),
      );
      notifier.togglePlayPause();
      await tester.pump();
      expect(ws.sent, [('pause', 11000, 1)]);
      notifier.togglePlayPause();
      await tester.pump();
      expect(ws.sent.last, ('play', 11000, 1));
      final handoff = notifier.consumeForExpandWithController()!;
      expect(handoff.nobar, same(player));
      expect(ws.closes, 0);
      expect(vc.closes, 0);
      expect(player.isHost, isTrue);
      expect(player.controller, same(vc));
      notifier.enterPip(pip, nobar: player);
      notifier.closePip();
      expect(ws.closes, 1);
      expect(vc.closes, 1);
      expect(ws.bus.hasListener, isFalse);
    },
  );
  testWidgets(
    'PiP replaces an episode and continues receiving sync during expansion',
    (tester) async {
      create();
      final notifier = FloatingPipNotifier();
      addTearDown(notifier.dispose);
      ws.room(playing: true, position: 95000);
      await player.reload();
      notifier.enterPip(pip, nobar: player);
      ws.sync(0, playing: true, episode: 2);
      await tester.pump();
      expect(videos.first.closes, 1);
      expect(notifier.liveController, same(videos.last));
      expect(videos.last.value.position, Duration.zero);
      expect(videos.last.value.isPlaying, isTrue);
      final handoff = notifier.consumeForExpandWithController()!;
      expect(handoff.session.episodeNumber, 2);
      ws.sync(17000, episode: 2);
      await tester.pump();
      expect(handoff.nobar!.controller!.value.position.inMilliseconds, 17000);
      expect(videos.last.value.isPlaying, isFalse);
      expect(ws.sent, isEmpty);
    },
  );
  testWidgets(
    'stale stream resolution cannot replace a newer episode or survive close',
    (tester) async {
      final old = Completer<EpisodeStreamData>();
      create(load: (ep) => ep == 1 ? old.future : Future.value(media));
      ws.room();
      final load = player.reload();
      ws.sync(7000, episode: 2);
      await tester.pump();
      old.complete(media);
      await load;
      expect(videos.length, 1);
      expect(player.episode, 2);
      expect(videos.last.value.position.inMilliseconds, 7000);
      final extra = player.reload();
      player.dispose();
      await extra;
      expect(videos.length, 1);
      expect(ws.closes, 1);
    },
  );
}
