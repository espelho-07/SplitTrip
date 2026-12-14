import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/config/app_config.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_elevation.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../core/widgets/member_avatar.dart';
import '../../../core/widgets/shimmer_skeleton.dart';
import '../../../core/widgets/tactile_pressable.dart';
import '../../../data/repositories/trip_repository.dart';
import '../../../domain/models/trip.dart';
import '../../../domain/models/trip_member.dart';
import '../../router/app_router.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../viewmodels/trip_detail_viewmodel.dart';
import 'widgets/leave_trip_sheet.dart';

/// Complete participant experience view with distinct categorization:
/// - All Participants
/// - KITH Members (Verified, claimed, sync-eligible accounts)
/// - Virtual Participants (Offline placeholders, creator-managed, claimable)
class TripMembersView extends StatefulWidget {
  final String tripId;

  const TripMembersView({super.key, required this.tripId});

  static Route<void> route(String tripId) {
    return KithPredictiveSlidePage.route(
      builder: (_) => TripMembersView(tripId: tripId),
    );
  }

  @override
  State<TripMembersView> createState() => _TripMembersViewState();
}

class _TripMembersViewState extends State<TripMembersView> {
  int _selectedTabIndex = 0; // 0: All, 1: KITH Members, 2: Virtual Participants

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tripRepo = context.watch<TripRepository>();
    final tripDetailVm = Provider.of<TripDetailViewModel?>(context);
    final vmTrip = tripDetailVm?.trip;
    final trip = (vmTrip != null && vmTrip.id == widget.tripId)
        ? vmTrip
        : tripRepo.getCachedTripById(widget.tripId);
    final authVm = context.watch<AuthViewModel>();
    final currentUserId = authVm.currentUser?.id ?? '';

    if (trip == null) {
      return Scaffold(
        backgroundColor: isDark ? AppColors.darkBackground : AppColors.canvasBackground,
        appBar: AppBar(
          backgroundColor: isDark ? AppColors.darkBackground : AppColors.canvasBackground,
          elevation: 0,
          scrolledUnderElevation: 0,
          leadingWidth: 56,
          leading: KithCircularBackButton(onPressed: () => Navigator.pop(context)),
        ),
        body: const TripDetailSkeleton(),
      );
    }

    final isCreator = trip.creatorId == currentUserId ||
        trip.members.any((m) => m.userId == currentUserId && m.isCreator);

    final allMembers = trip.members.where((m) => !m.isMerged).toList();
    final kithMembers = allMembers.where((m) => !m.isVirtual).toList();
    final virtualMembers = allMembers.where((m) => m.isVirtual).toList();

