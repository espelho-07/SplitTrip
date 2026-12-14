import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/design_system/kith_motion.dart';
import 'package:kith_app/presentation/router/app_router.dart';

void main() {
  group('AppRouter security & deep-link validation', () {
    test('parseDeepLinkToRoute resolves valid trip and subroute links', () {
      expect(
        AppRouter.parseDeepLinkToRoute('kith://trip/trip_123'),
        '/trip/trip_123',
      );
      expect(
        AppRouter.parseDeepLinkToRoute('kith://trip/trip_123/members'),
        '/trip/trip_123/members',
      );
      expect(
        AppRouter.parseDeepLinkToRoute('kith://trip/trip_123/payments'),
        '/trip/trip_123?tab=payments',
      );
      expect(
        AppRouter.parseDeepLinkToRoute('kith://expense?tripId=trip_123&amount=25000'),
        '/trip/trip_123/add-expense?tripId=trip_123&amount=25000',
      );
    });

    test('parseDeepLinkToRoute rejects path traversal and unsafe tripId values', () {
      expect(
        AppRouter.parseDeepLinkToRoute('kith://trip/..%2Fadmin'),
        '/home',
      );
      expect(
        AppRouter.parseDeepLinkToRoute('kith://expense?tripId=../admin'),
        '/home',
      );
      expect(
        AppRouter.parseDeepLinkToRoute('kith://expense?tripId=trip/123'),
        '/home',
      );
    });

    test('redactDeepLink strips sensitive tokens while preserving non-secret params', () {
      final redacted = AppRouter.redactDeepLink(
        'https://kith.app/join?code=XK6PNG&claimToken=secret_abc&token=jwt_123',
      );
      expect(redacted, contains('code=XK6PNG'));
      expect(redacted, contains('claimToken=[REDACTED]'));
      expect(redacted, contains('token=[REDACTED]'));
      expect(redacted, isNot(contains('secret_abc')));
      expect(redacted, isNot(contains('jwt_123')));
    });
  });

  group('KithIndexedTabSwitcher motion & state preservation', () {
    testWidgets('preserves tab child state across switches and supports reduced motion', (tester) async {
      int activeTab = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                body: KithIndexedTabSwitcher(
                  index: activeTab,
                  children: const [
                    _StatefulCounterTab(key: ValueKey('tab0'), label: 'Home'),
                    _StatefulCounterTab(key: ValueKey('tab1'), label: 'Trips'),
                  ],
                ),
                floatingActionButton: FloatingActionButton(
                  onPressed: () => setState(() => activeTab = activeTab == 0 ? 1 : 0),
                ),
              );
            },
          ),
        ),
      );

      expect(find.text('Home:0'), findsOneWidget);
      await tester.tap(find.text('Increment'));
      await tester.pump();
      expect(find.text('Home:1'), findsOneWidget);

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(find.text('Trips:0'), findsOneWidget);

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(find.text('Home:1'), findsOneWidget);

      // Verify reduced motion path renders cleanly without errors
      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: Scaffold(
              body: KithIndexedTabSwitcher(
                index: 1,
                children: [
                  Text('A'),
                  Text('B'),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('B'), findsOneWidget);
    });
  });
}

class _StatefulCounterTab extends StatefulWidget {
  final String label;
  const _StatefulCounterTab({super.key, required this.label});

  @override
  State<_StatefulCounterTab> createState() => _StatefulCounterTabState();
}

class _StatefulCounterTabState extends State<_StatefulCounterTab> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('${widget.label}:$_count'),
        TextButton(
          onPressed: () => setState(() => _count++),
          child: const Text('Increment'),
        ),
      ],
    );
  }
}
