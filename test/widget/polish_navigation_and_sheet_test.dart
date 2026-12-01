import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:kith_app/core/theme/app_colors.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/core/widgets/tactile_bottom_sheet.dart';
import 'package:kith_app/core/widgets/tactile_pressable.dart';
import 'package:kith_app/presentation/router/app_router.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('Motion, Navigation & Bottom Sheet Polish Suite', () {
    testWidgets('TactilePressable compresses to 0.97 on press-down (90ms), springs back (160ms), and triggers haptics', (tester) async {
      final List<String> hapticCalls = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          hapticCalls.add('${call.arguments}');
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      bool tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Center(
              child: TactilePressable(
                onTap: () => tapped = true,
                child: const SizedBox(
                  width: 120,
                  height: 52,
                  child: Text('Tap Card'),
                ),
              ),
            ),
          ),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Tap Card')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));

      final pressedTransform = tester.widget<ScaleTransition>(
        find.descendant(
          of: find.byType(TactilePressable),
          matching: find.byType(ScaleTransition),
        ),
      );
      expect(pressedTransform.scale.value, closeTo(0.97, 0.005));

      await gesture.up();
      await tester.pump();
      await tester.pumpAndSettle();

      expect(tapped, isTrue);
      expect(hapticCalls, contains('HapticFeedbackType.lightImpact'));
      expect(pressedTransform.scale.value, closeTo(1.0, 0.005));
    });

    testWidgets('KithCircularBackButton renders 36dp elevated circle inside 48dp hit target', (tester) async {
      bool popped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            appBar: AppBar(
              leadingWidth: 56,
              leading: KithCircularBackButton(onPressed: () => popped = true),
            ),
          ),
        ),
      );

      final iconFinder = find.byIcon(Icons.arrow_back_rounded);
      expect(iconFinder, findsOneWidget);

      final circleSize = tester.getSize(
        find.ancestor(of: iconFinder, matching: find.byType(Container)).first,
      );
      expect(circleSize.width, 36.0);
      expect(circleSize.height, 36.0);

      await tester.tap(find.byType(KithCircularBackButton));
      await tester.pumpAndSettle();
      expect(popped, isTrue);
    });

    testWidgets('TactileBottomSheet snaps across 0.14 / 0.55 / 0.94 and animates floating toggle', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = DraggableScrollableController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            backgroundColor: AppColors.canvasBackground,
            body: TactileBottomSheet(
              controller: controller,
              initialChildSize: 0.55,
              minChildSize: 0.14,
              maxChildSize: 0.94,
              builder: (_, sc) => ListView(
                controller: sc,
                children: const [
                  ListTile(title: Text('Trip Ledger Row 1')),
                  ListTile(title: Text('Trip Ledger Row 2')),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('Trip Ledger Row 1'), findsOneWidget);
      expect(find.text('Balances'), findsOneWidget);

      // Collapse sheet near 0.14 -> floating pill switches to "Summary"
      controller.jumpTo(0.14);
      await tester.pumpAndSettle();
      expect(find.text('Summary'), findsOneWidget);

      // Expand sheet to 0.94 -> floating toggle animates opacity smoothly to 0.0
      controller.jumpTo(0.94);
      await tester.pumpAndSettle();
      final opacityWidget = tester.widget<AnimatedOpacity>(
        find.byType(AnimatedOpacity).last,
      );
      expect(opacityWidget.opacity, closeTo(0.0, 0.01));
    });

    testWidgets('KithPredictiveSlidePage applies incoming slide, -0.25 parallax, 0.12 scrim, and edge-swipe back without losing state', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      int counterOnPageA = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Navigator(
            pages: [
              KithPredictiveSlidePage<void>(
                key: const ValueKey('page_a'),
                child: StatefulBuilder(
                  builder: (innerCtx, setInnerState) => Scaffold(
                    body: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text('Loaded Screen A: $counterOnPageA'),
                        ElevatedButton(
                          onPressed: () {
                            setInnerState(() => counterOnPageA = 7);
                            Navigator.of(innerCtx).push(
                              const KithPredictiveSlidePage<void>(
                                key: ValueKey('page_b'),
                                child: Scaffold(
                                  body: Center(child: Text('Screen B')),
                                ),
                              ).createRoute(innerCtx),
                            );
                          },
                          child: const Text('Push B'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            onDidRemovePage: (_) {},
          ),
        ),
      );

      // Push Screen B and inspect mid-transition frame (150ms of 300ms)
      await tester.tap(find.text('Push B'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      expect(find.text('Screen B'), findsOneWidget);
      // Verify -0.25 parallax FractionalTranslation and 12% black scrim animate on Page A
      final parallaxLayers = tester.widgetList<FractionalTranslation>(
        find.byType(FractionalTranslation),
      ).where((w) => w.translation.dx < 0 && w.translation.dx >= -0.25);
      expect(parallaxLayers, isNotEmpty);

      final scrims = tester.widgetList<ColoredBox>(find.byType(ColoredBox)).where(
        (b) => b.color.r == 0 && b.color.g == 0 && b.color.b == 0 && b.color.a > 0 && b.color.a <= 0.125,
      );
      expect(scrims, isNotEmpty);

      await tester.pumpAndSettle();

      // Perform left-edge horizontal swipe gesture to pop Screen B seamlessly
      await tester.dragFrom(const Offset(10, 800), const Offset(700, 0));
      await tester.pumpAndSettle();

      // Screen A state is preserved cleanly without skeleton/reload flicker
      expect(find.text('Screen B'), findsNothing);
      expect(find.text('Loaded Screen A: 7'), findsOneWidget);
    });
  });
}
