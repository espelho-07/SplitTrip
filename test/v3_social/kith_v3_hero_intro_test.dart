import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/v3_social/data/v3_social_local_store.dart';
import 'package:kith_app/v3_social/state/v3_social_controller.dart';
import 'package:kith_app/v3_social/views/home_v3_shell.dart';
import 'package:kith_app/v3_social/views/intro/kith_v3_hero_intro.dart';
import 'package:provider/provider.dart';

void main() {
  group('KithV3HeroIntro Apple-Style Opening Animation', () {
    testWidgets(
      'Renders Kith emblem, wordmark, and subtitle, then completes into HomeV3Shell within 1.3s',
      (tester) async {
        final controller = V3SocialController(
          localStore: V3SocialLocalStore(dbPathOverride: null),
          seedDemoData: true,
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<V3SocialController>.value(
            value: controller,
            child: const MaterialApp(
              home: KithV3HeroIntro(
                child: HomeV3Shell(),
              ),
            ),
          ),
        );

        // Advance to 450ms (Stage 2 wordmark & tagline visible)
        await tester.pump(const Duration(milliseconds: 450));
        final overlayFinder =
            find.byKey(const ValueKey('kith_v3_hero_intro_overlay'));
        expect(overlayFinder, findsOneWidget);
        expect(
          find.descendant(of: overlayFinder, matching: find.text('Roamore')),
          findsOneWidget,
        );
        expect(
          find.text('Travel stories, shared plans & instant splits.'),
          findsOneWidget,
        );

        // Advance past 1,150ms (within 1.3s) -> intro docks & unmounts cleanly
        await tester.pump(const Duration(milliseconds: 850));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('kith_v3_hero_intro_overlay')), findsNothing);
        expect(find.byType(HomeV3Shell), findsOneWidget);
      },
    );

    testWidgets(
      'Supports tap-anywhere to skip immediately without pending timers',
      (tester) async {
        final controller = V3SocialController(
          localStore: V3SocialLocalStore(dbPathOverride: null),
          seedDemoData: true,
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<V3SocialController>.value(
            value: controller,
            child: const MaterialApp(
              home: KithV3HeroIntro(
                child: HomeV3Shell(),
              ),
            ),
          ),
        );

        await tester.pump(const Duration(milliseconds: 120));
        expect(find.byKey(const ValueKey('kith_v3_hero_intro_overlay')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('kith_v3_hero_intro_overlay')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('kith_v3_hero_intro_overlay')), findsNothing);
        expect(find.byType(HomeV3Shell), findsOneWidget);
      },
    );

    testWidgets(
      'skipIntro: true bypasses intro deterministically for fast tests',
      (tester) async {
        final controller = V3SocialController(
          localStore: V3SocialLocalStore(dbPathOverride: null),
          seedDemoData: true,
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<V3SocialController>.value(
            value: controller,
            child: const MaterialApp(
              home: KithV3HeroIntro(
                skipIntro: true,
                child: HomeV3Shell(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('kith_v3_hero_intro_overlay')), findsNothing);
        expect(find.byType(HomeV3Shell), findsOneWidget);
      },
    );
  });
}
