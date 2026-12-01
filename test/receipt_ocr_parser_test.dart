import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/services/receipt_parser_service.dart';
import 'package:kith_app/domain/engine/receipt_parser_engine.dart';
import 'package:kith_app/domain/models/trip_member.dart';

void main() {
  group('ReceiptParserService OCR Line-Item & Default Tax Rules', () {
    final parser = ReceiptParserService();

    test('1. Excludes Total Quantity = 3, Total 45, CGST/SGST, and surcharges while keeping real items & disabling default tax', () {
      const rawReceipt = '''
Udupi Sagar Restaurant
GSTIN: 29ABCDE1234F1Z5
Bill No: INV-4021
Date: 30/11/2026

Masala Dosa        1   140.00
Filter Coffee      2    60.00   120.00
Fresh Lime Soda    1    60.00
Total Quantity = 3
Total 45
Sub Total          320.00
CGST 2.5%            8.00
SGST 2.5%            8.00
Packing Charge      10.00
Round Off            0.00
Grand Total        346.00
UPI                346.00
Change               0.00
''';

      expect(ReceiptParserService.defaultTaxEnabled, isFalse);

      final receipt = parser.parse(
        rawText: rawReceipt,
        imagePath: '/tmp/receipt.jpg',
      );

      final itemNames = receipt.items.map((i) => i.name).toList();
      expect(itemNames, equals(['Masala Dosa', 'Filter Coffee', 'Fresh Lime Soda']));
      expect(receipt.items.any((i) => i.name == '3' || i.name.toLowerCase().contains('total')), isFalse);
      expect(receipt.items.any((i) => i.name.toLowerCase().contains('gst')), isFalse);
      expect(receipt.items.any((i) => i.name.toLowerCase().contains('packing')), isFalse);
      expect(receipt.items.any((i) => i.name.toLowerCase().contains('round')), isFalse);
      expect(receipt.items.any((i) => i.name.toLowerCase().contains('upi')), isFalse);
      expect(receipt.items.any((i) => i.name.toLowerCase().contains('change')), isFalse);

      // Default tax is disabled: no automatic tax items added
      expect(receipt.summary.taxes, isEmpty);
      expect(receipt.summary.totalTaxesInPaise, equals(0));

      // Printed Grand Total extracted for validation, surfacing subtle difference note without fake items
      expect(receipt.summary.totalInPaise, equals(34600));
      expect(receipt.itemsSumInPaise, equals(32000));
      expect(receipt.ocr.warnings, isNotEmpty);
    });

    test('2. Multi-line "Total Quantity" followed by "3 45.00" never produces an item named "3" costing ₹45', () {
      const rawReceipt = '''
Cafe Niloufer
Date: 30/11/2026
Bun Maska 1 90.00
Irani Chai 2 80.00
Total Quantity
3 45.00
No. of Items: 3
Net Amount 170.00
Tax 5% 8.50
Service Charge 5.00
Grand Total 183.50
''';

      final receipt = parser.parse(
        rawText: rawReceipt,
        imagePath: '/tmp/receipt2.jpg',
      );

      expect(receipt.items.map((i) => i.name).toList(), equals(['Bun Maska', 'Irani Chai']));
      expect(receipt.items.any((i) => i.name == '3' || i.totalPriceInPaise == 4500), isFalse);
      expect(receipt.summary.taxes, isEmpty);
      expect(receipt.summary.totalInPaise, equals(18350));
    });

    test('3. ReceiptParserEngine ignores Total Quantity = 3 and extracts Grand Total accurately', () {
      const rawReceipt = '''
Bistro 24
Pasta Alfredo 450.00
Total Quantity = 3
CGST 2.5% 11.25
SGST 2.5% 11.25
Grand Total 472.50
''';
      final members = [
        TripMember(
          id: 'mbr_1',
          userId: 'usr_1',
          displayName: 'Darpan',
          joinedAt: DateTime(2026, 11, 30),
        ),
      ];

      final draft = ReceiptParserEngine.parseToDraft(rawReceipt, members, 'usr_1');
      expect(draft.amountInPaise, equals(47250));
      expect(draft.title, equals('Bistro 24'));
    });
  });
}
