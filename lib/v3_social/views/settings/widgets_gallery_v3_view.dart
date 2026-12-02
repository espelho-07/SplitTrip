import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../services/v3_widget_deep_link_handler.dart';
import '../../services/v3_widget_sync_service.dart';
import '../../state/v3_social_controller.dart';
import '../../theme/v3_palette.dart';

/// Travel-Only Home Screen Widgets Gallery for Kith v3.
/// Showcases strictly the 3 travel widgets with live previews and 1-tap pinning.
class WidgetsGalleryV3View extends StatelessWidget {
  final ValueChanged<String>? onPreviewDeepLink;

  const WidgetsGalleryV3View({
    super.key,
    this.onPreviewDeepLink,
  });

  Future<void> _pinWidget(
    BuildContext context, {
    required String type,
    required String title,
  }) async {
    final controller = context.read<V3SocialController>();
    await V3WidgetSyncService.syncFromController(controller);
    final pinned = await V3WidgetSyncService.requestPinWidget(type);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          pinned
              ? 'Add "$title" from your launcher prompt'
              : 'Long-press your Home Screen → Widgets → Kith to add "$title"',
        ),
      ),
    );
  }

  void _triggerPreview(BuildContext context, String uri) {
    if (onPreviewDeepLink != null) {
      onPreviewDeepLink!(uri);
      return;
    }
    V3WidgetDeepLinkHandler.dispatchUri(context, uri);
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<V3SocialController>();
    final activeTrip = controller.activeUpcomingTrip;
    final tripName = activeTrip?.name ?? 'Goa Trip';
    final tripEmoji = activeTrip?.emoji ?? '🏖️';
    final balancePaise = activeTrip != null
        ? controller.currentUserNetPaiseForTrip(activeTrip)
        : 185000;
    final balanceAbs = CurrencyFormatter.formatPaise(
      balancePaise.abs(),
      currencyCode: activeTrip?.currencyCode ?? 'INR',
    );
    final balanceText = balancePaise >= 0
        ? "You're owed $balanceAbs"
        : 'You owe $balanceAbs';
    final visitedCount = controller.footprintPins.isNotEmpty
        ? controller.footprintPins.length
        : controller.trips.map((t) => t.name).toSet().length;
    final lastSpot = controller.allPosts.isNotEmpty
        ? controller.allPosts.first.destinationName
        : 'Anjuna Cliff';

    return Scaffold(
      key: const ValueKey('widgets_gallery_v3_view'),
      backgroundColor: V3Palette.canvas,
      appBar: AppBar(
        title: const Text('Home Screen Widgets'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
        children: [
          const Text(
            'TRAVEL WIDGETS',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.0,
              color: V3Palette.mutedInk,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Pin live trip balances, instant moment capture, and your travel footprint directly to your Home Screen.',
            style: TextStyle(
              fontSize: 13.5,
              height: 1.4,
              color: V3Palette.bodyInk,
            ),
          ),
          const SizedBox(height: 18),

          // 1. Active Trip Live Card (4x2 Medium)
          _WidgetShowcaseContainer(
            key: const ValueKey('v3_widget_card_active_trip'),
            title: 'Active Trip Live Card',
            sizeLabel: '4×2 Medium',
            onAdd: () => _pinWidget(
              context,
              type: 'trip',
              title: 'Active Trip Live Card',
            ),
            preview: GestureDetector(
              onTap: () => _triggerPreview(context, 'kithv3://trip/active'),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: V3Palette.porcelain,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: V3Palette.khakiBeige, width: 1),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: V3Palette.oceanTealSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '$tripEmoji $tripName • 12–15 Dec',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: V3Palette.stormyTeal,
                            ),
                          ),
                        ),
                        const Spacer(),
                        const Icon(
                          Icons.north_east_rounded,
                          size: 16,
                          color: V3Palette.mutedInk,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      balanceText,
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: balancePaise >= 0
                            ? V3Palette.hunterGreen
                            : V3Palette.crimsonDebt,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            onTap: () => _triggerPreview(
                              context,
                              'kithv3://trip/active/add-expense',
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 9),
                              decoration: BoxDecoration(
                                color: V3Palette.black,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              alignment: Alignment.center,
                              child: const Text(
                                '+ Expense',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: V3Palette.porcelain,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: GestureDetector(
                            onTap: () => _triggerPreview(
                              context,
                              'kithv3://trip/active/add-moment',
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 9),
                              decoration: BoxDecoration(
                                color: V3Palette.stormyTeal,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              alignment: Alignment.center,
                              child: const Text(
                                '+ Moment',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: V3Palette.porcelain,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // 2. Quick Travel Moment & Note (2x2 Compact)
          _WidgetShowcaseContainer(
            key: const ValueKey('v3_widget_card_quick_moment'),
            title: 'Quick Travel Moment & Note',
            sizeLabel: '2×2 Compact',
            onAdd: () => _pinWidget(
              context,
              type: 'quick_add',
              title: 'Quick Travel Moment & Note',
            ),
            preview: GestureDetector(
              onTap: () =>
                  _triggerPreview(context, 'kithv3://trip/active/add-moment'),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  width: 176,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: V3Palette.porcelain,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: V3Palette.khakiBeige, width: 1),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: V3Palette.stormyTeal,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: const Icon(
                          Icons.photo_camera_outlined,
                          color: V3Palette.porcelain,
                          size: 19,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Drop Moment • $tripName',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: V3Palette.black,
                        ),
                      ),
                      const SizedBox(height: 3),
                      const Text(
                        '1-tap photo & diary log',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: V3Palette.mutedInk,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // 3. Travel Footprint Passport (4x1 / 2x2)
          _WidgetShowcaseContainer(
            key: const ValueKey('v3_widget_card_footprint'),
            title: 'Travel Footprint Passport',
            sizeLabel: '4×1 / 2×2',
            onAdd: () => _pinWidget(
              context,
              type: 'snapshot',
              title: 'Travel Footprint Passport',
            ),
            preview: GestureDetector(
              onTap: () =>
                  _triggerPreview(context, 'kithv3://profile/footprint'),
              child: Container(
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: V3Palette.porcelain,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: V3Palette.khakiBeige, width: 1),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: V3Palette.emeraldSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.public_rounded,
                        color: V3Palette.hunterGreen,
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$visitedCount Cities Explored',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: V3Palette.black,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '$tripName • Last pinned: $lastSpot',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: V3Palette.stormyTeal,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WidgetShowcaseContainer extends StatelessWidget {
  final String title;
  final String sizeLabel;
  final Widget preview;
  final VoidCallback onAdd;

  const _WidgetShowcaseContainer({
    super.key,
    required this.title,
    required this.sizeLabel,
    required this.preview,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: V3Palette.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: V3Palette.borderStrong, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: V3Palette.black,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: V3Palette.canvas,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: V3Palette.borderStrong),
                ),
                child: Text(
                  sizeLabel,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: V3Palette.mutedInk,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          preview,
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: onAdd,
            style: FilledButton.styleFrom(
              backgroundColor: V3Palette.black,
              foregroundColor: V3Palette.porcelain,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
            icon: const Icon(Icons.add_to_home_screen_rounded, size: 18),
            label: const Text(
              'Add to Home Screen',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
          ),
        ],
      ),
    );
  }
}
