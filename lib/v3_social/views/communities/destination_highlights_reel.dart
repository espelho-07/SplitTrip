import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/v3_models.dart';
import '../../state/v3_social_controller.dart';
import '../../theme/v3_palette.dart';
import '../widgets/v3_photo_widgets.dart';

IconData iconForHighlightCategory(HighlightCategory category) {
  return switch (category) {
    HighlightCategory.mustVisit => Icons.explore_outlined,
    HighlightCategory.mustTryFood => Icons.restaurant_outlined,
    HighlightCategory.hiddenGems => Icons.auto_awesome_outlined,
    HighlightCategory.thingsToDo => Icons.kayaking_outlined,
    HighlightCategory.bestStays => Icons.hotel_outlined,
    HighlightCategory.packingTips => Icons.backpack_outlined,
  };
}

/// Horizontal Highlight Capsules strip for a destination community.
class HighlightCategoryReel extends StatelessWidget {
  final List<HighlightCategoryBucket> buckets;
  final ValueChanged<HighlightCategory> onSelectCategory;

  const HighlightCategoryReel({
    super.key,
    required this.buckets,
    required this.onSelectCategory,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 112,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: buckets.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, idx) {
          final bucket = buckets[idx];
          return RepaintBoundary(
            child: GestureDetector(
              onTap: () => onSelectCategory(bucket.category),
              child: Container(
                width: 116,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: V3Palette.card,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: idx.isEven ? V3Palette.obsidian : V3Palette.oceanTeal,
                    width: 1.4,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x0A0F172A),
                      blurRadius: 10,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: idx.isEven
                                ? V3Palette.surfaceSubtle
                                : V3Palette.oceanTealSoft,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            iconForHighlightCategory(bucket.category),
                            size: 16,
                            color: idx.isEven
                                ? V3Palette.obsidian
                                : V3Palette.oceanTeal,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${bucket.storyCount}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: V3Palette.oceanTeal,
                          ),
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          bucket.category.title,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: V3Palette.obsidian,
                            height: 1.15,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${bucket.storyCount} stories',
                          style: const TextStyle(
                            fontSize: 10,
                            color: V3Palette.mutedInk,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Discovery Hub sheet opened from "Wanna know places in [Destination]?".
class DestinationHighlightsSheet extends StatelessWidget {
  final DestinationCommunity community;

  const DestinationHighlightsSheet({super.key, required this.community});

  @override
  Widget build(BuildContext context) {
    final controller = context.read<V3SocialController>();
    final buckets = controller.highlightBucketsForDestination(community.slug);

    return Material(
      color: V3Palette.canvas,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${community.name} Highlights',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: V3Palette.obsidian,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              HighlightCategoryReel(
                buckets: buckets,
                onSelectCategory: (cat) {
                  Navigator.pop(context);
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
              const Text(
                'Pick any category capsule above to launch the infinite story reel.',
                style: TextStyle(fontSize: 13, color: V3Palette.mutedInk),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Full-screen infinite / lazy-paginated Story Reel Player across Highlight categories.
class DestinationHighlightStoryPlayer extends StatefulWidget {
  final String destinationName;
  final String destinationSlug;
  final HighlightCategory initialCategory;

  const DestinationHighlightStoryPlayer({
    super.key,
    required this.destinationName,
    required this.destinationSlug,
    this.initialCategory = HighlightCategory.mustVisit,
  });

  @override
  State<DestinationHighlightStoryPlayer> createState() =>
      _DestinationHighlightStoryPlayerState();
}

class _DestinationHighlightStoryPlayerState
    extends State<DestinationHighlightStoryPlayer>
    with SingleTickerProviderStateMixin {
  late HighlightCategory _activeCategory;
  late PageController _pageController;
  late AnimationController _progressController;
  final List<HighlightStoryItem> _stories = [];
  final Set<String> _savedStoryIds = {};
  int _currentIndex = 0;
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _activeCategory = widget.initialCategory;
    _pageController = PageController();
    _progressController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 5),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          _advance(1);
        }
      });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadCategory(_activeCategory);
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    _progressController.dispose();
    super.dispose();
  }

  void _loadCategory(HighlightCategory category) {
    final controller = context.read<V3SocialController>();
    final page = controller.loadMoreHighlightStories(
      widget.destinationSlug,
      category,
      offset: 0,
      limit: 6,
    );
    setState(() {
      _activeCategory = category;
      _stories
        ..clear()
        ..addAll(page);
      _currentIndex = 0;
      _hasMore = page.length >= 6;
    });
    if (_pageController.hasClients) {
      _pageController.jumpToPage(0);
    }
    _progressController.forward(from: 0);
  }

  void _loadNextPageIfNeeded(int index) {
    if (!_hasMore || index < _stories.length - 2) return;
    final controller = context.read<V3SocialController>();
    final more = controller.loadMoreHighlightStories(
      widget.destinationSlug,
      _activeCategory,
      offset: _stories.length,
      limit: 6,
    );
    if (more.isEmpty) {
      _hasMore = false;
      return;
    }
    setState(() {
      _stories.addAll(more);
      _hasMore = more.length >= 6;
    });
  }

  void _advance(int delta) {
    if (_stories.isEmpty) {
      _advanceCategory(1);
      return;
    }
    final next = _currentIndex + delta;
    if (next < 0) {
      _advanceCategory(-1);
      return;
    }
    if (next >= _stories.length) {
      _advanceCategory(1);
      return;
    }
    _loadNextPageIfNeeded(next);
    setState(() => _currentIndex = next);
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        next,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
    _progressController.forward(from: 0);
  }

  void _advanceCategory(int delta) {
    const cats = HighlightCategory.values;
    final idx = cats.indexOf(_activeCategory);
    final nextIdx = idx + delta;
    if (nextIdx < 0 || nextIdx >= cats.length) {
      Navigator.pop(context);
      return;
    }
    _loadCategory(cats[nextIdx]);
  }

  List<Color> _gradientFor(int index) {
    return switch (index % 4) {
      0 => const [Color(0xFF000000), Color(0xFF111827)],
      1 => const [Color(0xFF3C6E71), Color(0xFF284B4D)],
      2 => const [Color(0xFF415D43), Color(0xFF111827)],
      _ => const [Color(0xFF3C6E71), Color(0xFF000000)],
    };
  }

  @override
  Widget build(BuildContext context) {
    final currentStory =
        _stories.isNotEmpty ? _stories[_currentIndex.clamp(0, _stories.length - 1)] : null;
    final isSaved = currentStory != null && _savedStoryIds.contains(currentStory.id);

    return Scaffold(
      backgroundColor: V3Palette.obsidian,
      body: Dismissible(
        key: const ValueKey('highlight_story_dismiss'),
        direction: DismissDirection.down,
        onDismissed: (_) => Navigator.pop(context),
        child: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (_stories.isNotEmpty)
                PageView.builder(
                  controller: _pageController,
                  itemCount: _stories.length,
                  onPageChanged: (idx) {
                    _loadNextPageIfNeeded(idx);
                    setState(() => _currentIndex = idx);
                    _progressController.forward(from: 0);
                  },
                  itemBuilder: (context, idx) {
                    final story = _stories[idx];
                    final isRealMedia = story.photoPath.contains('/') ||
                        story.photoPath.contains('\\') ||
                        story.photoPath.startsWith('http');
                    return RepaintBoundary(
                      child: AnimatedBuilder(
                        animation: _progressController,
                        builder: (context, child) {
                          final scale = idx == _currentIndex
                              ? 1.0 + (0.06 * _progressController.value)
                              : 1.0;
                          return Transform.scale(scale: scale, child: child);
                        },
                        child: isRealMedia
                            ? V3PhotoAttachmentTile(
                                path: story.photoPath,
                                borderRadius: 0,
                              )
                            : Container(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: _gradientFor(idx),
                                  ),
                                ),
                              ),
                      ),
                    );
                  },
                ),

              // Dark Editorial Scrim
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xB30F172A),
                      Color(0x260F172A),
                      Color(0xE60F172A),
                    ],
                    stops: [0.0, 0.45, 1.0],
                  ),
                ),
              ),

              // Tap-left/right & long-press pause
              Positioned.fill(
                top: 112,
                bottom: 185,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onLongPressStart: (_) => _progressController.stop(),
                  onLongPressEnd: (_) => _progressController.forward(),
                  child: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: () => _advance(-1),
                          child: const SizedBox.expand(),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: () => _advance(1),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Top Progress, Header & Category Switcher Pills
              Positioned(
                top: 10,
                left: 14,
                right: 14,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_stories.isNotEmpty)
                      AnimatedBuilder(
                        animation: _progressController,
                        builder: (context, _) => Row(
                          children: [
                            for (int i = 0; i < _stories.length; i++)
                              Expanded(
                                child: Container(
                                  height: 3,
                                  margin: const EdgeInsets.symmetric(horizontal: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.28),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: FractionallySizedBox(
                                    alignment: Alignment.centerLeft,
                                    widthFactor: i < _currentIndex
                                        ? 1.0
                                        : (i == _currentIndex
                                            ? _progressController.value
                                            : 0.0),
                                    child: Container(color: Colors.white),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${widget.destinationName} • ${_activeCategory.title}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close_rounded, color: Colors.white),
                        ),
                      ],
                    ),
                    SizedBox(
                      height: 34,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: HighlightCategory.values.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 6),
                        itemBuilder: (_, idx) {
                          final cat = HighlightCategory.values[idx];
                          final selected = cat == _activeCategory;
                          return GestureDetector(
                            onTap: () => _loadCategory(cat),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: selected
                                    ? V3Palette.oceanTeal
                                    : const Color(0x33FFFFFF),
                                borderRadius: BorderRadius.circular(100),
                              ),
                              child: Text(
                                cat.shortTitle,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),

              // Bottom Story Card + 1-Tap Save to Trip Plan
              if (currentStory != null)
                Positioned(
                  left: 18,
                  right: 18,
                  bottom: 22,
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: const Color(0xD90F172A),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0x33FFFFFF)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Text(
                              '@${currentStory.authorName}',
                              style: const TextStyle(
                                color: V3Palette.stormyTealLight,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              '▲ ${currentStory.upvotes}',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '📍 ${currentStory.spotName}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          currentStory.tipText,
                          style: const TextStyle(
                            color: Color(0xFFE2E8F0),
                            fontSize: 13.5,
                            height: 1.4,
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
                                        .saveHighlightSpotToActiveTrip(currentStory);
                                    if (ok) {
                                      setState(
                                        () => _savedStoryIds.add(currentStory.id),
                                      );
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Saved ${currentStory.spotName} to Plan & Places!',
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
                                  ? 'Saved to My Trip Plan ✓'
                                  : '+ Save to My Trip Plan',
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
