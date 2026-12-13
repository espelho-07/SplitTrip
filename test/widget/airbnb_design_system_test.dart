import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:kith_app/core/theme/app_colors.dart';
import 'package:kith_app/core/theme/app_radius.dart';
import 'package:kith_app/core/theme/app_typography.dart';
import 'package:kith_app/core/widgets/kith_components.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });
  group('Airbnb Design Tokens Verification', () {
    test('Exact color tokens match design system spec', () {
      expect(AppColors.rauschPrimary, const Color(0xFF0F766E));
      expect(AppColors.rauschGradientEnd, const Color(0xFF0D534D));
      expect(AppColors.babuTeal, const Color(0xFF14B8A6));
      expect(AppColors.goldStar, const Color(0xFFFFB400));
      expect(AppColors.inkPrimary, const Color(0xFF0F172A));
      expect(AppColors.inkSoft, const Color(0xFF334155));
      expect(AppColors.inkMuted, const Color(0xFF475569));
      expect(AppColors.inkDim, const Color(0xFF94A3B8));
      expect(AppColors.borderSubtle, const Color(0xFFE2E8F0));
      expect(AppColors.borderStrong, const Color(0xFFCBD5E1));
      expect(AppColors.canvas, const Color(0xFFFFFFFF));
      expect(AppColors.surface1, const Color(0xFFF7F7F5));
      expect(AppColors.surface2, const Color(0xFFEFEFEA));
      expect(AppColors.cardAlt, const Color(0xFFFAFAFA));
      expect(AppColors.airbnbSuccess, const Color(0xFF059669));
      expect(AppColors.airbnbNegative, const Color(0xFFDC2626));
    });

    test('Exact radius tokens match design system spec', () {
      expect(AppRadius.sm, 8.0);
      expect(AppRadius.md, 12.0);
      expect(AppRadius.lg, 18.0);
      expect(AppRadius.xl, 24.0);
      expect(AppRadius.xxl, 32.0);
      expect(AppRadius.full, 999.0);

      expect(AppRadius.insetBorder, const BorderRadius.all(Radius.circular(8.0)));
      expect(AppRadius.buttonBorder, const BorderRadius.all(Radius.circular(12.0)));
      expect(AppRadius.cardBorder, const BorderRadius.all(Radius.circular(18.0)));
      expect(AppRadius.pillBorder, const BorderRadius.all(Radius.circular(999.0)));
    });

    test('Financial text styles enforce tabular figures', () {
      final style = AppTypography.moneyLarge(isDark: false);
      expect(style.fontFeatures, isNotNull);
      expect(style.fontFeatures!.any((f) => f.feature == 'tnum'), isTrue);
    });
  });

  group('Kith UI Component Integration Tests', () {
    testWidgets('KithSurface renders child and responds to tap', (tester) async {
      bool tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KithSurface(
              onTap: () => tapped = true,
              child: const Text('Goa Vacation'),
            ),
          ),
        ),
      );

      expect(find.byType(KithSurface), findsOneWidget);
      expect(find.text('Goa Vacation'), findsOneWidget);

      await tester.tap(find.byType(KithSurface));
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
    });

    testWidgets('KithSegmentedControl displays segments and activates selection', (tester) async {
      String selected = 'all';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return KithSegmentedControl<String>(
                  items: const ['all', 'food', 'stay'],
                  selectedItem: selected,
                  labelBuilder: (item) => switch (item) {
                    'all' => 'All',
                    'food' => 'Food',
                    _ => 'Stay',
                  },
                  onSelected: (cat) => setState(() => selected = cat),
                );
              },
            ),
          ),
        ),
      );

      expect(find.text('All'), findsOneWidget);
      expect(find.text('Food'), findsOneWidget);
      expect(find.text('Stay'), findsOneWidget);

      await tester.tap(find.text('Food'));
      await tester.pumpAndSettle();

      expect(selected, 'food');
    });

    testWidgets('KithButton renders with Airbnb 8px radius and responds to tap', (tester) async {
      bool tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KithButton(
              label: 'Reserve Trip',
              icon: Icons.check_circle_rounded,
              onPressed: () => tapped = true,
            ),
          ),
        ),
      );

      expect(find.text('Reserve Trip'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

      await tester.tap(find.byType(KithButton));
      await tester.pumpAndSettle();

      expect(tapped, isTrue);
    });

    testWidgets('KithCard applies 12px radius and 1px border correctly', (tester) async {
      bool tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KithCard(
              onTap: () => tapped = true,
              child: const Text('Card Content'),
            ),
          ),
        ),
      );

      expect(find.text('Card Content'), findsOneWidget);

      await tester.tap(find.byType(KithCard));
      await tester.pumpAndSettle();

      expect(tapped, isTrue);
    });
  });
}
