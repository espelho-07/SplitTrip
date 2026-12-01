import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/v3_models.dart';
import '../../state/v3_social_controller.dart';
import '../../theme/v3_palette.dart';
import 'community_detail_v3_view.dart';

class CommunitiesV3View extends StatefulWidget {
  const CommunitiesV3View({super.key});

  @override
  State<CommunitiesV3View> createState() => _CommunitiesV3ViewState();
}

class _CommunitiesV3ViewState extends State<CommunitiesV3View> {
  String _searchQuery = '';

  @override
  Widget build(BuildContext context) {
    final communities = context.select<V3SocialController, List<DestinationCommunity>>(
      (c) => c.communities,
    );
    final controller = context.read<V3SocialController>();

    final filtered = _searchQuery.trim().isEmpty
        ? communities
        : communities
            .where((c) =>
                c.name.toLowerCase().contains(_searchQuery.trim().toLowerCase()) ||
                c.region.toLowerCase().contains(_searchQuery.trim().toLowerCase()))
            .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 100),
      children: [
        const Text(
          'Communities',
          style: TextStyle(
            fontSize: 30,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.8,
            color: V3Palette.obsidian,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Destination hubs with Reddit-ranked tips & auto-curated Place Guides.',
          style: TextStyle(fontSize: 14, color: V3Palette.mutedInk),
        ),
        const SizedBox(height: 14),
        TextField(
          onChanged: (v) => setState(() => _searchQuery = v),
          onSubmitted: (v) {
            final q = v.trim().toLowerCase();
            if (q.isEmpty) return;
            final match = communities
                .where((c) =>
                    c.name.toLowerCase().contains(q) ||
                    c.slug.toLowerCase().contains(q))
                .firstOrNull;
            if (match != null) {
              Navigator.push(
                context,
                CupertinoPageRoute<void>(
                  builder: (_) => ChangeNotifierProvider.value(
                    value: controller,
                    child: CommunityDetailV3View(communityId: match.id),
                  ),
                ),
              );
            }
          },
          decoration: InputDecoration(
            hintText: 'Search destinations (Goa, Manali, Spiti...)',
            prefixIcon: const Icon(Icons.search_rounded, color: V3Palette.mutedInk),
            filled: true,
            fillColor: V3Palette.card,
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(100),
              borderSide: const BorderSide(color: V3Palette.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(100),
              borderSide: const BorderSide(color: V3Palette.border),
            ),
          ),
        ),
        const SizedBox(height: 18),
        for (final community in filtered) ...[
          _CommunityCard(
            community: community,
            onToggleJoin: () => controller.toggleJoinCommunity(community.id),
            onTap: () {
              Navigator.push(
                context,
                CupertinoPageRoute<void>(
                  builder: (_) => ChangeNotifierProvider.value(
                    value: controller,
                    child: CommunityDetailV3View(communityId: community.id),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 14),
        ],
      ],
    );
  }
}

class _CommunityCard extends StatelessWidget {
  final DestinationCommunity community;
  final VoidCallback onToggleJoin;
  final VoidCallback onTap;

  const _CommunityCard({
    required this.community,
    required this.onToggleJoin,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: V3Palette.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: V3Palette.border),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0A0F172A),
                blurRadius: 14,
                offset: Offset(0, 5),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: V3Palette.oceanTealSoft,
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: const Icon(
                  Icons.explore_rounded,
                  color: V3Palette.oceanTeal,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${community.name} Community',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: V3Palette.obsidian,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      community.tagline,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: V3Palette.mutedInk,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${community.memberCount} travelers • ${community.postCount} posts',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: V3Palette.oceanTeal,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: onToggleJoin,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: community.isJoined
                        ? V3Palette.emeraldSoft
                        : V3Palette.obsidian,
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: Text(
                    community.isJoined ? 'Joined' : 'Join',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: community.isJoined ? V3Palette.emerald : Colors.white,
                    ),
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
