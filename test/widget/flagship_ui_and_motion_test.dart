import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:kith_app/core/design_system/motion.dart';
import 'package:kith_app/core/theme/app_colors.dart';
import 'package:kith_app/core/theme/app_elevation.dart';
import 'package:kith_app/core/theme/app_theme.dart';
import 'package:kith_app/core/theme/app_typography.dart';
import 'package:kith_app/core/widgets/beta_badge.dart';
import 'package:kith_app/core/widgets/kith_brand.dart';
import 'package:kith_app/core/widgets/kith_components.dart';
import 'package:kith_app/core/widgets/kith_illustrated_badges.dart';
import 'package:kith_app/core/widgets/kith_tactile_controls.dart';
import 'package:kith_app/core/widgets/shimmer_skeleton.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/presentation/views/search/kith_search_accordion_view.dart';
import 'package:kith_app/presentation/views/trip/widgets/trip_filter_sheet.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('Flagship Tactile Paper Tokens & Typography', () {
    test('Color palette, shadows, and tabular numeral tokens match flagship spec', () {
      expect(AppColors.canvasBackground, const Color(0xFFF8FAFC));
      expect(AppColors.cardSurface, const Color(0xFFFFFFFF));
      expect(AppColors.rauschPrimary, const Color(0xFF0F172A));
      expect(AppColors.rauschPressed, const Color(0xFF1E293B));
      expect(AppColors.rauschSoftTint, const Color(0xFFF1F5F9));
      expect(AppColors.inkPrimary, const Color(0xFF0F172A));
      expect(AppColors.inkSecondary, const Color(0xFF64748B));
      expect(AppColors.divider, const Color(0xFFE2E8F0));
      expect(AppColors.airbnbSuccess, const Color(0xFF16A34A));
      expect(AppColors.successSoftTint, const Color(0xFFDCFCE7));
      expect(AppColors.shimmerBase, const Color(0xFFE2E8F0));
      expect(AppColors.shimmerHighlight, const Color(0xFFF1F5F9));

      expect(AppElevation.lightCard.first.blurRadius, 20.0);
      expect(AppElevation.lightCard.first.offset, const Offset(0, 6));

      final heroTitle = AppTypography.displayHero(isDark: false);
      expect(heroTitle.fontSize, 32);
      expect(heroTitle.fontWeight, FontWeight.w700);
      expect(heroTitle.letterSpacing, -0.8);
      expect(heroTitle.color, const Color(0xFF0F172A));

      final money = AppTypography.moneyHero(isDark: false);
      expect(money.fontFeatures, contains(const FontFeature.tabularFigures()));
    });
  });

  group('Illustrated Badges, Steppers, Accordion & Date Range Controls', () {
    testWidgets('3D illustrated badges and NEW pill render cleanly', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(
            body: Column(
              children: [
                KithNewPillBadge(label: 'new'),
                KithIllustratedPassportBadge(size: 56),
                KithIllustratedConnectionsBadge(size: 56),
                KithIllustratedUpiBannerIcon(size: 48),
                KithIllustratedBellOrReceiptBadge(size: 64),
              ],
            ),
          ),
        ),
      );

      expect(find.text('NEW'), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
    });

    testWidgets('KithTactileStepper increments/decrements within bounds with 48dp hit targets', (tester) async {
      int value = 2;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return KithTactileStepper(
                  title: 'Travelers',
                  subtitle: 'Adults & kids',
                  value: value,
                  min: 1,
                  max: 4,
                  onChanged: (next) => setState(() => value = next),
                );
              },
            ),
          ),
        ),
      );

      expect(find.text('Travelers'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);

      final plusButton = find.byIcon(Icons.add_rounded);
      final hitSize = tester.getSize(find.ancestor(
        of: plusButton,
        matching: find.byType(SizedBox),
      ).first);
      expect(hitSize.width, greaterThanOrEqualTo(48));
      expect(hitSize.height, greaterThanOrEqualTo(48));

      await tester.tap(plusButton);
      await tester.pumpAndSettle();
      expect(value, 3);
      expect(find.text('3'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.remove_rounded));
      await tester.pumpAndSettle();
      expect(value, 2);
    });

    testWidgets('KithAccordionCard morphs between collapsed pill and expanded state', (tester) async {
      bool expanded = false;
      bool cleared = false;
      bool acted = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return KithAccordionCard(
                  isExpanded: expanded,
                  collapsedLabel: 'Where',
                  collapsedValue: "I'm flexible",
                  expandedTitle: 'Where to?',
                  body: const Text('Goa Beach'),
                  onTapCollapsed: () => setState(() => expanded = true),
                  onClear: () => cleared = true,
                  actionLabel: 'Next',
                  onActionPressed: () => acted = true,
                );
              },
            ),
          ),
        ),
      );

      expect(find.text('Where'), findsOneWidget);
      expect(find.text("I'm flexible"), findsOneWidget);
      expect(find.text('Where to?'), findsNothing);

      await tester.tap(find.text('Where'));
      await tester.pumpAndSettle();

      expect(find.text('Where to?'), findsOneWidget);
      expect(find.text('Goa Beach'), findsOneWidget);

      await tester.tap(find.text('Clear all'));
      await tester.tap(find.text('Next'));
      expect(cleared, isTrue);
      expect(acted, isTrue);
    });

    testWidgets('KithAnimatedDateRangePicker switches Dates/Flexible and emits selected range', (tester) async {
      DateTime? start;
      DateTime? end;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SingleChildScrollView(
              child: KithAnimatedDateRangePicker(
                startDate: start,
                endDate: end,
                onRangeChanged: (s, e) {
                  start = s;
                  end = e;
                },
              ),
            ),
          ),
        ),
      );

      expect(find.text('Dates'), findsOneWidget);
      expect(find.text('Flexible'), findsOneWidget);

      await tester.tap(find.text('Flexible'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Weekend'));
      await tester.pumpAndSettle();

      expect(start, isNotNull);
      expect(end, isNotNull);
    });

    testWidgets('KithDraggableBottomSheet renders handle and floating pill action', (tester) async {
      bool tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: KithDraggableBottomSheet(
              floatingPillLabel: 'Summary',
              floatingPillIcon: Icons.layers_outlined,
              onFloatingPillTap: () => tapped = true,
              builder: (_, controller) => ListView(
                controller: controller,
                children: const [ListTile(title: Text('Item 1'))],
              ),
            ),
          ),
        ),
      );

      expect(find.text('Summary'), findsOneWidget);
      expect(find.text('Item 1'), findsOneWidget);

      await tester.tap(find.text('Summary'));
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
    });
  });

  group('Motion Loaders, Skeletons, Navigation & Accordion Search', () {
    testWidgets('KithBouncingDotsLoader & ShimmerSkeleton respect reduced motion', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: Column(
                children: [
                  KithBouncingDotsLoader(),
                  ShimmerSkeleton(width: 120, height: 16),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.byType(KithBouncingDotsLoader), findsOneWidget);
      expect(find.byType(ShimmerSkeleton), findsOneWidget);
    });

    testWidgets('Layout-matched Skeletons render without overflow', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  DashboardSkeleton(),
                  ProfileScreenSkeleton(),
                  TripDetailSkeleton(),
                  NotificationsSkeleton(count: 2),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(DashboardSkeleton), findsOneWidget);
      expect(find.byType(ProfileScreenSkeleton), findsOneWidget);
      expect(find.byType(TripDetailSkeleton), findsOneWidget);
      expect(find.byType(NotificationsSkeleton), findsOneWidget);
    });

    testWidgets('KithSearchAccordionView switches Trips / Expenses / Settle tabs and clears filters', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const KithSearchAccordionView(),
        ),
      );

      expect(find.text('Trips'), findsOneWidget);
      expect(find.text('Expenses'), findsOneWidget);
      expect(find.text('Settle'), findsOneWidget);
      expect(find.text('Where?'), findsOneWidget);

      await tester.tap(find.text('Expenses'));
      await tester.pumpAndSettle();
      expect(find.text('Which trip expense?'), findsOneWidget);
      expect(find.text('Log Expense'), findsOneWidget);

      await tester.tap(find.text('When'));
      await tester.pumpAndSettle();
      expect(find.text("When's your trip?"), findsOneWidget);

      await tester.tap(find.text('Who'));
      await tester.pumpAndSettle();
      expect(find.text("Who's coming?"), findsOneWidget);

      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      expect(find.text('Which trip expense?'), findsOneWidget);
    });

    testWidgets('5-Tab KithBottomNavigationBar renders Center Brand Mark & BetaBadge visibility rules', (tester) async {
      int selected = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                appBar: AppBar(
                  title: const Row(
                    children: [
                      Text('Kith'),
                      BetaBadge(forceShow: true),
                      BetaBadge(forceShow: false),
                    ],
                  ),
                ),
                bottomNavigationBar: KithBottomNavigationBar(
                  selectedIndex: selected,
                  onDestinationSelected: (i) => setState(() => selected = i),
                  items: const [
                    KithNavItem(icon: Icons.home_outlined, activeIcon: Icons.home_rounded, label: 'Home'),
                    KithNavItem(icon: Icons.flight_takeoff_outlined, activeIcon: Icons.flight_takeoff_rounded, label: 'Trips'),
                    KithNavItem(
                      icon: Icons.explore_outlined,
                      activeIcon: Icons.explore_rounded,
                      label: 'Explore',
                      isCenterBrandMark: true,
                      customIcon: KithBottomBarBrandEmblem(size: 25),
                    ),
                    KithNavItem(icon: Icons.notifications_none_rounded, activeIcon: Icons.notifications_rounded, label: 'Activity'),
                    KithNavItem(icon: Icons.person_outline_rounded, activeIcon: Icons.person_rounded, label: 'Profile'),
                  ],
                ),
              );
            },
          ),
        ),
      );

      expect(find.text('BETA'), findsOneWidget);
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Trips'), findsOneWidget);
      expect(find.text('Explore'), findsOneWidget);
      expect(find.text('Activity'), findsOneWidget);
      expect(find.text('Profile'), findsOneWidget);
      expect(find.byType(KithBottomBarBrandEmblem), findsOneWidget);
    });

    testWidgets('TripFilterSheet renders animated equalizer histogram and Rausch CTA', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: TripFilterSheet(
              initialCriteria: const TripFilterCriteria(),
              onApply: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('EXPENSE DISTRIBUTION'), findsOneWidget);
      expect(find.byType(RangeSlider), findsOneWidget);
    });

    testWidgets('KithStaggeredEntrance & KithRollingCurrencyText animate cleanly and respect reduced motion', (tester) async {
      String amount = '₹0';
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                body: Column(
                  children: [
                    KithStaggeredEntrance(
                      index: 2,
                      child: KithRollingCurrencyText(
                        amount,
                        style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() => amount = '₹1,850'),
                      child: const Text('Update'),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('₹0'), findsOneWidget);

      await tester.tap(find.text('Update'));
      await tester.pumpAndSettle();
      expect(find.text('₹1,850'), findsOneWidget);

      // Verify reduced-motion path has zero active tickers or errors
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: const MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: KithStaggeredEntrance(
                index: 1,
                child: KithRollingCurrencyText('₹4,200'),
              ),
            ),
          ),
        ),
      );
      expect(find.text('₹4,200'), findsOneWidget);
    });

    test('ExpenseCategory uses unified rounded icons and cohesive soft tints; AppTheme aligns dark tokens to Rausch', () {
      for (final category in ExpenseCategory.values) {
        expect(category.icon, isA<IconData>());
        final tintLight = category.softTint(isDark: false);
        final tintDark = category.softTint(isDark: true);
        expect(tintLight.a, greaterThan(0.05));
        expect(tintDark.a, greaterThan(tintLight.a));
      }

      expect(ExpenseCategory.food.icon, Icons.restaurant_rounded);
      expect(ExpenseCategory.transport.icon, Icons.directions_car_rounded);
      expect(AppTheme.darkTheme.progressIndicatorTheme.color, AppColors.babuTeal);
      expect(AppTheme.lightTheme.progressIndicatorTheme.color, AppColors.rauschPrimary);
      expect(AppTheme.darkTheme.iconTheme.color, AppColors.darkTextPrimary);
    });
  });
}
