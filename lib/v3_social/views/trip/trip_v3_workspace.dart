import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../domain/enums/expense_category.dart';
import '../../../domain/enums/split_type.dart';
import '../../../domain/models/expense.dart';
import '../../../domain/models/settlement_transaction.dart';
import '../../../domain/models/trip.dart';
import '../../../domain/models/trip_member.dart';
import '../../engine/on_device_face_clusterer.dart';
import '../../engine/smart_gallery_scanner.dart';
import '../../models/v3_models.dart';
import '../../state/v3_social_controller.dart';
import '../../theme/v3_palette.dart';
import '../../widgets/travel_footprint_map.dart';
import '../../widgets/v3_split_postcard_stack.dart';
import '../recap/trip_cinematic_recap_view.dart';
import '../widgets/smart_gallery_import_widgets.dart';
import '../widgets/v3_photo_widgets.dart';
import 'add_trip_item_v3_page.dart';

/// Unified Kith v3 Trip Workspace:
/// Clean top summary + 4 segmented tabs (`Timeline` | `Plan & Places` | `Expenses` | `Balances`).
class TripV3Workspace extends StatefulWidget {
  final String? tripId;
  final bool embedded;
  final VoidCallback? onSwitchTrip;
  final VoidCallback? onNewTrip;
  final VoidCallback? onOpenMap;

  const TripV3Workspace({
    super.key,
    this.tripId,
    this.embedded = false,
    this.onSwitchTrip,
    this.onNewTrip,
    this.onOpenMap,
  });

  @override
  State<TripV3Workspace> createState() => _TripV3WorkspaceState();
}

