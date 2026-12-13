import 'dart:math' as math;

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
///
/// If the current user is the trip creator, blocks leaving and opens
/// [CreatorCannotLeaveSheet] with the animated host cartoon instead.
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

  static bool isTripCreator(Trip trip, String currentUserId) {
    if (currentUserId.isEmpty) return false;
    if (trip.creatorId == currentUserId) return true;
    return trip.members.any(
      (m) => !m.isMerged && m.userId == currentUserId && m.isCreator,
    );
  }

  static Future<bool?> show(
    BuildContext context, {
    required Trip trip,
    required String currentUserId,
    VoidCallback? onLeftTrip,
  }) {
    if (isTripCreator(trip, currentUserId)) {
      HapticHelper.medium();
      return CreatorCannotLeaveSheet.show(context).then((_) => false);
    }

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

    final navigator = Navigator.of(context);
    if (LeaveTripSheet.isTripCreator(widget.trip, widget.currentUserId)) {
      if (!mounted) return;
      navigator.pop(false);
      await CreatorCannotLeaveSheet.show(navigator.context);
      return;
    }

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
      navigator.pop(true);

      if (widget.onLeftTrip != null) {
        widget.onLeftTrip!();
        return;
      }

      if (goRouter != null) {
        AppRouter.goSafely('/home', routerOverride: goRouter);
      } else {
        if (navigator.canPop()) {
          navigator.popUntil((route) => route.isFirst);
        }
        AppRouter.goSafely('/home');
      }
    } on CreatorCannotLeaveException {
      if (!mounted) return;
      navigator.pop(false);
      await CreatorCannotLeaveSheet.show(navigator.context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLeaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e
                .toString()
                .replaceFirst('Bad state: ', '')
                .replaceFirst('Exception: ', '')
                .trim(),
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
              onPressed:
                  _isLeaving ? null : () => Navigator.of(context).pop(false),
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

/// Tactile bottom sheet blocking the trip creator from leaving, featuring
/// [CreatorCannotLeaveCartoonPainter] with a 60fps gentle head-shake motion.
class CreatorCannotLeaveSheet extends StatefulWidget {
  const CreatorCannotLeaveSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const CreatorCannotLeaveSheet(),
    );
  }

  @override
  State<CreatorCannotLeaveSheet> createState() =>
      _CreatorCannotLeaveSheetState();
}

