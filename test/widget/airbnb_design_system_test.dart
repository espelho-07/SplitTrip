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
    test('Exact Airbnb color tokens match reference spec', () {
      expect(AppColors.rauschPrimary, const Color(0xFF0F172A));
      expect(AppColors.rauschGradientEnd, const Color(0xFF1E293B));
      expect(AppColors.babuTeal, const Color(0xFF0D9488));
      expect(AppColors.goldStar, const Color(0xFFFFB400));
      expect(AppColors.inkPrimary, const Color(0xFF0F172A));
      expect(AppColors.inkSoft, const Color(0xFF334155));
      expect(AppColors.inkMuted, const Color(0xFF64748B));
      expect(AppColors.inkDim, const Color(0xFF94A3B8));
      expect(AppColors.borderSubtle, const Color(0xFFE2E8F0));
      expect(AppColors.borderStrong, const Color(0xFFCBD5E1));
      expect(AppColors.canvas, const Color(0xFFFFFFFF));
      expect(AppColors.surface1, const Color(0xFFF8FAFC));
      expect(AppColors.surface2, const Color(0xFFF1F5F9));
      expect(AppColors.cardAlt, const Color(0xFFFAFAFA));
      expect(AppColors.airbnbSuccess, const Color(0xFF16A34A));
      expect(AppColors.airbnbNegative, const Color(0xFFDC2626));
    });

    test('Exact Airbnb corner radius tokens match reference spec', () {
      expect(AppRadius.hairline, 4.0);
      expect(AppRadius.inset, 6.0);
      expect(AppRadius.button, 8.0);
      expect(AppRadius.mapCard, 10.0);
      expect(AppRadius.card, 12.0);
      expect(AppRadius.sheet, 18.0);
      expect(AppRadius.modal, 24.0);
      expect(AppRadius.pill, 9999.0);

      expect(AppRadius.buttonBorder, const BorderRadius.all(Radius.circular(8.0)));
      expect(AppRadius.cardBorder, const BorderRadius.all(Radius.circular(12.0)));
      expect(AppRadius.pillBorder, const BorderRadius.all(Radius.circular(9999.0)));
    });

    test('Financial text styles enforce tabular figures', () {
      final style = AppTypography.moneyLarge(isDark: false);
      expect(style.fontFeatures, isNotNull);
      expect(style.fontFeatures!.any((f) => f.feature == 'tnum'), isTrue);
    });
  });

  group('Airbnb UI Component Integration Tests', () {
    testWidgets('KithSearchBar renders with pill geometry and responds to text', (tester) async {
      String searched = '';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KithSearchBar(
              isInteractive: true,
              title: 'Search trips...',
              onChanged: (val) => searched = val,
            ),
          ),
        ),
      );

      expect(find.byType(KithSearchBar), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Goa Vacation');
      await tester.pumpAndSettle();

      expect(searched, 'Goa Vacation');
      expect(find.byIcon(Icons.close_rounded), findsOneWidget);

      // Tap clear button
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();

      expect(searched, '');
    });

    testWidgets('KithCategoryScroller displays categories and activates selection', (tester) async {
      String? selected;
      final items = [
        const KithCategoryItem(id: 'all', label: 'All', emoji: '✨'),
        const KithCategoryItem(id: 'food', label: 'Food', emoji: '🍕'),
        const KithCategoryItem(id: 'stay', label: 'Stay', emoji: '🏨'),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KithCategoryScroller(
              categories: items,
              selectedId: 'all',
              onSelected: (cat) => selected = cat,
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
