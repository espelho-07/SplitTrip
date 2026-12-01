import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/widgets/shimmer_skeleton.dart';
import '../../../domain/models/trip.dart';
import '../../models/v3_models.dart';
import '../../state/v3_social_controller.dart';
import '../../theme/v3_palette.dart';
import '../../widgets/v3_morphing_topic_filter.dart';
import '../../widgets/v3_split_postcard_stack.dart';
import '../recap/trip_cinematic_recap_view.dart';
import '../recap/yearly_wrapped_view.dart';
import '../trip/add_trip_item_v3_page.dart';
import '../widgets/live_postcards_strip.dart';
import '../widgets/v3_photo_widgets.dart';
import '../widgets/v3_post_card.dart';

class ExploreV3View extends StatelessWidget {
  final VoidCallback onOpenTrip;
  final ValueChanged<String> onOpenCommunity;

  const ExploreV3View({
    super.key,
    required this.onOpenTrip,
    required this.onOpenCommunity,
  });

  @override
  Widget build(BuildContext context) {
    final isLoading = context.select<V3SocialController, bool>((c) => c.isLoading);
    final activeTrip =
        context.select<V3SocialController, Trip?>((c) => c.activeUpcomingTrip);
    final feedMode =
        context.select<V3SocialController, V3FeedMode>((c) => c.feedMode);
    final posts =
        context.select<V3SocialController, List<TravelPost>>((c) => c.exploreFeed);
    final moments =
        context.select<V3SocialController, List<TripMoment>>((c) => c.livePostcards);
    final controller = context.read<V3SocialController>();

    if (isLoading && posts.isEmpty) {
      return const TripDetailSkeleton();
    }

    final destKeyword = controller.activeDestinationKeyword;
    final tripGuide = (activeTrip != null &&
            feedMode == V3FeedMode.forActiveTrip &&
            destKeyword != null)
        ? controller.guideSummaryForCommunity(destKeyword.toLowerCase())
        : null;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 100),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Roamore',
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.9,
                  color: V3Palette.obsidian,
                ),
              ),
            ),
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
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: V3Palette.oceanTealSoft,
                  borderRadius: BorderRadius.circular(100),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.auto_awesome_rounded,
                      size: 14,
                      color: V3Palette.oceanTeal,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${DateTime.now().year} Wrapped',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: V3Palette.oceanTeal,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: V3Palette.obsidian,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              ),
              onPressed: () => _openCreatePostSheet(context, controller),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('Post', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        const SizedBox(height: 14),

        const Text(
          'Live Postcards',
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
            color: V3Palette.obsidian,
          ),
        ),
        const SizedBox(height: 8),
        LivePostcardsStrip(
          moments: moments,
          onDropMoment: () => _openDropMomentSheet(context, controller),
          onOpenViewer: (idx) => _openPostcardViewer(context, controller, moments, idx),
        ),
        const SizedBox(height: 14),

        if (activeTrip != null) ...[
          InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onOpenTrip,
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF000000), Color(0xFF111827)],
                ),
                borderRadius: BorderRadius.circular(22),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x220F172A),
                    blurRadius: 20,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(activeTrip.emoji, style: const TextStyle(fontSize: 22)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Upcoming: ${activeTrip.name} • Open Diary & Expense Split',
                          style: const TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: V3Palette.oceanTeal,
                          borderRadius: BorderRadius.circular(100),
                        ),
                        child: const Text(
                          'Active Trip',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      GestureDetector(
                        onTap: () {
                          Navigator.push(
                            context,
                            CupertinoPageRoute<void>(
                              builder: (_) => ChangeNotifierProvider.value(
                                value: controller,
                                child: AddTripItemV3Page(
                                  trip: activeTrip,
                                  initialTab: AddTripStudioTab.liveMoment,
                                ),
                              ),
                            ),
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: V3Palette.porcelain.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: const Text(
                            '+ Studio',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: V3Palette.porcelain,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Tracked: ${CurrencyFormatter.formatPaise(controller.balanceForTrip(activeTrip).totalTripSpentInPaise, currencyCode: activeTrip.currencyCode)}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: V3Palette.stormyTealLight,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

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
                  child: _FeedSegmentButton(
                    label: 'For ${activeTrip.name}',
                    selected: feedMode == V3FeedMode.forActiveTrip,
                    onTap: () => controller.setFeedMode(V3FeedMode.forActiveTrip),
                  ),
                ),
                Expanded(
                  child: _FeedSegmentButton(
                    label: 'Explore All',
                    selected: feedMode == V3FeedMode.exploreAll,
                    onTap: () => controller.setFeedMode(V3FeedMode.exploreAll),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: V3MorphingTopicFilter<V3FeedMode>(
              prefixLabel: 'Feed Focus',
              selectedValue: feedMode,
              onSelected: controller.setFeedMode,
              options: [
                V3TopicFilterOption(
                  value: V3FeedMode.forActiveTrip,
                  label: 'Feed: ${activeTrip.name}',
                  icon: Icons.flight_takeoff_rounded,
                ),
                const V3TopicFilterOption(
                  value: V3FeedMode.exploreAll,
                  label: 'Feed: Explore All',
                  icon: Icons.public_rounded,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          V3SplitPostcardStack(
            badgeLabel: 'Trip Story',
            title: '${activeTrip.name} Highlights',
            subtitle: 'Tap to fan postcards & watch recap',
            cards: [
              V3PostcardPreviewItem(
                title: activeTrip.name,
                subtitle: 'Day 1',
                gradientIndex: 0,
              ),
              const V3PostcardPreviewItem(
                title: 'Beach Sunset',
                subtitle: 'Moments',
                gradientIndex: 1,
              ),
              const V3PostcardPreviewItem(
                title: 'Group Splits',
                subtitle: 'Settled',
                gradientIndex: 2,
              ),
            ],
            onLaunchRecap: () {
              final recap = controller.buildTripRecap(activeTrip);
              Navigator.push(
                context,
                CupertinoPageRoute<void>(
                  fullscreenDialog: true,
                  builder: (_) => TripCinematicRecapView(recap: recap),
                ),
              );
            },
          ),
          if (tripGuide != null && tripGuide.packingEssentials.isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: V3Palette.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: V3Palette.border),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.backpack_outlined,
                    size: 18,
                    color: V3Palette.oceanTeal,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Packing tip: ${tripGuide.packingEssentials.first}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: V3Palette.slateInk,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 18),
        ] else ...[
          const Text(
            'Explore trending destinations, saved places & travel stories',
            style: TextStyle(fontSize: 14, color: V3Palette.mutedInk),
          ),
          const SizedBox(height: 16),
        ],

        for (final post in posts)
          V3PostCard(
            post: post,
            onVote: (delta) => controller.votePost(post.id, delta),
            onToggleSave: () => controller.toggleSavePost(post.id),
            onDestinationTap: () => onOpenCommunity(post.destinationSlug),
          ),
      ],
    );
  }

  Future<void> _openCreatePostSheet(
    BuildContext context,
    V3SocialController controller,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => CreateTravelPostSheet(
        defaultDestination: controller.activeDestinationKeyword ?? 'Goa',
        onPublish: (dest, tag, title, caption, photoPaths) {
          controller.publishTravelPost(
            destinationName: dest,
            tag: tag,
            title: title,
            caption: caption,
            photoPaths: photoPaths,
          );
          Navigator.pop(sheetCtx);
        },
      ),
    );
  }

  Future<void> _openDropMomentSheet(
    BuildContext context,
    V3SocialController controller,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => DropMomentSheet(
        defaultDestination: controller.activeDestinationKeyword ?? 'Goa',
        onDrop: ({
          required String locationSpot,
          required String caption,
          required String photoPath,
          required MomentVisibility visibility,
        }) {
          controller.dropMoment(
            locationSpot: locationSpot,
            caption: caption,
            photoPath: photoPath,
            visibility: visibility,
          );
          Navigator.pop(sheetCtx);
        },
      ),
    );
  }

  void _openPostcardViewer(
    BuildContext context,
    V3SocialController controller,
    List<TripMoment> moments,
    int initialIndex,
  ) {
    Navigator.push(
      context,
      CupertinoPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => ChangeNotifierProvider.value(
          value: controller,
          child: PostcardViewerSheet(
            moments: moments,
            initialIndex: initialIndex,
          ),
        ),
      ),
    );
  }
}