class _CreatorCannotLeaveSheetState extends State<CreatorCannotLeaveSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const slateInk = Color(0xFF0F172A);
    const bodySlate = Color(0xFF475569);
    const oceanTeal = Color(0xFF0D9488);
    const hairlineBorder = Color(0xFFE2E8F0);

    return Container(
      key: const ValueKey('creator_cannot_leave_sheet'),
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
          const SizedBox(height: 18),
          AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              return SizedBox(
                width: 148,
                height: 148,
                child: CustomPaint(
                  key: const ValueKey('creator_cannot_leave_cartoon'),
                  painter: CreatorCannotLeaveCartoonPainter(
                    progress: _controller.value,
                    isDark: isDark,
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          Text(
            "Uff! You can't leave as you are the creator",
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              height: 1.25,
              color: isDark ? AppColors.darkTextPrimary : slateInk,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'You created this trip and manage its squad & settlements. You can complete the trip once everyone is settled, or stay on board!',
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
              key: const ValueKey('creator_cannot_leave_cta'),
              onPressed: () {
                HapticHelper.light();
                Navigator.of(context).pop();
              },
              style: FilledButton.styleFrom(
                backgroundColor: oceanTeal,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(vertical: 15),
              ),
              child: const Text(
                'Got it, Captain',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 60fps custom-painted cute traveler host wearing a golden/amber crown with a
/// playful "Uff!" hand-on-forehead expression and gentle head-shake motion.
class CreatorCannotLeaveCartoonPainter extends CustomPainter {
  final double progress;
  final bool isDark;

  const CreatorCannotLeaveCartoonPainter({
    required this.progress,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2 + 8;

    // Gentle spring-like head shake + subtle bob
    final wave = math.sin(progress * math.pi * 2);
    final shakeAngle = math.sin(progress * math.pi * 4) * 0.085;
    final bobY = wave * 2.5;

    // Pearl/amber backdrop halo
    final haloPaint = Paint()
      ..color = const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.14 : 0.12);
    canvas.drawCircle(Offset(cx, cy), size.width * 0.42, haloPaint);

    final ringPaint = Paint()
      ..color = const Color(0xFF0D9488).withValues(alpha: 0.18)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawCircle(Offset(cx, cy), size.width * 0.42, ringPaint);

    // Traveler shoulders / Ocean Teal jacket
    final bodyPaint = Paint()..color = const Color(0xFF0D9488);
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(cx, cy + 44 + bobY * 0.5),
        width: 72,
        height: 42,
      ),
      const Radius.circular(22),
    );
    canvas.drawRRect(bodyRect, bodyPaint);

    // Tiny golden captain badge on jacket
    final badgePaint = Paint()..color = const Color(0xFFF59E0B);
    canvas.drawCircle(Offset(cx + 17, cy + 37 + bobY * 0.5), 6, badgePaint);

    // Animated head group
    canvas.save();
    canvas.translate(cx, cy + 4 + bobY);
    canvas.rotate(shakeAngle);

    // Head circle
    final skinPaint = Paint()..color = const Color(0xFFFDE68A);
    canvas.drawCircle(Offset.zero, 28, skinPaint);

    final headOutline = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;
    canvas.drawCircle(Offset.zero, 28, headOutline);

    // Hair tuft
    final hairPaint = Paint()..color = const Color(0xFF0F172A);
    final hairPath = Path()
      ..moveTo(-26, -8)
      ..quadraticBezierTo(-18, -32, 0, -29)
      ..quadraticBezierTo(18, -32, 26, -8)
      ..quadraticBezierTo(10, -18, -26, -8)
      ..close();
    canvas.drawPath(hairPath, hairPaint);

    // Tiny golden/amber host crown tilted slightly on top
    final crownPath = Path()
      ..moveTo(-14, -27)
      ..lineTo(-17, -42)
      ..lineTo(-6, -34)
      ..lineTo(0, -45)
      ..lineTo(6, -34)
      ..lineTo(17, -42)
      ..lineTo(14, -27)
      ..close();
    final crownPaint = Paint()..color = const Color(0xFFF59E0B);
    canvas.drawPath(crownPath, crownPaint);
    canvas.drawPath(
      crownPath,
      Paint()
        ..color = const Color(0xFF0F172A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeJoin = StrokeJoin.round,
    );

    // Playful "Uff!" squeezed/tilted eyes + small wavy mouth
    final featurePaint = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;

    // Left "> " eye
    canvas.drawLine(const Offset(-13, -3), const Offset(-7, 0), featurePaint);
    canvas.drawLine(const Offset(-7, 0), const Offset(-13, 3), featurePaint);
    // Right "< " eye
    canvas.drawLine(const Offset(13, -3), const Offset(7, 0), featurePaint);
    canvas.drawLine(const Offset(7, 0), const Offset(13, 3), featurePaint);

    // Playful "o" / wavy sigh mouth
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(0, 12), width: 9, height: 7),
      featurePaint,
    );

    // Hand-on-forehead ("Uff!")
    final handPaint = Paint()..color = const Color(0xFFFDE68A);
    final handRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: const Offset(15, -14), width: 18, height: 11),
      const Radius.circular(6),
    );
    canvas.drawRRect(handRect, handPaint);
    canvas.drawRRect(
      handRect,
      Paint()
        ..color = const Color(0xFF0F172A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );

    // Tiny sweat / "Uff!" puff drop
    final puffPaint = Paint()..color = const Color(0xFF0D9488);
    canvas.drawCircle(const Offset(-33, -16), 3.2, puffPaint);
    canvas.drawCircle(const Offset(-39, -22), 2.0, puffPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CreatorCannotLeaveCartoonPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.isDark != isDark;
  }
}