    final List<TripMember> displayedMembers;
    switch (_selectedTabIndex) {
      case 1:
        displayedMembers = kithMembers;
        break;
      case 2:
        displayedMembers = virtualMembers;
        break;
      case 0:
      default:
        displayedMembers = allMembers;
        break;
    }

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.canvasBackground,
      appBar: AppBar(
        backgroundColor: isDark ? AppColors.darkBackground : AppColors.canvasBackground,
        elevation: 0,
        scrolledUnderElevation: 0,
        leadingWidth: 56,
        leading: KithCircularBackButton(
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          'Trip Participants',
          style: AppTypography.titleMedium(isDark: isDark),
        ),
        actions: [
          if (isCreator)
            IconButton(
              icon: const Icon(Icons.tune_rounded),
              tooltip: 'Manage & Merge Members',
              onPressed: () {
                HapticHelper.light();
                context.push('/trip/${trip.id}/members/manage');
              },
            ),
          IconButton(
            icon: const Icon(Icons.person_add_alt_1_rounded, color: AppColors.rauschPrimary),
            tooltip: 'Add friend',
            onPressed: () => _showQuickAddFriendSheet(context, trip, currentUserId),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 12.0),
        children: [
          // 1. Top Summary Banner Card
          _buildSummaryHeader(
            trip: trip,
            isDark: isDark,
            allCount: allMembers.length,
            kithCount: kithMembers.length,
            virtualCount: virtualMembers.length,
          ),

          const SizedBox(height: AppSpacing.lg),

          // 2. Segmented Category Filter Pills
          _buildSegmentedFilter(
            isDark: isDark,
            allCount: allMembers.length,
            kithCount: kithMembers.length,
            virtualCount: virtualMembers.length,
          ),

          const SizedBox(height: AppSpacing.md),

          // 3. Member List or Empty State
          if (displayedMembers.isEmpty)
            _buildEmptyState(isDark)
          else
            for (final member in displayedMembers)
              _buildParticipantCard(
                member: member,
                trip: trip,
                isDark: isDark,
                currentUserId: currentUserId,
                isCreatorUser: isCreator,
              ),

          const SizedBox(height: AppSpacing.xl),

          // 4. Invite & Claim Guidance Box
          _buildInviteGuidanceBox(
            trip: trip,
            isDark: isDark,
            currentUserId: currentUserId,
          ),

          const SizedBox(height: AppSpacing.lg),

          // 5. Leave Trip (converts leaving user into VIRTUAL member with 0 ledger loss)
          _buildLeaveTripCard(
            context: context,
            trip: trip,
            currentUserId: currentUserId,
            isDark: isDark,
          ),

          const SizedBox(height: 32),
        ],
      ),
    );
  }

  /// Top summary card with breakdown chips
  Widget _buildSummaryHeader({
    required Trip trip,
    required bool isDark,
    required int allCount,
    required int kithCount,
    required int virtualCount,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB),
          width: 1,
        ),
        boxShadow: isDark ? AppElevation.darkCard : AppElevation.lightCard,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.rauschPrimary.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.groups_rounded,
                  color: AppColors.rauschPrimary,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      trip.name,
                      style: AppTypography.titleMedium(isDark: isDark),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$allCount Participants • $kithCount KITH, $virtualCount Virtual',
                      style: AppTypography.bodySmall(isDark: isDark),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 14),

          // Metrics row: KITH Members & Virtual Participants
          Row(
            children: [
              // KITH Members Chip
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.positiveGreenDark.withValues(alpha: 0.14)
                        : AppColors.successSoftTint,
                    borderRadius: AppRadius.buttonBorder,
                    border: Border.all(
                      color: AppColors.airbnbSuccess.withValues(alpha: 0.25),
                      width: 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.check_circle_rounded,
                        color: AppColors.airbnbSuccess,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$kithCount KITH',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppColors.airbnbSuccess,
                              ),
                            ),
                            Text(
                              'Verified & Synced',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w500,
                                color: isDark ? AppColors.darkTextSecondary : AppColors.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),

              // Virtual Participants Chip
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.goldStar.withValues(alpha: 0.12),
                    borderRadius: AppRadius.buttonBorder,
                    border: Border.all(
                      color: AppColors.goldStar.withValues(alpha: 0.35),
                      width: 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.hourglass_top_rounded,
                        color: Color(0xFFD97706),
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$virtualCount Virtual',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFD97706),
                              ),
                            ),
                            Text(
                              'Offline • Unclaimed',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w500,
                                color: isDark ? AppColors.darkTextSecondary : AppColors.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          // Guidance explanation
          Text(
            'KITH Members sync expenses across devices in real time. Virtual participants are offline placeholders and can be claimed when your friends join using the trip invite code.',
            style: TextStyle(
              fontSize: 11,
              height: 1.4,
              color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
            ),
          ),
        ],
      ),
    );
  }

  /// Segmented filter bar
  Widget _buildSegmentedFilter({
    required bool isDark,
    required int allCount,
    required int kithCount,
    required int virtualCount,
  }) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceSubtle : const Color(0xFFEBEBEB),
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        children: [
          _buildFilterPill(
            title: 'All ($allCount)',
            index: 0,
            isDark: isDark,
          ),
          _buildFilterPill(
            title: 'KITH ($kithCount)',
            index: 1,
            isDark: isDark,
          ),
          _buildFilterPill(
            title: 'Virtual ($virtualCount)',
            index: 2,
            isDark: isDark,
          ),
        ],
      ),
    );
  }

  Widget _buildFilterPill({
    required String title,
    required int index,
    required bool isDark,
  }) {
    final isSelected = _selectedTabIndex == index;
    return Expanded(
      child: InkWell(
        borderRadius: AppRadius.pillBorder,
        onTap: () {
          HapticHelper.selection();
          setState(() => _selectedTabIndex = index);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected
                ? (isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary)
                : Colors.transparent,
            borderRadius: AppRadius.pillBorder,
          ),
          child: Center(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected
                    ? (isDark ? Colors.black : Colors.white)
                    : (isDark ? AppColors.darkTextMuted : AppColors.inkMuted),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Individual participant card
  Widget _buildParticipantCard({
    required TripMember member,
    required Trip trip,
    required bool isDark,
    required String currentUserId,
    required bool isCreatorUser,
  }) {
    final isSelf = member.userId == currentUserId || member.id == currentUserId;
    final isVirtual = member.isVirtual;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB),
          width: 1,
        ),
        boxShadow: isDark ? AppElevation.darkCard : AppElevation.lightCard,
      ),
      child: Column(
        children: [
          Row(
            children: [
              MemberAvatar(
                name: member.displayName,
                avatarUrl: member.avatarUrl,
                size: 42,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            () {
                              final normalized = member.displayName.trim().toLowerCase();
                              final hasDuplicateName = trip.members.where((m) =>
                                  !m.isMerged &&
                                  m.displayName.trim().toLowerCase() == normalized).length > 1;
                              if (hasDuplicateName && isSelf) {
                                return '${member.displayName} (You)';
                              }
                              if (hasDuplicateName && isVirtual) {
                                return '${member.displayName} • VIRTUAL';
                              }
                              return member.displayName;
                            }(),
                            style: AppTypography.titleSmall(isDark: isDark),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (isSelf) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: isDark ? Colors.white12 : Colors.black12,
                              borderRadius: AppRadius.buttonBorder,
                            ),
                            child: const Text(
                              'You',
                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isVirtual
                          ? 'Virtual participant • Managed locally'
                          : '@${member.displayName.toLowerCase().replaceAll(' ', '')} • Active KITH Account',
                      style: TextStyle(
                        fontSize: 12,
                        color: isVirtual
                            ? const Color(0xFFD97706)
                            : (isDark ? AppColors.darkTextMuted : AppColors.inkMuted),
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),

              // Badges
              if (member.isCreator)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.rauschPrimary.withValues(alpha: 0.12),
                    borderRadius: AppRadius.buttonBorder,
                  ),
                  child: const Text(
                    'Creator',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppColors.rauschPrimary,
                    ),
                  ),
                )
              else if (!isVirtual)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.positiveGreenDark.withValues(alpha: 0.14)
                        : AppColors.successSoftTint,
                    borderRadius: AppRadius.buttonBorder,
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.check_circle_rounded,
                        size: 12,
                        color: AppColors.airbnbSuccess,
                      ),
                      SizedBox(width: 4),
                      Text(
                        'KITH Member',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.airbnbSuccess,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.goldStar.withValues(alpha: 0.15),
                    borderRadius: AppRadius.buttonBorder,
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.hourglass_top_rounded,
                        size: 12,
                        color: Color(0xFFD97706),
                      ),
                      SizedBox(width: 4),
                      Text(
                        'Virtual',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFD97706),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),

          // For virtual participants: Provide a 1-tap "Share Invite" action chip
          if (isVirtual) ...[
            const SizedBox(height: 10),
            Divider(
              height: 1,
              color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    'Unclaimed profile',
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (isCreatorUser)
                        TactilePressable(
                          key: ValueKey('rename_virtual_member_btn_${member.id}'),
                          pressedScale: 0.96,
                          onTap: () => _showRenameVirtualMemberDialog(
                            context: context,
                            trip: trip,
                            member: member,
                            currentUserId: currentUserId,
                            isDark: isDark,
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0D9488).withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(100),
                              border: Border.all(
                                color: const Color(0xFF0D9488).withValues(alpha: 0.3),
                              ),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.edit_rounded,
                                  size: 13,
                                  color: Color(0xFF0D9488),
                                ),
                                SizedBox(width: 4),
                                Text(
                                  'Rename',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF0D9488),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      TactilePressable(
                    pressedScale: 0.96,
                    onTap: () {
                      HapticHelper.light();
                      final claimLink = (member.claimToken != null && member.claimToken!.isNotEmpty)
                          ? AppConfig.buildClaimLink(
                              trip.inviteCode,
                              memberId: member.id,
                              claimToken: member.claimToken!,
                              p2pTripSecret: trip.p2pTripSecret,
                            )
                          : trip.inviteCode;
                      Clipboard.setData(ClipboardData(text: claimLink));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Claim link for ${member.displayName} copied! Share with them to claim. ✓',
                          ),
                        ),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: AppColors.goldStar.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(100),
                        border: Border.all(
                          color: AppColors.goldStar.withValues(alpha: 0.35),
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.copy_rounded,
                            size: 13,
                            color: Color(0xFFD97706),
                          ),
                          SizedBox(width: 5),
                          Text(
                            'Share Invite Code',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFD97706),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _showRenameVirtualMemberDialog({
    required BuildContext context,
    required Trip trip,
    required TripMember member,
    required String currentUserId,
    required bool isDark,
  }) async {
    final tripRepo = context.read<TripRepository>();
    final detailVm = context.read<TripDetailViewModel>();
    final initialText = TripMember.isPlaceholderDisplayName(member.displayName)
        ? ''
        : member.displayName;
    final newName = await showDialog<String>(
      context: context,
      builder: (_) => _RenameVirtualMemberDialog(
        memberId: member.id,
        initialText: initialText,
        isDark: isDark,
      ),
    );
    if (newName == null || newName.isEmpty || !mounted) return;
    try {
      await tripRepo.renameMember(
        tripId: trip.id,
        memberId: member.id,
        newDisplayName: newName,
      );
      if (mounted) {
        setState(() {});
        await detailVm.refresh(currentUserId);
      }
    } catch (_) {}
  }

  /// Empty state for empty tabs
  Widget _buildEmptyState(bool isDark) {
    final String message;
    if (_selectedTabIndex == 1) {
      message = 'No active KITH accounts found.';
    } else if (_selectedTabIndex == 2) {
      message = 'No virtual participants in this trip.\nAll participants have joined with active KITH accounts!';
    } else {
      message = 'No participants found.';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : AppColors.canvas,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(
          color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
        ),
      ),
      child: Center(
        child: Column(
          children: [
            Icon(
              _selectedTabIndex == 2 ? Icons.check_circle_outline_rounded : Icons.people_outline_rounded,
              size: 36,
              color: isDark ? AppColors.darkTextMuted : AppColors.inkDim,
            ),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Bottom invite guidance card
  Widget _buildInviteGuidanceBox({
    required Trip trip,
    required bool isDark,
    required String currentUserId,
  }) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB),
          width: 1,
        ),
        boxShadow: isDark ? AppElevation.darkCard : AppElevation.lightCard,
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
                      'Invite Friends to Join',
                      style: AppTypography.titleSmall(isDark: isDark),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Share trip code: ${trip.inviteCode}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.rauschPrimary,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.copy_rounded, color: AppColors.rauschPrimary),
                tooltip: 'Copy Code',
                onPressed: () => _copyInviteCode(trip.inviteCode),
              ),
              IconButton(
                icon: const Icon(Icons.share_outlined, color: AppColors.rauschPrimary),
                tooltip: 'Share Invite Link',
                onPressed: () => _copyInviteLink(trip.inviteCode),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'When a friend enters this code, they can choose to claim any unclaimed virtual participant to keep all past expenses and splits intact.',
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
            ),
          ),
          if (trip.isCreator(currentUserId)) ...[
            const SizedBox(height: 12),
            TactilePressable(
              key: const ValueKey('add_virtual_member_btn'),
              pressedScale: 0.98,
              onTap: () => _showQuickAddFriendSheet(context, trip, currentUserId),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkSurfaceSubtle : const Color(0xFFF0FDFA),
                  borderRadius: BorderRadius.circular(100),
                  border: Border.all(
                    color: isDark ? AppColors.darkBorderSubtle : const Color(0xFF99F6E4),
                  ),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.person_add_alt_1_rounded, size: 16, color: Color(0xFF0D9488)),
                    SizedBox(width: 8),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Add Virtual Member',
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0D9488),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _copyInviteCode(String code) {
    HapticHelper.light();
    Clipboard.setData(ClipboardData(text: code));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Trip code $code copied to clipboard! ✓')),
    );
  }

  void _copyInviteLink(String code) {
    HapticHelper.light();
    Clipboard.setData(ClipboardData(text: 'https://kith.app/join/$code'));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Invite link copied to clipboard! ✓')),
    );
  }

  Future<void> _showQuickAddFriendSheet(
    BuildContext context,
    Trip trip,
    String currentUserId,
  ) async {
    HapticHelper.light();
    final tripDetailVm = Provider.of<TripDetailViewModel?>(context, listen: false);
    final tripRepo = context.read<TripRepository>();

    final name = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _QuickAddFriendSheet(
        inviteCode: trip.inviteCode,
        onCopyInviteCode: () => _copyInviteCode(trip.inviteCode),
      ),
    );

    if (!mounted || name == null || name.isEmpty) return;

    try {
      if (tripDetailVm != null) {
        await tripDetailVm.addMember(name, currentUserId);
      } else {
        await tripRepo.addMember(
          tripId: trip.id,
          displayName: name,
        );
      }
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(this.context).showSnackBar(
        SnackBar(content: Text('Added $name ✓')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(this.context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceAll('Exception:', '').trim())),
      );
    }
  }

  Widget _buildLeaveTripCard({
    required BuildContext context,
    required Trip trip,
    required String currentUserId,
    required bool isDark,
  }) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        key: const ValueKey('members_leave_trip_btn'),
        onPressed: () => LeaveTripSheet.show(
          context,
          trip: trip,
          currentUserId: currentUserId,
        ),
        icon: const Icon(Icons.logout_rounded, size: 18, color: Color(0xFFDC2626)),
        label: const Text(
          'Leave Trip',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: Color(0xFFDC2626),
          ),
        ),
        style: OutlinedButton.styleFrom(
          backgroundColor: isDark ? AppColors.darkSurfaceCard : Colors.white,
          side: BorderSide(
            color: const Color(0xFFDC2626).withValues(alpha: 0.35),
          ),
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(vertical: 14),
        ),
      ),
    );
  }
}