class CreateTravelPostSheet extends StatefulWidget {
  final String defaultDestination;
  final List<String> initialPhotoPaths;
  final void Function(
    String destination,
    V3PostTag tag,
    String title,
    String caption,
    List<String> photoPaths,
  )? onPublish;

  const CreateTravelPostSheet({
    super.key,
    this.defaultDestination = 'Goa',
    this.initialPhotoPaths = const [],
    this.onPublish,
  });

  @override
  State<CreateTravelPostSheet> createState() => _CreateTravelPostSheetState();
}

class _CreateTravelPostSheetState extends State<CreateTravelPostSheet> {
  late final TextEditingController _destController;
  final _titleController = TextEditingController();
  final _captionController = TextEditingController();
  V3PostTag _selectedTag = V3PostTag.hiddenGem;
  late List<String> _photoPaths;

  @override
  void initState() {
    super.initState();
    _destController = TextEditingController(text: widget.defaultDestination);
    _photoPaths = [...widget.initialPhotoPaths];
  }

  @override
  void dispose() {
    _destController.dispose();
    _titleController.dispose();
    _captionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: V3Palette.card,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Create Travel Post',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: V3Palette.obsidian,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _destController,
              decoration: const InputDecoration(
                labelText: 'Destination',
                hintText: 'e.g. Goa, Manali, Spiti Valley',
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final tag in V3PostTag.values)
                  ChoiceChip(
                    label: Text(tag.hashtag),
                    selected: _selectedTag == tag,
                    onSelected: (_) => setState(() => _selectedTag = tag),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Headline',
                hintText: 'e.g. Quiet sunset cliff spot',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _captionController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Notes & tips',
                hintText: 'Share practical details for travelers...',
              ),
            ),
            const SizedBox(height: 12),
            V3PhotoPickerStrip(
              photoPaths: _photoPaths,
              onChanged: (paths) => setState(() => _photoPaths = paths),
            ),
            const SizedBox(height: 14),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: V3Palette.obsidian,
                minimumSize: const Size.fromHeight(48),
                shape: const StadiumBorder(),
              ),
              onPressed: () {
                final dest = _destController.text.trim();
                final title = _titleController.text.trim();
                final caption = _captionController.text.trim();
                if (dest.isEmpty || title.isEmpty || caption.isEmpty) return;
                FocusScope.of(context).unfocus();
                if (widget.onPublish != null) {
                  widget.onPublish!(dest, _selectedTag, title, caption, _photoPaths);
                } else {
                  Navigator.pop(context);
                }
              },
              child: const Text('Publish Post'),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeedSegmentButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FeedSegmentButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected ? V3Palette.card : Colors.transparent,
          borderRadius: BorderRadius.circular(100),
          boxShadow: selected
              ? const [
                  BoxShadow(
                    color: Color(0x0D0F172A),
                    blurRadius: 8,
                    offset: Offset(0, 2),
                  ),
                ]
              : null,
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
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
