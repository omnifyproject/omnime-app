import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:omnime/app.dart';
import 'package:omnime/core/auth/auth_service.dart';
import 'package:omnime/core/data/user_profile_repository.dart';
import 'package:omnime/core/models/anime_detail_models.dart';
import 'package:omnime/core/network/network_status_provider.dart';
import 'package:omnime/core/security/network_security_guard.dart';
import 'package:omnime/features/detail/providers/anime_detail_provider.dart';
import 'package:omnime/features/player/models/stream_models.dart';
import 'package:omnime/features/player/providers/player_providers.dart';
import 'package:omnime/features/player/stream_player_screen.dart';
import 'package:omnime/features/player/widgets/player_stage_controls.dart';
import 'package:omnime/features/profile/providers/profile_providers.dart';
import 'package:omnime/features/settings/providers/settings_providers.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart'
    as vp;
// webview_flutter does not re-export the platform classes needed by this fake.
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart'
    as web;

class _User extends Fake implements User {
  @override
  String get uid => 'viewer';
}

class _Profile extends Fake implements UserProfileRepository {
  final saved = <int>[];
  final completed = <int>[];
  final _playbacks = UserProfileRepository();

  @override
  WatchPlayback startWatchPlayback({
    required String uid,
    required String animeId,
    required int episode,
    WatchPlayback? previous,
  }) => _playbacks.startWatchPlayback(
    uid: uid,
    animeId: animeId,
    episode: episode,
    previous: previous,
  );
  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName == #saveWatchProgress) {
      saved.add(call.namedArguments[#entry].positionSeconds as int);
    } else if (call.memberName == #recordCompletedEpisode) {
      completed.add(call.namedArguments[#episodeNumber] as int);
    } else if (call.memberName == #flushPendingCompletions) {
      return Future<void>.value();
    } else {
      return super.noSuchMethod(call);
    }
    return Future<void>.value();
  }
}

class _Detail extends AnimeDetailNotifier {
  @override
  AnimeDetail build(AnimeDetailArgs arg) => const AnimeDetail(
    id: 'show',
    title: 'Show',
    episodes: [
      AnimeEpisode(
        episodeId: 'show-ep-1',
        episodeNumber: 1,
        title: 'Episode 1',
      ),
      AnimeEpisode(
        episodeId: 'show-ep-2',
        episodeNumber: 2,
        title: 'Episode 2',
      ),
    ],
  );
}

class _Settings extends AppSettingsNotifier {
  @override
  AppSettingsState build() =>
      const AppSettingsState(defaultQuality: DefaultVideoQuality.p1080);
}

class _Video extends VideoPlayerController {
  _Video() : super.networkUrl(Uri.parse('https://example.org/high.mp4')) {
    value = value.copyWith(
      duration: const Duration(seconds: 1200),
      size: const Size(1280, 720),
      isInitialized: true,
      isPlaying: true,
      playbackSpeed: 1.5,
    );
  }
  @override
  Future<void> play() async {
    value = value.copyWith(isPlaying: true);
  }

  @override
  Future<void> pause() async {
    value = value.copyWith(isPlaying: false);
  }

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    value = value.copyWith(playbackSpeed: speed);
  }

  @override
  Future<void> seekTo(Duration position) async {
    value = value.copyWith(position: position);
  }
}

Future<void> frame(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 60));
  await t.pump(const Duration(milliseconds: 500));
  await t.pump();
}