class _QuickAddFriendSheet extends StatefulWidget {
  final String inviteCode;
  final VoidCallback onCopyInviteCode;

  const _QuickAddFriendSheet({
    required this.inviteCode,
    required this.onCopyInviteCode,
  });

  @override
  State<_QuickAddFriendSheet> createState() => _QuickAddFriendSheetState();
}

class _QuickAddFriendSheetState extends State<_QuickAddFriendSheet> {
  final TextEditingController _nameController = TextEditingController();

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameController.text.trim();
    if (name.isEmpty) return;
    FocusScope.of(context).unfocus();
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : Colors.black12,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Add friend',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Add an offline placeholder now or share trip code ${widget.inviteCode}.',
            style: TextStyle(
              fontSize: 13.5,
              color: isDark ? AppColors.darkTextSecondary : AppColors.inkMuted,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _nameController,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              hintText: "Friend's name (e.g. Kabir)",
              filled: true,
              fillColor: isDark
                  ? AppColors.darkSurfaceSubtle
                  : AppColors.canvasBackground,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      FocusScope.of(context).unfocus();
                      Navigator.pop(context);
                      widget.onCopyInviteCode();
                    },
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(100),
                      ),
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: Text(widget.inviteCode),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: 48,
                  child: FilledButton(
                    onPressed: _submit,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.rauschPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(100),
                      ),
                    ),
                    child: const Text(
                      'Add to trip',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RenameVirtualMemberDialog extends StatefulWidget {
  final String memberId;
  final String initialText;
  final bool isDark;

  const _RenameVirtualMemberDialog({
    required this.memberId,
    required this.initialText,
    required this.isDark,
  });

  @override
  State<_RenameVirtualMemberDialog> createState() =>
      _RenameVirtualMemberDialogState();
}

class _RenameVirtualMemberDialogState
    extends State<_RenameVirtualMemberDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: widget.isDark ? AppColors.darkSurfaceCard : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text(
        'Rename Virtual Member',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      content: TextField(
        key: ValueKey('rename_virtual_member_input_${widget.memberId}'),
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(
          labelText: 'Display Name',
          hintText: 'e.g. Nil',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: ValueKey('rename_virtual_member_save_${widget.memberId}'),
          onPressed: () {
            final trimmed = _controller.text.trim();
            if (trimmed.isNotEmpty) {
              Navigator.of(context).pop(trimmed);
            }
          },
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF0D9488),
          ),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
