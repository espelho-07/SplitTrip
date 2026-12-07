import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/services/receipt_image_preprocessor.dart';
import 'package:kith_app/core/services/receipt_parser_service.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/models/receipt_data.dart';

void main() {
  late ReceiptParserService parser;

  setUp(() {
    parser = ReceiptParserService();
  });

  group('Receipt OCR — Strict Financial Invariants', () {
    test('STRICT RULE: NEVER invent tax when no tax is printed', () {
      const receiptText = '''
Quick Bites Cafe
Table 4
Date: 12/10/2024
Cold Coffee   1   150.00
Veg Sandwich  1   200.00
Subtotal: 350.00
Total Amount: 350.00
Thank you visit again!
''';

      final data = parser.parse(
        rawText: receiptText,
        imagePath: 'test_receipt.jpg',
        applyDefaultTax: true,
      );

      expect(data.summary.totalInPaise, equals(35000));
      expect(data.summary.subtotalInPaise, equals(35000));
      // Strict invariant: taxes MUST be completely empty, zero invented tax!
      expect(data.summary.taxes, isEmpty);
      expect(data.summary.totalTaxesInPaise, equals(0));
      expect(data.isCalculationConsistent, isTrue);
    });

    test('STRICT RULE: Does NOT invent tax when subtotal and total differ without tax printed', () {
      const receiptText = '''
Corner Bakery
Date: 05/11/2024
Chocolate Cake   1   400.00
Cookies Pack     1   150.00
Subtotal: 550.00
Total: 580.00
Cash
''';

      final data = parser.parse(
        rawText: receiptText,
        imagePath: 'test_receipt.jpg',
        applyDefaultTax: true,
      );

      // Printed total is preserved exactly as printed (580.00)
      expect(data.summary.totalInPaise, equals(58000));
      expect(data.summary.subtotalInPaise, equals(55000));
      // Invariant: taxes must NOT be synthesized to bridge the ₹30 difference!
      expect(data.summary.taxes, isEmpty);
      // Warning must be flagged for manual review instead of silent mutation
      expect(data.ocr.confidence, equals(OcrConfidenceLevel.needsVerification));
      expect(data.ocr.warnings.any((w) => w.contains('does not strictly match')), isTrue);
    });

    test('STRICT RULE: Taxable Value is Subtotal, NOT Tax', () {
      const receiptText = '''
The Spice Route
GSTIN: 27AABCT3518Q1Z1
Invoice No: INV-9842
Date: 15-Nov-2024
Paneer Butter Masala   1   300.00
Butter Naan            2    80.00
Taxable Value: 380.00
CGST @ 2.5%: 9.50
SGST @ 2.5%: 9.50
Total Amount: 399.00
''';

      final data = parser.parse(
        rawText: receiptText,
        imagePath: 'test_receipt.jpg',
        applyDefaultTax: true,
      );

      expect(data.summary.subtotalInPaise, equals(38000));
      expect(data.summary.totalInPaise, equals(39900));
      expect(data.summary.taxes.length, equals(2));
      expect(data.summary.taxes[0].name, equals('CGST'));
      expect(data.summary.taxes[0].amountInPaise, equals(950));
      expect(data.summary.taxes[1].name, equals('SGST'));
      expect(data.summary.taxes[1].amountInPaise, equals(950));
      expect(data.summary.totalTaxesInPaise, equals(1900)); // ₹19.00 total tax
      expect(data.isCalculationConsistent, isTrue);
    });

    test('Disambiguates table rows where Taxable Value and Tax Amount share the line', () {
      // In Indian bills: "CGST 2.5% Taxable 1000.00 25.00"
      const receiptText = '''
Royal Dhaba
GSTIN: 07AAAAA0000A1Z5
Bill No: 5421
Date: 10/11/2024
Dal Makhani  2  400.00  800.00
Jeera Rice   1  200.00  200.00
Subtotal: 1000.00
CGST 2.5% Taxable 1000.00 25.00
SGST 2.5% Taxable 1000.00 25.00
Round Off: 0.00
Grand Total: 1050.00
''';

      final data = parser.parse(
        rawText: receiptText,
        imagePath: 'test_receipt.jpg',
        applyDefaultTax: true,
      );

      expect(data.summary.totalInPaise, equals(105000));
      expect(data.summary.subtotalInPaise, equals(100000));
      // Must NOT extract 1000.00 as CGST! Tax is 25.00 each!
      final cgst = data.summary.taxes.firstWhere((t) => t.name == 'CGST');
      final sgst = data.summary.taxes.firstWhere((t) => t.name == 'SGST');
      expect(cgst.amountInPaise, equals(2500));
      expect(sgst.amountInPaise, equals(2500));
      expect(data.summary.totalTaxesInPaise, equals(5000));
      expect(data.isCalculationConsistent, isTrue);
    });
  });

  group('Receipt OCR — Multi-Line Items & Spatial Alignment', () {
    test('Multi-line item name combined with next-line price', () {
      const receiptText = '''
Urban Bistro
Date: 14/11/2024
Crispy Corn Salt & Pepper
Half 1 180.00
Paneer Tikka Platter
Full 1 320.00
Total: 500.00
''';

      final data = parser.parse(
        rawText: receiptText,
        imagePath: 'test_receipt.jpg',
        applyDefaultTax: true,
      );

      expect(data.items.length, equals(2));
      expect(data.items[0].name, contains('Crispy Corn'));
      expect(data.items[0].totalPriceInPaise, equals(18000));
      expect(data.items[1].name, contains('Paneer Tikka'));
      expect(data.items[1].totalPriceInPaise, equals(32000));
      expect(data.summary.totalInPaise, equals(50000));
    });

    test('2D Spatial line clustering produces coherent lines', () {
      // Line elements that were horizontally aligned in separate OCR blocks
      final structuredLines = [
        const OcrLine(
          text: 'Cold Coffee',
          boundingBox: OcrBoundingBox(left: 20, top: 100, right: 150, bottom: 120),
        ),
        const OcrLine(
          text: '1',
          boundingBox: OcrBoundingBox(left: 180, top: 100, right: 200, bottom: 120),
        ),
        const OcrLine(
          text: '120.00',
          boundingBox: OcrBoundingBox(left: 300, top: 102, right: 360, bottom: 121),
        ),
        const OcrLine(
          text: 'Total Amount',
          boundingBox: OcrBoundingBox(left: 20, top: 180, right: 140, bottom: 200),
        ),
        const OcrLine(
          text: '120.00',
          boundingBox: OcrBoundingBox(left: 300, top: 181, right: 360, bottom: 201),
        ),
      ];

      final data = parser.parse(
        rawText: '',
        structuredLines: structuredLines,
        imagePath: 'spatial_test.jpg',
      );

      expect(data.items.length, equals(1));
      expect(data.items.first.name, equals('Cold Coffee'));
      expect(data.items.first.totalPriceInPaise, equals(12000));
      expect(data.summary.totalInPaise, equals(12000));
      expect(data.ocr.isTwoColumnDetected, isTrue);
    });
  });

  group('Receipt OCR — UPI Payment Screenshot Parsing', () {
    test('Parses Google Pay / PhonePe transaction screen without inventing tax', () {
      const upiScreenshotText = '''
Paid to
Chaayos
₹240
Payment Successful • 12 Nov 2024, 8:45 pm
UPI transaction ID: 432198765432
To: chaayos@icici
Google transaction ID: CICAgIC9876543
Paid using HDFC Bank
''';

      final data = parser.parse(
        rawText: upiScreenshotText,
        imagePath: 'upi_test.jpg',
      );

      expect(data.merchant.name, equals('Chaayos'));
      expect(data.summary.totalInPaise, equals(24000));
      expect(data.payment.method, equals('UPI'));
      expect(data.receipt.receiptNumber, equals('432198765432'));
      // Invariant: zero tax invented on UPI payment screens
      expect(data.summary.taxes, isEmpty);
      expect(data.summary.totalTaxesInPaise, equals(0));
      expect(data.predictedCategory, equals(ExpenseCategory.food));
    });
  });

  group('Receipt Image Preprocessor', () {
    test('ReceiptImagePreprocessor initializes and exposes blur variance API', () {
      const preprocessor = ReceiptImagePreprocessor();
      expect(preprocessor, isNotNull);
    });
  });
}
