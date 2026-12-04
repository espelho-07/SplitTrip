import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/utils/kith_calculator_engine.dart';
import 'package:kith_app/core/widgets/kith_amount_calculator_field.dart';

void main() {
  testWidgets(
    'KithAmountCalculatorField blocks adding digits once amount exceeds max limit',
    (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KithAmountCalculatorField(
              controller: controller,
              useInAppKeypad: false,
            ),
          ),
        ),
      );

      final amountField = find.byType(TextField);
      expect(amountField, findsOneWidget);

      // Up to maxAmount (1,000,000,000) is allowed
      await tester.enterText(amountField, '1000000000');
      await tester.pump();
      expect(controller.text, equals('1000000000'));

      // Adding another digit pushes it over maxAmount -> blocked immediately
      await tester.enterText(amountField, '10000000001');
      await tester.pump();
      expect(controller.text, equals('1000000000'));

      // Expression exceeding maxAmount -> also blocked
      await tester.enterText(amountField, '900000000+200000000');
      await tester.pump();
      expect(controller.text, equals('1000000000'));

      // Shrinking/deleting is always allowed
      await tester.enterText(amountField, '100000000');
      await tester.pump();
      expect(controller.text, equals('100000000'));
    },
  );

  test('KithCalculatorEngine.exceedsMaxAmount detects values above maxAmount', () {
    expect(KithCalculatorEngine.exceedsMaxAmount('1000000000'), isFalse);
    expect(KithCalculatorEngine.exceedsMaxAmount('1000000001'), isTrue);
    expect(KithCalculatorEngine.exceedsMaxAmount('600000000+500000000'), isTrue);
  });
}