class _TripV3WorkspaceState extends State<TripV3Workspace> {
  int _selectedSubTab = 0; // 0: Timeline, 1: Plan & Places, 2: Expenses, 3: Balances
  String? _lastScannedTripId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _triggerOnDeviceScanIfNeeded();
    });
  }

  void _triggerOnDeviceScanIfNeeded() {
    final controller = context.read<V3SocialController>();
    final trips = controller.trips;
    final trip = widget.tripId != null
        ? (trips.where((t) => t.id == widget.tripId).firstOrNull ?? trips.firstOrNull)
        : trips.firstOrNull;
    if (trip == null || _lastScannedTripId == trip.id) return;
    _lastScannedTripId = trip.id;
    if (controller.galleryScanForTrip(trip.id) == null) {
      controller.scanDeviceGalleryForTrip(trip);
    }
    if (controller.faceClustersForTrip(trip.id).isEmpty) {
      controller.runFaceClusteringForTrip(trip.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final trips = context.select<V3SocialController, List<Trip>>((c) => c.trips);
    final isOffline = context.select<V3SocialController, bool>((c) => c.isOffline);
    final controller = context.read<V3SocialController>();

    final trip = widget.tripId != null
        ? (trips.where((t) => t.id == widget.tripId).firstOrNull ?? trips.firstOrNull)
        : trips.firstOrNull;

    if (trip == null) {
      return const Center(child: Text('No active trip yet'));
    }

    final settlements = context.select<V3SocialController, List<SettlementTransaction>>(
      (c) => c.settlementsForTrip(trip),
    );
    final balance = controller.balanceForTrip(trip);
    final userNetPaise = controller.currentUserNetPaiseForTrip(trip);
    final diary = context.select<V3SocialController, List<DiaryEntry>>(
      (c) => c.filteredDiaryForTrip(trip.id),
    );
    final galleryScan = context.select<V3SocialController, SmartGalleryScanResult?>(
      (c) => c.galleryScanForTrip(trip.id),
    );
    final faceClusters = context.select<V3SocialController, List<TripPersonCluster>>(
      (c) => c.faceClustersForTrip(trip.id),
    );
    final activePersonFilter = context.select<V3SocialController, String?>(
      (c) => c.activePersonFilterForTrip(trip.id),
    );
    final expenses = context.select<V3SocialController, List<Expense>>(
      (c) => c.expensesForTrip(trip.id),
    );
    final stays = context.select<V3SocialController, List<TripStayPlan>>(
      (c) => c.staysForTrip(trip.id),
    );
    final places = context.select<V3SocialController, List<TripPlaceItem>>(
      (c) => c.placesForTrip(trip.id),
    );

    final bodyContent = Stack(
      children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 110),
          children: [
            if (widget.onSwitchTrip != null ||
                widget.onOpenMap != null ||
                widget.onNewTrip != null) ...[
              Row(
                children: [
                  if (widget.onSwitchTrip != null)
                    Flexible(
                      child: GestureDetector(
                        onTap: widget.onSwitchTrip,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: V3Palette.card,
                            borderRadius: BorderRadius.circular(100),
                            border: Border.all(color: V3Palette.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(trip.emoji, style: const TextStyle(fontSize: 15)),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  '${trip.name} ▾',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: V3Palette.obsidian,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  const Spacer(),
                  if (widget.onOpenMap != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: V3Palette.obsidian,
                          side: const BorderSide(color: V3Palette.border),
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 6,
                          ),
                        ),
                        onPressed: widget.onOpenMap,
                        icon: const Icon(Icons.map_outlined, size: 15),
                        label: const Text(
                          'Map',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                        ),
                      ),
                    ),
                  if (widget.onNewTrip != null)
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: V3Palette.obsidian,
                        foregroundColor: Colors.white,
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                      ),
                      onPressed: widget.onNewTrip,
                      icon: const Icon(Icons.add_rounded, size: 15),
                      label: const Text(
                        'New Trip',
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            // Top Summary Header
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: V3Palette.card,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: V3Palette.border),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x0A0F172A),
                    blurRadius: 16,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(trip.emoji, style: const TextStyle(fontSize: 24)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              trip.name,
                              style: const TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.5,
                                color: V3Palette.obsidian,
                              ),
                            ),
                            Text(
                              DateFormatter.formatTripDateRange(
                                trip.startedAt,
                                trip.completedAt,
                              ),
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: V3Palette.mutedInk,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GestureDetector(
                        key: const ValueKey('v3_open_add_studio_btn'),
                        onTap: () {
                          Navigator.push(
                            context,
                            CupertinoPageRoute<void>(
                              builder: (_) => ChangeNotifierProvider.value(
                                value: controller,
                                child: AddTripItemV3Page(
                                  trip: trip,
                                  initialTab: _selectedSubTab == 0
                                      ? AddTripStudioTab.diaryNote
                                      : (_selectedSubTab == 1
                                          ? AddTripStudioTab.stayOrPlace
                                          : AddTripStudioTab.expenseSplit),
                                ),
                              ),
                            ),
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          margin: const EdgeInsets.only(right: 6),
                          decoration: BoxDecoration(
                            color: V3Palette.stormyTeal,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.add_rounded, size: 15, color: V3Palette.porcelain),
                              SizedBox(width: 3),
                              Text(
                                'Add',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: V3Palette.porcelain,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: () {
                          final recap = controller.buildTripRecap(trip);
                          Navigator.push(
                            context,
                            CupertinoPageRoute<void>(
                              fullscreenDialog: true,
                              builder: (_) => TripCinematicRecapView(recap: recap),
                            ),
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: V3Palette.obsidian,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.play_arrow_rounded,
                                size: 15,
                                color: V3Palette.oceanTeal,
                              ),
                              SizedBox(width: 4),
                              Text(
                                'Trip Recap',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (isOffline) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: V3Palette.surfaceSubtle,
                            borderRadius: BorderRadius.circular(100),
                            border: Border.all(color: V3Palette.border),
                          ),
                          child: const Text(
                            'Offline',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: V3Palette.slateInk,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Overlapping member avatars + "+ Add" button
                  Row(
                    children: [
                      SizedBox(
                        height: 28,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final m in trip.members.take(4))
                              Align(
                                widthFactor: 0.75,
                                child: CircleAvatar(
                                  radius: 14,
                                  backgroundColor: V3Palette.obsidian,
                                  child: Text(
                                    m.displayName.isNotEmpty
                                        ? m.displayName[0].toUpperCase()
                                        : '?',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      GestureDetector(
                        onTap: () => _openAddMemberSheet(context, controller, trip),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: V3Palette.surfaceSubtle,
                            borderRadius: BorderRadius.circular(100),
                            border: Border.all(color: V3Palette.border),
                          ),
                          child: const Text(
                            '+ Add',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: V3Palette.obsidian,
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: V3Palette.oceanTealSoft,
                          borderRadius: BorderRadius.circular(100),
                        ),
                        child: Text(
                          'Code: ${trip.inviteCode}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: V3Palette.oceanTeal,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // Compact Summary Pill Bar
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: V3Palette.surfaceSubtle,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            'Total Spend: ${CurrencyFormatter.formatPaise(balance.totalTripSpentInPaise, currencyCode: trip.currencyCode)}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: V3Palette.obsidian,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: userNetPaise >= 0
                                ? V3Palette.emeraldSoft
                                : V3Palette.crimsonSoft,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            'Your Balance: ${userNetPaise >= 0 ? '+' : '-'}${CurrencyFormatter.formatPaise(userNetPaise.abs(), currencyCode: trip.currencyCode)}',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: userNetPaise >= 0
                                  ? V3Palette.emerald
                                  : V3Palette.crimsonDebt,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 4 Clean Segmented Tabs
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: V3Palette.surfaceSubtle,
                borderRadius: BorderRadius.circular(100),
                border: Border.all(color: V3Palette.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _WorkspaceTabButton(
                      label: 'Timeline',
                      selected: _selectedSubTab == 0,
                      onTap: () => setState(() => _selectedSubTab = 0),
                    ),
                  ),
                  Expanded(
                    child: _WorkspaceTabButton(
                      label: 'Plan & Places',
                      selected: _selectedSubTab == 1,
                      onTap: () => setState(() => _selectedSubTab = 1),
                    ),
                  ),
                  Expanded(
                    child: _WorkspaceTabButton(
                      label: 'Expenses',
                      selected: _selectedSubTab == 2,
                      onTap: () => setState(() => _selectedSubTab = 2),
                    ),
                  ),
                  Expanded(
                    child: _WorkspaceTabButton(
                      label: 'Balances',
                      selected: _selectedSubTab == 3,
                      onTap: () => setState(() => _selectedSubTab = 3),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            if (_selectedSubTab == 0) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: V3SplitPostcardStack(
                  badgeLabel: 'Recap Deck',
                  title: '${trip.name} Story',
                  subtitle: 'Tap to fan cards & play recap',
                  cards: [
                    V3PostcardPreviewItem(
                      title: trip.name,
                      subtitle: 'Trip',
                      gradientIndex: 0,
                    ),
                    V3PostcardPreviewItem(
                      title: '${diary.length} Entries',
                      subtitle: 'Timeline',
                      gradientIndex: 1,
                    ),
                    const V3PostcardPreviewItem(
                      title: 'Memories',
                      subtitle: 'Recap',
                      gradientIndex: 2,
                    ),
                  ],
                  onLaunchRecap: () {
                    final recap = controller.buildTripRecap(trip);
                    Navigator.push(
                      context,
                      CupertinoPageRoute<void>(
                        fullscreenDialog: true,
                        builder: (_) => TripCinematicRecapView(recap: recap),
                      ),
                    );
                  },
                ),
              ),
              if (galleryScan != null && galleryScan.items.isNotEmpty)
                SmartGalleryImportBanner(
                  trip: trip,
                  destinationName: DestinationGeoLookup.resolve(trip.name).label,
                  scanResult: galleryScan,
                  onReviewTap: () {
                    final destName = DestinationGeoLookup.resolve(trip.name).label;
                    showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => SmartGalleryReviewSheet(
                        trip: trip,
                        destinationName: destName,
                        scanResult: galleryScan,
                        onImport: (selected, visibility) async {
                          await controller.importDiscoveredMediaToTrip(
                            trip: trip,
                            selectedMedia: selected,
                            visibility: visibility,
                          );
                        },
                      ),
                    );
                  },
                ),
              if (faceClusters.isNotEmpty)
                PeopleInTripFilterStrip(
                  trip: trip,
                  clusters: faceClusters,
                  activeClusterId: activePersonFilter,
                  onSelectCluster: (clusterId) =>
                      controller.setPersonFilterForTrip(trip.id, clusterId),
                  onAssignName: (cluster, memberName) =>
                      controller.assignFaceClusterMember(
                    tripId: trip.id,
                    clusterId: cluster.clusterId,
                    memberName: memberName,
                  ),
                ),
              for (int i = 0; i < diary.length; i++)
                _TimelineRailEntryCard(
                  entry: diary[i],
                  isLast: i == diary.length - 1,
                ),
            ] else if (_selectedSubTab == 1) ...[
              _PlanAndPlacesSection(
                trip: trip,
                stays: stays,
                places: places,
                controller: controller,
                onLogMemoryFromPlace: (placeName) => _openAddDiarySheet(
                  context,
                  controller,
                  trip,
                  initialTitle: placeName,
                  initialLocation: placeName,
                ),
              ),
            ] else if (_selectedSubTab == 2) ...[
              for (final exp in expenses)
                _ExpenseSplitCard(
                  trip: trip,
                  expense: exp,
                  onRecordInstallment: exp.hasPendingBalance
                      ? () => _openInstallmentDialog(context, controller, trip, exp)
                      : null,
                ),
            ] else ...[
              if (settlements.isEmpty)
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: V3Palette.card,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: V3Palette.border),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.check_circle_rounded, color: V3Palette.emerald),
                      SizedBox(width: 10),
                      Text(
                        'All trip balances are settled.',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: V3Palette.obsidian,
                        ),
                      ),
                    ],
                  ),
                )
              else
                for (final tx in settlements)
                  _SettlementBalanceCard(
                    trip: trip,
                    fromId: tx.fromMemberId,
                    toId: tx.toMemberId,
                    amountPaise: tx.amountInPaise,
                    onMarkPaid: () {
                      controller.recordSettlement(
                        trip: trip,
                        fromMemberId: tx.fromMemberId,
                        toMemberId: tx.toMemberId,
                        amountInPaise: tx.amountInPaise,
                        method: 'cash',
                      );
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Recorded ${CurrencyFormatter.formatPaise(tx.amountInPaise, currencyCode: trip.currencyCode)} cash settlement',
                          ),
                        ),
                      );
                    },
                  ),
            ],
          ],
        ),

        // Floating CTA
        Positioned(
          right: 20,
          bottom: 20,
          child: FloatingActionButton.extended(
            heroTag: 'v3_workspace_fab',
            backgroundColor: V3Palette.obsidian,
            foregroundColor: Colors.white,
            onPressed: () {
              if (_selectedSubTab == 0) {
                _openAddDiarySheet(context, controller, trip);
              } else if (_selectedSubTab == 1) {
                _openAddCustomPlaceDialog(context, controller, trip);
              } else {
                _openAddExpenseSheet(context, controller, trip);
              }
            },
            icon: const Icon(Icons.add_rounded, size: 19),
            label: Text(
              _selectedSubTab == 0
                  ? 'Add Memory / Note'
                  : (_selectedSubTab == 1 ? 'Add Spot' : 'Add Expense'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );

    if (widget.embedded) {
      return bodyContent;
    }

    return Scaffold(
      backgroundColor: V3Palette.canvas,
      appBar: AppBar(title: Text(trip.name)),
      body: bodyContent,
    );
  }

  Future<void> _openAddMemberSheet(
    BuildContext context,
    V3SocialController controller,
    Trip trip,
  ) async {
    final nameCtrl = TextEditingController();
    final name = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: V3Palette.card,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.viewInsetsOf(ctx).bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Add Trip Mate',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: V3Palette.obsidian,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: nameCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Friend name',
                hintText: 'e.g. Kabir',
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: V3Palette.obsidian,
                minimumSize: const Size.fromHeight(48),
                shape: const StadiumBorder(),
              ),
              onPressed: () {
                final val = nameCtrl.text.trim();
                if (val.isEmpty) return;
                FocusScope.of(ctx).unfocus();
                Navigator.pop(ctx, val);
              },
              child: const Text('Add to Trip'),
            ),
          ],
        ),
      ),
    );
    if (name != null && name.isNotEmpty) {
      controller.addMemberToTrip(trip, name);
    }
  }

  Future<void> _openAddDiarySheet(
    BuildContext context,
    V3SocialController controller,
    Trip trip, {
    String? initialTitle,
    String? initialLocation,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => AddDiaryEntrySheet(
        initialTitle: initialTitle,
        initialLocation: initialLocation,
        onSave: (day, title, bodyNote, locationName, photoPaths, visibility) {
          controller.addDiaryEntry(
            tripId: trip.id,
            dayNumber: day,
            title: title,
            bodyNote: bodyNote,
            locationName: locationName,
            photoPaths: photoPaths,
            visibility: visibility,
          );
          Navigator.pop(sheetCtx);
        },
      ),
    );
  }

  Future<void> _openAddCustomPlaceDialog(
    BuildContext context,
    V3SocialController controller,
    Trip trip,
  ) async {
    final nameCtrl = TextEditingController();
    final tipCtrl = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Material(
        color: V3Palette.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            16,
            20,
            MediaQuery.viewInsetsOf(ctx).bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Add Place to Visit',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: V3Palette.obsidian,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Place name',
                  hintText: 'e.g. Chapora Fort',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: tipCtrl,
                decoration: const InputDecoration(
                  labelText: 'Quick tip (optional)',
                  hintText: 'e.g. Best at 5:30 PM sunset',
                ),
              ),
              const SizedBox(height: 14),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: V3Palette.obsidian,
                  minimumSize: const Size.fromHeight(48),
                  shape: const StadiumBorder(),
                ),
                onPressed: () {
                  final val = nameCtrl.text.trim();
                  if (val.isEmpty) return;
                  controller.addPlaceToTrip(
                    tripId: trip.id,
                    name: val,
                    shortTip: tipCtrl.text.trim(),
                  );
                  Navigator.pop(ctx);
                },
                child: const Text('Add to Checklist'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openInstallmentDialog(
    BuildContext context,
    V3SocialController controller,
    Trip trip,
    Expense expense,
  ) async {
    final amtCtrl = TextEditingController(
      text: (expense.remainingAmountInPaise / 100.0).toStringAsFixed(0),
    );
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Material(
        color: V3Palette.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            16,
            20,
            MediaQuery.viewInsetsOf(ctx).bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Record Installment • ${expense.title}',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: V3Palette.obsidian,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: amtCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Installment Amount (₹)',
                ),
              ),
              const SizedBox(height: 14),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: V3Palette.obsidian,
                  minimumSize: const Size.fromHeight(48),
                  shape: const StadiumBorder(),
                ),
                onPressed: () {
                  final rupees = double.tryParse(amtCtrl.text.trim()) ?? 0;
                  if (rupees <= 0) return;
                  controller.addPartialInstallment(
                    tripId: trip.id,
                    expenseId: expense.id,
                    paidByMemberId: expense.paidById,
                    amountInPaise: (rupees * 100).round(),
                  );
                  Navigator.pop(ctx);
                },
                child: const Text('Record Payment'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openAddExpenseSheet(
    BuildContext context,
    V3SocialController controller,
    Trip trip,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => AddV3ExpenseSheet(
        members: trip.members,
        onSave: ({
          required String title,
          required int totalPaise,
          required String paidById,
          Map<String, int>? paidByMap,
          required SplitType splitType,
          required ExpenseCategory category,
          Map<String, int>? exactSplitsPaise,
          Map<String, double>? percentSplits,
          Map<String, int>? shareSplits,
          bool isPartialPaymentEnabled = false,
          int? initialPaidPaise,
          String? note,
          String? receiptPhotoPath,
        }) {
          controller.addCustomExpense(
            trip: trip,
            title: title,
            totalPaise: totalPaise,
            paidByMemberId: paidById,
            paidByMap: paidByMap,
            splitType: splitType,
            category: category,
            exactSplitsPaise: exactSplitsPaise,
            percentSplits: percentSplits,
            shareSplits: shareSplits,
            isPartialPaymentEnabled: isPartialPaymentEnabled,
            initialPaidPaise: initialPaidPaise,
            note: note,
            receiptPhotoPath: receiptPhotoPath,
          );
          Navigator.pop(sheetCtx);
        },
      ),
    );
  }
}

