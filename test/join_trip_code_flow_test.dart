import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/localization/app_localizations.dart';
import 'package:kith_app/presentation/views/trip/join_trip_code_view.dart';
import 'package:kith_app/presentation/views/trip/qr_scanner_view.dart';

void main() {
  testWidgets(
      'Tapping Enter Code Instead on QrScannerView replaces scanner with JoinTripCodeView (no AlertDialog)',
      (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (call) async {
        if (call.method == 'checkPermissionStatus') return 0; // denied
        if (call.method == 'requestPermissions') return {1: 0}; // denied
        return null;
      },
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        null,
      );
    });

    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: [AppLocalizations.delegate],
        home: QrScannerView(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    final enterCodeBtn =
        find.byKey(const ValueKey('enter_code_instead_btn')).evaluate().isNotEmpty
            ? find.byKey(const ValueKey('enter_code_instead_btn'))
            : find.byKey(const ValueKey('enter_code_manually_btn'));
    expect(enterCodeBtn, findsOneWidget);

    await tester.tap(enterCodeBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(QrScannerView), findsNothing);
    expect(find.byKey(const ValueKey('join_trip_code_view')), findsOneWidget);
  });

  testWidgets(
      'JoinTripCodeView renders traveler cartoon, copy, auto-uppercases code, and submits cleanly',
      (tester) async {
    String? submittedCode;

    await tester.pumpWidget(
      MaterialApp(
        home: JoinTripCodeView(
          onSubmitCode: (code) async {
            submittedCode = code;
          },
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.byKey(const ValueKey('join_trip_traveler_painter')),
      findsOneWidget,
    );
    expect(find.text('Your next trip is waiting!'), findsOneWidget);
    expect(
      find.text(
        'Pop in the 6-character invite code from your trip host and join the crew.',
      ),
      findsOneWidget,
    );

    // Enter lowercase code -> auto-uppercased and submitted cleanly
    await tester.enterText(
      find.byKey(const ValueKey('join_trip_code_input')),
      'mnl123',
    );
    await tester.pump();

    final textField = tester.widget<TextField>(
      find.byKey(const ValueKey('join_trip_code_input')),
    );
    expect(textField.controller?.text, 'MNL123');

    await tester.tap(find.byKey(const ValueKey('join_trip_submit_btn')));
    await tester.pump(const Duration(milliseconds: 150));

    expect(submittedCode, 'MNL123');
  });
}
