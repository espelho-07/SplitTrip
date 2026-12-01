import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../domain/models/trip.dart';
import '../../engine/on_device_face_clusterer.dart';
import '../../engine/smart_gallery_scanner.dart';
import '../../models/v3_models.dart';
import '../../theme/v3_palette.dart';
import 'v3_photo_widgets.dart';

class SmartGalleryImportBanner extends StatelessWidget {
  final Trip trip;
  final String destinationName;
  final SmartGalleryScanResult scanResult;
  final VoidCallback onReviewTap;

  const SmartGalleryImportBanner({
    super.key,
    required this.trip,
    required this.destinationName,
    required this.scanResult,
    required this.onReviewTap,
  });

  @override
  Widget build(BuildContext context) {
    final total = scanResult.items.length;
    if (!scanResult.permissionGranted || total == 0) {
      return const SizedBox.shrink();
    }

    final fmt = DateFormat('d MMM');
    final startStr = fmt.format(trip.startedAt);
    final endStr = fmt.format(
      trip.completedAt ?? trip.startedAt.add(const Duration(days: 7)),
    );
    final photos = scanResult.photoCount;
    final videos = scanResult.videoCount;
    final photoWord = photos == 1 ? '1 photo' : '$photos photos';
    final videoWord = videos == 1 ? '1 video' : '$videos videos';
    final mediaLabel = videos > 0 ? '$photoWord & $videoWord' : photoWord;

    return RepaintBoundary(
      child: GestureDetector(
        onTap: onReviewTap,
        child: Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: V3Palette.card,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: V3Palette.oceanTeal.withValues(alpha: 0.35)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0D0F172A),
                blurRadius: 14,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: V3Palette.oceanTealSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.auto_awesome_rounded,
                  color: V3Palette.oceanTeal,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Found $mediaLabel from $destinationName ($startStr–$endStr)',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: V3Palette.obsidian,
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'On-device scan • Review & Add to Timeline',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: V3Palette.oceanTeal,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: V3Palette.oceanTeal,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SmartGalleryReviewSheet extends StatefulWidget {
  final Trip trip;
  final String destinationName;
  final SmartGalleryScanResult scanResult;
  final Future<void> Function(
    List<DiscoveredTripMedia> selected,
    DiaryVisibility visibility,
  ) onImport;

  const SmartGalleryReviewSheet({
    super.key,
    required this.trip,
    required this.destinationName,
    required this.scanResult,
    required this.onImport,
  });

  @override
  State<SmartGalleryReviewSheet> createState() => _SmartGalleryReviewSheetState();
}

class _SmartGalleryReviewSheetState extends State<SmartGalleryReviewSheet> {
  late final Set<String> _selectedIds;
  DiaryVisibility _visibility = DiaryVisibility.privateOnly;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    _selectedIds = {for (final item in widget.scanResult.items) item.id};
  }

  @override
  Widget build(BuildContext context) {
    final days = widget.scanResult.groupedByDay.keys.toList()..sort();
    final selectedItems = widget.scanResult.items
        .where((i) => _selectedIds.contains(i.id))
        .toList();

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.55,
      maxChildSize: 0.94,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: const BoxDecoration(
            color: V3Palette.canvas,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: V3Palette.border,
                  borderRadius: BorderRadius.circular(100),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${widget.destinationName} Gallery Memories',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: V3Palette.obsidian,
                            ),
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            '100% on-device • Photos stay local unless shared',
                            style: TextStyle(
                              fontSize: 12,
                              color: V3Palette.mutedInk,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, color: V3Palette.obsidian),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    _PrivacyToggleChip(
                      label: 'Private Diary',
                      icon: Icons.lock_outline_rounded,
                      selected: _visibility == DiaryVisibility.privateOnly,
                      onTap: () => setState(
                        () => _visibility = DiaryVisibility.privateOnly,
                      ),
                    ),
                    const SizedBox(width: 10),
                    _PrivacyToggleChip(
                      label: 'Trip Friends',
                      icon: Icons.group_outlined,
                      selected: _visibility == DiaryVisibility.tripMembers,
                      onTap: () => setState(
                        () => _visibility = DiaryVisibility.tripMembers,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.builder(
                  controller: scrollController,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: days.length,
                  itemBuilder: (context, idx) {
                    final day = days[idx];
                    final items = widget.scanResult.groupedByDay[day] ?? const [];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            'Day $day • ${items.length} ${items.length == 1 ? 'item' : 'items'}',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: V3Palette.obsidian,
                            ),
                          ),
                        ),
                        for (final item in items)
                          _DiscoveredMediaRow(
                            item: item,
                            destinationName: widget.destinationName,
                            selected: _selectedIds.contains(item.id),
                            onToggle: () {
                              setState(() {
                                if (_selectedIds.contains(item.id)) {
                                  _selectedIds.remove(item.id);
                                } else {
                                  _selectedIds.add(item.id);
                                }
                              });
                            },
                          ),
                      ],
                    );
                  },
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: V3Palette.oceanTeal,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: _importing || selectedItems.isEmpty
                          ? null
                          : () async {
                              setState(() => _importing = true);
                              await widget.onImport(selectedItems, _visibility);
                              if (context.mounted) {
                                Navigator.of(context).pop();
                              }
                            },
                      icon: const Icon(Icons.add_photo_alternate_rounded, size: 18),
                      label: Text(
                        _importing
                            ? 'Adding Memories...'
                            : 'Add to Trip Timeline (${selectedItems.length})',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PrivacyToggleChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _PrivacyToggleChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          decoration: BoxDecoration(
            color: selected ? V3Palette.oceanTealSoft : V3Palette.card,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? V3Palette.oceanTeal : V3Palette.border,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? V3Palette.oceanTeal : V3Palette.mutedInk,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: selected ? V3Palette.oceanTeal : V3Palette.obsidian,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DiscoveredMediaRow extends StatelessWidget {
  final DiscoveredTripMedia item;
  final String destinationName;
  final bool selected;
  final VoidCallback onToggle;

  const _DiscoveredMediaRow({
    required this.item,
    required this.destinationName,
    required this.selected,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final timeLabel = DateFormat('d MMM • h:mm a').format(item.capturedAt);
    return GestureDetector(
      onTap: onToggle,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: V3Palette.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? V3Palette.oceanTeal : V3Palette.border,
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 56,
              height: 56,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (item.localPath.contains('/') || item.localPath.contains('\\'))
                    V3PhotoAttachmentTile(
                      path: item.localPath,
                      index: item.tripDay,
                      borderRadius: 12,
                      fallbackIcon: item.isVideo
                          ? Icons.videocam_rounded
                          : Icons.photo_rounded,
                    )
                  else
                    Container(
                      decoration: BoxDecoration(
                        color: V3Palette.oceanTealSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        item.isVideo
                            ? Icons.videocam_rounded
                            : Icons.photo_rounded,
                        color: V3Palette.oceanTeal,
                        size: 24,
                      ),
                    ),
                  if (item.isVideo)
                    const Positioned(
                      right: 4,
                      bottom: 4,
                      child: Icon(
                        Icons.play_circle_fill_rounded,
                        color: V3Palette.obsidian,
                        size: 16,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.matchBadge(destinationName),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: V3Palette.obsidian,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    timeLabel,
                    style: const TextStyle(
                      fontSize: 12,
                      color: V3Palette.mutedInk,
                    ),
                  ),
                ],
              ),
            ),
            Checkbox(
              value: selected,
              activeColor: V3Palette.oceanTeal,
              onChanged: (_) => onToggle(),
            ),
          ],
        ),
      ),
    );
  }
}

