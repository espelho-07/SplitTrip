import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../domain/models/trip.dart';
import '../state/v3_social_controller.dart';
import '../theme/v3_palette.dart';
import '../views/profile/profile_v3_view.dart';
import '../views/trip/add_trip_item_v3_page.dart';
import '../views/trip/trip_v3_workspace.dart';

enum V3WidgetDeepLinkTarget {
  activeTrip,
  addExpense,
  addMoment,
  profileFootprint,
  unknown,
}

/// Parses and dispatches `kithv3://` Home Screen widget deep links for Kith v3.
class V3WidgetDeepLinkHandler {
  static const MethodChannel _channel = MethodChannel('com.nirniq.kith/widgets');

  const V3WidgetDeepLinkHandler._();

  static V3WidgetDeepLinkTarget parseUri(String rawUri) {
    final uri = Uri.tryParse(rawUri.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'kithv3') {
      return V3WidgetDeepLinkTarget.unknown;
    }

    final host = uri.host.toLowerCase();
    final path = uri.path.toLowerCase();

    if (host == 'trip' && (path == '/active' || path == '/active/')) {
      return V3WidgetDeepLinkTarget.activeTrip;
    }
    if (host == 'trip' && path == '/active/add-expense') {
      return V3WidgetDeepLinkTarget.addExpense;
    }
    if (host == 'trip' && path == '/active/add-moment') {
      return V3WidgetDeepLinkTarget.addMoment;
    }
    if (host == 'profile' && (path == '/footprint' || path == '/footprint/')) {
      return V3WidgetDeepLinkTarget.profileFootprint;
    }
    return V3WidgetDeepLinkTarget.unknown;
  }

  static Future<String?> consumeInitialDeepLink() async {
    try {
      return await _channel.invokeMethod<String>('getInitialDeepLink');
    } catch (_) {
      return null;
    }
  }

  static void attachWarmListener(ValueChanged<String> onDeepLink) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onDeepLink' && call.arguments is String) {
        onDeepLink(call.arguments as String);
      }
    });
  }

  static void detachWarmListener() {
    _channel.setMethodCallHandler(null);
  }

  static Future<bool> dispatchUri(
    BuildContext context,
    String rawUri, {
    VoidCallback? onSelectTripsTab,
    VoidCallback? onSelectProfileFootprint,
  }) async {
    final target = parseUri(rawUri);
    if (target == V3WidgetDeepLinkTarget.unknown || !context.mounted) {
      return false;
    }

    final controller = Provider.of<V3SocialController>(context, listen: false);
    final Trip? activeTrip = controller.activeUpcomingTrip ??
        (controller.trips.isNotEmpty ? controller.trips.first : null);

    switch (target) {
      case V3WidgetDeepLinkTarget.activeTrip:
        onSelectTripsTab?.call();
        await Navigator.of(context).push(
          CupertinoPageRoute<void>(
            builder: (_) => ChangeNotifierProvider.value(
              value: controller,
              child: TripV3Workspace(tripId: activeTrip?.id),
            ),
          ),
        );
        return true;

      case V3WidgetDeepLinkTarget.addExpense:
        if (activeTrip == null) {
          onSelectTripsTab?.call();
          return true;
        }
        await Navigator.of(context).push(
          CupertinoPageRoute<void>(
            builder: (_) => ChangeNotifierProvider.value(
              value: controller,
              child: AddTripItemV3Page(
                trip: activeTrip,
                initialTab: AddTripStudioTab.expenseSplit,
              ),
            ),
          ),
        );
        return true;

      case V3WidgetDeepLinkTarget.addMoment:
        if (activeTrip == null) {
          onSelectTripsTab?.call();
          return true;
        }
        await Navigator.of(context).push(
          CupertinoPageRoute<void>(
            builder: (_) => ChangeNotifierProvider.value(
              value: controller,
              child: AddTripItemV3Page(
                trip: activeTrip,
                initialTab: AddTripStudioTab.liveMoment,
              ),
            ),
          ),
        );
        return true;

      case V3WidgetDeepLinkTarget.profileFootprint:
        if (onSelectProfileFootprint != null) {
          onSelectProfileFootprint();
        } else {
          await Navigator.of(context).push(
            CupertinoPageRoute<void>(
              builder: (_) => ChangeNotifierProvider.value(
                value: controller,
                child: const Scaffold(
                  backgroundColor: V3Palette.canvas,
                  body: SafeArea(
                    child: ProfileV3View(expandFootprintOnOpen: true),
                  ),
                ),
              ),
            ),
          );
        }
        return true;

      case V3WidgetDeepLinkTarget.unknown:
        return false;
    }
  }
}
