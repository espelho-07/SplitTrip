import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../domain/enums/trip_lifecycle.dart';
import '../../../domain/models/trip.dart';
import '../../models/v3_models.dart';
import '../../state/v3_social_controller.dart';
import '../../theme/v3_palette.dart';
import '../../widgets/travel_footprint_map.dart';
import 'create_trip_v3_page.dart';
import 'trip_v3_workspace.dart';

/// Smart Multi-Trip Entry for Kith v3 `Trips` tab:
/// Auto-opens the active/upcoming trip's [TripV3Workspace] directly with
/// a 1-tap trip-switcher pill (`Goa Trip ▾`), `Map` button, and `+ New Trip`.
class TripsHubV3View extends StatefulWidget {
  const TripsHubV3View({super.key});

  @override
  State<TripsHubV3View> createState() => _TripsHubV3ViewState();
}

class _TripsHubV3ViewState extends State<TripsHubV3View> {
  String? _selectedTripId;

  @override
  Widget build(BuildContext context) {
    final trips = context.select<V3SocialController, List<Trip>>((c) => c.trips);
    final activeTrip =
        context.select<V3SocialController, Trip?>((c) => c.activeUpcomingTrip);
    final controller = context.read<V3SocialController>();

    final currentTrip = _selectedTripId != null
        ? (trips.where((t) => t.id == _selectedTripId).firstOrNull ?? activeTrip)
        : activeTrip;

    if (currentTrip != null) {
      return TripV3Workspace(
        key: ValueKey(currentTrip.id),
        tripId: currentTrip.id,
        embedded: true,
        onSwitchTrip: () => showTripSwitcherSheet(
          context: context,
          controller: controller,
          currentTripId: currentTrip.id,
          onSelectTrip: (id) => setState(() => _selectedTripId = id),
          onCreateNewTrip: () async {
            final created = await openCreateTripV3Sheet(context, controller);
            if (created != null && mounted) {
              setState(() => _selectedTripId = created.id);
            }
          },
        ),
        onNewTrip: () async {
          final created = await openCreateTripV3Sheet(context, controller);
          if (created != null && mounted) {
            setState(() => _selectedTripId = created.id);
          }
        },
        onOpenMap: () {
          Navigator.push(
            context,
            CupertinoPageRoute<void>(
              builder: (_) => TravelFootprintFullScreenView(
                pins: controller.footprintPins,
              ),
            ),
          );
        },
      );
    }

    final activeTrips = trips
        .where((t) => t.lifecycleState != TripLifecycle.completed)
        .toList();
    final pastTrips = trips
        .where((t) => t.lifecycleState == TripLifecycle.completed)
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 100),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Trips',
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.9,
                  color: V3Palette.obsidian,
                ),
              ),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: V3Palette.obsidian,
                side: const BorderSide(color: V3Palette.border),
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
              onPressed: () {
                Navigator.push(
                  context,
                  CupertinoPageRoute<void>(
                    builder: (_) => TravelFootprintFullScreenView(
                      pins: controller.footprintPins,
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.map_outlined, size: 16),
              label: const Text('Map', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: V3Palette.obsidian,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              ),
              onPressed: () async {
                final created = await openCreateTripV3Sheet(context, controller);
                if (created != null && mounted) {
                  setState(() => _selectedTripId = created.id);
                }
              },
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text(
                'New Trip',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        const Text(
          'Your shared itineraries, private diaries & group splits',
          style: TextStyle(fontSize: 14, color: V3Palette.mutedInk),
        ),
        const SizedBox(height: 20),

        if (activeTrips.isNotEmpty) ...[
          const Text(
            'Active & Upcoming',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: V3Palette.obsidian,
            ),
          ),
          const SizedBox(height: 10),
          for (final trip in activeTrips)
            _HeroTripCard(
              trip: trip,
              totalSpentPaise: controller.balanceForTrip(trip).totalTripSpentInPaise,
              netPaise: controller.currentUserNetPaiseForTrip(trip),
              onTap: () => _openTripWorkspace(context, controller, trip.id),
            ),
          const SizedBox(height: 14),
        ],

        if (pastTrips.isNotEmpty) ...[
          const Text(
            'Past Trips',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: V3Palette.obsidian,
            ),
          ),
          const SizedBox(height: 10),
          for (final trip in pastTrips)
            _PastTripCard(
              trip: trip,
              totalSpentPaise: controller.balanceForTrip(trip).totalTripSpentInPaise,
              onTap: () => _openTripWorkspace(context, controller, trip.id),
            ),
        ],
      ],
    );
  }

  void _openTripWorkspace(
    BuildContext context,
    V3SocialController controller,
    String tripId,
  ) {
    Navigator.push(
      context,
      CupertinoPageRoute<void>(
        builder: (_) => ChangeNotifierProvider.value(
          value: controller,
          child: TripV3Workspace(tripId: tripId),
        ),
      ),
    );
  }

  Future<Trip?> openCreateTripV3Sheet(
    BuildContext context,
    V3SocialController controller,
  ) async {
    return Navigator.of(context).push<Trip>(
      CupertinoPageRoute<Trip>(
        builder: (_) => ChangeNotifierProvider.value(
          value: controller,
          child: const CreateTripV3Page(openWorkspaceOnCreate: false),
        ),
      ),
    );
  }

  Future<void> showTripSwitcherSheet({
    required BuildContext context,
    required V3SocialController controller,
    required String currentTripId,
    required ValueChanged<String> onSelectTrip,
    required VoidCallback onCreateNewTrip,
  }) async {
    final trips = controller.trips;
    final activeTrips = trips
        .where((t) => t.lifecycleState != TripLifecycle.completed)
        .toList();
    final pastTrips = trips
        .where((t) => t.lifecycleState == TripLifecycle.completed)
        .toList();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => Material(
        color: V3Palette.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Switch Trip',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: V3Palette.obsidian,
                        ),
                      ),
                    ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: V3Palette.obsidian,
                        side: const BorderSide(color: V3Palette.border),
                        shape: const StadiumBorder(),
                      ),
                      onPressed: () {
                        Navigator.pop(sheetCtx);
                        openJoinTripV3Sheet(
                          context: context,
                          controller: controller,
                          onJoined: onSelectTrip,
                        );
                      },
                      child: const Text('Join Trip'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: V3Palette.obsidian,
                        shape: const StadiumBorder(),
                      ),
                      onPressed: () {
                        Navigator.pop(sheetCtx);
                        onCreateNewTrip();
                      },
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('New Trip'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (activeTrips.isNotEmpty) ...[
                  const Text(
                    'Active & Upcoming',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: V3Palette.mutedInk,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final t in activeTrips)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Text(t.emoji, style: const TextStyle(fontSize: 22)),
                      title: Text(
                        t.name,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        DateFormatter.formatTripDateRange(t.startedAt, t.completedAt),
                      ),
                      trailing: t.id == currentTripId
                          ? const Icon(Icons.check_circle_rounded, color: V3Palette.oceanTeal)
                          : const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.pop(sheetCtx);
                        onSelectTrip(t.id);
                      },
                    ),
                ],
                if (pastTrips.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'Past Trips',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: V3Palette.mutedInk,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final t in pastTrips)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Text(t.emoji, style: const TextStyle(fontSize: 22)),
                      title: Text(
                        t.name,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        DateFormatter.formatTripDateRange(t.startedAt, t.completedAt),
                      ),
                      trailing: t.id == currentTripId
                          ? const Icon(Icons.check_circle_rounded, color: V3Palette.oceanTeal)
                          : const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.pop(sheetCtx);
                        onSelectTrip(t.id);
                      },
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> openJoinTripV3Sheet({
    required BuildContext context,
    required V3SocialController controller,
    required ValueChanged<String> onJoined,
  }) async {
    final codeCtrl = TextEditingController();
    String? errorMsg;
    bool busy = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Material(
          color: V3Palette.card,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              18,
              20,
              MediaQuery.viewInsetsOf(ctx).bottom + 24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Join Shared Trip',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: V3Palette.obsidian,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Enter the 6-character trip invite code shared by your friend.',
                  style: TextStyle(fontSize: 13, color: V3Palette.mutedInk),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  textCapitalization: TextCapitalization.characters,
                  maxLength: 6,
                  decoration: const InputDecoration(
                    labelText: '6-Character Invite Code',
                    hintText: 'e.g. GOA309',
                  ),
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    errorMsg!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: V3Palette.crimsonDebt,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: V3Palette.obsidian,
                    minimumSize: const Size.fromHeight(48),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: busy
                      ? null
                      : () async {
                          final code = codeCtrl.text.trim().toUpperCase();
                          if (code.length < 4) {
                            setSheetState(
                              () => errorMsg = 'Enter a valid 6-character code.',
                            );
                            return;
                          }
                          setSheetState(() {
                            busy = true;
                            errorMsg = null;
                          });
                          final joined = await controller.joinTripByInviteCode(code);
                          if (!ctx.mounted) return;
                          if (joined == null) {
                            setSheetState(() {
                              busy = false;
                              errorMsg = 'No trip found for code $code.';
                            });
                            return;
                          }
                          Navigator.pop(ctx);
                          onJoined(joined.id);
                        },
                  child: Text(busy ? 'Joining...' : 'Join Trip'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroTripCard extends StatelessWidget {
  final Trip trip;
  final int totalSpentPaise;
  final int netPaise;
  final VoidCallback onTap;

  const _HeroTripCard({
    required this.trip,
    required this.totalSpentPaise,
    required this.netPaise,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF000000), Color(0xFF111827)],
            ),
            borderRadius: BorderRadius.circular(20),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1E0F172A),
                blurRadius: 18,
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
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            letterSpacing: -0.3,
                          ),
                        ),
                        Text(
                          DateFormatter.formatTripDateRange(
                            trip.startedAt,
                            trip.completedAt,
                          ),
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFFCBD5E1),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: Colors.white70,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x26FFFFFF),
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: Text(
                      '${trip.members.length} travelers • ${CurrencyFormatter.formatPaise(totalSpentPaise, currencyCode: trip.currencyCode)}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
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
                      color: netPaise >= 0
                          ? V3Palette.oceanTeal
                          : V3Palette.crimsonDebt,
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: Text(
                      netPaise == 0
                          ? 'Settled'
                          : '${netPaise > 0 ? '+' : '-'}${CurrencyFormatter.formatPaise(netPaise.abs(), currencyCode: trip.currencyCode)}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> openJoinTripV3Sheet({
    required BuildContext context,
    required V3SocialController controller,
    required ValueChanged<String> onJoined,
  }) async {
    final codeCtrl = TextEditingController();
    String? errorMsg;
    bool busy = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Material(
          color: V3Palette.card,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              18,
              20,
              MediaQuery.viewInsetsOf(ctx).bottom + 24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Join Shared Trip',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: V3Palette.obsidian,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Enter the 6-character trip invite code shared by your friend.',
                  style: TextStyle(fontSize: 13, color: V3Palette.mutedInk),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  textCapitalization: TextCapitalization.characters,
                  maxLength: 6,
                  decoration: const InputDecoration(
                    labelText: '6-Character Invite Code',
                    hintText: 'e.g. GOA309',
                  ),
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    errorMsg!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: V3Palette.crimsonDebt,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: V3Palette.obsidian,
                    minimumSize: const Size.fromHeight(48),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: busy
                      ? null
                      : () async {
                          final code = codeCtrl.text.trim().toUpperCase();
                          if (code.length < 4) {
                            setSheetState(
                              () => errorMsg = 'Enter a valid 6-character code.',
                            );
                            return;
                          }
                          setSheetState(() {
                            busy = true;
                            errorMsg = null;
                          });
                          final joined = await controller.joinTripByInviteCode(code);
                          if (!ctx.mounted) return;
                          if (joined == null) {
                            setSheetState(() {
                              busy = false;
                              errorMsg = 'No trip found for code $code.';
                            });
                            return;
                          }
                          Navigator.pop(ctx);
                          onJoined(joined.id);
                        },
                  child: Text(busy ? 'Joining...' : 'Join Trip'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PastTripCard extends StatelessWidget {
  final Trip trip;
  final int totalSpentPaise;
  final VoidCallback onTap;

  const _PastTripCard({
    required this.trip,
    required this.totalSpentPaise,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: V3Palette.card,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: V3Palette.border),
          ),
          child: Row(
            children: [
              Text(trip.emoji, style: const TextStyle(fontSize: 22)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      trip.name,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: V3Palette.obsidian,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${DateFormatter.formatTripDateRange(trip.startedAt, trip.completedAt)} • ${trip.members.length} mates',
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
                  totalSpentPaise,
                  currencyCode: trip.currencyCode,
                ),
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: V3Palette.slateInk,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> openJoinTripV3Sheet({
    required BuildContext context,
    required V3SocialController controller,
    required ValueChanged<String> onJoined,
  }) async {
    final codeCtrl = TextEditingController();
    String? errorMsg;
    bool busy = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Material(
          color: V3Palette.card,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              18,
              20,
              MediaQuery.viewInsetsOf(ctx).bottom + 24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Join Shared Trip',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: V3Palette.obsidian,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Enter the 6-character trip invite code shared by your friend.',
                  style: TextStyle(fontSize: 13, color: V3Palette.mutedInk),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  textCapitalization: TextCapitalization.characters,
                  maxLength: 6,
                  decoration: const InputDecoration(
                    labelText: '6-Character Invite Code',
                    hintText: 'e.g. GOA309',
                  ),
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    errorMsg!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: V3Palette.crimsonDebt,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: V3Palette.obsidian,
                    minimumSize: const Size.fromHeight(48),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: busy
                      ? null
                      : () async {
                          final code = codeCtrl.text.trim().toUpperCase();
                          if (code.length < 4) {
                            setSheetState(
                              () => errorMsg = 'Enter a valid 6-character code.',
                            );
                            return;
                          }
                          setSheetState(() {
                            busy = true;
                            errorMsg = null;
                          });
                          final joined = await controller.joinTripByInviteCode(code);
                          if (!ctx.mounted) return;
                          if (joined == null) {
                            setSheetState(() {
                              busy = false;
                              errorMsg = 'No trip found for code $code.';
                            });
                            return;
                          }
                          Navigator.pop(ctx);
                          onJoined(joined.id);
                        },
                  child: Text(busy ? 'Joining...' : 'Join Trip'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class CreateTripV3Sheet extends StatefulWidget {
  final List<TravelerFriend> existingFriends;
  final void Function(
    String name,
    String destinationTag,
    DateTime startDate,
    DateTime? endDate,
    List<String> friendInputs,
  ) onCreate;

  const CreateTripV3Sheet({
    super.key,
    required this.existingFriends,
    required this.onCreate,
  });

  @override
  State<CreateTripV3Sheet> createState() => _CreateTripV3SheetState();
}

class _CreateTripV3SheetState extends State<CreateTripV3Sheet> {
  final _nameController = TextEditingController();
  final _destController = TextEditingController(text: 'Goa');
  final _friendController = TextEditingController();
  DateTime _startDate = DateTime.now();
  DateTime? _endDate = DateTime.now().add(const Duration(days: 3));
  final List<String> _addedFriends = [];

  static const _quickDestinations = ['Goa', 'Manali', 'Spiti Valley', 'Jaipur'];

  @override
  void dispose() {
    _nameController.dispose();
    _destController.dispose();
    _friendController.dispose();
    super.dispose();
  }

  void _addFriendToken() {
    final token = _friendController.text.trim();
    if (token.isEmpty) return;
    if (!_addedFriends.contains(token)) {
      setState(() => _addedFriends.add(token));
    }
    _friendController.clear();
  }

  Future<void> _pickDate({required bool isStart}) async {
    final initial = isStart ? _startDate : (_endDate ?? _startDate);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
    );
    if (!mounted || picked == null) return;
    setState(() {
      if (isStart) {
        _startDate = picked;
        if (_endDate != null && _endDate!.isBefore(picked)) {
          _endDate = picked.add(const Duration(days: 2));
        }
      } else {
        _endDate = picked;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: V3Palette.card,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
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
              'Create New Trip',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: V3Palette.obsidian,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Trip Name',
                hintText: 'e.g. Manali Snow Loop',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _destController,
              decoration: const InputDecoration(
                labelText: 'Destination Tag',
                hintText: 'e.g. Goa, Manali, Spiti Valley',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                for (final dest in _quickDestinations)
                  ChoiceChip(
                    label: Text(dest),
                    selected: _destController.text.trim().toLowerCase() ==
                        dest.toLowerCase(),
                    onSelected: (_) => setState(() => _destController.text = dest),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickDate(isStart: true),
                    icon: const Icon(Icons.calendar_today_outlined, size: 15),
                    label: Text(
                      'Start: ${_startDate.day}/${_startDate.month}',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickDate(isStart: false),
                    icon: const Icon(Icons.event_outlined, size: 15),
                    label: Text(
                      _endDate != null
                          ? 'End: ${_endDate!.day}/${_endDate!.month}'
                          : 'Set End Date',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _friendController,
                    onSubmitted: (_) => _addFriendToken(),
                    decoration: const InputDecoration(
                      labelText: 'Add Friend (Kith ID or Name)',
                      hintText: 'e.g. KITH-RAHUL-04 or Kabir',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: V3Palette.surfaceSubtle,
                    foregroundColor: V3Palette.obsidian,
                  ),
                  onPressed: _addFriendToken,
                  child: const Text('Add'),
                ),
              ],
            ),
            if (widget.existingFriends.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final f in widget.existingFriends)
                    ActionChip(
                      label: Text('+ ${f.displayName.split(' ').first}'),
                      onPressed: () {
                        if (!_addedFriends.contains(f.kithId)) {
                          setState(() => _addedFriends.add(f.kithId));
                        }
                      },
                    ),
                ],
              ),
            ],
            if (_addedFriends.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final token in _addedFriends)
                    InputChip(
                      label: Text(token),
                      onDeleted: () => setState(() => _addedFriends.remove(token)),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: V3Palette.obsidian,
                minimumSize: const Size.fromHeight(48),
                shape: const StadiumBorder(),
              ),
              onPressed: () {
                final name = _nameController.text.trim();
                final dest = _destController.text.trim();
                if (name.isEmpty) return;
                FocusScope.of(context).unfocus();
                widget.onCreate(
                  name,
                  dest.isEmpty ? 'Goa' : dest,
                  _startDate,
                  _endDate,
                  _addedFriends,
                );
              },
              child: const Text('Create Trip'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> openJoinTripV3Sheet({
    required BuildContext context,
    required V3SocialController controller,
    required ValueChanged<String> onJoined,
  }) async {
    final codeCtrl = TextEditingController();
    String? errorMsg;
    bool busy = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Material(
          color: V3Palette.card,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              18,
              20,
              MediaQuery.viewInsetsOf(ctx).bottom + 24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Join Shared Trip',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: V3Palette.obsidian,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Enter the 6-character trip invite code shared by your friend.',
                  style: TextStyle(fontSize: 13, color: V3Palette.mutedInk),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  textCapitalization: TextCapitalization.characters,
                  maxLength: 6,
                  decoration: const InputDecoration(
                    labelText: '6-Character Invite Code',
                    hintText: 'e.g. GOA309',
                  ),
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    errorMsg!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: V3Palette.crimsonDebt,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: V3Palette.obsidian,
                    minimumSize: const Size.fromHeight(48),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: busy
                      ? null
                      : () async {
                          final code = codeCtrl.text.trim().toUpperCase();
                          if (code.length < 4) {
                            setSheetState(
                              () => errorMsg = 'Enter a valid 6-character code.',
                            );
                            return;
                          }
                          setSheetState(() {
                            busy = true;
                            errorMsg = null;
                          });
                          final joined = await controller.joinTripByInviteCode(code);
                          if (!ctx.mounted) return;
                          if (joined == null) {
                            setSheetState(() {
                              busy = false;
                              errorMsg = 'No trip found for code $code.';
                            });
                            return;
                          }
                          Navigator.pop(ctx);
                          onJoined(joined.id);
                        },
                  child: Text(busy ? 'Joining...' : 'Join Trip'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
