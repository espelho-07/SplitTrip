import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../data/repositories/trip_repository.dart';
import '../../../domain/models/trip.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../viewmodels/home_viewmodel.dart';

/// Creator-only Deleted Trips bin tucked under Profile / Past Trips.
/// Uses clean Kith Relic palette (#F8FAFC, #FFFFFF, #0F172A, #0D9488, #16A34A, #DC2626).
class DeletedTripsView extends StatefulWidget {
  const DeletedTripsView({super.key});

  @override
  State<DeletedTripsView> createState() => _DeletedTripsViewState();
}

class _DeletedTripsViewState extends State<DeletedTripsView> {
  List<Trip> _deletedTrips = [];
  bool _isLoading = true;
  String? _busyTripId;

  @override
  void initState() {
    super.initState();
    _loadDeletedTrips();
  }

  Future<void> _loadDeletedTrips() async {
    setState(() => _isLoading = true);
    try {
      final repo = context.read<TripRepository>();
      final trips = await repo.getDeletedTrips();
      if (mounted) {
        setState(() {
          _deletedTrips = trips;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _handleReopen(Trip trip) async {
    if (_busyTripId != null) return;
    setState(() => _busyTripId = trip.id);
    HapticHelper.success();
    try {
      final repo = context.read<TripRepository>();
      final homeVm = Provider.of<HomeViewModel?>(context, listen: false);
      final authVm = Provider.of<AuthViewModel?>(context, listen: false);

      await repo.reopenTrip(trip.id);
      if (homeVm != null && authVm?.currentUser != null) {
        await homeVm.refresh(authVm!.currentUser!.id);
      }
      if (mounted) {
        setState(() {
          _deletedTrips.removeWhere((t) => t.id == trip.id);
          _busyTripId = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('"${trip.name}" reopened and restored to active trips ✓'),
            backgroundColor: const Color(0xFF16A34A),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busyTripId = null);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not reopen trip: ${e.toString().replaceAll('Exception: ', '')}'),
            backgroundColor: const Color(0xFFDC2626),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _handleDeleteForever(Trip trip) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFFFFFFFF),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Delete Forever?',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: Color(0xFF0F172A),
          ),
        ),
        content: Text(
          'This will permanently erase "${trip.name}", all its expenses, and settlements. This action cannot be undone.',
          style: const TextStyle(color: Color(0xFF475569), height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: Color(0xFF475569))),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: const StadiumBorder(),
            ),
            child: const Text('Delete Forever'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busyTripId = trip.id);
    HapticHelper.heavy();
    try {
      final repo = context.read<TripRepository>();
      await repo.deleteTripForever(trip.id);
      if (mounted) {
        setState(() {
          _deletedTrips.removeWhere((t) => t.id == trip.id);
          _busyTripId = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('"${trip.name}" permanently deleted'),
            backgroundColor: const Color(0xFF0F172A),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busyTripId = null);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not delete trip: ${e.toString().replaceAll('Exception: ', '')}'),
            backgroundColor: const Color(0xFFDC2626),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFFFFF),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF0F172A)),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'Deleted Trips',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: Color(0xFF0F172A),
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: const Color(0xFFE2E8F0)),
        ),
      ),
      body: RefreshIndicator(
        color: const Color(0xFF0D9488),
        onRefresh: _loadDeletedTrips,
        child: _isLoading
            ? const Center(
                child: CircularProgressIndicator(color: Color(0xFF0D9488)),
              )
            : _deletedTrips.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 120),
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 32),
                          child: Column(
                            children: [
                              Container(
                                width: 68,
                                height: 68,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0D9488).withValues(alpha: 0.1),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 32,
                                  color: Color(0xFF0D9488),
                                ),
                              ),
                              const SizedBox(height: 16),
                              const Text(
                                'No Deleted Trips',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Trips you delete stay here so you can reopen them anytime or erase them permanently.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: Color(0xFF64748B),
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    physics: const AlwaysScrollableScrollPhysics(),
                    itemCount: _deletedTrips.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (ctx, index) {
                      final trip = _deletedTrips[index];
                      final isBusy = _busyTripId == trip.id;
                      final deletedDate = trip.deletedAt ?? trip.updatedAt;
                      final formattedDate = DateFormat('d MMM yyyy').format(deletedDate);

                      return Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFFFF),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF0F172A).withValues(alpha: 0.04),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    trip.emoji,
                                    style: const TextStyle(fontSize: 22),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        trip.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Deleted $formattedDate • ${trip.members.length} members',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  child: ElevatedButton.icon(
                                    key: Key('reopen_trip_btn_${trip.id}'),
                                    onPressed: isBusy ? null : () => _handleReopen(trip),
                                    icon: const Icon(Icons.lock_open_rounded, size: 17),
                                    label: const Text(
                                      'Reopen Trip',
                                      style: TextStyle(fontWeight: FontWeight.w700),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF0D9488),
                                      foregroundColor: Colors.white,
                                      elevation: 0,
                                      padding: const EdgeInsets.symmetric(vertical: 11),
                                      shape: const StadiumBorder(),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                TextButton.icon(
                                  key: Key('delete_forever_btn_${trip.id}'),
                                  onPressed: isBusy ? null : () => _handleDeleteForever(trip),
                                  icon: const Icon(
                                    Icons.delete_forever_rounded,
                                    size: 18,
                                    color: Color(0xFFDC2626),
                                  ),
                                  label: const Text(
                                    'Delete Forever',
                                    style: TextStyle(
                                      color: Color(0xFFDC2626),
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 11,
                                    ),
                                    shape: const StadiumBorder(),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
      ),
    );
  }
}
