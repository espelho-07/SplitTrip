import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../models/v3_models.dart';
import '../../state/v3_social_controller.dart';
import '../../theme/v3_palette.dart';
import '../../widgets/travel_footprint_map.dart';
import '../recap/yearly_wrapped_view.dart';
import '../settings/settings_v3_view.dart';
import '../widgets/smart_gallery_import_widgets.dart';
import '../widgets/v3_photo_widgets.dart';

class ProfileV3View extends StatefulWidget {
  final bool expandFootprintOnOpen;
  final int footprintFocusTrigger;

  const ProfileV3View({
    super.key,
    this.expandFootprintOnOpen = false,
    this.footprintFocusTrigger = 0,
  });

  @override
  State<ProfileV3View> createState() => _ProfileV3ViewState();
}

class _ProfileV3ViewState extends State<ProfileV3View> {
  bool _showPrivateVault = false;
  final GlobalKey _footprintKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.expandFootprintOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusFootprint(openFullScreen: true));
    }
  }

  @override
  void didUpdateWidget(covariant ProfileV3View oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.footprintFocusTrigger != oldWidget.footprintFocusTrigger &&
        widget.footprintFocusTrigger > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusFootprint(openFullScreen: true));
    }
  }

  void _focusFootprint({bool openFullScreen = false}) {
    if (!mounted) return;
    final ctx = _footprintKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
    if (openFullScreen) {
      final controller = context.read<V3SocialController>();
      Navigator.push(
        context,
        CupertinoPageRoute<void>(
          builder: (_) => TravelFootprintFullScreenView(
            pins: controller.footprintPins,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = context.select<V3SocialController, V3TravelerProfile>(
      (c) => c.profile,
    );
    final tripCount = context.select<V3SocialController, int>(
      (c) => c.trips.length,
    );
    final postCount = context.select<V3SocialController, int>(
      (c) => c.allPosts.length,
    );
    final friends = context.select<V3SocialController, List<TravelerFriend>>(
      (c) => c.friends,
    );
    final privateVault = context.select<V3SocialController, List<DiaryEntry>>(
      (c) => c.privateDiaryVault,
    );
    final vaultLockEnabled = context.select<V3SocialController, bool>(
      (c) => c.vaultLockEnabled,
    );
    final controller = context.read<V3SocialController>();

    final publicPhotos = controller.allPosts
        .expand((p) => p.photoPaths)
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 100),
      children: [
        // Top Header + Settings Button
        Row(
          children: [
            const Expanded(
              child: Text(
                'Profile',
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  color: V3Palette.obsidian,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Settings',
              icon: const Icon(Icons.settings_outlined, color: V3Palette.obsidian),
              onPressed: () {
                Navigator.push(
                  context,
                  CupertinoPageRoute<void>(
                    builder: (_) => ChangeNotifierProvider.value(
                      value: controller,
                      child: const SettingsV3View(),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 10),

        // Top Identity Card
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: V3Palette.card,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: V3Palette.border),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0A0F172A),
                blurRadius: 16,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 30,
                    backgroundColor: V3Palette.obsidian,
                    child: Text(
                      profile.displayName[0].toUpperCase(),
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          profile.displayName,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: V3Palette.obsidian,
                          ),
                        ),
                        const SizedBox(height: 4),
                        GestureDetector(
                          onTap: () {
                            Clipboard.setData(ClipboardData(text: profile.kithId));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Copied ${profile.kithId}')),
                            );
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: V3Palette.surfaceSubtle,
                              borderRadius: BorderRadius.circular(100),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  profile.kithId,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: V3Palette.obsidian,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const Icon(
                                  Icons.copy_rounded,
                                  size: 13,
                                  color: V3Palette.mutedInk,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                profile.bio,
                style: const TextStyle(fontSize: 13.5, color: V3Palette.slateInk),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  _StatChip(label: 'Trips', value: '$tripCount'),
                  const SizedBox(width: 10),
                  _StatChip(label: 'Posts', value: '$postCount'),
                  const SizedBox(width: 10),
                  _StatChip(label: 'Friends', value: '${friends.length}'),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: V3Palette.obsidian,
                    side: const BorderSide(color: V3Palette.border),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () => _openAddFriendByKithIdSheet(context, controller),
                  icon: const Icon(Icons.person_add_alt_1_rounded, size: 17),
                  label: const Text(
                    'Add Friend by Kith ID',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        GestureDetector(
          onTap: () {
            final wrapped = controller.buildYearlyWrapped();
            Navigator.push(
              context,
              CupertinoPageRoute<void>(
                fullscreenDialog: true,
                builder: (_) => YearlyWrappedView(wrapped: wrapped),
              ),
            );
          },
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF000000), Color(0xFF3C6E71)],
              ),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.auto_awesome_rounded,
                  color: V3Palette.stormyTealLight,
                  size: 22,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Your ${DateTime.now().year} Travel Wrapped • Watch Story',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const Icon(
                  Icons.play_circle_fill_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        TravelFootprintMapCard(
          key: _footprintKey,
          pins: controller.footprintPins,
          onExpandFullScreen: () {
            Navigator.push(
              context,
              CupertinoPageRoute<void>(
                builder: (_) => TravelFootprintFullScreenView(
                  pins: controller.footprintPins,
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 16),

        // 2-Tab Showcase Switcher: Public Posts | Private Diary Vault
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: V3Palette.surfaceSubtle,
            borderRadius: BorderRadius.circular(100),
            border: Border.all(color: V3Palette.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: _ModeTab(
                  label: 'Public Posts',
                  selected: !_showPrivateVault,
                  onTap: () => setState(() => _showPrivateVault = false),
                ),
              ),
              Expanded(
                child: _ModeTab(
                  label: 'Private Diary Vault',
                  selected: _showPrivateVault,
                  onTap: () => setState(() => _showPrivateVault = true),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        if (!_showPrivateVault) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final place in profile.visitedPlaces)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: V3Palette.oceanTealSoft,
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: Text(
                    '📍 $place',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: V3Palette.oceanTeal,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 1.15,
            ),
            itemCount: publicPhotos.length,
            itemBuilder: (context, idx) {
              return RepaintBoundary(
                child: V3PhotoAttachmentTile(
                  path: publicPhotos[idx],
                  index: idx,
                  borderRadius: 16,
                  fallbackIcon: Icons.photo_library_outlined,
                ),
              );
            },
          ),
        ] else ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: V3Palette.surfaceSubtle,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.lock_outline_rounded,
                  size: 18,
                  color: V3Palette.obsidian,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Private memories visible only to you.',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: V3Palette.obsidian,
                    ),
                  ),
                ),
                Switch.adaptive(
                  value: vaultLockEnabled,
                  activeTrackColor: V3Palette.oceanTeal,
                  onChanged: (_) => controller.toggleVaultLock(),
                ),
              ],
            ),
          ),
          if (controller.activeUpcomingTrip != null &&
              controller.faceClustersForTrip(controller.activeUpcomingTrip!.id).isNotEmpty)
            PeopleInTripFilterStrip(
              trip: controller.activeUpcomingTrip!,
              clusters: controller.faceClustersForTrip(controller.activeUpcomingTrip!.id),
              activeClusterId:
                  controller.activePersonFilterForTrip(controller.activeUpcomingTrip!.id),
              onSelectCluster: (clusterId) => controller.setPersonFilterForTrip(
                controller.activeUpcomingTrip!.id,
                clusterId,
              ),
              onAssignName: (cluster, memberName) => controller.assignFaceClusterMember(
                tripId: controller.activeUpcomingTrip!.id,
                clusterId: cluster.clusterId,
                memberName: memberName,
              ),
            ),
          for (final entry in privateVault.where((e) {
            final activeTrip = controller.activeUpcomingTrip;
            if (activeTrip == null) return true;
            final activeClusterId = controller.activePersonFilterForTrip(activeTrip.id);
            if (activeClusterId == null) return true;
            final cluster = controller
                .faceClustersForTrip(activeTrip.id)
                .where((c) => c.clusterId == activeClusterId)
                .firstOrNull;
            if (cluster == null) return true;
            return cluster.mediaIds.contains(e.id) ||
                e.photoPaths.any(cluster.mediaIds.contains);
          }))
            RepaintBoundary(
              child: Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: V3Palette.card,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: V3Palette.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Day ${entry.dayNumber} • ${entry.title}',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: V3Palette.obsidian,
                            ),
                          ),
                        ),
                        const Icon(
                          Icons.lock_rounded,
                          size: 14,
                          color: V3Palette.mutedInk,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      entry.bodyNote,
                      style: const TextStyle(
                        fontSize: 13.5,
                        height: 1.45,
                        color: V3Palette.slateInk,
                      ),
                    ),
                    if (entry.locationName != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        '📍 ${entry.locationName}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: V3Palette.oceanTeal,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }

  Future<void> _openAddFriendByKithIdSheet(
    BuildContext context,
    V3SocialController controller,
  ) async {
    final kithIdCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: V3Palette.card,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.viewInsetsOf(ctx).bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Add Friend by Kith ID',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: V3Palette.obsidian,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: kithIdCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Kith ID',
                hintText: 'e.g. KITH-MEERA-88',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Display Name (optional)',
                hintText: 'e.g. Meera Joshi',
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: V3Palette.obsidian,
                minimumSize: const Size.fromHeight(48),
                shape: const StadiumBorder(),
              ),
              onPressed: () {
                final id = kithIdCtrl.text.trim();
                if (id.isEmpty) return;
                controller.addFriendByKithId(id, displayName: nameCtrl.text);
                FocusScope.of(ctx).unfocus();
                Navigator.pop(ctx);
              },
              child: const Text('Add Friend'),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final String value;
  const _StatChip({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: V3Palette.surfaceSubtle,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: V3Palette.obsidian,
              ),
            ),
            Text(
              label,
              style: const TextStyle(fontSize: 11.5, color: V3Palette.mutedInk),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeTab extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _ModeTab({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected ? V3Palette.card : Colors.transparent,
          borderRadius: BorderRadius.circular(100),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? V3Palette.obsidian : V3Palette.mutedInk,
          ),
        ),
      ),
    );
  }
}
