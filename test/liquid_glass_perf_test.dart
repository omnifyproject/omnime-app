import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/core/theme/omnime_theme.dart';
import 'package:omnime/core/widgets/liquid_glass.dart';
import 'package:omnime/features/player/models/stream_models.dart';
import 'package:omnime/features/player/providers/player_providers.dart';
import 'package:omnime/features/player/widgets/floating_pip_overlay.dart';

void main() {
  test('LiquidGlassSurface.sharedBlur reuses quantized ImageFilter instances', () {
    final a = LiquidGlassSurface.sharedBlur(7.2);
    final b = LiquidGlassSurface.sharedBlur(7.1);
    final c = LiquidGlassSurface.sharedBlur(18.0);
    expect(identical(a, b), isTrue);
    expect(identical(a, c), isFalse);
  });

  testWidgets('LiquidGlassSurface uses grouped BackdropFilter only when enabled',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BackdropGroup(
            child: const Column(
              children: [
                LiquidGlassSurface(grouped: false, child: SizedBox(width: 20, height: 20)),
                LiquidGlassSurface(grouped: true, child: SizedBox(width: 20, height: 20)),
              ],
            ),
          ),
        ),
      ),
    );

    final filters = tester
        .renderObjectList<RenderBackdropFilter>(find.byType(BackdropFilter))
        .toList();
    expect(filters, hasLength(2));
    expect(filters[0].backdropKey, isNull);
    expect(filters[1].backdropKey, isNotNull);
  });

  testWidgets('FloatingPipOverlay clock tick and drag keep glass orbs mounted without rebuild',
      (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    container.read(floatingPipProvider.notifier).enterPip(
          const FloatingPipSession(
            animeId: 'perf-check',
            animeTitle: 'Perf Test',
            episodeNumber: 3,
            positionSeconds: 60,
            durationSeconds: 1200,
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: OmnimeTheme.dark(),
          home: const Scaffold(
            body: Stack(children: [FloatingPipOverlay()]),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('01:00'), findsOneWidget);

    final orbsBefore = tester
        .widgetList<LiquidGlassSurface>(find.byType(LiquidGlassSurface))
        .toList();
    expect(orbsBefore, hasLength(4));
    final pipRenderFilters = tester
        .renderObjectList<RenderBackdropFilter>(find.byType(BackdropFilter))
        .toList();
    expect(pipRenderFilters, hasLength(4));
    final sharedKey = pipRenderFilters.first.backdropKey;
    expect(sharedKey, isNotNull);
    expect(
      pipRenderFilters.every((f) => identical(f.backdropKey, sharedKey)),
      isTrue,
    );

    // Tick position only: clock updates, orbs retain identical widget instances.
    container.read(floatingPipProvider.notifier).state = const FloatingPipSession(
      animeId: 'perf-check',
      animeTitle: 'Perf Test',
      episodeNumber: 3,
      positionSeconds: 65,
      durationSeconds: 1200,
    );
    await tester.pump();
    expect(find.text('01:05'), findsOneWidget);

    final orbsAfterTick = tester
        .widgetList<LiquidGlassSurface>(find.byType(LiquidGlassSurface))
        .toList();
    for (var i = 0; i < 4; i++) {
      expect(identical(orbsBefore[i], orbsAfterTick[i]), isTrue);
    }

    // Drag card: Positioned moves, orbs still keep identical widget instances.
    final beforePos = tester.widget<Positioned>(
      find.ancestor(of: find.text('EP 3'), matching: find.byType(Positioned)).last,
    );
    await tester.drag(find.text('EP 3'), const Offset(-30, -25));
    await tester.pump();
    final afterPos = tester.widget<Positioned>(
      find.ancestor(of: find.text('EP 3'), matching: find.byType(Positioned)).last,
    );
    expect(afterPos.right, isNot(beforePos.right));
    expect(afterPos.bottom, isNot(beforePos.bottom));

    final orbsAfterDrag = tester
        .widgetList<LiquidGlassSurface>(find.byType(LiquidGlassSurface))
        .toList();
    for (var i = 0; i < 4; i++) {
      expect(identical(orbsBefore[i], orbsAfterDrag[i]), isTrue);
    }

    container.read(floatingPipProvider.notifier).closePip();
    await tester.pump();
  });
}
