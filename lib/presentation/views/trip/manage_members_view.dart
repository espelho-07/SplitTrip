import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../../core/config/app_config.dart';
import '../../../core/design_system/kith_motion.dart';
import '../../../core/services/kith_contacts_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../core/widgets/kith_components.dart';
import '../../../core/widgets/member_avatar.dart';
import '../../../core/widgets/shimmer_skeleton.dart';
import '../../../core/widgets/tactile_pressable.dart';
import '../../../data/repositories/trip_repository.dart';
import '../../../domain/models/trip.dart';
import '../../../domain/models/trip_member.dart';
import '../../router/app_router.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../viewmodels/trip_detail_viewmodel.dart';
import 'widgets/merge_members_sheet.dart';

class ManageMembersView extends StatefulWidget {
  final String tripId;

  const ManageMembersView({super.key, required this.tripId});

  static Route<void> route(String tripId) {
    return KithPredictiveSlidePage.route(
      builder: (_) => ManageMembersView(tripId: tripId),
    );
  }

  @override
  State<ManageMembersView> createState() => _ManageMembersViewState();
}

class _ManageMembersViewState extends State<ManageMembersView> {
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tripDetailVm = context.watch<TripDetailViewModel>();
    final authVm = context.watch<AuthViewModel>();
    final trip = tripDetailVm.trip ?? context.watch<TripRepository>().getCachedTripById(widget.tripId);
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

    final kithMembers = trip.members.where((m) => !m.isVirtual && !m.isMerged).toList();
    final virtualMembers = trip.members.where((m) => m.isVirtual && !m.isMerged).toList();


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
        title: Text('Manage Members', style: AppTypography.titleMedium(isDark: isDark)),
        actions: [
          if (isCreator)
            IconButton(
              icon: const Icon(Icons.person_add_alt_1_rounded, color: Color(0xFF0D9488)),
              tooltip: 'Add Member',
              onPressed: () => _showAddMemberDialog(context, tripDetailVm, currentUserId),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 12.0),
        children: [
          // Admin Status Banner
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurfaceCard : Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB),
                width: 1,
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColors.rauschPrimary.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.admin_panel_settings_rounded, color: AppColors.rauschPrimary, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isCreator ? 'Trip Admin Access' : 'Participant View',
                        style: AppTypography.titleSmall(isDark: isDark),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isCreator
                            ? '${kithMembers.length} KITH Members • ${virtualMembers.length} Virtual Participants\nYou have administrative authority to manage members, rename virtual participants, and merge duplicates.'
                            : '${kithMembers.length} KITH Members • ${virtualMembers.length} Virtual Participants\nOnly the trip creator can manage, rename, or merge participants.',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: AppSpacing.lg),

