import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../models/v3_models.dart';
import '../../state/v3_social_controller.dart';
import '../../theme/v3_palette.dart';
import '../../widgets/v3_morphing_topic_filter.dart';
import '../explore/explore_v3_view.dart';
import '../widgets/v3_post_card.dart';
import 'destination_highlights_reel.dart';

class CommunityDetailV3View extends StatefulWidget {
  final String communityId;

  const CommunityDetailV3View({super.key, required this.communityId});

  @override
  State<CommunityDetailV3View> createState() => _CommunityDetailV3ViewState();
}

class _CommunityDetailV3ViewState extends State<CommunityDetailV3View> {
  V3CommunitySort _sort = V3CommunitySort.hot;
  V3PostTag? _selectedTopic;
  bool _guideExpanded = true;
  int _guideTabIndex = 0; // 0: Packing, 1: Places, 2: Stays, 3: Activities

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<V3SocialController>();
    final community = controller.communityById(widget.communityId) ??
        controller.communityBySlug(widget.communityId) ??
        controller.communities.first;
    final posts = controller.postsForCommunity(community.slug, sort: _sort);
    final summary = controller.guideSummaryForCommunity(community.slug);
    final buckets = controller.highlightBucketsForDestination(community.slug);

    return Scaffold(
      backgroundColor: V3Palette.canvas,
      appBar: AppBar(
        title: Text('${community.name} Community'),
        actions: [
          IconButton(
            tooltip: 'Post tip',
            icon: const Icon(Icons.add_circle_outline_rounded),
            onPressed: () async {
              await showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (sheetCtx) => CreateTravelPostSheet(
                  defaultDestination: community.name,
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
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
        children: [
          // Prominent "Wanna know places in [Destination]?" CTA
          GestureDetector(
            onTap: () {
              showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (_) => ChangeNotifierProvider.value(
                  value: controller,
                  child: DestinationHighlightsSheet(community: community),
                ),
              );
            },
            child: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF000000), Color(0xFF3C6E71)],
                ),
                borderRadius: BorderRadius.circular(20),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x1F0F172A),
                    blurRadius: 16,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Wanna know places in ${community.name}?',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Tap to watch Must-Visit Places, Must-Try Food, Hidden Gems & Things to Do',
                          style: TextStyle(
                            color: Color(0xFFE2E8F0),
                            fontSize: 12.5,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    width: 40,
                    height: 40,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: V3Palette.obsidian,
                      size: 24,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          HighlightCategoryReel(
            buckets: buckets,
            onSelectCategory: (cat) {
              Navigator.push(
                context,
                CupertinoPageRoute<void>(
                  fullscreenDialog: true,
                  builder: (_) => ChangeNotifierProvider.value(
                    value: controller,
                    child: DestinationHighlightStoryPlayer(
                      destinationName: community.name,
                      destinationSlug: community.slug,
                      initialCategory: cat,
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 16),

          _PlaceGuideCard(
            community: community,
            summary: summary,
            expanded: _guideExpanded,
            selectedTab: _guideTabIndex,
            onToggleExpand: () => setState(() => _guideExpanded = !_guideExpanded),
            onSelectTab: (idx) => setState(() => _guideTabIndex = idx),
          ),
          const SizedBox(height: 18),

          Row(
            children: [
              const Text(
                'Community Posts',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: V3Palette.obsidian,
                ),
              ),
              const Spacer(),
              for (final s in V3CommunitySort.values) ...[
                _SortPill(
                  label: s.label,
                  selected: _sort == s,
                  onTap: () => setState(() => _sort = s),
                ),
                const SizedBox(width: 6),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: V3MorphingTopicFilter<V3PostTag?>(
              prefixLabel: 'Filter by Topic',
              selectedValue: _selectedTopic,
              onSelected: (tag) => setState(() => _selectedTopic = tag),
              options: const [
                V3TopicFilterOption<V3PostTag?>(
                  value: null,
                  label: 'All Topics',
                  icon: Icons.layers_outlined,
                ),
                V3TopicFilterOption<V3PostTag?>(
                  value: V3PostTag.story,
                  label: 'Must-Visit',
                  icon: Icons.place_outlined,
                ),
                V3TopicFilterOption<V3PostTag?>(
                  value: V3PostTag.food,
                  label: 'Must-Try Food',
                  icon: Icons.restaurant_outlined,
                ),
                V3TopicFilterOption<V3PostTag?>(
                  value: V3PostTag.hiddenGem,
                  label: 'Hidden Gems',
                  icon: Icons.auto_awesome_outlined,
                ),
                V3TopicFilterOption<V3PostTag?>(
                  value: V3PostTag.activity,
                  label: 'Things to Do',
                  icon: Icons.kayaking_outlined,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          for (final post in posts.where(
            (p) => _selectedTopic == null || p.categoryTag == _selectedTopic,
          ))
            V3PostCard(
              post: post,
              onVote: (delta) => controller.votePost(post.id, delta),
              onToggleSave: () => controller.toggleSavePost(post.id),
            ),
        ],
      ),
    );
  }
}

class _PlaceGuideCard extends StatelessWidget {
  final DestinationCommunity community;
  final CommunityGuideSummary summary;
  final bool expanded;
  final int selectedTab;
  final VoidCallback onToggleExpand;
  final ValueChanged<int> onSelectTab;

  const _PlaceGuideCard({
    required this.community,
    required this.summary,
    required this.expanded,
    required this.selectedTab,
    required this.onToggleExpand,
    required this.onSelectTab,
  });

  @override
  Widget build(BuildContext context) {
    const tabs = ['Packing', 'Places', 'Stays', 'Activities'];

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: V3Palette.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: V3Palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: onToggleExpand,
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: V3Palette.oceanTealSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.auto_awesome_rounded,
                    size: 18,
                    color: V3Palette.oceanTeal,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${community.name} Place Guide',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: V3Palette.obsidian,
                        ),
                      ),
                      Text(
                        'Auto-curated from ${summary.totalItems} top-voted tips',
                        style: const TextStyle(
                          fontSize: 12,
                          color: V3Palette.mutedInk,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  expanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  color: V3Palette.mutedInk,
                ),
              ],
            ),
          ),
          if (expanded) ...[
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (int i = 0; i < tabs.length; i++) ...[
                    GestureDetector(
                      onTap: () => onSelectTab(i),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: selectedTab == i
                              ? V3Palette.obsidian
                              : V3Palette.surfaceSubtle,
                          borderRadius: BorderRadius.circular(100),
                        ),
                        child: Text(
                          tabs[i],
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: selectedTab == i
                                ? Colors.white
                                : V3Palette.mutedInk,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (selectedTab == 0)
              _buildBulletList(
                summary.packingEssentials,
                emptyLabel: 'No packing tips yet — post with #Packing.',
              )
            else if (selectedTab == 1)
              _buildPlacesList(summary.mustVisitPlaces)
            else if (selectedTab == 2)
              _buildBulletList(
                summary.recommendedStays,
                emptyLabel: 'No stay tips yet — post with #Stay.',
              )
            else
              _buildActivitiesList(summary.topActivities),
          ],
        ],
      ),
    );
  }

  Widget _buildBulletList(List<String> items, {required String emptyLabel}) {
    if (items.isEmpty) {
      return Text(
        emptyLabel,
        style: const TextStyle(fontSize: 13, color: V3Palette.mutedInk),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              '• $item',
              style: const TextStyle(fontSize: 13, color: V3Palette.slateInk),
            ),
          ),
      ],
    );
  }

  Widget _buildPlacesList(List<PlaceRecommendation> places) {
    if (places.isEmpty) {
      return const Text(
        'No places yet — post with #HiddenGem.',
        style: TextStyle(fontSize: 13, color: V3Palette.mutedInk),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final p in places)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: V3Palette.oceanTealSoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    p.tag,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: V3Palette.oceanTeal,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${p.name} — ${p.shortTip}',
                    style: const TextStyle(fontSize: 13, color: V3Palette.slateInk),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildActivitiesList(List<ActivityTip> activities) {
    if (activities.isEmpty) {
      return const Text(
        'No activities yet — post with #Activity.',
        style: TextStyle(fontSize: 13, color: V3Palette.mutedInk),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final a in activities)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '• ${a.title}',
                    style: const TextStyle(fontSize: 13, color: V3Palette.slateInk),
                  ),
                ),
                if (a.budgetInPaise > 0)
                  Text(
                    '~${CurrencyFormatter.formatPaise(a.budgetInPaise, currencyCode: 'INR')}/person',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: V3Palette.oceanTeal,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _SortPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SortPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? V3Palette.obsidian : V3Palette.surfaceSubtle,
          borderRadius: BorderRadius.circular(100),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : V3Palette.mutedInk,
          ),
        ),
      ),
    );
  }
}
