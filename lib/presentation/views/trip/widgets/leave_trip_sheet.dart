import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/haptic_feedback_helper.dart';
import '../../../../data/repositories/trip_repository.dart';
import '../../../../domain/models/trip.dart';
import '../../../router/app_router.dart';
import '../../../viewmodels/home_viewmodel.dart';

/// Confirmation bottom sheet for leaving a trip while preserving all shared
/// expenses and balances by converting the user into a VIRTUAL member.
class LeaveTripSheet extends StatefulWidget {
  final Trip trip;
  final String currentUserId;
  final VoidCallback? onLeftTrip;

  const LeaveTripSheet({
    super.key,
    required this.trip,
    required this.currentUserId,
    this.onLeftTrip,
  });

  static Future<bool?> show(
    BuildContext context, {
    required Trip trip,
    required String currentUserId,
    VoidCallback? onLeftTrip,
  }) {
    HapticHelper.medium();
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => LeaveTripSheet(
        trip: trip,
        currentUserId: currentUserId,
        onLeftTrip: onLeftTrip,
      ),
    );
  }

  @override
  State<LeaveTripSheet> createState() => _LeaveTripSheetState();
}

class _LeaveTripSheetState extends State<LeaveTripSheet> {
  bool _isLeaving = false;

  Future<void> _confirmLeave() async {
    if (_isLeaving) return;
    setState(() => _isLeaving = true);
    HapticHelper.heavy();

    final tripRepo = context.read<TripRepository>();
    final homeVm = Provider.of<HomeViewModel?>(context, listen: false);
    final goRouter = GoRouter.maybeOf(context);

    try {
      await tripRepo.leaveTrip(
        tripId: widget.trip.id,
        currentUserId: widget.currentUserId,
      );
      if (homeVm != null) {
        await homeVm.loadTrips(widget.currentUserId);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);

      if (widget.onLeftTrip != null) {
        widget.onLeftTrip!();
        return;
      }

      if (goRouter != null) {
        goRouter.go('/home');
      } else {
        try {
          AppRouter.router.go('/home');
        } catch (_) {}
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLeaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.toString().replaceFirst('Bad state: ', '').replaceFirst('Exception: ', '').trim(),
          ),
          backgroundColor: const Color(0xFFDC2626),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const slateInk = Color(0xFF0F172A);
    const bodySlate = Color(0xFF475569);
    const crimson = Color(0xFFDC2626);
    const hairlineBorder = Color(0xFFE2E8F0);

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(
        24,
        16,
        24,
        MediaQuery.of(context).padding.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: isDark ? Colors.white24 : hairlineBorder,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 20),
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: crimson.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: const Icon(Icons.logout_rounded, color: crimson, size: 26),
          ),
          const SizedBox(height: 14),
          Text(
            'Leave ${widget.trip.name}?',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: isDark ? AppColors.darkTextPrimary : slateInk,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'You will leave this trip and stop receiving updates, while your past shared expenses and balances remain preserved as a virtual member.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              height: 1.5,
              color: isDark ? AppColors.darkTextSecondary : bodySlate,
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              key: const ValueKey('confirm_leave_trip_btn'),
              onPressed: _isLeaving ? null : _confirmLeave,
              style: FilledButton.styleFrom(
                backgroundColor: crimson,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(vertical: 15),
              ),
              child: _isLeaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text(
                      'Leave Trip',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: _isLeaving ? null : () => Navigator.of(context).pop(false),
              style: OutlinedButton.styleFrom(
                foregroundColor: isDark ? AppColors.darkTextPrimary : slateInk,
                side: BorderSide(
                  color: isDark ? AppColors.darkBorderSubtle : hairlineBorder,
                ),
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: const Text(
                'Stay in Trip',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