          // Primary Admin Actions
          if (isCreator) ...[
            Row(
              children: [
                Expanded(
                  child: KithButton(
                    label: 'Add Member',
                    icon: Icons.person_add_rounded,
                    onPressed: () => _showAddMemberDialog(context, tripDetailVm, currentUserId),
                  ),
                ),
                if (trip.members.where((m) => !m.isMerged).length >= 2) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: KithButton(
                      label: 'Merge Members',
                      icon: Icons.merge_type_rounded,
                      variant: KithButtonVariant.secondary,
                      onPressed: () => MergeMembersSheet.show(context, trip: trip),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
          ],

          // Section 1: KITH Members (Verified & Synced)
          _buildSectionHeader('KITH MEMBERS (${kithMembers.length})', isDark),
          const SizedBox(height: 8),
          if (kithMembers.isEmpty)
            _buildEmptyState('No active accounts joined yet.', isDark)
          else
            for (final member in kithMembers)
              _buildMemberCard(
                member: member,
                isCreatorUser: isCreator,
                isDark: isDark,
                currentUserId: currentUserId,
                trip: trip,
                tripDetailVm: tripDetailVm,
              ),

          const SizedBox(height: AppSpacing.xl),

          // Section 2: Virtual Participants (Offline & Unclaimed)
          _buildSectionHeader('VIRTUAL PARTICIPANTS (${virtualMembers.length})', isDark),
          const SizedBox(height: 8),
          if (virtualMembers.isEmpty)
            _buildEmptyState('No virtual participants in this trip.', isDark)
          else
            for (final member in virtualMembers)
              _buildMemberCard(
                member: member,
                isCreatorUser: isCreator,
                isDark: isDark,
                currentUserId: currentUserId,
                trip: trip,
                tripDetailVm: tripDetailVm,
              ),

          const SizedBox(height: AppSpacing.xl),

          // Share Invite Code Box
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurfaceElevated : AppColors.surface1,
              borderRadius: AppRadius.cardBorder,
              border: Border.all(
                color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
                width: 1,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Invite via Code',
                        style: AppTypography.titleSmall(isDark: isDark),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Trip Code: ${trip.inviteCode}',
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
                  onPressed: () {
                    HapticHelper.light();
                    Clipboard.setData(ClipboardData(text: trip.inviteCode));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Trip code ${trip.inviteCode} copied! ✓')),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 30),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title, bool isDark) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.0,
        color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
      ),
    );
  }

  Widget _buildEmptyState(String text, bool isDark) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : AppColors.canvas,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(
          color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
        ),
      ),
      child: Center(
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
          ),
        ),
      ),
    );
  }

  Widget _buildMemberCard({
    required TripMember member,
    required bool isCreatorUser,
    required bool isDark,
    required String currentUserId,
    required Trip trip,
    required TripDetailViewModel tripDetailVm,
  }) {
    final isSelf = member.userId == currentUserId || member.id == currentUserId;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB),
          width: 1,
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              MemberAvatar(name: member.displayName, avatarUrl: member.avatarUrl, size: 40),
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
                            child: const Text('You', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      member.isVirtual
                          ? 'Offline placeholder • Excluded from sync'
                          : (member.isCreator ? 'Trip Creator • Verified Account' : 'Joined with KITH account • Sync Active'),
                      style: TextStyle(
                        fontSize: 12,
                        color: member.isVirtual ? const Color(0xFFD97706) : (isDark ? AppColors.darkTextMuted : AppColors.inkMuted),
                      ),
                    ),
                  ],
                ),
              ),
              if (member.isCreator)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.rauschPrimary.withValues(alpha: 0.12),
                    borderRadius: AppRadius.buttonBorder,
                  ),
                  child: const Text(
                    'Creator',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.rauschPrimary),
                  ),
                )
              else if (!member.isVirtual)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.positiveGreenDark.withValues(alpha: 0.14)
                        : AppColors.successSoftTint,
                    borderRadius: AppRadius.buttonBorder,
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle_rounded, size: 12, color: AppColors.airbnbSuccess),
                      SizedBox(width: 4),
                      Text(
                        'KITH Member',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.airbnbSuccess),
                      ),
                    ],
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.goldStar.withValues(alpha: 0.15),
                    borderRadius: AppRadius.buttonBorder,
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.hourglass_top_rounded, size: 12, color: Color(0xFFD97706)),
                      SizedBox(width: 4),
                      Text(
                        'Virtual',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFFD97706)),
                      ),
                    ],
                  ),
                ),
            ],
          ),

          // Admin Actions for this specific member
          if (isCreatorUser && !member.isCreator) ...[
            const SizedBox(height: 10),
            Divider(height: 1, color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (member.isVirtual) ...[
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.share_outlined, size: 14, color: Color(0xFFD97706)),
                    label: const Text('Share', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFFD97706))),
                    onPressed: () {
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
                        SnackBar(content: Text('Claim link for ${member.displayName} copied! Share with them to claim.')),
                      );
                    },
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 14, color: AppColors.rauschPrimary),
                    label: const Text('Rename', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.rauschPrimary)),
                    onPressed: () => _showRenameDialog(context, member, tripDetailVm, currentUserId),
                  ),
                ],
                if (!member.isVirtual) ...[
                  TextButton.icon(
                    key: ValueKey('convert_virtual_btn_${member.id}'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.person_off_outlined, size: 14, color: Color(0xFF0D9488)),
                    label: const Text(
                      'Convert to Virtual',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF0D9488)),
                    ),
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      await tripDetailVm.convertMemberToVirtual(member.id, currentUserId);
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text('${member.displayName} converted to Virtual Member'),
                        ),
                      );
                    },
                  ),
                ],
                TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.merge_type_rounded, size: 14, color: AppColors.babuTeal),
                  label: const Text('Merge', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.babuTeal)),
                  onPressed: () => MergeMembersSheet.show(context, trip: trip, preselectedMemberA: member),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.person_remove_outlined, size: 14, color: AppColors.airbnbNegative),
                  label: const Text('Remove', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.airbnbNegative)),
                  onPressed: () => _showRemoveConfirmation(context, member, trip, tripDetailVm, currentUserId),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _showAddMemberDialog(
    BuildContext parentContext,
    TripDetailViewModel vm,
    String currentUserId,
  ) async {
    final existingNames = (vm.trip?.members ?? const <TripMember>[])
        .where((m) => !m.isMerged)
        .map((m) => m.displayName.trim().toLowerCase())
        .toSet();

    final name = await showKithModalBottomSheet<String>(
      context: parentContext,
      builder: (_) => const _ManageAddMemberSheet(),
    );

    if (!mounted || name == null || name.isEmpty) return;

    if (existingNames.contains(name.toLowerCase())) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('"$name" is already a member of this trip.')),
      );
      return;
    }

    try {
      await vm.addMember(name, currentUserId);
      if (!mounted) return;
      HapticHelper.heavy();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Added "$name" to trip ✓')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceAll('Exception:', '').trim())),
      );
    }
  }

  void _showRenameDialog(BuildContext parentContext, TripMember member, TripDetailViewModel vm, String currentUserId) {
    final controller = TextEditingController(text: member.displayName);
    final isDark = Theme.of(parentContext).brightness == Brightness.dark;
    final cardBg = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final subtle = isDark ? AppColors.darkSurfaceSubtle : AppColors.canvasBackground;
    final border = isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB);
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final muted = isDark ? AppColors.darkTextSecondary : AppColors.inkMuted;

    showModalBottomSheet<void>(
      context: parentContext,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: AppRadius.topSheetBorder,
        ),
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.paddingOf(ctx).bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : const Color(0xFFDDDDDD),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Rename Participant',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: ink),
            ),
            const SizedBox(height: 6),
            Text(
              'Change the display name for unclaimed member "${member.displayName}".',
              style: TextStyle(fontSize: 13.5, color: muted),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              style: TextStyle(fontWeight: FontWeight.w600, color: ink),
              decoration: InputDecoration(
                labelText: 'Display Name',
                prefixIcon: Icon(Icons.badge_outlined, color: muted),
                filled: true,
                fillColor: subtle,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: border),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      side: BorderSide(color: border),
                      shape: const StadiumBorder(),
                    ),
                    child: Text('Cancel', style: TextStyle(color: ink, fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: AppColors.rauschPrimary,
                      foregroundColor: Colors.white,
                      shape: const StadiumBorder(),
                    ),
                    onPressed: () async {
                      final newName = controller.text.trim();
                      if (newName.isEmpty || newName == member.displayName) {
                        Navigator.pop(ctx);
                        return;
                      }
                      Navigator.pop(ctx);
                      final messenger = ScaffoldMessenger.of(parentContext);
                      try {
                        await vm.renameMember(member.id, newName, currentUserId);
                        HapticHelper.heavy();
                        messenger.showSnackBar(
                          SnackBar(content: Text('Renamed to "$newName" ✓')),
                        );
                      } catch (e) {
                        messenger.showSnackBar(
                          SnackBar(content: Text(e.toString().replaceAll('Exception:', '').trim())),
                        );
                      }
                    },
                    child: const Text('Save', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ).whenComplete(controller.dispose);
  }

  void _showRemoveConfirmation(
    BuildContext parentContext,
    TripMember member,
    Trip trip,
    TripDetailViewModel vm,
    String currentUserId,
  ) {
    final isDark = Theme.of(parentContext).brightness == Brightness.dark;
    final cardBg = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final border = isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB);
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final muted = isDark ? AppColors.darkTextSecondary : AppColors.inkMuted;

    // Check if member has financial records
    final expenses = vm.expenses;
    final hasExpenses = expenses.any((e) =>
        !e.isDeleted &&
        (e.paidById == member.id ||
            e.splits.any((s) => s.memberId == member.id && s.amountInPaise > 0)));

    final settlements = vm.tripRepo.storage.getSavedTripSettlements(trip.id);
    final hasSettlements = settlements.any((s) =>
        s['fromMemberId'] == member.id || s['toMemberId'] == member.id);

    if (hasExpenses || hasSettlements) {
      showModalBottomSheet<void>(
        context: parentContext,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => Container(
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: AppRadius.topSheetBorder,
          ),
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            MediaQuery.paddingOf(ctx).bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : const Color(0xFFDDDDDD),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  const Icon(Icons.shield_outlined, color: AppColors.amberAccent),
                  const SizedBox(width: 8),
                  Text('Financial Protection', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: ink)),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Cannot remove "${member.displayName}" because they are involved in active expenses or settlements.\n\nTo remove this participant safely, either settle all balances or use "Merge Members" to combine them with another participant.',
                style: TextStyle(fontSize: 13.5, height: 1.4, color: muted),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        side: BorderSide(color: border),
                        shape: const StadiumBorder(),
                      ),
                      child: Text('Got it', style: TextStyle(color: ink, fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        backgroundColor: AppColors.rauschPrimary,
                        foregroundColor: Colors.white,
                        shape: const StadiumBorder(),
                      ),
                      onPressed: () {
                        Navigator.pop(ctx);
                        MergeMembersSheet.show(parentContext, trip: trip, preselectedMemberA: member);
                      },
                      child: const Text('Merge Instead', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
      return;
    }

    showModalBottomSheet<void>(
      context: parentContext,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: AppRadius.topSheetBorder,
        ),
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          MediaQuery.paddingOf(ctx).bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : const Color(0xFFDDDDDD),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Remove "${member.displayName}"?',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: ink),
            ),
            const SizedBox(height: 8),
            Text(
              'This participant has zero financial activity and will be removed from the trip participant list.',
              style: TextStyle(fontSize: 13.5, color: muted),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      side: BorderSide(color: border),
                      shape: const StadiumBorder(),
                    ),
                    child: Text('Cancel', style: TextStyle(color: ink, fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: AppColors.airbnbNegative,
                      foregroundColor: Colors.white,
                      shape: const StadiumBorder(),
                    ),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      final messenger = ScaffoldMessenger.of(parentContext);
                      try {
                        await vm.removeMember(member.id, currentUserId);
                        HapticHelper.heavy();
                        messenger.showSnackBar(
                          SnackBar(content: Text('Removed "${member.displayName}" from trip ✓')),
                        );
                      } catch (e) {
                        messenger.showSnackBar(
                          SnackBar(content: Text(e.toString().replaceAll('Exception:', '').trim())),
                        );
                      }
                    },
                    child: const Text('Remove', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ManageAddMemberSheet extends StatefulWidget {
  const _ManageAddMemberSheet();

  @override
  State<_ManageAddMemberSheet> createState() => _ManageAddMemberSheetState();
}

class _ManageAddMemberSheetState extends State<_ManageAddMemberSheet> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    FocusScope.of(context).unfocus();
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final subtle = isDark ? AppColors.darkSurfaceSubtle : AppColors.canvasBackground;
    final border = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final muted = isDark ? AppColors.darkTextSecondary : AppColors.inkMuted;

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: AppRadius.topSheetBorder,
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        MediaQuery.viewInsetsOf(context).bottom +
            MediaQuery.paddingOf(context).bottom +
            20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : AppColors.divider,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Add Trip Member',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: ink),
          ),
          const SizedBox(height: 6),
          Text(
            'Enter your friend\'s name to add them to this trip and split expenses.',
            style: TextStyle(fontSize: 13.5, color: muted),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            style: TextStyle(fontWeight: FontWeight.w600, color: ink),
            decoration: InputDecoration(
              labelText: 'Name',
              hintText: 'e.g. Rahul',
              prefixIcon: Icon(Icons.person_outline_rounded, color: muted),
              filled: true,
              fillColor: subtle,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: border),
              ),
              suffixIcon: IconButton(
                icon: const Icon(Icons.contacts_rounded, color: AppColors.rauschPrimary),
                tooltip: 'Pick from contacts',
                onPressed: () async {
                  HapticHelper.light();
                  try {
                    final contact = await KithContactsService.pickContact();
                    if (!mounted) return;
                    if (contact != null && contact.name.trim().isNotEmpty) {
                      _controller.text = contact.name.trim();
                      HapticHelper.medium();
                    }
                  } catch (e) {
                    debugPrint('[ManageMembersView] Failed to pick contact: $e');
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () {
                    FocusScope.of(context).unfocus();
                    Navigator.pop(context);
                  },
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    side: BorderSide(color: border),
                    shape: const StadiumBorder(),
                  ),
                  child: Text('Cancel', style: TextStyle(color: ink, fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    backgroundColor: AppColors.rauschPrimary,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: _submit,
                  child: const Text('Add', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
