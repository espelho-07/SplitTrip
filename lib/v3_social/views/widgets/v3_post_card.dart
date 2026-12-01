import 'package:flutter/material.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../models/v3_models.dart';
import '../../theme/v3_palette.dart';
import 'v3_photo_widgets.dart';

class V3PostCard extends StatelessWidget {
  final TravelPost post;
  final ValueChanged<int> onVote;
  final VoidCallback onToggleSave;
  final VoidCallback? onDestinationTap;

  const V3PostCard({
    super.key,
    required this.post,
    required this.onVote,
    required this.onToggleSave,
    this.onDestinationTap,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        decoration: BoxDecoration(
          color: V3Palette.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: V3Palette.border),
          boxShadow: const [
            BoxShadow(
              color: Color(0x0A0F172A),
              blurRadius: 16,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 17,
                    backgroundColor: V3Palette.obsidian,
                    child: Text(
                      post.authorName.isNotEmpty
                          ? post.authorName[0].toUpperCase()
                          : 'K',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          post.authorName,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: V3Palette.obsidian,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${post.authorKithId} • ${post.destinationName}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: V3Palette.mutedInk,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  GestureDetector(
                    onTap: onDestinationTap,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: V3Palette.oceanTealSoft,
                        borderRadius: BorderRadius.circular(100),
                      ),
                      child: Text(
                        post.categoryTag.hashtag,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: V3Palette.oceanTeal,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                post.title,
                style: const TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: V3Palette.obsidian,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                post.caption,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: V3Palette.slateInk,
                ),
              ),
              if (post.photoPaths.isNotEmpty) ...[
                const SizedBox(height: 12),
                SizedBox(
                  height: 88,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: post.photoPaths.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (context, idx) {
                      return V3PhotoAttachmentTile(
                        path: post.photoPaths[idx],
                        index: idx,
                        width: 136,
                        height: 88,
                        borderRadius: 14,
                      );
                    },
                  ),
                ),
              ],
              if (post.estimatedBudgetPaise != null &&
                  post.estimatedBudgetPaise! > 0) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: V3Palette.surfaceSubtle,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'Approx. budget: ${CurrencyFormatter.formatPaise(post.estimatedBudgetPaise!, currencyCode: 'INR')}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: V3Palette.slateInk,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              const Divider(height: 1, color: V3Palette.border),
              const SizedBox(height: 10),
              Row(
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: V3Palette.surfaceSubtle,
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Upvote',
                          icon: Icon(
                            Icons.arrow_upward_rounded,
                            size: 18,
                            color: post.userVote == 1
                                ? V3Palette.oceanTeal
                                : V3Palette.mutedInk,
                          ),
                          onPressed: () => onVote(1),
                        ),
                        Text(
                          '${post.netScore}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: post.userVote == 1
                                ? V3Palette.oceanTeal
                                : (post.userVote == -1
                                    ? V3Palette.crimsonDebt
                                    : V3Palette.obsidian),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Downvote',
                          icon: Icon(
                            Icons.arrow_downward_rounded,
                            size: 18,
                            color: post.userVote == -1
                                ? V3Palette.crimsonDebt
                                : V3Palette.mutedInk,
                          ),
                          onPressed: () => onVote(-1),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: post.isSaved ? 'Saved' : 'Save place tip',
                    icon: Icon(
                      post.isSaved
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_border_rounded,
                      color: post.isSaved
                          ? V3Palette.obsidian
                          : V3Palette.mutedInk,
                    ),
                    onPressed: onToggleSave,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
