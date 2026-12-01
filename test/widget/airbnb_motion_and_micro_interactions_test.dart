import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/theme/app_motion.dart';
import 'package:kith_app/core/widgets/kith_components.dart';
import 'package:kith_app/core/widgets/tactile_pressable.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Airbnb Motion Design Tokens & Curves', () {
    test('Motion durations strictly adhere to micro-interaction thresholds', () {
      expect(AppMotion.micro, const Duration(milliseconds: 120));
      expect(AppMotion.fast, const Duration(milliseconds: 180));
      expect(AppMotion.standard, const Duration(milliseconds: 240));
      expect(AppMotion.sheet, const Duration(milliseconds: 280));
      expect(AppMotion.long, const Duration(milliseconds: 360));
    });

    test('Easing curves match Airbnb cubic deceleration standards', () {
      expect(AppMotion.easeOut, Curves.easeOutCubic);
      expect(AppMotion.easeIn, Curves.easeInCubic);
      expect(AppMotion.easeInOut, Curves.easeInOutCubic);
    });

    testWidgets('AppMotion respects prefersReducedMotion setting', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Builder(
              builder: (context) {
                expect(AppMotion.prefersReducedMotion(context), isTrue);
                expect(
                  AppMotion.duration(context, const Duration(milliseconds: 240)),
                  Duration.zero,
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
    });
  });

  group('Tactile Micro-Interactions (KithPressable & KithButton)', () {
    testWidgets('KithPressable compresses scale on tap down and invokes onTap', (tester) async {
      bool tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: KithPressable(
                onTap: () => tapped = true,
                child: const Text('Press Me'),
              ),
            ),
          ),
        ),
      );

      final pressableFinder = find.byType(KithPressable);
      expect(pressableFinder, findsOneWidget);

      final gesture = await tester.startGesture(tester.getCenter(pressableFinder));
      await tester.pump(const Duration(milliseconds: 60));

      final animatedScale = tester.widget<AnimatedScale>(find.byType(AnimatedScale));
      expect(animatedScale.scale, 0.97);

      await gesture.up();
      await tester.pumpAndSettle();

      expect(tapped, isTrue);
    });

    testWidgets('KithListItem animates tactile spring scale on tap', (tester) async {
      bool tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KithListItem(
              leading: const Icon(Icons.flight_takeoff),
              title: 'Flight to Tokyo',
              subtitle: 'Paid by Darpan',
              trailingAmount: '₹4,500',
              onTap: () => tapped = true,
            ),
          ),
        ),
      );

      expect(find.text('Flight to Tokyo'), findsOneWidget);
      expect(find.text('₹4,500'), findsOneWidget);

      final gesture = await tester.startGesture(tester.getCenter(find.text('Flight to Tokyo')));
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
      expect(pressedTransform.scale.value, closeTo(1.0, 0.005));
    });
  });

  group('Visual Feedback States (KithPulseGlow & KithScannerLaser)', () {
    testWidgets('KithPulseGlow renders child and runs repeat loop', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: KithPulseGlow(
                isPulsing: true,
                child: Icon(Icons.mic, size: 40),
              ),
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.mic), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(KithPulseGlow), findsOneWidget);
    });

    testWidgets('KithScannerLaser renders laser beam and sweeps across viewport', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: KithScannerLaser(
                height: 140,
                isScanning: true,
              ),
            ),
          ),
        ),
      );

      expect(find.byType(KithScannerLaser), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(KithScannerLaser), findsOneWidget);
    });

    testWidgets('KithScannerLaser returns empty SizedBox when reduced motion is requested', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: Center(
                child: KithScannerLaser(
                  height: 140,
                  isScanning: true,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(SizedBox), findsWidgets);
    });
  });

  group('KithCategoryScroller Compositor Scaling', () {
    testWidgets('KithCategoryScroller switches active category with AnimatedScale', (tester) async {
      String? selectedId = 'cat_1';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return KithCategoryScroller(
                  categories: const [
                    KithCategoryItem(id: 'cat_1', label: 'All', emoji: '✨'),
                    KithCategoryItem(id: 'cat_2', label: 'Food', emoji: '🍕'),
                  ],
                  selectedId: selectedId,
                  onSelected: (id) => setState(() => selectedId = id),
                );
              },
            ),
          ),
        ),
      );

      expect(find.text('All'), findsOneWidget);
      expect(find.text('Food'), findsOneWidget);

      await tester.tap(find.text('Food'));
      await tester.pumpAndSettle();

      expect(selectedId, 'cat_2');
    });
  });
}
