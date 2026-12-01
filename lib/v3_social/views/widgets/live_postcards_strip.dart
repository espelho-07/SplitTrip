import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/v3_models.dart';
import '../../state/v3_social_controller.dart';
import '../../theme/v3_palette.dart';
import 'v3_photo_widgets.dart';

/// Curated editorial gradients for offline-seeded Live Postcards (zero pink).
List<Color> _postcardGradientColors(String photoPath) {
  final idx = int.tryParse(photoPath.replaceFirst('gradient:', '')) ?? 0;
  return switch (idx % 4) {
    0 => const [Color(0xFF000000), Color(0xFF111827)],
    1 => const [Color(0xFF3C6E71), Color(0xFF284B4D)],
    2 => const [Color(0xFF415D43), Color(0xFF111827)],
    _ => const [Color(0xFF3C6E71), Color(0xFF111827)],
  };
}

/// Horizontal `164dp`-tall "Live Postcards" carousel at the top of [ExploreV3View].
class LivePostcardsStrip extends StatelessWidget {
  final List<TripMoment> moments;
  final VoidCallback onDropMoment;
  final void Function(int index) onOpenViewer;

  const LivePostcardsStrip({
    super.key,
    required this.moments,
    required this.onDropMoment,
    required this.onOpenViewer,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 164,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: moments.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, idx) {
          if (idx == 0) {
            return _DropMomentCard(onTap: onDropMoment);
          }
          final moment = moments[idx - 1];
          return _LivePostcardTile(
            moment: moment,
            onTap: () => onOpenViewer(idx - 1),
          );
        },
      ),
    );
  }
}

class _DropMomentCard extends StatelessWidget {
  final VoidCallback onTap;

