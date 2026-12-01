import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/main_v3.dart';
import 'package:kith_app/v3_social/models/v3_models.dart';
import 'package:kith_app/v3_social/state/v3_social_controller.dart';
import 'package:kith_app/v3_social/theme/v3_palette.dart';
import 'package:kith_app/v3_social/views/trip/trip_v3_workspace.dart';
import 'package:kith_app/v3_social/views/widgets/v3_photo_widgets.dart';
import 'package:kith_app/v3_social/views/widgets/v3_post_card.dart';
import 'package:provider/provider.dart';

void main() {
  group('Kith v3 Multi-Trip, Split Modes, Partial Payments & Real Photos', () {
    testWidgets('Trips Hub lists Active & Past trips, creates a new trip, and opens its workspace', (tester) async {
      await tester.pumpWidget(const KithV3App());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Trips'));
      await tester.pumpAndSettle();

      expect(find.text('Goa Trip ▾'), findsOneWidget);
      await tester.tap(find.text('Goa Trip ▾'));
      await tester.pumpAndSettle();

      expect(find.text('Active & Upcoming'), findsOneWidget);
      expect(find.text('Past Trips'), findsOneWidget);
      expect(find.text('Goa Trip'), findsWidgets);
      expect(find.text('Spiti Valley Roadtrip'), findsOneWidget);

      await tester.tap(find.text('New Trip').last);
      await tester.pumpAndSettle();

      expect(find.text('Create New Trip'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Trip Name'),
        'Manali Snow Loop',
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Manali'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Add Friend (Kith ID or Name)'),
        'Kabir',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();

      expect(find.text('Kabir'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Create Trip'));
      await tester.pumpAndSettle();

      expect(find.text('Manali Snow Loop ▾'), findsOneWidget);
      expect(find.text('Timeline'), findsOneWidget);
      expect(find.text('Expenses'), findsOneWidget);
    });

    testWidgets('AddV3ExpenseSheet supports Exact ₹ split + Advance Partial Payment + Cash Settlement', (tester) async {
      final controller = V3SocialController(seedDemoData: true);
      final trip = controller.trips.first;

      await tester.pumpWidget(
        ChangeNotifierProvider<V3SocialController>.value(
          value: controller,
          child: MaterialApp(
            theme: V3Palette.buildLightTheme(),
            home: TripV3Workspace(tripId: trip.id),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Expenses'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add Expense'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Total Amount (₹)'),
        '3000',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Title'),
        'Scuba & Kayaking',
      );

      // Switch to Exact ₹ split mode
      final exactTab = find.text('Exact ₹');
      await tester.ensureVisible(exactTab);
      await tester.tap(exactTab);
      await tester.pumpAndSettle();

      // Enable Advance / Partial Payment
      final partialToggle = find.text('Advance / Partial Payment');
      await tester.ensureVisible(partialToggle);
      await tester.tap(partialToggle);
      await tester.pumpAndSettle();

      final advField = find.widgetWithText(TextField, 'Advance Paid Upfront (₹)');
      await tester.ensureVisible(advField);
      await tester.enterText(advField, '1500');

      final saveBtn = find.widgetWithText(FilledButton, 'Save Split');
      await tester.ensureVisible(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(find.text('Scuba & Kayaking'), findsOneWidget);
      expect(find.textContaining('₹1,500 paid of ₹3,000'), findsOneWidget);

      // Verify Balances tab & Record Cash / Mark Paid
      await tester.tap(find.text('Balances'));
      await tester.pumpAndSettle();

      expect(find.text('Record Cash / Mark Paid'), findsWidgets);
      for (int i = 0;
          i < 5 && find.text('Record Cash / Mark Paid').evaluate().isNotEmpty;
          i++) {
        final btn = find.text('Record Cash / Mark Paid').first;
        await tester.ensureVisible(btn);
        await tester.pumpAndSettle();
        await tester.tap(btn);
        await tester.pumpAndSettle();
        ScaffoldMessenger.of(
          tester.element(find.byType(TripV3Workspace)),
        ).clearSnackBars();
        await tester.pumpAndSettle();
      }

      expect(find.text('All trip balances are settled.'), findsOneWidget);
    });

    testWidgets('V3PhotoAttachmentTile and V3PostCard render real Image.file for local files and fallback for labels', (tester) async {
      // Minimal valid 1x1 transparent PNG bytes
      final pngBytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
      );
      late Directory tempDir;
      late File photoFile;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('kith_v3_photo_test_');
        photoFile = File('${tempDir.path}/sample_trip.png');
        await photoFile.writeAsBytes(pngBytes);
      });

      addTearDown(() async {
        PaintingBinding.instance.imageCache.clear();
        try {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        } catch (_) {}
      });

      final post = TravelPost(
        id: 'post_photo_test',
        authorId: 'usr_v3_darpan',
        authorName: 'Darpan Parmar',
        authorKithId: 'KITH-DARPAN-09',
        destinationSlug: 'goa',
        destinationName: 'Goa',
        title: 'Real photo test post',
        caption: 'Testing local file image rendering alongside gradient fallback.',
        photoPaths: [photoFile.path, 'Fallback Label'],
        categoryTag: V3PostTag.hiddenGem,
        upvotes: 10,
        createdAt: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: V3Palette.buildLightTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: V3PostCard(
                post: post,
                onVote: (_) {},
                onToggleSave: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(isLocalPhotoFile(photoFile.path), isTrue);
      expect(isLocalPhotoFile('Fallback Label'), isFalse);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('Fallback Label'), findsOneWidget);
    });
  });
}