Future<void> _mount(
  WidgetTester t,
  _Video? video, {
  _Profile? profile,
  PlaybackContinuity? continuity,
  bool observeRoutes = false,
  bool embed720 = false,
}) async {
  t.view.physicalSize = const Size(480, 980);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  NetworkSecurityService.setTestOverride(NetworkSecurityStatus.safe);
  addTearDown(() => NetworkSecurityService.setTestOverride(null));
  EpisodeStreamCacheStore.write(
    EpisodeStreamData.fromJson({
      'streams': [
        {'quality': '720p', 'url': 'https://example.org/next.mp4'},
      ],
    }, episodeId: 'show-ep-2'),
  );
  addTearDown(() => EpisodeStreamCacheStore.invalidate('show-ep-2'));
  final router = GoRouter(
    observers: [if (observeRoutes) omnimeRouteObserver],
    routes: [
      GoRoute(path: '/', builder: (_, _) => const SizedBox()),
      GoRoute(path: '/nobar/room/:code', builder: (_, _) => const SizedBox()),
      GoRoute(
        path: '/watch/:animeId',
        builder: (_, state) =>
            StreamPlayerScreen(args: state.extra! as StreamPlayerArgs),
      ),
    ],
  );
  addTearDown(router.dispose);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        goRouterProvider.overrideWithValue(router),
        appSettingsProvider.overrideWith(_Settings.new),
        animeDetailProvider.overrideWith(_Detail.new),
        isOfflineProvider.overrideWithValue(false),
        if (profile != null) ...[
          authStateProvider.overrideWith((_) => Stream.value(_User())),
          userProfileRepositoryProvider.overrideWithValue(profile),
        ],
        episodeStreamProvider.overrideWith(
          (_, arg) async => EpisodeStreamData.fromJson({
            'episode_number': arg.episodeNumber,
            'duration_seconds': 1200,
            'streams': [
              {'quality': '1080p', 'url': 'https://example.org/high.mp4'},
              {
                'quality': '720p',
                'url': embed720
                    ? 'https://example.org/embed'
                    : 'https://example.org/low.mp4',
              },
            ],
          }, episodeId: arg.episodeId),
        ),
      ],
      child: const OmnimeApp(),
    ),
  );
  await frame(t);
  router.push(
    '/watch/show?ep=1',
    extra: StreamPlayerArgs(
      animeId: 'show',
      adoptedController: video,
      continuity: continuity,
    ),
  );
  await frame(t);
}

Future<void> setSleep(WidgetTester t, String label) async {
  await t.tap(find.byIcon(LucideIcons.settings).first);
  await frame(t);
  await t.tap(find.text('Timer Tidur').last);
  await frame(t);
  await t.tap(find.text(label).last);
  await frame(t);
}

class _WebPlatform extends web.WebViewPlatform {
  @override
  web.PlatformWebViewController createPlatformWebViewController(
    web.PlatformWebViewControllerCreationParams params,
  ) => _WebController(params);

  @override
  web.PlatformNavigationDelegate createPlatformNavigationDelegate(
    web.PlatformNavigationDelegateCreationParams params,
  ) => _WebDelegate(params);

  @override
  web.PlatformWebViewWidget createPlatformWebViewWidget(
    web.PlatformWebViewWidgetCreationParams params,
  ) => _WebWidget(params);
}

class _WebController extends web.PlatformWebViewController {
  _WebController(super.params) : super.implementation();
  @override
  Future<void> loadRequest(web.LoadRequestParams params) async {}
  @override
  Future<void> setJavaScriptMode(web.JavaScriptMode mode) async {}
  @override
  Future<void> setBackgroundColor(Color color) async {}
  @override
  Future<void> setPlatformNavigationDelegate(
    web.PlatformNavigationDelegate handler,
  ) async {}
}

class _WebDelegate extends web.PlatformNavigationDelegate {
  _WebDelegate(super.params) : super.implementation();
  @override
  Future<void> setOnNavigationRequest(
    web.NavigationRequestCallback callback,
  ) async {}
  @override
  Future<void> setOnPageFinished(web.PageEventCallback callback) async {}
  @override
  Future<void> setOnWebResourceError(
    web.WebResourceErrorCallback callback,
  ) async {}
}

class _WebWidget extends web.PlatformWebViewWidget {
  _WebWidget(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox(key: Key('test-embed'));
}

class _Platform extends vp.VideoPlayerPlatform {
  Completer<void>? initializing;
  Completer<void>? seeking;
  Completer<void>? starting;
  final playCalls = <int>[];
  final urls = <String?>[];
  final viewTypes = <vp.VideoViewType>[];
  final positions = <int, Duration>{};
  final playing = <int>{};
  @override
  Future<void> init() async {}
  @override
  Future<int> createWithOptions(vp.VideoCreationOptions options) async {
    viewTypes.add(options.viewType);
    urls.add(options.dataSource.uri);
    if (initializing != null) await initializing!.future;
    return urls.length;
  }

