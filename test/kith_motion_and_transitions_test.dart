import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/design_system/kith_motion.dart';
import 'package:kith_app/core/design_system/relic_primitives.dart';
import 'package:kith_app/core/widgets/kith_components.dart';

void main() {
  group('Kith Motion & Transitions Kit', () {
    testWidgets('TactilePressable scales to 0.97 on press and springs back cleanly',
        (tester) async {
      var tapCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: TactilePressable(
                onTap: () => tapCount++,
                child: const SizedBox(
                  width: 160,
                  height: 56,
                  child: Text('Trip Card'),
                ),
              ),
            ),
          ),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Trip Card')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump(const Duration(milliseconds: 90));

      final transformFinder = find.descendant(
        of: find.byType(TactilePressable),
        matching: find.byType(Transform),
      );
      expect(transformFinder, findsOneWidget);
      final pressedTransform = tester.widget<Transform>(transformFinder);
      expect(pressedTransform.transform.storage[0], closeTo(0.97, 0.01));

      await gesture.up();
      await tester.pumpAndSettle();

      final releasedTransform = tester.widget<Transform>(transformFinder);
      expect(releasedTransform.transform.storage[0], closeTo(1.0, 0.01));
      expect(tapCount, 1);
    });

    testWidgets('AnimatedCurrencyText animates value updates via AnimatedSwitcher',
        (tester) async {
      var amount = '₹1,250';

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                body: Column(
                  children: [
                    AnimatedCurrencyText(
                      amount,
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                    ),
                    TextButton(
                      onPressed: () => setState(() => amount = '₹2,400'),
                      child: const Text('Update'),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );

      expect(find.text('₹1,250'), findsOneWidget);
      expect(find.byType(AnimatedSwitcher), findsOneWidget);

      await tester.tap(find.text('Update'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();

      expect(find.text('₹2,400'), findsOneWidget);
      expect(find.text('₹1,250'), findsNothing);
    });

    testWidgets('KithBottomNavigationBar animates active pill across tabs',
        (tester) async {
      var selectedIndex = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                body: Center(child: Text('Tab $selectedIndex')),
                bottomNavigationBar: KithBottomNavigationBar(
                  selectedIndex: selectedIndex,
                  onDestinationSelected: (idx) => setState(() => selectedIndex = idx),
                  items: const [
                    KithNavItem(
                      icon: Icons.home_outlined,
                      activeIcon: Icons.home_rounded,
                      label: 'Home',
                    ),
                    KithNavItem(
                      icon: Icons.flight_takeoff_outlined,
                      activeIcon: Icons.flight_takeoff_rounded,
                      label: 'Trips',
                    ),
                    KithNavItem(
                      icon: Icons.person_outline_rounded,
                      activeIcon: Icons.person_rounded,
                      label: 'Profile',
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );

      expect(find.text('Tab 0'), findsOneWidget);

      await tester.tap(find.text('Trips'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Tab 1'), findsOneWidget);

      await tester.tap(find.text('Profile'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Tab 2'), findsOneWidget);
    });

    testWidgets('KithSegmentedControl switches segments smoothly without errors',
        (tester) async {
      var selectedSegment = 0;
      const segments = ['Expenses', 'Balances', 'Members'];

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                body: Column(
                  children: [
                    KithSegmentedControl<int>(
                      items: const [0, 1, 2],
                      selectedItem: selectedSegment,
                      labelBuilder: (i) => segments[i],
                      onSelected: (i) => setState(() => selectedSegment = i),
                    ),
                    AnimatedSwitcher(
                      duration: KithMotionDurations.segmentSwitch,
                      switchInCurve: kithEaseOut,
                      child: KeyedSubtree(
                        key: ValueKey<int>(selectedSegment),
                        child: Text('View: ${segments[selectedSegment]}'),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );

      expect(find.text('View: Expenses'), findsOneWidget);

      await tester.tap(find.text('Balances'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('View: Balances'), findsOneWidget);

      await tester.tap(find.text('Members'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('View: Members'), findsOneWidget);
    });

    testWidgets('KithSkeletonLoader and KithStaggeredItem dispose cleanly',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                KithSkeletonLoader(width: 200, height: 48),
                KithStaggeredItem(
                  index: 2,
                  child: Text('Staggered Item'),
                ),
              ],
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(KithSkeletonLoader), findsOneWidget);
      expect(find.text('Staggered Item'), findsOneWidget);
    });

    testWidgets(
      'RelicCard, RelicButton, RelicSegmentedTabs, RelicFloatingToast & RelicSkeletonShimmer render cleanly with zero pink',
      (tester) async {
        var selected = 0;
        var tapped = false;
        const labels = ['Expenses', 'Balances', 'Members'];

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                return Scaffold(
                  backgroundColor: RelicColors.canvas,
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const RelicFloatingToast(
                          visible: true,
                          message: 'Synced cleanly',
                        ),
                        const SizedBox(height: 12),
                        RelicSegmentedTabs<int>(
                          items: const [0, 1, 2],
                          selectedItem: selected,
                          labelBuilder: (i) => labels[i],
                          onSelected: (i) => setState(() => selected = i),
                        ),
                        const SizedBox(height: 12),
                        RelicCard(
                          header: const Text('Trip Summary'),
                          child: Column(
                            children: [
                              Text('Active: ${labels[selected]}'),
                              const SizedBox(height: 8),
                              const RelicSkeletonShimmer(width: 120, height: 14),
                              const SizedBox(height: 12),
                              RelicButton(
                                label: 'Confirm',
                                icon: Icons.check_rounded,
                                onPressed: () => setState(() => tapped = true),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        );

        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Synced cleanly'), findsOneWidget);
        expect(find.text('Active: Expenses'), findsOneWidget);
        expect(find.byType(RelicSkeletonShimmer), findsOneWidget);

        await tester.tap(find.text('Balances'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(find.text('Active: Balances'), findsOneWidget);

        await tester.tap(find.text('Confirm'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(tapped, isTrue);
        expect(tester.takeException(), isNull);
        expect(RelicColors.teal, isNot(const Color(0xFFFF385C)));
        expect(RelicColors.ink, isNot(const Color(0xFFFF385C)));
      },
    );
  });
}