  const _DropMomentCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 112,
          height: 156,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: V3Palette.card,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: V3Palette.border, width: 1.4),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0A0F172A),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: const BoxDecoration(
                  color: V3Palette.oceanTealSoft,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.add_a_photo_outlined,
                  color: V3Palette.oceanTeal,
                  size: 20,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Drop a\nMoment',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                  color: V3Palette.obsidian,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LivePostcardTile extends StatelessWidget {
  final TripMoment moment;
  final VoidCallback onTap;

  const _LivePostcardTile({
    required this.moment,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isGradient = moment.photoPath.startsWith('gradient:');

    return RepaintBoundary(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 112,
          height: 156,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: moment.isViewed ? V3Palette.border : V3Palette.oceanTeal,
              width: moment.isViewed ? 1 : 1.5,
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x140F172A),
                blurRadius: 12,
                offset: Offset(0, 5),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (isGradient)
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: _postcardGradientColors(moment.photoPath),
                    ),
                  ),
                )
              else
                V3PhotoAttachmentTile(
                  path: moment.photoPath,
                  borderRadius: 0,
                ),
              // Subtle dark bottom scrim
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x260F172A),
                      Colors.transparent,
                      Color(0xD90F172A),
                    ],
                    stops: [0.0, 0.45, 1.0],
                  ),
                ),
              ),
              // Top-left mini author avatar pill + top-right unread dot
              Positioned(
                top: 8,
                left: 8,
                right: 8,
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xB30F172A),
                        borderRadius: BorderRadius.circular(100),
                      ),
                      child: Text(
                        moment.authorName,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const Spacer(),
                    if (!moment.isViewed)
                      Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: V3Palette.oceanTeal,
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
              ),
              // Bottom location spot & 1-line caption
              Positioned(
                left: 8,
                right: 8,
                bottom: 8,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '📍 ${moment.locationSpot}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      moment.caption,
                      style: const TextStyle(
                        fontSize: 10,
                        color: Color(0xFFE2E8F0),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Modal bottom sheet to drop a Live Postcard moment.
class DropMomentSheet extends StatefulWidget {
  final String defaultDestination;
  final void Function({
    required String locationSpot,
    required String caption,
    required String photoPath,
    required MomentVisibility visibility,
  }) onDrop;

  const DropMomentSheet({
    super.key,
    this.defaultDestination = 'Goa',
    required this.onDrop,
  });

  @override
  State<DropMomentSheet> createState() => _DropMomentSheetState();
}

class _DropMomentSheetState extends State<DropMomentSheet> {
  final _spotController = TextEditingController();
  final _captionController = TextEditingController();
  MomentVisibility _visibility = MomentVisibility.tripOnly;
  List<String> _photos = const [];

  @override
  void dispose() {
    _spotController.dispose();
    _captionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: V3Palette.card,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          18,
          20,
          MediaQuery.viewInsetsOf(context).bottom + 24,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Drop a Live Postcard',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: V3Palette.obsidian,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _spotController,
                decoration: InputDecoration(
                  labelText: 'Spot Name',
                  hintText: 'e.g. ${widget.defaultDestination} Cliff Point',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _captionController,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: '1-Line Micro-Note',
                  hintText: 'e.g. Calm morning breeze & iced coffee',
                ),
              ),
              const SizedBox(height: 8),
              V3PhotoPickerStrip(
                photoPaths: _photos,
                onChanged: (paths) => setState(() => _photos = paths),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final v in MomentVisibility.values)
                    ChoiceChip(
                      label: Text(v.label),
                      selected: _visibility == v,
                      onSelected: (_) => setState(() => _visibility = v),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: V3Palette.obsidian,
                  minimumSize: const Size.fromHeight(48),
                  shape: const StadiumBorder(),
                ),
                onPressed: () {
                  final spot = _spotController.text.trim();
                  if (spot.isEmpty) return;
                  final note = _captionController.text.trim();
                  FocusScope.of(context).unfocus();
                  widget.onDrop(
                    locationSpot: spot,
                    caption: note.isEmpty ? 'Live from $spot' : note,
                    photoPath: _photos.firstOrNull ?? 'gradient:1',
                    visibility: _visibility,
                  );
                },
                child: const Text('Drop Postcard'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Full-screen tap-to-advance / swipe-to-dismiss Postcard Viewer
/// with 1-tap `+ Save Spot to My Trip`.
class PostcardViewerSheet extends StatefulWidget {
  final List<TripMoment> moments;
  final int initialIndex;

  const PostcardViewerSheet({
    super.key,
    required this.moments,
    this.initialIndex = 0,
  });

  @override
  State<PostcardViewerSheet> createState() => _PostcardViewerSheetState();
}

class _PostcardViewerSheetState extends State<PostcardViewerSheet> {
  late int _index;
  final Set<String> _savedSpotIds = {};

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.moments.length - 1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<V3SocialController>().markMomentViewed(widget.moments[_index].id);
    });
  }

  void _step(int delta) {
    final next = _index + delta;
    if (next < 0) return;
    if (next >= widget.moments.length) {
      Navigator.pop(context);
      return;
    }
    setState(() => _index = next);
    context.read<V3SocialController>().markMomentViewed(widget.moments[next].id);
  }

  String _relativeTime(DateTime createdAt) {
    final diff = DateTime.now().difference(createdAt);
    if (diff.inMinutes < 60) return '${diff.inMinutes.clamp(1, 59)}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  @override
  Widget build(BuildContext context) {
    final moment = widget.moments[_index];
    final isGradient = moment.photoPath.startsWith('gradient:');
    final isSaved = _savedSpotIds.contains(moment.id);

    return Scaffold(
      backgroundColor: V3Palette.obsidian,
      body: Dismissible(
        key: const ValueKey('postcard_viewer_dismiss'),
        direction: DismissDirection.down,
        onDismissed: (_) => Navigator.pop(context),
        child: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (isGradient)
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: _postcardGradientColors(moment.photoPath),
                    ),
                  ),
                )
              else
                V3PhotoAttachmentTile(
                  path: moment.photoPath,
                  borderRadius: 0,
                ),
              // Tap zones (left = back, right = next)
              Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () => _step(-1),
                      child: const SizedBox.expand(),
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () => _step(1),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ],
              ),
              // Top segmented progress + header
              Positioned(
                top: 12,
                left: 16,
                right: 16,
                child: Column(
                  children: [
                    Row(
                      children: [
                        for (int i = 0; i < widget.moments.length; i++)
                          Expanded(
                            child: Container(
                              height: 3,
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              decoration: BoxDecoration(
                                color: i <= _index
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.3),
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 16,
                          backgroundColor: V3Palette.oceanTeal,
                          child: Text(
                            moment.authorName[0].toUpperCase(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${moment.authorName} • ${moment.destinationSlug.toUpperCase()}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                              Text(
                                _relativeTime(moment.createdAt),
                                style: const TextStyle(
                                  color: Color(0xFFCBD5E1),
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close_rounded, color: Colors.white),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              // Bottom editorial caption + "+ Save Spot to My Trip" CTA
              Positioned(
                left: 18,
                right: 18,
                bottom: 24,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xCC0F172A),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0x33FFFFFF)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '📍 ${moment.locationSpot}',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        moment.caption,
                        style: const TextStyle(
                          fontSize: 13.5,
                          color: Color(0xFFE2E8F0),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: isSaved
                                ? V3Palette.emerald
                                : V3Palette.oceanTeal,
                            foregroundColor: Colors.white,
                            shape: const StadiumBorder(),
                          ),
                          onPressed: isSaved
                              ? null
                              : () {
                                  final ok = context
                                      .read<V3SocialController>()
                                      .saveSpotFromMomentToActiveTrip(moment);
                                  if (ok) {
                                    setState(() => _savedSpotIds.add(moment.id));
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Saved ${moment.locationSpot} to Plan & Places!',
                                        ),
                                      ),
                                    );
                                  }
                                },
                          icon: Icon(
                            isSaved
                                ? Icons.check_circle_rounded
                                : Icons.bookmark_add_outlined,
                            size: 17,
                          ),
                          label: Text(
                            isSaved
                                ? 'Saved to My Trip ✓'
                                : '+ Save Spot to My Trip',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ],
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
