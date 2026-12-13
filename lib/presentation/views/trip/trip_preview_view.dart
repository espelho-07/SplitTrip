import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../core/widgets/shimmer_skeleton.dart';
import '../../../core/widgets/surface_card.dart';
import '../../../core/widgets/tactile_pressable.dart';
import '../../../domain/models/trip_preview.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../viewmodels/home_viewmodel.dart';
import '../../viewmodels/join_trip_viewmodel.dart';
import '../../widgets/progress/progress.dart';

class TripPreviewView extends StatefulWidget {
  final String? code;

  const TripPreviewView({super.key, this.code});

  @override
  State<TripPreviewView> createState() => _TripPreviewViewState();
}

class _TripPreviewViewState extends State<TripPreviewView> {
  TripPreview? _preview;
  bool _isLoading = true;
  String? _error;
  TextEditingController? _quickRecoverKeyController;

  @override
  void dispose() {
    _quickRecoverKeyController?.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fetchPreview();
    });
  }

  Future<void> _fetchPreview() async {
    final code = widget.code?.trim().toUpperCase().replaceAll(RegExp(r'[\s\-]'), '') ?? '';
    if (code.isEmpty) {
      setState(() {
        _isLoading = false;
        _error = 'No invite code provided';
      });
      return;
    }

    try {
      final authVm = context.read<AuthViewModel?>();
      if (authVm != null && authVm.currentUser == null) {
        await authVm.ensureValidSession();
      }
    } catch (_) {}

    if (!mounted) return;
    final joinVm = context.read<JoinTripViewModel>();
    final preview = await joinVm.fetchPreview(code);
    if (mounted) {
      setState(() {
        _preview = preview;
        _isLoading = false;
        if (preview == null) {
          _error = joinVm.errorMessage ?? 'No trip found for this invite code';
        }
      });
    }
  }

  Future<void> _executeJoin({
    String? claimMemberId,
    String? claimToken,
    bool joinAsNewMember = false,
  }) async {
    if (_preview == null) return;
    final authVm = context.read<AuthViewModel>();
    final joinVm = context.read<JoinTripViewModel>();
    final l10n = context.l10n;

    var user = authVm.currentUser;
    if (user == null) {
      user = await authVm.ensureValidSession();
      if (!mounted) return;
      if (user == null) {
        await _showQuickRecoverSessionSheet(
          claimMemberId: claimMemberId,
          claimToken: claimToken,
        );
        return;
      }
    }

    final stageNotifier = ValueNotifier<int>(0);
    final stages = [
      ProgressStage(label: l10n.joinStageValidating, description: 'Code: ${_preview!.inviteCode}'),
      ProgressStage(label: l10n.joinStageJoining, description: user.displayName),
      ProgressStage(label: l10n.joinStageSyncing, description: l10n.tripsBalances),
    ];

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dCtx) => ValueListenableBuilder<int>(
        valueListenable: stageNotifier,
        builder: (ctx, activeStage, _) {
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          return Dialog(
            backgroundColor: isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard,
            shape: const RoundedRectangleBorder(borderRadius: AppRadius.lgBorder),
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: KithStageProgress(
                title: l10n.tripsJoin,
                stages: stages,
                currentStageIndex: activeStage,
              ),
            ),
          );
        },
      ),
    );

    Future.delayed(const Duration(milliseconds: 250), () {
      if (mounted) stageNotifier.value = 1;
    });
    Future.delayed(const Duration(milliseconds: 550), () {
      if (mounted) stageNotifier.value = 2;
    });

    final trip = await joinVm.joinTrip(
      user,
      _preview!.inviteCode,
      claimMemberId,
      claimToken,
      joinAsNewMember || (claimMemberId == null || claimMemberId.isEmpty),
    );
    if (mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      if (trip != null) {
        final activeUser = authVm.currentUser ?? user;
        HapticHelper.success();
        context.read<HomeViewModel>().loadTrips(activeUser.id);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.joinSuccessToast),
            backgroundColor: AppColors.emeraldPrimary,
            behavior: SnackBarBehavior.floating,
          ),
        );
        context.go('/trip/${trip.id}');
      } else if (joinVm.requiresReauth) {
        await _showQuickRecoverSessionSheet(
          claimMemberId: claimMemberId,
          claimToken: claimToken,
        );
      } else {
        HapticHelper.error();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(joinVm.errorMessage ?? 'Could not join trip'),
            backgroundColor: AppColors.negativeRedDark,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _showQuickRecoverSessionSheet({
    String? claimMemberId,
    String? claimToken,
  }) async {
    final authVm = context.read<AuthViewModel>();
    _quickRecoverKeyController?.dispose();
    final keyController = TextEditingController();
    _quickRecoverKeyController = keyController;
    String? localError;
    bool isSubmitting = false;

    final recovered = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          final bg = isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard;
          final textPrimary = isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
          final textSecondary = isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;

          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                  Text(
                    'Quick Sign-In / Recover Kith ID',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Enter your Kith Recovery Key (KITH-XXXX-XXXX) to restore your session and finish joining.',
                    style: TextStyle(fontSize: 13, color: textSecondary),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    key: const Key('quick_recover_key_field'),
                    controller: keyController,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      hintText: 'KITH-XXXX-XXXX',
                      errorText: localError,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  ElevatedButton(
                    key: const Key('quick_recover_submit_button'),
                    onPressed: isSubmitting
                        ? null
                        : () async {
                            final rawKey = keyController.text.trim();
                            if (rawKey.isEmpty) {
                              setSheetState(() {
                                localError = 'Please enter your recovery key.';
                              });
                              return;
                            }
                            setSheetState(() {
                              isSubmitting = true;
                              localError = null;
                            });
                            final user = await authVm.recoverSession(rawKey);
                            if (!ctx.mounted) return;
                            if (user != null) {
                              Navigator.of(ctx).pop(true);
                            } else {
                              setSheetState(() {
                                isSubmitting = false;
                                localError = authVm.errorMessage ?? 'Could not recover session.';
                              });
                            }
                          },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.emeraldPrimary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(isSubmitting ? 'Restoring...' : 'Recover & Join Trip'),
                  ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

    if (recovered == true && mounted) {
      await _executeJoin(
        claimMemberId: claimMemberId,
        claimToken: claimToken,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = context.l10n;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.canvasBackground,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leadingWidth: 56,
        leading: KithCircularBackButton(
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          l10n.joinPreviewTitle,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
        ),
      ),
      body: _isLoading
          ? const TripDetailSkeleton()
          : _error != null
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
                      decoration: BoxDecoration(
                        color: isDark ? AppColors.darkSurfaceCard : const Color(0xFFFFFFFF),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : const Color(0xFFE2E8F0),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 150,
                            height: 130,
                            child: CustomPaint(
                              key: const ValueKey('trip_preview_error_cartoon'),
                              painter: _TripNotFoundTravelerPainter(isDark: isDark),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.white : const Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Double-check the 6-character code with your trip host, or ask them to sync their trip first',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.45,
                              color: isDark ? Colors.white70 : const Color(0xFF475569),
                            ),
                          ),
                          const SizedBox(height: 22),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                              onPressed: () => context.pop(),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF0D9488),
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(vertical: 14),
                                shape: const StadiumBorder(),
                              ),
                              child: const Text(
                                'Go Back',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 12.0),
                  children: [
                    // Hero Trip Preview Card with Gradient
                    Container(
                      padding: const EdgeInsets.all(22.0),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF0F766E), Color(0xFF042F2E)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(22),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF0F766E).withValues(alpha: 0.3),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 64,
                            height: 64,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.2),
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              _preview!.emoji,
                              style: const TextStyle(fontSize: 32),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _preview!.name,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.4,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${l10n.joinPreviewHost} ${_preview!.creatorName}',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.85),
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),

                    // Info Breakdown Grid
                    SurfaceCard(
                      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 18),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _buildInfoItem(
                            icon: Icons.people_alt_rounded,
                            label: l10n.joinPreviewMembers,
                            value: '${_preview!.memberCount}',
                            isDark: isDark,
                          ),
                          Container(
                            height: 32,
                            width: 1,
                            color: isDark ? AppColors.darkBorderSubtle : AppColors.lightBorderSubtle,
                          ),
                          _buildInfoItem(
                            icon: Icons.payments_rounded,
                            label: l10n.joinPreviewCurrency,
                            value: _preview!.currencyCode,
                            isDark: isDark,
                          ),
                          Container(
                            height: 32,
                            width: 1,
                            color: isDark ? AppColors.darkBorderSubtle : AppColors.lightBorderSubtle,
                          ),
                          _buildInfoItem(
                            icon: Icons.vpn_key_rounded,
                            label: 'Code',
                            value: _preview!.inviteCode,
                            isDark: isDark,
                          ),
                        ],
                      ),
                    ),

                    if (_preview!.unclaimedMembers.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF132322) : const Color(0xFFE6F4F1),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: AppColors.emeraldLight.withValues(alpha: 0.3),
                            width: 1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.person_pin_rounded, size: 16, color: AppColors.emeraldLight),
                                const SizedBox(width: 6),
                                Text(
                                  'Claim Your Spot'.toUpperCase(),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.8,
                                    color: AppColors.emeraldLight,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Were you added manually? Claim your spot below to keep your expenses and balance history intact.',
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                              ),
                            ),
                            const SizedBox(height: 12),
                            ...() {
                              final currentName = context
                                      .read<AuthViewModel?>()
                                      ?.currentUser
                                      ?.displayName
                                      .trim()
                                      .toLowerCase() ??
                                  '';
                              bool matchesUser(dynamic m) {
                                if (currentName.isEmpty) return false;
                                final n = (m.displayName as String).trim().toLowerCase();
                                return n.isNotEmpty && n == currentName;
                              }

                              final ordered = List.of(_preview!.unclaimedMembers)
                                ..sort((a, b) =>
                                    (matchesUser(b) ? 1 : 0).compareTo(matchesUser(a) ? 1 : 0));

                              return ordered.map((member) {
                                final isMatch = matchesUser(member);
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8.0),
                                  child: InkWell(
                                    onTap: () {
                                      HapticHelper.medium();
                                      _executeJoin(
                                        claimMemberId: member.id,
                                        claimToken: member.claimToken,
                                      );
                                    },
                                    borderRadius: BorderRadius.circular(12),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                      decoration: BoxDecoration(
                                        color: isMatch
                                            ? (isDark ? const Color(0xFF14302C) : const Color(0xFFD1FAE5))
                                            : (isDark ? const Color(0xFF1B2B28) : Colors.white),
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: isMatch
                                              ? AppColors.emeraldPrimary
                                              : AppColors.emeraldLight.withValues(alpha: 0.4),
                                          width: isMatch ? 1.5 : 1,
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          CircleAvatar(
                                            radius: 15,
                                            backgroundColor: isMatch
                                                ? AppColors.emeraldPrimary.withValues(alpha: 0.25)
                                                : AppColors.emeraldLight.withValues(alpha: 0.2),
                                            child: Text(
                                              member.displayName.isNotEmpty ? member.displayName[0].toUpperCase() : '?',
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700,
                                                color: isMatch ? AppColors.emeraldPrimary : AppColors.emeraldLight,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              isMatch
                                                  ? 'Claim your spot: Join as ${member.displayName}'
                                                  : 'Join as ${member.displayName}',
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w700,
                                                color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                                              ),
                                            ),
                                          ),
                                          Icon(
                                            isMatch ? Icons.verified_user_rounded : Icons.arrow_forward_ios_rounded,
                                            size: isMatch ? 16 : 13,
                                            color: isMatch ? AppColors.emeraldPrimary : AppColors.emeraldLight,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              });
                            }(),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 28),

                    // Join Action CTA Button
                    GestureDetector(
                      onTap: () {
                        HapticHelper.medium();
                        _executeJoin(joinAsNewMember: true);
                      },
                      child: Container(
                        height: 52,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF14B8A6), Color(0xFF0F766E)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.emeraldLight.withValues(alpha: 0.35),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        alignment: Alignment.center,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.check_circle_outline_rounded, size: 20, color: Colors.white),
                            const SizedBox(width: 8),
                            Text(
                              _preview!.unclaimedMembers.isNotEmpty
                                  ? 'Join as New Member'
                                  : l10n.joinPreviewConfirm,
                              style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }

  Widget _buildInfoItem({
    required IconData icon,
    required String label,
    required String value,
    required bool isDark,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 20, color: AppColors.emeraldLight),
        const SizedBox(height: 4),
        Text(
          value,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
          ),
        ),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
          ),
        ),
      ],
    );
  }
}

