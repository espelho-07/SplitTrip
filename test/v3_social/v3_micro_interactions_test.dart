import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/v3_social/widgets/v3_dynamic_morph_sheet.dart';
import 'package:kith_app/v3_social/widgets/v3_morphing_bottom_bar.dart';
import 'package:kith_app/v3_social/widgets/v3_morphing_topic_filter.dart';
import 'package:kith_app/v3_social/widgets/v3_split_postcard_stack.dart';

void main() {
  group('Kith v3 Spring-Physics Micro-Interactions', () {
    testWidgets(
      '1. V3MorphingBottomBar expands active capsule on tap and horizontal drag scrub',
      (tester) async {
        int currentIndex = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                return Scaffold(
                  bottomNavigationBar: V3MorphingBottomBar(
                    selectedIndex: currentIndex,
                    onSelected: (idx) => setState(() => currentIndex = idx),
                    items: const [
                      V3MorphingTabItem(
                        icon: Icons.explore_outlined,
                        activeIcon: Icons.explore_rounded,
                        label: 'Explore',
                      ),
                      V3MorphingTabItem(
                        icon: Icons.public_outlined,
                        activeIcon: Icons.public_rounded,
                        label: 'Communities',
                      ),
                      V3MorphingTabItem(
                        icon: Icons.luggage_outlined,
                        activeIcon: Icons.luggage_rounded,
                        label: 'Trips',
                      ),
                      V3MorphingTabItem(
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

        expect(find.text('Explore'), findsOneWidget);

        // Tap Trips tab
        await tester.tap(find.byKey(const ValueKey('v3_morph_tab_2')));
        await tester.pumpAndSettle();
        expect(currentIndex, 2);
        expect(find.text('Trips'), findsOneWidget);

        // Horizontal drag scrub right toward Profile tab
        await tester.drag(
          find.byType(V3MorphingBottomBar),
          const Offset(120, 0),
        );
        await tester.pumpAndSettle();
        expect(currentIndex, 3);
        expect(find.text('Profile'), findsOneWidget);
      },
    );

    testWidgets(
      '2. V3DynamicMorphSheet expands upward smoothly and folds back on collapse',
      (tester) async {
        bool expanded = false;

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                return Scaffold(
                  body: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: V3DynamicMorphSheet(
                        isExpanded: expanded,
                        compactChild: ListTile(
                          title: const Text('Add Expense'),
                          trailing: TextButton(
                            onPressed: () => setState(() => expanded = !expanded),
                            child: Text(expanded ? 'Collapse' : 'Trip Details'),
                          ),
                        ),
                        expandedChild: const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('Equal Split • 3 Travelers • Private'),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );

        expect(find.text('Equal Split • 3 Travelers • Private'), findsNothing);

        await tester.tap(find.text('Trip Details'));
        await tester.pumpAndSettle();
        expect(find.text('Equal Split • 3 Travelers • Private'), findsOneWidget);

        await tester.tap(find.text('Collapse'));
        await tester.pumpAndSettle();
        expect(find.text('Equal Split • 3 Travelers • Private'), findsNothing);
      },
    );

    testWidgets(
      '3. V3MorphingTopicFilter expands from chip RectTween into overlay grid and shrinks back on select',
      (tester) async {
        String selected = 'Must-Visit';

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                return Scaffold(
                  body: Padding(
                    padding: const EdgeInsets.all(24),
                    child: V3MorphingTopicFilter<String>(
                      prefixLabel: 'Filter Topics',
                      selectedValue: selected,
                      onSelected: (val) => setState(() => selected = val),
                      options: const [
                        V3TopicFilterOption(
                          value: 'Must-Visit',
                          label: 'Must-Visit',
                          icon: Icons.place_outlined,
                        ),
                        V3TopicFilterOption(
                          value: 'Must-Try Food',
                          label: 'Must-Try Food',
                          icon: Icons.restaurant_outlined,
                        ),
                        V3TopicFilterOption(
                          value: 'Hidden Gems',
                          label: 'Hidden Gems',
                          icon: Icons.auto_awesome_outlined,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        );

        expect(find.text('Hidden Gems'), findsNothing);

        // Tap chip to expand overlay
        await tester.tap(find.text('Must-Visit'));
        await tester.pumpAndSettle();
        expect(find.text('Filter Topics'), findsOneWidget);
        expect(find.text('Hidden Gems'), findsOneWidget);

        // Select Hidden Gems -> overlay shrinks & closes
        await tester.tap(find.text('Hidden Gems'));
        await tester.pumpAndSettle();
        expect(selected, 'Hidden Gems');
        expect(find.text('Filter Topics'), findsNothing);
      },
    );

    testWidgets(
      '4. V3SplitPostcardStack splits postcard fan on first tap and launches recap on second tap',
      (tester) async {
        bool launched = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: V3SplitPostcardStack(
                  badgeLabel: 'Trip Story',
                  title: 'Goa Trip Story',
                  subtitle: 'Tap to fan postcards',
                  cards: const [
                    V3PostcardPreviewItem(title: 'Day 1', subtitle: 'Anjuna', gradientIndex: 0),
                    V3PostcardPreviewItem(title: 'Day 2', subtitle: 'Baga', gradientIndex: 1),
                    V3PostcardPreviewItem(title: 'Day 3', subtitle: 'Palolem', gradientIndex: 2),
                  ],
                  onLaunchRecap: () => launched = true,
                ),
              ),
            ),
          ),
        );

        expect(find.text('Tap to fan postcards'), findsOneWidget);

        // First tap fans cards out
        await tester.tap(find.text('Goa Trip Story'));
        await tester.pumpAndSettle();
        expect(find.text('Tap again to watch full story →'), findsOneWidget);
        expect(launched, isFalse);

        // Second tap launches recap
        await tester.tap(find.text('Goa Trip Story'));
        await tester.pumpAndSettle();
        expect(launched, isTrue);
      },
    );
  });
}
