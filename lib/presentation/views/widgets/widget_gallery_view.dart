import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/services/kith_widget_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../core/widgets/kith_brand.dart';
import '../../../core/widgets/surface_card.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../viewmodels/home_viewmodel.dart';

/// Master Interactive Widget Studio for Android Home Screen Widgets.
/// Provides live interactive previews, privacy mode toggles, and 1-tap launcher pinning.
class WidgetGalleryView extends StatefulWidget {
  const WidgetGalleryView({super.key});

  @override
  State<WidgetGalleryView> createState() => _WidgetGalleryViewState();
}

class _WidgetGalleryViewState extends State<WidgetGalleryView> {
  bool _useLiveData = false;

  Future<void> _handlePinWidget(String type, String name) async {
    final widgetService = context.read<KithWidgetService>();
    final l10n = context.l10n;
    HapticHelper.medium();

    final isSupported = await widgetService.isPinningSupported();

    if (!isSupported) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.widgetsLongPressHelp),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    final success = await widgetService.requestPinWidget(type);
    if (mounted) {
      if (success) {
        HapticHelper.success();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${l10n.widgetsPinButton} - $name ✓'),
            backgroundColor: AppColors.emeraldPrimary,
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.widgetsLongPressHelp),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final widgetService = context.watch<KithWidgetService>();
    final authVm = context.watch<AuthViewModel>();
    final homeVm = context.watch<HomeViewModel>();
    final l10n = context.l10n;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      body: Stack(
        children: [
          // Ambient Radial Emerald Aura
          if (isDark)
            Positioned(
              top: -80,
              right: -50,
              child: Container(
                width: 280,
                height: 280,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      AppColors.emeraldLight.withValues(alpha: 0.12),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),

          SafeArea(
            child: Column(
              children: [
                // 1. Master Top Bar
                _buildTopBar(context, isDark, l10n),

                // 2. Main Studio Scroll View
                Expanded(
                  child: ListView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 12.0),
                    children: [
                      // Studio Header & Subtitle
                      Text(
                        l10n.widgetsGalleryHeader,
                        style: AppTypography.titleLarge(isDark: isDark).copyWith(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.6,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        l10n.widgetsGallerySub,
                        style: TextStyle(
                          fontSize: 14,
                          color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                          height: 1.4,
                        ),
                      ),

                      const SizedBox(height: AppSpacing.lg),

                      // Control Strip: Privacy Mode & Data Mode Switcher
                      _buildControlStrip(context, isDark, widgetService, authVm, homeVm, l10n),

                      const SizedBox(height: AppSpacing.xl),

                      // Section Header
                      _buildSectionHeader('TRAVEL HOME SCREEN WIDGETS', isDark),
                      const SizedBox(height: 12),

                      // 1. Active Trip & Balance Card (4×2)
                      _buildWidgetCard(
                        context: context,
                        title: 'Active Trip & Balance Card',
                        badge: 'FLAGSHIP',
                        badgeColor: const Color(0xFF0D9488),
                        sizeLabel: '4 × 2',
                        description:
                            'Live trip balance at a glance with instant + Expense and Payments shortcuts.',
                        previewContent: _buildTripPreview(
                          isDark,
                          widgetService.isPrivacyMode,
                          homeVm,
                        ),
                        onPin: () => _handlePinWidget(
                          'trip',
                          'Active Trip & Balance Card',
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),

                      // 2. Quick Add Expense Tile (2×2)
                      _buildWidgetCard(
                        context: context,
                        title: 'Quick Add Expense Tile',
                        badge: 'FASTEST',
                        badgeColor: const Color(0xFF0D9488),
                        sizeLabel: '2 × 2',
                        description:
                            'Compact 1-tap launcher that opens Add Expense directly for your active trip.',
                        previewContent: _buildQuickAddPreview(
                          isDark,
                          homeVm,
                        ),
                        onPin: () => _handlePinWidget(
                          'quick_add',
                          'Quick Add Expense Tile',
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),

                      // 3. Trip Quick Bar (4×1)
                      _buildWidgetCard(
                        context: context,
                        title: 'Trip Quick Bar',
                        badge: 'COMPACT',
                        badgeColor: const Color(0xFF16A34A),
                        sizeLabel: '4 × 1',
                        description:
                            'Sleek horizontal bar with active trip status, net balance, and 1-tap QR Sync.',
                        previewContent: _buildSnapshotPreview(
                          isDark,
                          widgetService.isPrivacyMode,
                          homeVm,
                        ),
                        onPin: () => _handlePinWidget(
                          'snapshot',
                          'Trip Quick Bar',
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xxl),

                      // Launcher Manual Guide Footnote
                      _buildLauncherGuide(context, isDark, l10n),

                      const SizedBox(height: 40),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, bool isDark, AppLocalizations l10n) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: Row(
        children: [
          GestureDetector(
            onTap: () {
              HapticHelper.light();
              context.pop();
            },
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isDark ? AppColors.darkBorderSubtle : AppColors.lightBorderSubtle,
                  width: 1,
                ),
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.arrow_back_rounded,
                size: 18,
                color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
              ),
            ),
          ),

          const SizedBox(width: 10),

          Expanded(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                KithLogoMark(size: 16, isDark: isDark),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'KITH · WIDGET STUDIO',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 8),

          // Live Data Toggle Pill
          GestureDetector(
            onTap: () {
              HapticHelper.selection();
              setState(() => _useLiveData = !_useLiveData);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: _useLiveData
                    ? AppColors.emeraldPrimary.withValues(alpha: 0.18)
                    : (isDark ? AppColors.darkSurfaceSubtle : AppColors.lightSurfaceSubtle),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: _useLiveData ? AppColors.emeraldLight : (isDark ? AppColors.darkBorderSubtle : AppColors.lightBorderSubtle),
                  width: 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _useLiveData ? AppColors.emeraldLight : Colors.grey,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    _useLiveData ? 'Live' : 'Demo',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: _useLiveData ? AppColors.emeraldLight : (isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControlStrip(
    BuildContext context,
    bool isDark,
    KithWidgetService widgetService,
    AuthViewModel authVm,
    HomeViewModel homeVm,
    AppLocalizations l10n,
  ) {
    return SurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: (widgetService.isPrivacyMode ? AppColors.amberAccent : AppColors.emeraldLight).withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: Icon(
              widgetService.isPrivacyMode ? Icons.visibility_off_rounded : Icons.visibility_rounded,
              color: widgetService.isPrivacyMode ? AppColors.amberAccent : AppColors.emeraldLight,
              size: 20,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.widgetsPrivacyTitle,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                  ),
                ),
                Text(
                  l10n.widgetsPrivacyDesc,
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: widgetService.isPrivacyMode,
            onChanged: (val) async {
              HapticHelper.selection();
              await widgetService.setPrivacyMode(val);
              await widgetService.syncSnapshot(
                currentUser: authVm.currentUser,
                trips: homeVm.trips,
                tripBalances: homeVm.tripBalances,
              );
            },
            activeThumbColor: AppColors.emeraldLight,
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title, bool isDark) {
    return Row(
      children: [
        Container(
          width: 3,
          height: 14,
          decoration: BoxDecoration(
            color: AppColors.emeraldLight,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          title,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
            color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
          ),
        ),
      ],
    );
  }

  Widget _buildWidgetCard({
    required BuildContext context,
    required String title,
    required String badge,
    required Color badgeColor,
    required String sizeLabel,
    required String description,
    required Widget previewContent,
    required VoidCallback onPin,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SurfaceCard(
      padding: const EdgeInsets.all(18.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Title, Badge & Dimensions
          Row(
            children: [
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                          color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        badge,
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                          color: badgeColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                sizeLabel,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            description,
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          // Real Realistic Android Widget Frame
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0F172A) : Colors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFE2E8F0),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.06),
                  blurRadius: 14,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: previewContent,
          ),

          const SizedBox(height: AppSpacing.md),

          // Action Button
          GestureDetector(
            onTap: onPin,
            child: Container(
              height: 46,
              width: double.infinity,
              decoration: BoxDecoration(
                color: const Color(0xFF0D9488),
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF0D9488).withValues(alpha: 0.25),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.add_to_home_screen_rounded, size: 16, color: Colors.white),
                  const SizedBox(width: 8),
                  Text(
                    context.l10n.widgetsPinButton,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSnapshotPreview(bool isDark, bool isPrivacy, HomeViewModel homeVm) {
    final activeTrip = _useLiveData && homeVm.trips.isNotEmpty ? homeVm.trips.first : null;
    final emoji = activeTrip?.emoji ?? '🏖️';
    final title = activeTrip?.name ?? 'Goa Beach Trip';
    final balanceText = isPrivacy ? '₹••••' : '+₹10,800';

    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFE2E8F0),
            ),
          ),
          alignment: Alignment.center,
          child: Text(emoji, style: const TextStyle(fontSize: 17)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '$balanceText • You are owed',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF16A34A),
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF0D9488),
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.qr_code_scanner_rounded, size: 15, color: Colors.white),
              SizedBox(width: 5),
              Text(
                'QR Sync',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildQuickAddPreview(bool isDark, HomeViewModel homeVm) {
    final activeTrip = _useLiveData && homeVm.trips.isNotEmpty ? homeVm.trips.first : null;
    final tripTitle = activeTrip?.name ?? 'Goa Beach Trip';

    return Center(
      child: Container(
        width: 152,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFE2E8F0),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: const BoxDecoration(
                color: Color(0xFF0D9488),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: const Icon(Icons.add_rounded, size: 20, color: Colors.white),
            ),
            const SizedBox(height: 12),
            Text(
              'Add Expense',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              tripTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTripPreview(bool isDark, bool isPrivacy, HomeViewModel homeVm) {
    final activeTrip = _useLiveData && homeVm.trips.isNotEmpty ? homeVm.trips.first : null;
    final emoji = activeTrip?.emoji ?? '🏖️';
    final title = activeTrip?.name ?? 'Goa Beach Trip';
    final memberCount = activeTrip?.members.length ?? 7;
    final balanceText = isPrivacy ? '₹••••' : '+₹10,800';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFE2E8F0),
                ),
              ),
              alignment: Alignment.center,
              child: Text(emoji, style: const TextStyle(fontSize: 18)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Dec 2–12 • $memberCount members',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFE2E8F0),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'YOU ARE OWED',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                  color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
                ),
              ),
              Text(
                balanceText,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF16A34A),
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Container(
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFF0D9488),
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: const Text(
                  '+ Expense',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Container(
                height: 36,
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: Text(
                  'Payments',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildLauncherGuide(BuildContext context, bool isDark, AppLocalizations l10n) {
    return SurfaceCard(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.touch_app_rounded, size: 18, color: AppColors.emeraldLight),
              const SizedBox(width: 8),
              Text(
                l10n.widgetsLauncherHelpTitle,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildGuideStep('1', 'Long press any empty area on your Android Home Screen', isDark),
          const SizedBox(height: 8),
          _buildGuideStep('2', 'Select Widgets and scroll down to find Kith', isDark),
          const SizedBox(height: 8),
          _buildGuideStep('3', 'Touch and hold your favorite widget and place it on home screen', isDark),
        ],
      ),
    );
  }

  Widget _buildGuideStep(String number, String text, bool isDark) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: AppColors.emeraldPrimary.withValues(alpha: 0.2),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Text(
            number,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.emeraldLight),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
            ),
          ),
        ),
      ],
    );
  }
}