class _WorkspaceTabButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _WorkspaceTabButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        decoration: BoxDecoration(
          color: selected ? V3Palette.card : Colors.transparent,
          borderRadius: BorderRadius.circular(100),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? V3Palette.obsidian : V3Palette.mutedInk,
          ),
        ),
      ),
    );
  }
}

class _TimelineRailEntryCard extends StatelessWidget {
  final DiaryEntry entry;
  final bool isLast;

  const _TimelineRailEntryCard({
    required this.entry,
    required this.isLast,
  });

  @override
  Widget build(BuildContext context) {
    final Color privacyBg;
    final Color privacyFg;
    switch (entry.visibility) {
      case DiaryVisibility.privateOnly:
        privacyBg = V3Palette.surfaceSubtle;
        privacyFg = V3Palette.obsidian;
        break;
      case DiaryVisibility.tripMembers:
        privacyBg = V3Palette.oceanTealSoft;
        privacyFg = V3Palette.oceanTeal;
        break;
      case DiaryVisibility.publicCommunity:
        privacyBg = V3Palette.emeraldSoft;
        privacyFg = V3Palette.emerald;
        break;
    }

    return RepaintBoundary(
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Vertical Timeline Rail + #0D9488 Day Node
            SizedBox(
              width: 28,
              child: Column(
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    margin: const EdgeInsets.only(top: 18),
                    decoration: const BoxDecoration(
                      color: V3Palette.oceanTeal,
                      shape: BoxShape.circle,
                    ),
                  ),
                  if (!isLast)
                    Expanded(
                      child: Container(
                        width: 2,
                        color: V3Palette.borderStrong,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),

            // Editorial Diary Card
            Expanded(
              child: Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: V3Palette.card,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: V3Palette.border),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x080F172A),
                      blurRadius: 12,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: V3Palette.obsidian,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: Text(
                            'Day ${entry.dayNumber}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: privacyBg,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: Text(
                            entry.visibility.badgeLabel,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: privacyFg,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      entry.title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: V3Palette.obsidian,
                      ),
                    ),
                    if (entry.bodyNote.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        entry.bodyNote,
                        style: const TextStyle(
                          fontSize: 13.5,
                          height: 1.45,
                          color: V3Palette.slateInk,
                        ),
                      ),
                    ],
                    if (entry.photoPaths.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 82,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: entry.photoPaths.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (context, idx) {
                            return V3PhotoAttachmentTile(
                              path: entry.photoPaths[idx],
                              index: idx,
                              width: 124,
                              height: 82,
                              borderRadius: 12,
                              fallbackIcon: Icons.photo_outlined,
                            );
                          },
                        ),
                      ),
                    ],
                    if (entry.locationName != null) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const Icon(
                            Icons.place_outlined,
                            size: 15,
                            color: V3Palette.oceanTeal,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            entry.locationName!,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: V3Palette.oceanTeal,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExpenseSplitCard extends StatelessWidget {
  final Trip trip;
  final Expense expense;
  final VoidCallback? onRecordInstallment;

  const _ExpenseSplitCard({
    required this.trip,
    required this.expense,
    this.onRecordInstallment,
  });

  @override
  Widget build(BuildContext context) {
    final payer = trip.members.where((m) => m.id == expense.paidById).firstOrNull;
    final payerLabel = (expense.paidByMap != null && expense.paidByMap!.length > 1)
        ? '${expense.paidByMap!.length} payers'
        : (payer?.displayName ?? 'Mate');
    final splitLabel = switch (expense.splitType) {
      SplitType.equal => 'Equal split',
      SplitType.exact => 'Exact split',
      SplitType.percentage => 'Percent split',
      SplitType.shares => 'Shares split',
    };

    return RepaintBoundary(
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: V3Palette.card,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: V3Palette.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: V3Palette.surfaceSubtle,
                  child: Icon(
                    expense.category.icon,
                    size: 19,
                    color: V3Palette.obsidian,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        expense.title,
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: V3Palette.obsidian,
                        ),
                      ),
                      Text(
                        'Paid by $payerLabel • $splitLabel (${expense.splits.length})',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: V3Palette.mutedInk,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  CurrencyFormatter.formatPaise(
                    expense.amountInPaise,
                    currencyCode: trip.currencyCode,
                  ),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: V3Palette.obsidian,
                  ),
                ),
              ],
            ),
            if (expense.location != null && expense.location!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                expense.location!,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: V3Palette.slateInk,
                ),
              ),
            ],
            if (expense.isPartialPaymentEnabled) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: expense.amountInPaise > 0
                      ? (expense.paidAmountInPaise / expense.amountInPaise)
                          .clamp(0.0, 1.0)
                      : 0.0,
                  minHeight: 5,
                  backgroundColor: V3Palette.surfaceSubtle,
                  valueColor:
                      const AlwaysStoppedAnimation<Color>(V3Palette.oceanTeal),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${CurrencyFormatter.formatPaise(expense.paidAmountInPaise, currencyCode: trip.currencyCode)} paid of ${CurrencyFormatter.formatPaise(expense.amountInPaise, currencyCode: trip.currencyCode)} • ${CurrencyFormatter.formatPaise(expense.remainingAmountInPaise, currencyCode: trip.currencyCode)} left',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: V3Palette.oceanTeal,
                      ),
                    ),
                  ),
                  if (onRecordInstallment != null)
                    TextButton(
                      onPressed: onRecordInstallment,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text(
                        '+ Installment',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: V3Palette.obsidian,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SettlementBalanceCard extends StatelessWidget {
  final Trip trip;
  final String fromId;
  final String toId;
  final int amountPaise;
  final VoidCallback onMarkPaid;

  const _SettlementBalanceCard({
    required this.trip,
    required this.fromId,
    required this.toId,
    required this.amountPaise,
    required this.onMarkPaid,
  });

  @override
  Widget build(BuildContext context) {
    final payer = trip.members.where((m) => m.id == fromId).firstOrNull;
    final recipient = trip.members.where((m) => m.id == toId).firstOrNull;
    final recipientUpi = recipient?.upiId ?? '';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: V3Palette.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: V3Palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${payer?.displayName ?? 'Mate'} pays ${recipient?.displayName ?? 'Mate'}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: V3Palette.obsidian,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      CurrencyFormatter.formatPaise(
                        amountPaise,
                        currencyCode: trip.currencyCode,
                      ),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: V3Palette.crimsonDebt,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: V3Palette.emerald,
                  side: const BorderSide(color: V3Palette.border),
                  shape: const StadiumBorder(),
                ),
                onPressed: onMarkPaid,
                icon: const Icon(Icons.check_circle_outline_rounded, size: 17),
                label: const Text(
                  'Record Cash / Mark Paid',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              if (recipientUpi.isNotEmpty)
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: V3Palette.obsidian,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () async {
                    final rupees = (amountPaise / 100.0).toStringAsFixed(2);
                    final uri = Uri.parse(
                      'upi://pay?pa=$recipientUpi&pn=${Uri.encodeComponent(recipient?.displayName ?? 'Roamore')}&am=$rupees&cu=INR',
                    );
                    if (await canLaunchUrl(uri)) {
                      await launchUrl(uri, mode: LaunchMode.externalApplication);
                    } else if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('UPI link ready for $recipientUpi')),
                      );
                    }
                  },
                  child: const Text('Pay via UPI'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class AddDiaryEntrySheet extends StatefulWidget {
  final List<String> initialPhotoPaths;
  final String? initialTitle;
  final String? initialLocation;
  final void Function(
    int dayNumber,
    String title,
    String bodyNote,
    String? locationName,
    List<String> photoPaths,
    DiaryVisibility visibility,
  ) onSave;

  const AddDiaryEntrySheet({
    super.key,
    this.initialPhotoPaths = const [],
    this.initialTitle,
    this.initialLocation,
    required this.onSave,
  });

  @override
  State<AddDiaryEntrySheet> createState() => _AddDiaryEntrySheetState();
}

class _AddDiaryEntrySheetState extends State<AddDiaryEntrySheet> {
  late final TextEditingController _titleController;
  final _notesController = TextEditingController();
  late final TextEditingController _locationController;
  int _dayNumber = 2;
  DiaryVisibility _visibility = DiaryVisibility.privateOnly;
  late List<String> _photoPaths;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.initialTitle ?? '');
    _locationController = TextEditingController(text: widget.initialLocation ?? '');
    _photoPaths = [...widget.initialPhotoPaths];
  }

  @override
  void dispose() {
    _titleController.dispose();
    _notesController.dispose();
    _locationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: V3Palette.card,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.viewInsetsOf(context).bottom + 24,
        ),
        child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'New Timeline & Diary Entry',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: V3Palette.obsidian,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('Day:', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(width: 8),
                for (final d in [1, 2, 3])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text('Day $d'),
                      selected: _dayNumber == d,
                      onSelected: (_) => setState(() => _dayNumber = d),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Moment title',
                hintText: 'e.g. Sunset kayak at Cola lagoon',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _notesController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Diary note',
                hintText: 'Write a personal memory or travel tip...',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _locationController,
              decoration: const InputDecoration(
                labelText: 'Location pin (optional)',
                hintText: 'e.g. Cola Beach, South Goa',
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Visibility',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            const SizedBox(height: 6),
            RadioGroup<DiaryVisibility>(
              groupValue: _visibility,
              onChanged: (v) {
                if (v != null) setState(() => _visibility = v);
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final v in DiaryVisibility.values)
                    RadioListTile<DiaryVisibility>(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: v,
                      activeColor: V3Palette.obsidian,
                      title: Text(
                        v.pickerLabel,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        v.description,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            V3PhotoPickerStrip(
              photoPaths: _photoPaths,
              onChanged: (paths) => setState(() => _photoPaths = paths),
            ),
            const SizedBox(height: 12),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: V3Palette.obsidian,
                minimumSize: const Size.fromHeight(48),
                shape: const StadiumBorder(),
              ),
              onPressed: () {
                final title = _titleController.text.trim();
                if (title.isEmpty) return;
                FocusScope.of(context).unfocus();
                widget.onSave(
                  _dayNumber,
                  title,
                  _notesController.text.trim(),
                  _locationController.text.trim(),
                  _photoPaths,
                  _visibility,
                );
              },
              child: const Text('Save Moment'),
            ),
          ],
        ),
      ),
    ),
    );
  }
}

