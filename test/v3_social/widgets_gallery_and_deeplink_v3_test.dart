import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/v3_social/services/v3_widget_deep_link_handler.dart';
import 'package:kith_app/v3_social/state/v3_social_controller.dart';
import 'package:kith_app/v3_social/theme/v3_palette.dart';
import 'package:kith_app/v3_social/views/settings/settings_v3_view.dart';
import 'package:kith_app/v3_social/views/trip/add_trip_item_v3_page.dart';
import 'package:kith_app/v3_social/views/trip/trip_v3_workspace.dart';
import 'package:kith_app/v3_social/widgets/travel_footprint_map.dart';
import 'package:provider/provider.dart';

void main() {
  test('V3WidgetDeepLinkHandler.parseUri resolves all 4 kithv3:// URIs', () {
    expect(
      V3WidgetDeepLinkHandler.parseUri('kithv3://trip/active'),
      V3WidgetDeepLinkTarget.activeTrip,
    );
    expect(
      V3WidgetDeepLinkHandler.parseUri('kithv3://trip/active/add-expense'),
      V3WidgetDeepLinkTarget.addExpense,
    );
    expect(
      V3WidgetDeepLinkHandler.parseUri('kithv3://trip/active/add-moment'),
      V3WidgetDeepLinkTarget.addMoment,
    );
    expect(
      V3WidgetDeepLinkHandler.parseUri('kithv3://profile/footprint'),
      V3WidgetDeepLinkTarget.profileFootprint,
    );
    expect(
      V3WidgetDeepLinkHandler.parseUri('kith://unknown'),
      V3WidgetDeepLinkTarget.unknown,
    );
  });

  testWidgets(
      'SettingsV3View opens WidgetsGalleryV3View with only the 3 travel widgets',
      (tester) async {
    final controller = V3SocialController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<V3SocialController>.value(
        value: controller,
        child: MaterialApp(
          theme: V3Palette.buildLightTheme(),
          home: const SettingsV3View(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final widgetsRow =
        find.byKey(const ValueKey('settings_home_screen_widgets_row'));
    await tester.scrollUntilVisible(
      widgetsRow,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(widgetsRow);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('widgets_gallery_v3_view')), findsOneWidget);
    expect(find.text('Active Trip Live Card'), findsOneWidget);
    expect(find.text('Quick Travel Moment & Note'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Travel Footprint Passport'),
      200,
    );
    expect(find.text('Travel Footprint Passport'), findsOneWidget);

    // Zero non-travel / generic widgets
    expect(find.text('Monthly Budget'), findsNothing);
    expect(find.text('Debts & Credits'), findsNothing);
    expect(find.byType(FilledButton), findsWidgets);
  });

  testWidgets(
      'Deep-link URIs route cleanly to TripV3Workspace, AddTripItemV3Page, and TravelFootprintFullScreenView',
      (tester) async {
    final controller = V3SocialController();
    addTearDown(controller.dispose);
    late BuildContext capturedContext;

    await tester.pumpWidget(
      ChangeNotifierProvider<V3SocialController>.value(
        value: controller,
        child: MaterialApp(
          theme: V3Palette.buildLightTheme(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                capturedContext = ctx;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. kithv3://trip/active -> TripV3Workspace
    V3WidgetDeepLinkHandler.dispatchUri(capturedContext, 'kithv3://trip/active');
    await tester.pumpAndSettle();
    expect(find.byType(TripV3Workspace), findsOneWidget);
    Navigator.of(capturedContext).pop();
    await tester.pumpAndSettle();

    // 2. kithv3://trip/active/add-expense -> AddTripItemV3Page(expenseSplit)
    V3WidgetDeepLinkHandler.dispatchUri(
        capturedContext, 'kithv3://trip/active/add-expense');
    await tester.pumpAndSettle();
    final expensePage = tester.widget<AddTripItemV3Page>(
      find.byType(AddTripItemV3Page),
    );
    expect(expensePage.initialTab, AddTripStudioTab.expenseSplit);
    Navigator.of(capturedContext).pop();
    await tester.pumpAndSettle();

    // 3. kithv3://trip/active/add-moment -> AddTripItemV3Page(liveMoment)
    V3WidgetDeepLinkHandler.dispatchUri(
        capturedContext, 'kithv3://trip/active/add-moment');
    await tester.pumpAndSettle();
    final momentPage = tester.widget<AddTripItemV3Page>(
      find.byType(AddTripItemV3Page),
    );
    expect(momentPage.initialTab, AddTripStudioTab.liveMoment);
    Navigator.of(capturedContext).pop();
    await tester.pumpAndSettle();

    // 4. kithv3://profile/footprint -> TravelFootprintFullScreenView
    V3WidgetDeepLinkHandler.dispatchUri(
        capturedContext, 'kithv3://profile/footprint');
    await tester.pumpAndSettle();
    expect(find.byType(TravelFootprintFullScreenView), findsOneWidget);
  });
}