  @override
  Stream<vp.VideoEvent> videoEventsFor(int playerId) => Stream.value(
    vp.VideoEvent(
      eventType: vp.VideoEventType.initialized,
      duration: const Duration(seconds: 120),
      size: const Size(1280, 720),
    ),
  );
  @override
  Future<void> dispose(int playerId) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> play(int playerId) async {
    playCalls.add(playerId);
    if (starting != null) await starting!.future;
    playing.add(playerId);
  }

  @override
  Future<void> pause(int playerId) async {
    playing.remove(playerId);
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    positions[playerId] = position;
    if (seeking != null) await seeking!.future;
  }

  @override
  Future<Duration> getPosition(int playerId) async =>
      positions[playerId] ?? Duration.zero;
  @override
  Widget buildViewWithOptions(vp.VideoViewOptions options) => const SizedBox();
}

_Platform _installVideo() {
  final original = vp.VideoPlayerPlatform.instance;
  final platform = _Platform();
  vp.VideoPlayerPlatform.instance = platform;
  addTearDown(() => vp.VideoPlayerPlatform.instance = original);
  return platform;
}

Future<void> enterPip(WidgetTester t) async {
  t
      .widgetList<StageCircleButton>(find.byType(StageCircleButton))
      .firstWhere((b) => b.icon == LucideIcons.picture_in_picture_2)
      .onTap();
  await frame(t);
  await frame(t);
  expect(find.byType(StreamPlayerScreen), findsNothing);
}

Future<void> expandPip(WidgetTester t) async {
  await t.tap(find.byIcon(LucideIcons.maximize_2));
  await frame(t);
  expect(find.byType(StreamPlayerScreen), findsOneWidget);
}

Future<void> _select720(WidgetTester t) async {
  await t.tap(find.byIcon(LucideIcons.settings).first);
  await frame(t);
  await t.tap(find.text('Kualitas Video').last);
  await frame(t);
  await t.tap(find.text('720p').last);
  await frame(t);
}

void main() {
  testWidgets('switching to WebView cancels sleep and hides the timer', (
    t,
  ) async {
    final original = web.WebViewPlatform.instance;
    web.WebViewPlatform.instance = _WebPlatform();
    if (original != null) {
      addTearDown(() => web.WebViewPlatform.instance = original);
    }
    final session = PlaybackContinuity()
      ..setSleep(SleepTimerMode.minutes15, delay: const Duration(seconds: 8));
    await _mount(t, _Video(), continuity: session, embed720: true);
    await _select720(t);
    expect(find.byKey(const Key('test-embed')), findsOneWidget);
    expect(session.sleepMode, SleepTimerMode.off);
    expect(session.sleepEndsAt, isNull);
    await t.tap(find.byIcon(LucideIcons.settings).first);
    await frame(t);
    expect(find.text('Kualitas Video'), findsOneWidget);
    expect(find.text('Timer Tidur'), findsNothing);
    await t.pump(const Duration(seconds: 5));
    await frame(t);
    expect(session.autoNextDismissed, isFalse);
    expect(find.textContaining('Pemutaran dijeda'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  for (final pending in [false, true]) {
    testWidgets('Nobar blocks auto-next (pending countdown: $pending)', (
      t,
    ) async {
      final platform = _installVideo();
      final video = _Video();
      await _mount(t, video, observeRoutes: true);
      if (pending) await video.seekTo(const Duration(seconds: 1191));
      await t.pump();
      final router = GoRouter.of(t.element(find.byType(StreamPlayerScreen)));
      router.push('/nobar/room/test');
      await frame(t);
      expect(video.value.isPlaying, isFalse);
      await video.seekTo(const Duration(seconds: 1195));
      if (pending) {
        await video.play();
        await frame(t);
        expect(video.value.isPlaying, isFalse);
      }
      await t.pump(const Duration(seconds: 7));
      await frame(t);
      expect(platform.urls, isEmpty);
      router.pop();
      await frame(t);
      expect(
        t.widget<VideoPlayer>(find.byType(VideoPlayer)).controller,
        same(video),
      );
      expect(video.value.isPlaying, isFalse);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Nobar blocks autoplay of a pending native controller', (
    t,
  ) async {
    final platform = _installVideo()..initializing = Completer<void>();
    await _mount(t, null, observeRoutes: true);
    expect(platform.urls, hasLength(1));
    final router = GoRouter.of(t.element(find.byType(StreamPlayerScreen)));
    router.push('/nobar/room/test');
    await frame(t);
    platform.initializing!.complete();
    await frame(t);
    expect(platform.playCalls, isEmpty);
    router.pop();
    await frame(t);
    expect(
      t
          .widget<VideoPlayer>(find.byType(VideoPlayer))
          .controller
          .value
          .isPlaying,
      isFalse,
    );
    await t.pumpWidget(const SizedBox());
  });

  for (final phase in ['initialization', 'quality seek', 'quality play']) {
    testWidgets('sleep wins during delayed $phase', (t) async {
      final platform = _installVideo();
      final gate = Completer<void>();
      _Video? video;
      final session = PlaybackContinuity()
        ..setSleep(SleepTimerMode.minutes15, delay: const Duration(seconds: 5));
      if (phase == 'initialization') {
        platform.initializing = gate;
        await _mount(t, null, continuity: session);
      } else {
        video = _Video();
        await video.seekTo(const Duration(seconds: 42));
        await _mount(t, video, continuity: session);
        if (phase == 'quality seek') {
          platform.seeking = gate;
        } else {
          platform.starting = gate;
        }
        await _select720(t);
        expect(platform.positions[1], const Duration(seconds: 42));
      }
      expect(platform.urls, hasLength(1));
      expect(session.sleepMode, SleepTimerMode.minutes15);
      final expectedPlays = phase == 'quality play' ? [1] : <int>[];
      expect(platform.playCalls, expectedPlays);
      await t.pump(const Duration(seconds: 5));
      expect(session.sleepMode, SleepTimerMode.off);
      if (phase == 'quality seek') {
        // Late native playing event from the controller being replaced.
        video!.value = video.value.copyWith(isPlaying: true);
      }
      gate.complete();
      await frame(t);
      expect(platform.playCalls, expectedPlays);
      expect(platform.playing, isEmpty);
      final replacement = t
          .widget<VideoPlayer>(find.byType(VideoPlayer).last)
          .controller;
      expect(replacement.dataSource, platform.urls.single);
      expect(replacement.value.isPlaying, isFalse);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 4));
    });
  }

  testWidgets(
    'initialized 1080p decoder failure restores position on one 720p attempt',
    (t) async {
      final platform = _installVideo();
      await _mount(t, null);
      await frame(t);
      final original = t
          .widget<VideoPlayer>(find.byType(VideoPlayer).last)
          .controller;
      expect(original.value.isInitialized, isTrue);
      expect(platform.urls, ['https://example.org/high.mp4']);
      await original.seekTo(const Duration(seconds: 42));
      await original.pause();
      original.value = VideoPlayerValue.erroneous(
        'MediaCodecVideoRenderer error',
      );
      await frame(t);
      expect(platform.urls, [
        'https://example.org/high.mp4',
        'https://example.org/low.mp4',
      ]);
      expect(platform.viewTypes, everyElement(vp.VideoViewType.platformView));
      expect(platform.positions[2], const Duration(seconds: 42));
      expect(platform.playing, isNot(contains(2)));
      final backup = t
          .widget<VideoPlayer>(find.byType(VideoPlayer).last)
          .controller;
      backup.value = VideoPlayerValue.erroneous(
        'MediaCodecVideoRenderer error',
      );
      await frame(t);
      expect(platform.urls, hasLength(2));
      await t.pump(const Duration(seconds: 4));
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'deadline between consuming PiP and mounting fullscreen still pauses',
    (t) async {
      final video = _Video();
      final session = PlaybackContinuity()
        ..setSleep(
          SleepTimerMode.minutes15,
          delay: const Duration(minutes: 15),
        );
      final pip = FloatingPipNotifier();
      addTearDown(pip.dispose);
      pip.enterPip(
        FloatingPipSession(
          animeId: 'show',
          animeTitle: 'Show',
          episodeNumber: 1,
          continuity: session,
        ),
        controller: video,
      );
      final expanded = pip.consumeForExpandWithController()!;
      await t.pump(const Duration(minutes: 15));
      expect(expanded.controller!.value.isPlaying, isFalse);
      await video.dispose();
    },
  );

  testWidgets(
    'PiP expansion keeps the original deadline and completed episode',
    (t) async {
      final video = _Video();
      final profile = _Profile();
      await _mount(t, video, profile: profile);
      await video.seekTo(const Duration(seconds: 1019));
      await video.seekTo(const Duration(seconds: 1020));
      expect(profile.completed, [1]);
      await setSleep(t, '15 menit');
      await enterPip(t);
      await t.pump(const Duration(minutes: 10));
      await expandPip(t);
      await video.seekTo(const Duration(seconds: 1035));
      expect(video.value.isPlaying, isTrue);
      await t.pump(const Duration(minutes: 5));
      expect(video.value.isPlaying, isFalse);
      await t.pump(const Duration(seconds: 4));
      await t.pumpWidget(const SizedBox());
      expect(profile.completed, [1]);
      expect(profile.saved, [1019]);
    },
  );

  testWidgets('end-of-episode sleep expires in PiP without replay on expand', (
    t,
  ) async {
    final video = _Video();
    await _mount(t, video);
    await setSleep(t, 'Akhir episode ini');
    await enterPip(t);
    await video.seekTo(const Duration(seconds: 1200));
    await t.pump(const Duration(seconds: 4));
    expect(video.value.isPlaying, isFalse);
    await expandPip(t);
    await t.pump(const Duration(seconds: 7));
    expect(video.value.isPlaying, isFalse);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('decoder failure does not repeat a used 720p fallback', (
    t,
  ) async {
    final platform = _installVideo();
    final video = _Video();
    final session = PlaybackContinuity()..tried720p = true;
    await _mount(t, video, continuity: session);
    video.value = VideoPlayerValue.erroneous('MediaCodecVideoRenderer error');
    await frame(t);
    expect(platform.urls, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  for (final sleep in [false, true]) {
    testWidgets('near EOF error allows manual retry only (sleep: $sleep)', (
      t,
    ) async {
      final platform = _installVideo();
      final video = _Video();
      final session = PlaybackContinuity();
      if (sleep) session.setSleep(SleepTimerMode.endOfEpisode);
      await _mount(t, video, continuity: session);
      await video.seekTo(const Duration(seconds: 1199));
      video.value = VideoPlayerValue.erroneous('Source error');
      await frame(t);
      if (!sleep) {
        await t.tap(find.text('Batal'));
        await frame(t);
      }
      await t.pump(const Duration(seconds: 7));
      expect(platform.urls, isEmpty);
      expect(session.sleepMode, SleepTimerMode.off);
      expect(find.text('Muat Ulang'), findsOneWidget);
      await t.tap(find.text('Muat Ulang'));
      await frame(t);
      await frame(t);
      expect(platform.urls, ['https://example.org/high.mp4']);
      expect(platform.playing, {1});
      expect(find.text('Muat Ulang'), findsNothing);
      final retried = t
          .widget<VideoPlayer>(find.byType(VideoPlayer))
          .controller;
      retried.value = VideoPlayerValue.erroneous('Source error');
      await frame(t);
      await t.tap(find.text('Muat Ulang'));
      await frame(t);
      expect(platform.urls, hasLength(1), reason: 'retry cooldown');
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('near EOF error still allows auto-next', (t) async {
    final platform = _installVideo();
    final video = _Video();
    await _mount(t, video);
    await video.seekTo(const Duration(seconds: 1199));
    video.value = VideoPlayerValue.erroneous('Source error');
    await frame(t);
    expect(platform.urls, isEmpty);
    expect(find.text('Muat Ulang'), findsNothing);
    await t.pump(const Duration(seconds: 6));
    await frame(t);
    expect(platform.urls, hasLength(1));
    expect(platform.playing, {1});
    await t.pumpWidget(const SizedBox());
  });

  for (final second in [117, 118, 119, 120]) {
    testWidgets('quality switch at $second seconds of 120 does not rewind', (
      t,
    ) async {
      final platform = _installVideo();
      final video = _Video();
      video.value = video.value.copyWith(
        duration: const Duration(seconds: 120),
        position: Duration(seconds: second),
        isPlaying: second != 120,
        isCompleted: second == 120,
      );
      await _mount(t, video);
      await _select720(t);
      expect(platform.urls, ['https://example.org/low.mp4']);
      expect(platform.positions[1], Duration(seconds: second.clamp(0, 118)));
      expect(platform.playing.contains(1), second != 120);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 4));
    });
  }

  for (final error in [
    'MediaCodecVideoRenderer error',
    'SocketException: connection reset',
  ]) {
    testWidgets('runtime: $error', (t) async {
      final platform = _installVideo();
      final video = _Video();
      await _mount(t, video);
      await video.seekTo(const Duration(seconds: 42));
      video.value = VideoPlayerValue.erroneous(error);
      await frame(t);
      if (error.startsWith('MediaCodec')) {
        expect(platform.urls, ['https://example.org/low.mp4']);
        expect(platform.positions[1], const Duration(seconds: 42));
        expect(platform.playing, {1});
      } else {
        expect(platform.urls, isEmpty);
      }
      await t.pump(const Duration(seconds: 4));
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('hold restores the active speed after PiP expansion', (t) async {
    final video = _Video();
    await _mount(t, video);
    await enterPip(t);
    await expandPip(t);
    final target = find.byWidgetPredicate(
      (w) =>
          w is GestureDetector &&
          w.onLongPressStart != null &&
          w.onDoubleTapDown != null,
    );
    final gesture = await t.startGesture(
      t.getCenter(target) + const Offset(95, 0),
    );
    await t.pump(const Duration(milliseconds: 650));
    expect(video.value.playbackSpeed, 2);
    await gesture.up();
    expect(video.value.playbackSpeed, 1.5);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('completion survives later ticks, pause and dispose', (t) async {
    final video = _Video();
    final profile = _Profile();
    await _mount(t, video, profile: profile);
    await video.seekTo(const Duration(seconds: 1000));
    await video.seekTo(const Duration(seconds: 1020));
    await video.seekTo(const Duration(seconds: 1035));
    await video.pause();
    await t.pumpWidget(const SizedBox());
    expect(profile.completed, [1]);
    expect(profile.saved, [1000]);
  });

  testWidgets(
    'selecting sleep at nine seconds left cancels existing countdown',
    (t) async {
      final video = _Video();
      await _mount(t, video);
      await video.seekTo(const Duration(seconds: 1191));
      await t.pump();
      await setSleep(t, 'Akhir episode ini');
      await t.pump(const Duration(seconds: 6));
      expect(video.value.isPlaying, isTrue);
      await video.seekTo(const Duration(seconds: 1200));
      await t.pump(const Duration(seconds: 4));
      expect(video.value.isPlaying, isFalse);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('sleep deadline continues while in floating PiP', (t) async {
    final video = _Video();
    await _mount(t, video);
    await setSleep(t, '15 menit');
    await enterPip(t);
    await t.pump(const Duration(minutes: 14));
    expect(video.value.isPlaying, isTrue);
    await t.pump(const Duration(minutes: 1));
    expect(video.value.isPlaying, isFalse);
    await t.pumpWidget(const SizedBox());
  });
}