class _PlanAndPlacesSection extends StatelessWidget {
  final Trip trip;
  final List<TripStayPlan> stays;
  final List<TripPlaceItem> places;
  final V3SocialController controller;
  final ValueChanged<String> onLogMemoryFromPlace;

  const _PlanAndPlacesSection({
    required this.trip,
    required this.stays,
    required this.places,
    required this.controller,
    required this.onLogMemoryFromPlace,
  });

  @override
  Widget build(BuildContext context) {
    final resolvedDest = DestinationGeoLookup.resolve(trip.name);
    final destLabel = resolvedDest.label;
    final destSlug = destLabel.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    final popularSpots = controller.guideSummaryForCommunity(destSlug).mustVisitPlaces;

    final pinnedLabels = <String>[
      for (final s in stays) s.stayName,
      for (final p in places) p.name,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TripDestinationMiniMap(
          destinationName: destLabel,
          pinnedLabels: pinnedLabels,
        ),
        const SizedBox(height: 16),
        // Stays Card
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: V3Palette.card,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: V3Palette.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.hotel_outlined, size: 18, color: V3Palette.oceanTeal),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Stays',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: V3Palette.obsidian,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => _openAddStaySheet(context),
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text(
                      'Add Stay',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              if (stays.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'No stay added yet. Save your hotel, villa, or homestay details.',
                    style: TextStyle(fontSize: 13, color: V3Palette.mutedInk),
                  ),
                )
              else
                for (final stay in stays)
                  Container(
                    margin: const EdgeInsets.only(top: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: V3Palette.surfaceSubtle,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          stay.stayName,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: V3Palette.obsidian,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${stay.area} • ${stay.checkInLabel} → ${stay.checkOutLabel}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: V3Palette.slateInk,
                          ),
                        ),
                        if (stay.bookingNote.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            stay.bookingNote,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: V3Palette.oceanTeal,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Places to Visit Checklist
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: V3Palette.card,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: V3Palette.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.place_outlined, size: 18, color: V3Palette.oceanTeal),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Places to Visit',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: V3Palette.obsidian,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (popularSpots.isNotEmpty)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: V3Palette.oceanTeal,
                    side: const BorderSide(color: V3Palette.border),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () => _openPopularSpotsPicker(
                    context,
                    destLabel,
                    destSlug,
                    popularSpots,
                  ),
                  icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                  label: Text(
                    '+ Add from Popular $destLabel Spots',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                  ),
                ),
              const SizedBox(height: 8),
              if (places.isEmpty)
                const Text(
                  'No spots added yet. Tap "+ Add Spot" or pick from Popular Community Spots.',
                  style: TextStyle(fontSize: 13, color: V3Palette.mutedInk),
                )
              else
                for (final place in places)
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: V3Palette.surfaceSubtle,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          place.isVisited
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          color: place.isVisited
                              ? V3Palette.emerald
                              : V3Palette.mutedInk,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                place.name,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  decoration: place.isVisited
                                      ? TextDecoration.lineThrough
                                      : null,
                                  color: V3Palette.obsidian,
                                ),
                              ),
                              if (place.shortTip.isNotEmpty)
                                Text(
                                  place.shortTip,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: V3Palette.mutedInk,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (!place.isVisited)
                          FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: V3Palette.obsidian,
                              shape: const StadiumBorder(),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                            ),
                            onPressed: () {
                              final updated = controller.togglePlaceVisited(
                                trip.id,
                                place.id,
                              );
                              if (updated != null && updated.isVisited) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Checked off ${updated.name}!'),
                                    action: SnackBarAction(
                                      label: 'Log Memory',
                                      onPressed: () =>
                                          onLogMemoryFromPlace(updated.name),
                                    ),
                                  ),
                                );
                              }
                            },
                            child: const Text(
                              'Mark Visited ✓',
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                          )
                        else
                          TextButton(
                            onPressed: () => onLogMemoryFromPlace(place.name),
                            child: const Text(
                              'Log Memory',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: V3Palette.oceanTeal,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _openAddStaySheet(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final areaCtrl = TextEditingController();
    final checkInCtrl = TextEditingController(text: 'Day 1 • 2:00 PM');
    final checkOutCtrl = TextEditingController(text: 'Day 3 • 11:00 AM');
    final noteCtrl = TextEditingController();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Material(
        color: V3Palette.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            16,
            20,
            MediaQuery.viewInsetsOf(ctx).bottom + 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Add Stay Details',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: V3Palette.obsidian,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Stay Name'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: areaCtrl,
                  decoration: const InputDecoration(labelText: 'Area / Location'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: checkInCtrl,
                        decoration: const InputDecoration(labelText: 'Check-in'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: checkOutCtrl,
                        decoration: const InputDecoration(labelText: 'Check-out'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(labelText: 'Booking note (optional)'),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: V3Palette.obsidian,
                    minimumSize: const Size.fromHeight(48),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () {
                    if (nameCtrl.text.trim().isEmpty) return;
                    controller.addOrUpdateStay(
                      TripStayPlan(
                        id: 'stay_${DateTime.now().microsecondsSinceEpoch}',
                        tripId: trip.id,
                        stayName: nameCtrl.text.trim(),
                        area: areaCtrl.text.trim().isEmpty
                            ? 'City Center'
                            : areaCtrl.text.trim(),
                        checkInLabel: checkInCtrl.text.trim(),
                        checkOutLabel: checkOutCtrl.text.trim(),
                        bookingNote: noteCtrl.text.trim(),
                      ),
                    );
                    Navigator.pop(ctx);
                  },
                  child: const Text('Save Stay'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openPopularSpotsPicker(
    BuildContext context,
    String destLabel,
    String destSlug,
    List<PlaceRecommendation> spots,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Material(
        color: V3Palette.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Popular $destLabel Spots',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: V3Palette.obsidian,
                  ),
                ),
                const SizedBox(height: 10),
                for (final spot in spots)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.place_outlined, color: V3Palette.oceanTeal),
                    title: Text(
                      spot.name,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(spot.shortTip),
                    trailing: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: V3Palette.obsidian,
                        shape: const StadiumBorder(),
                      ),
                      onPressed: () {
                        controller.addPopularCommunityPlaceToTrip(
                          tripId: trip.id,
                          rec: spot,
                          communitySlug: destSlug,
                        );
                        Navigator.pop(ctx);
                      },
                      child: const Text('Add'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AddV3ExpenseSheet extends StatefulWidget {
  final List<TripMember> members;
  final void Function({
    required String title,
    required int totalPaise,
    required String paidById,
    Map<String, int>? paidByMap,
    required SplitType splitType,
    required ExpenseCategory category,
    Map<String, int>? exactSplitsPaise,
    Map<String, double>? percentSplits,
    Map<String, int>? shareSplits,
    bool isPartialPaymentEnabled,
    int? initialPaidPaise,
    String? note,
    String? receiptPhotoPath,
  }) onSave;

  const AddV3ExpenseSheet({
    super.key,
    required this.members,
    required this.onSave,
  });

  @override
  State<AddV3ExpenseSheet> createState() => _AddV3ExpenseSheetState();
}

class _AddV3ExpenseSheetState extends State<AddV3ExpenseSheet> {
  final _titleController = TextEditingController();
  final _amountController = TextEditingController();
  final _advanceController = TextEditingController();
  final _noteController = TextEditingController();

  late String _paidById;
  bool _multiPayerMode = false;
  ExpenseCategory _category = ExpenseCategory.food;
  SplitType _splitType = SplitType.equal;
  bool _isPartialEnabled = false;
  List<String> _receiptPhotos = const [];
  String? _validationError;

  final Map<String, TextEditingController> _memberSplitControllers = {};
  final Map<String, TextEditingController> _memberPaidControllers = {};

  static const _categories = <(ExpenseCategory cat, String label)>[
    (ExpenseCategory.food, 'Food'),
    (ExpenseCategory.stay, 'Stay'),
    (ExpenseCategory.transport, 'Travel'),
    (ExpenseCategory.drinks, 'Drinks'),
    (ExpenseCategory.activities, 'Tickets'),
    (ExpenseCategory.shopping, 'Shopping'),
    (ExpenseCategory.general, 'Other'),
  ];

  @override
  void initState() {
    super.initState();
    _paidById = widget.members.first.id;
    final evenPercent = widget.members.isNotEmpty
        ? (100.0 / widget.members.length)
        : 100.0;
    for (final m in widget.members) {
      _memberSplitControllers[m.id] = TextEditingController(
        text: evenPercent.toStringAsFixed(1),
      );
      _memberPaidControllers[m.id] = TextEditingController(text: '');
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _advanceController.dispose();
    _noteController.dispose();
    for (final c in _memberSplitControllers.values) {
      c.dispose();
    }
    for (final c in _memberPaidControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _onSplitTypeChanged(SplitType next) {
    setState(() {
      _splitType = next;
      _validationError = null;
      if (next == SplitType.percentage && widget.members.isNotEmpty) {
        final even = 100.0 / widget.members.length;
        double assigned = 0;
        for (int i = 0; i < widget.members.length; i++) {
          final m = widget.members[i];
          final val = i == widget.members.length - 1
              ? (100.0 - assigned)
              : double.parse(even.toStringAsFixed(1));
          assigned += val;
          _memberSplitControllers[m.id]?.text = val.toStringAsFixed(1);
        }
      } else if (next == SplitType.exact) {
        final totalRupees = double.tryParse(_amountController.text.trim()) ?? 0;
        final each = widget.members.isNotEmpty && totalRupees > 0
            ? (totalRupees / widget.members.length)
            : 0.0;
        for (final m in widget.members) {
          _memberSplitControllers[m.id]?.text =
              each > 0 ? each.toStringAsFixed(0) : '';
        }
      } else if (next == SplitType.shares) {
        for (final m in widget.members) {
          _memberSplitControllers[m.id]?.text = '1';
        }
      }
    });
  }

  int get _totalInputPaise {
    final rupees = double.tryParse(_amountController.text.trim()) ?? 0;
    return (rupees * 100).round();
  }

  int get _assignedExactPaise {
    int sum = 0;
    for (final m in widget.members) {
      final r = double.tryParse(_memberSplitControllers[m.id]?.text.trim() ?? '') ?? 0;
      sum += (r * 100).round();
    }
    return sum;
  }

  double get _assignedPercentSum {
    double sum = 0;
    for (final m in widget.members) {
      sum += double.tryParse(_memberSplitControllers[m.id]?.text.trim() ?? '') ?? 0;
    }
    return sum;
  }

  int get _assignedSharesSum {
    int sum = 0;
    for (final m in widget.members) {
      sum += int.tryParse(_memberSplitControllers[m.id]?.text.trim() ?? '') ?? 0;
    }
    return sum;
  }

  void _submit() {
    final totalPaise = _totalInputPaise;
    final title = _titleController.text.trim();
    if (totalPaise <= 0 || title.isEmpty) {
      setState(() => _validationError = 'Enter a valid amount and title.');
      return;
    }

    Map<String, int>? paidByMap;
    String primaryPayerId = _paidById;
    if (_multiPayerMode) {
      final map = <String, int>{};
      for (final m in widget.members) {
        final r = double.tryParse(_memberPaidControllers[m.id]?.text.trim() ?? '') ?? 0;
        final p = (r * 100).round();
        if (p > 0) map[m.id] = p;
      }
      final paidSum = map.values.fold(0, (a, b) => a + b);
      if (paidSum != totalPaise) {
        setState(() {
          _validationError =
              'Multi-payer total (${CurrencyFormatter.formatPaise(paidSum, currencyCode: 'INR')}) must equal ${CurrencyFormatter.formatPaise(totalPaise, currencyCode: 'INR')}.';
        });
        return;
      }
      paidByMap = map;
      if (map.isNotEmpty) primaryPayerId = map.keys.first;
    }

    Map<String, int>? exactSplitsPaise;
    Map<String, double>? percentSplits;
    Map<String, int>? shareSplits;

    if (_splitType == SplitType.exact) {
      final map = <String, int>{};
      for (final m in widget.members) {
        final r = double.tryParse(_memberSplitControllers[m.id]?.text.trim() ?? '') ?? 0;
        map[m.id] = (r * 100).round();
      }
      final sum = map.values.fold(0, (a, b) => a + b);
      if (sum != totalPaise) {
        setState(() {
          _validationError =
              'Exact splits (${CurrencyFormatter.formatPaise(sum, currencyCode: 'INR')}) must equal ${CurrencyFormatter.formatPaise(totalPaise, currencyCode: 'INR')}.';
        });
        return;
      }
      exactSplitsPaise = map;
    } else if (_splitType == SplitType.percentage) {
      final map = <String, double>{};
      for (final m in widget.members) {
        map[m.id] =
            double.tryParse(_memberSplitControllers[m.id]?.text.trim() ?? '') ?? 0;
      }
      final sum = map.values.fold(0.0, (a, b) => a + b);
      if ((sum - 100.0).abs() > 0.2) {
        setState(() {
          _validationError =
              'Percentages (${sum.toStringAsFixed(1)}%) must total 100%.';
        });
        return;
      }
      percentSplits = map;
    } else if (_splitType == SplitType.shares) {
      final map = <String, int>{};
      for (final m in widget.members) {
        final s = int.tryParse(_memberSplitControllers[m.id]?.text.trim() ?? '') ?? 0;
        if (s > 0) map[m.id] = s;
      }
      if (map.isEmpty) {
        setState(() => _validationError = 'Assign at least 1 share.');
        return;
      }
      shareSplits = map;
    }

    int? initialPaidPaise;
    if (_isPartialEnabled) {
      final advRupees = double.tryParse(_advanceController.text.trim()) ?? 0;
      initialPaidPaise = (advRupees * 100).round().clamp(0, totalPaise);
    }

    FocusScope.of(context).unfocus();
    widget.onSave(
      title: title,
      totalPaise: totalPaise,
      paidById: primaryPayerId,
      paidByMap: paidByMap,
      splitType: _splitType,
      category: _category,
      exactSplitsPaise: exactSplitsPaise,
      percentSplits: percentSplits,
      shareSplits: shareSplits,
      isPartialPaymentEnabled: _isPartialEnabled,
      initialPaidPaise: initialPaidPaise,
      note: _noteController.text.trim(),
      receiptPhotoPath: _receiptPhotos.firstOrNull,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: V3Palette.card,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.viewInsetsOf(context).bottom + 24,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Add Expense',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: V3Palette.obsidian,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _amountController,
                onChanged: (_) => setState(() {}),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Total Amount (₹)',
                  hintText: 'e.g. 9000',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _titleController,
                decoration: const InputDecoration(
                  labelText: 'Title',
                  hintText: 'e.g. Beach shack dinner',
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Category',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final item in _categories)
                    ChoiceChip(
                      label: Text('${item.$1.emoji} ${item.$2}'),
                      selected: _category == item.$1,
                      onSelected: (_) => setState(() => _category = item.$1),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Paid by',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        setState(() => _multiPayerMode = !_multiPayerMode),
                    child: Text(
                      _multiPayerMode ? 'Single Payer' : 'Multiple Payers',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: V3Palette.oceanTeal,
                      ),
                    ),
                  ),
                ],
              ),
              if (!_multiPayerMode)
                Wrap(
                  spacing: 8,
                  children: [
                    for (final m in widget.members)
                      ChoiceChip(
                        label: Text(m.displayName),
                        selected: _paidById == m.id,
                        onSelected: (_) => setState(() => _paidById = m.id),
                      ),
                  ],
                )
              else
                for (final m in widget.members)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            m.displayName,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        SizedBox(
                          width: 110,
                          child: TextField(
                            controller: _memberPaidControllers[m.id],
                            keyboardType:
                                const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              isDense: true,
                              suffixText: '₹',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              const SizedBox(height: 12),
              const Text(
                'Split Mode',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: V3Palette.surfaceSubtle,
                  borderRadius: BorderRadius.circular(100),
                  border: Border.all(color: V3Palette.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _WorkspaceTabButton(
                        label: 'Equal',
                        selected: _splitType == SplitType.equal,
                        onTap: () => _onSplitTypeChanged(SplitType.equal),
                      ),
                    ),
                    Expanded(
                      child: _WorkspaceTabButton(
                        label: 'Exact ₹',
                        selected: _splitType == SplitType.exact,
                        onTap: () => _onSplitTypeChanged(SplitType.exact),
                      ),
                    ),
                    Expanded(
                      child: _WorkspaceTabButton(
                        label: 'Percent %',
                        selected: _splitType == SplitType.percentage,
                        onTap: () => _onSplitTypeChanged(SplitType.percentage),
                      ),
                    ),
                    Expanded(
                      child: _WorkspaceTabButton(
                        label: 'Shares',
                        selected: _splitType == SplitType.shares,
                        onTap: () => _onSplitTypeChanged(SplitType.shares),
                      ),
                    ),
                  ],
                ),
              ),
              if (_splitType != SplitType.equal) ...[
                const SizedBox(height: 10),
                for (final m in widget.members)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            m.displayName,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: V3Palette.obsidian,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 110,
                          child: TextField(
                            controller: _memberSplitControllers[m.id],
                            onChanged: (_) => setState(() => _validationError = null),
                            keyboardType:
                                const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              isDense: true,
                              suffixText: switch (_splitType) {
                                SplitType.exact => '₹',
                                SplitType.percentage => '%',
                                SplitType.shares => 'x',
                                SplitType.equal => '',
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                Text(
                  switch (_splitType) {
                    SplitType.exact =>
                      'Assigned: ${CurrencyFormatter.formatPaise(_assignedExactPaise, currencyCode: 'INR')} / ${CurrencyFormatter.formatPaise(_totalInputPaise, currencyCode: 'INR')}',
                    SplitType.percentage =>
                      'Total: ${_assignedPercentSum.toStringAsFixed(1)}% / 100%',
                    SplitType.shares => 'Total Shares: $_assignedSharesSum',
                    SplitType.equal => '',
                  },
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: switch (_splitType) {
                      SplitType.exact => _assignedExactPaise == _totalInputPaise,
                      SplitType.percentage => (_assignedPercentSum - 100.0).abs() <= 0.2,
                      SplitType.shares => _assignedSharesSum > 0,
                      SplitType.equal => true,
                    }
                        ? V3Palette.emerald
                        : V3Palette.crimsonDebt,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _isPartialEnabled,
                activeTrackColor: V3Palette.oceanTeal,
                title: const Text(
                  'Advance / Partial Payment',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                subtitle: const Text(
                  'Record an upfront deposit now and track remaining balance',
                  style: TextStyle(fontSize: 12),
                ),
                onChanged: (v) => setState(() => _isPartialEnabled = v),
              ),
              if (_isPartialEnabled) ...[
                const SizedBox(height: 6),
                TextField(
                  controller: _advanceController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Advance Paid Upfront (₹)',
                    hintText: 'e.g. 4500',
                  ),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: _noteController,
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
                  hintText: 'e.g. Paid via UPI at counter',
                ),
              ),
              const SizedBox(height: 10),
              V3PhotoPickerStrip(
                photoPaths: _receiptPhotos,
                onChanged: (paths) => setState(() => _receiptPhotos = paths),
              ),
              if (_validationError != null) ...[
                const SizedBox(height: 8),
                Text(
                  _validationError!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: V3Palette.crimsonDebt,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: V3Palette.obsidian,
                  minimumSize: const Size.fromHeight(48),
                  shape: const StadiumBorder(),
                ),
                onPressed: _submit,
                child: const Text('Save Split'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