class _TripNotFoundTravelerPainter extends CustomPainter {
  final bool isDark;

  const _TripNotFoundTravelerPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final groundY = size.height - 10;
    final outlineColor = isDark ? const Color(0xFFE2E8F0) : const Color(0xFF0F172A);

    // Ground shadow
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, groundY), width: 96, height: 12),
      Paint()..color = const Color(0xFF0F172A).withValues(alpha: 0.08),
    );

    // Traveler body (Ocean Teal coat)
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(cx - 8, groundY - 40), width: 40, height: 46),
        const Radius.circular(14),
      ),
      Paint()..color = const Color(0xFF0D9488),
    );

    // Head
    final headCenter = Offset(cx - 8, groundY - 78);
    canvas.drawCircle(headCenter, 19, Paint()..color = const Color(0xFFFDE68A));
    canvas.drawCircle(
      headCenter,
      19,
      Paint()
        ..color = outlineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    // Curious eyes
    final eyePaint = Paint()..color = outlineColor;
    canvas.drawCircle(Offset(headCenter.dx - 6, headCenter.dy - 2), 2.4, eyePaint);
    canvas.drawCircle(Offset(headCenter.dx + 6, headCenter.dy - 2), 2.4, eyePaint);

    // Small '?' bubble
    final bubbleRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(cx + 18, 12, 34, 28),
      const Radius.circular(12),
    );
    canvas.drawRRect(bubbleRect, Paint()..color = const Color(0xFFFFFFFF));
    canvas.drawRRect(
      bubbleRect,
      Paint()
        ..color = const Color(0xFFD97706)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    final tp = TextPainter(
      text: const TextSpan(
        text: '?',
        style: TextStyle(
          color: Color(0xFFD97706),
          fontSize: 16,
          fontWeight: FontWeight.w800,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(bubbleRect.center.dx - tp.width / 2, bubbleRect.center.dy - tp.height / 2),
    );

    // Folded map in hand
    final mapRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(cx + 10, groundY - 52, 28, 34),
      const Radius.circular(6),
    );
    canvas.drawRRect(mapRect, Paint()..color = const Color(0xFFFEF3C7));
    canvas.drawRRect(
      mapRect,
      Paint()
        ..color = outlineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
  }

  @override
  bool shouldRepaint(covariant _TripNotFoundTravelerPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}
