import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/config/app_config.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../core/widgets/member_avatar.dart';
import '../../../data/repositories/trip_repository.dart';
import '../../../domain/models/trip.dart';
import '../../../domain/models/trip_member.dart';
import '../../viewmodels/auth_viewmodel.dart';

/// Complete participant experience view with distinct categorization:
/// - All Participants
/// - KITH Members (Verified, claimed, sync-eligible accounts)
/// - Virtual Participants (Offline placeholders, creator-managed, claimable)
class TripMembersView extends StatefulWidget {
  final String tripId;

  const TripMembersView({super.key, required this.tripId});

  static Route<void> route(String tripId) {
    return MaterialPageRoute(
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
    final trip = tripRepo.getCachedTripById(widget.tripId);
    final authVm = context.watch<AuthViewModel>();
    final currentUserId = authVm.currentUser?.id ?? '';

    if (trip == null) {
      return Scaffold(
        backgroundColor: isDark ? AppColors.darkBackground : AppColors.canvas,
        appBar: AppBar(leading: const BackButton()),
        body: const Center(
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            color: AppColors.rauschPrimary,
          ),
        ),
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
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.canvas,
      appBar: AppBar(
        title: Text(
          'Trip Participants',
          style: AppTypography.titleMedium(isDark: isDark),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.pop(context),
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
            icon: const Icon(Icons.share_outlined, color: AppColors.rauschPrimary),
            tooltip: 'Share Invite Code',
            onPressed: () => _copyInviteCode(trip.inviteCode),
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
          _buildInviteGuidanceBox(trip: trip, isDark: isDark),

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
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : AppColors.canvas,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(
          color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
          width: 1,
        ),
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
                    color: AppColors.babuTeal.withValues(alpha: 0.10),
                    borderRadius: AppRadius.buttonBorder,
                    border: Border.all(
                      color: AppColors.babuTeal.withValues(alpha: 0.25),
                      width: 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.check_circle_rounded,
                        color: AppColors.babuTeal,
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
                                color: AppColors.babuTeal,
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
        color: isDark ? AppColors.darkSurfaceElevated : AppColors.surface1,
        borderRadius: AppRadius.pillBorder,
        border: Border.all(
          color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
          width: 1,
        ),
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
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : AppColors.canvas,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(
          color: isVirtual
              ? (isDark ? AppColors.goldStar.withValues(alpha: 0.3) : AppColors.goldStar.withValues(alpha: 0.45))
              : (isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle),
          width: 1,
        ),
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
                            member.displayName,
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
                    color: AppColors.babuTeal.withValues(alpha: 0.12),
                    borderRadius: AppRadius.buttonBorder,
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.check_circle_rounded,
                        size: 12,
                        color: AppColors.babuTeal,
                      ),
                      SizedBox(width: 4),
                      Text(
                        'KITH Member',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.babuTeal,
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
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Unclaimed profile',
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
                  ),
                ),
                InkWell(
                  borderRadius: AppRadius.buttonBorder,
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
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.copy_rounded,
                          size: 13,
                          color: Color(0xFFD97706),
                        ),
                        SizedBox(width: 4),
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
        ],
      ),
    );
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
  Widget _buildInviteGuidanceBox({required Trip trip, required bool isDark}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceElevated : AppColors.surface1,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(
          color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
          width: 1,
        ),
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
              fontSize: 11,
              height: 1.4,
              color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
            ),
          ),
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
}
