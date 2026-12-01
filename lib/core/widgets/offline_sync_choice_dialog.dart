import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../utils/haptic_feedback_helper.dart';
import '../widgets/tactile_pressable.dart';

/// User selection returned from [OfflineSyncChoiceDialog].
enum OfflineSyncChoice {
  continueWithP2P,
  keepSavedLocally,
}

/// Tactile modal dialog presented when tapping "Sync Now" while no real
/// internet connectivity is reachable.
class OfflineSyncChoiceDialog extends StatelessWidget {
  static const String defaultTitle = 'No Internet Available';
  static const String defaultBody =
      "You're currently offline, so we can't sync to the cloud right now. Would you like to sync directly with nearby trip mates using Peer-to-Peer?";
  static const String continueLabel = 'Continue with Peer-to-Peer';
  static const String keepLocalLabel = 'Keep Saved Locally';

  const OfflineSyncChoiceDialog({super.key});

  /// Displays the offline sync choice modal using Airbnb-grade tactile framing.
  static Future<OfflineSyncChoice> show(BuildContext context) async {
    HapticHelper.medium();
    final choice = await showGeneralDialog<OfflineSyncChoice>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black.withValues(alpha: 0.44),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: OfflineSyncChoiceDialog(),
        ),
      ),
      transitionBuilder: (_, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
    return choice ?? OfflineSyncChoice.keepSavedLocally;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaceColor =
        isDark ? AppColors.darkSurfaceElevated : AppColors.cardSurface;
    final titleColor = isDark ? Colors.white : AppColors.inkPrimary;
    final bodyColor = isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary;
    final borderColor =
        isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;

    return Material(
      color: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Container(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
          decoration: BoxDecoration(
            color: surfaceColor,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: borderColor, width: 1),
            boxShadow: const [
              BoxShadow(
                color: Color(0x24000000),
                blurRadius: 28,
                offset: Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Rounded cloud-off / nearby devices illustration inside soft slate circle
              Center(
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isDark
                        ? AppColors.rauschPrimary.withValues(alpha: 0.16)
                        : AppColors.rauschSoftTint,
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Icon(
                        Icons.cloud_off_rounded,
                        size: 28,
                        color: isDark ? Colors.white : AppColors.inkPrimary,
                      ),
                      Positioned(
                        right: 12,
                        bottom: 12,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: surfaceColor,
                            border: Border.all(
                              color: isDark
                                  ? Colors.white24
                                  : AppColors.borderSubtle,
                            ),
                          ),
                          child: Icon(
                            Icons.devices_rounded,
                            size: 12,
                            color: AppColors.rauschPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                defaultTitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                defaultBody,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.45,
                  fontWeight: FontWeight.w400,
                  color: bodyColor,
                ),
              ),
              const SizedBox(height: 24),
              TactilePressable(
                pressedScale: 0.97,
                semanticsLabel: continueLabel,
                onTap: () {
                  HapticHelper.medium();
                  Navigator.of(context).pop(OfflineSyncChoice.continueWithP2P);
                },
                child: Container(
                  height: 50,
                  decoration: BoxDecoration(
                    color: AppColors.rauschPrimary,
                    borderRadius: BorderRadius.circular(100),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x280F172A),
                        blurRadius: 12,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: const Text(
                    continueLabel,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.1,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () {
                  HapticHelper.light();
                  Navigator.of(context).pop(OfflineSyncChoice.keepSavedLocally);
                },
                style: TextButton.styleFrom(
                  foregroundColor: isDark
                      ? AppColors.darkTextSecondary
                      : AppColors.inkSecondary,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(100),
                  ),
                ),
                child: Text(
                  keepLocalLabel,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.inkSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