class PeopleInTripFilterStrip extends StatelessWidget {
  final Trip trip;
  final List<TripPersonCluster> clusters;
  final String? activeClusterId;
  final ValueChanged<String?> onSelectCluster;
  final void Function(TripPersonCluster cluster, String memberName) onAssignName;

  const PeopleInTripFilterStrip({
    super.key,
    required this.trip,
    required this.clusters,
    required this.activeClusterId,
    required this.onSelectCluster,
    required this.onAssignName,
  });

  @override
  Widget build(BuildContext context) {
    if (clusters.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'People in this Trip',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            color: V3Palette.obsidian,
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _PersonFilterPill(
                label: 'All',
                selected: activeClusterId == null,
                onTap: () => onSelectCluster(null),
              ),
              const SizedBox(width: 8),
              for (int i = 0; i < clusters.length; i++) ...[
                _PersonFilterPill(
                  label: '${clusters[i].displayLabel(i + 1)} (${clusters[i].mediaIds.length})',
                  selected: activeClusterId == clusters[i].clusterId,
                  showTagIcon: clusters[i].assignedMemberName == null,
                  onTap: () => onSelectCluster(
                    activeClusterId == clusters[i].clusterId
                        ? null
                        : clusters[i].clusterId,
                  ),
                  onTagTap: () => _showAssignMemberSheet(context, clusters[i]),
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
      ],
    );
  }

  void _showAssignMemberSheet(BuildContext context, TripPersonCluster cluster) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: V3Palette.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Who is this traveler?',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: V3Palette.obsidian,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final member in trip.members)
                      ActionChip(
                        backgroundColor: V3Palette.oceanTealSoft,
                        side: BorderSide.none,
                        label: Text(
                          member.displayName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: V3Palette.oceanTeal,
                          ),
                        ),
                        onPressed: () {
                          onAssignName(cluster, member.displayName);
                          Navigator.of(sheetCtx).pop();
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PersonFilterPill extends StatelessWidget {
  final String label;
  final bool selected;
  final bool showTagIcon;
  final VoidCallback onTap;
  final VoidCallback? onTagTap;

  const _PersonFilterPill({
    required this.label,
    required this.selected,
    this.showTagIcon = false,
    required this.onTap,
    this.onTagTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? V3Palette.obsidian : V3Palette.card,
          borderRadius: BorderRadius.circular(100),
          border: Border.all(
            color: selected ? V3Palette.obsidian : V3Palette.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.face_retouching_natural_rounded,
              size: 14,
              color: selected ? Colors.white : V3Palette.oceanTeal,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: selected ? Colors.white : V3Palette.obsidian,
              ),
            ),
            if (showTagIcon && onTagTap != null) ...[
              const SizedBox(width: 6),
              GestureDetector(
                onTap: onTagTap,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: V3Palette.oceanTealSoft,
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: const Text(
                    'Tag',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: V3Palette.oceanTeal,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
