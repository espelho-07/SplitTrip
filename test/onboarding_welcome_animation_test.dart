import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/presentation/views/onboarding/onboarding_welcome_view.dart';

void main() {
  testWidgets(
    'OnboardingWelcomeView displays cartoon painter, personalized greeting, Kith ID pill, and enters HomeShell on tap',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: OnboardingWelcomeView(
            userName: 'Darpan',
            kithId: 'KITH-4290-ABCD',
            destinationBuilder: (_) => const Scaffold(
              key: ValueKey('home_shell_destination'),
              body: Text('HomeShell'),
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const ValueKey('onboarding_welcome_view')), findsOneWidget);
      expect(find.byKey(const ValueKey('kith_welcome_cartoon_painter')), findsOneWidget);
      expect(
        find.text("We're happy to have you on board, Darpan!"),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('welcome_kith_id_pill')), findsOneWidget);
      expect(find.text('KITH-4290-ABCD'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('welcome_lets_go_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('home_shell_destination')), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding_welcome_view')), findsNothing);
    },
  );

  testWidgets(
    'OnboardingWelcomeView stays visible until Let\'s Go is tapped (no auto-dismiss)',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: OnboardingWelcomeView(
            userName: 'Priya',
            kithId: 'KITH-7788-XYZ9',
            destinationBuilder: (_) => const Scaffold(
              key: ValueKey('home_shell_destination'),
              body: Text('HomeShell'),
            ),
          ),
        ),
      );

      await tester.pump(const Duration(seconds: 5));
      expect(find.byKey(const ValueKey('onboarding_welcome_view')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_shell_destination')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('welcome_lets_go_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('home_shell_destination')), findsOneWidget);
    },
  );
}
