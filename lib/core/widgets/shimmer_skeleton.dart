import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../theme/app_motion.dart';
import '../theme/app_radius.dart';

/// Smooth directional gradient shimmer placeholder (#EBEBEB -> #F5F5F5 over 1200ms).
class ShimmerSkeleton extends StatefulWidget {
  final double? width;
  final double height;
  final BorderRadius? borderRadius;

  const ShimmerSkeleton({
    super.key,
    this.width,
    required this.height,
    this.borderRadius,
  });

  @override
  State<ShimmerSkeleton> createState() => _ShimmerSkeletonState();
}

class _ShimmerSkeletonState extends State<ShimmerSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reducedMotion = AppMotion.prefersReducedMotion(context);
    final baseColor =
        isDark ? const Color(0xFF161D24) : AppColors.shimmerBase;
    final highlightColor =
        isDark ? const Color(0xFF222B34) : AppColors.shimmerHighlight;
    final radius = widget.borderRadius ?? AppRadius.mdBorder;

    if (reducedMotion) {
      if (_controller.isAnimating) {
        _controller.stop();
      }
      return Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: baseColor,
          borderRadius: radius,
        ),
      );
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final slide = (_controller.value * 3.0) - 1.0;
          return Container(
            width: widget.width,
            height: widget.height,
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: Alignment(slide - 1.0, -0.2),
                end: Alignment(slide + 1.0, 0.2),
                colors: [
                  baseColor,
                  highlightColor,
                  baseColor,
                ],
                stops: const [0.1, 0.5, 0.9],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Shimmer card for expense list items
class ExpenseCardSkeleton extends StatelessWidget {
  const ExpenseCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 6.0),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark
              ? AppColors.darkSurfaceCard
              : AppColors.lightSurfaceCard,
          borderRadius: AppRadius.mdBorder,
        ),
        child: Row(
          children: [
            const ShimmerSkeleton(width: 44, height: 44, borderRadius: AppRadius.fullBorder),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ShimmerSkeleton(width: MediaQuery.of(context).size.width * 0.45, height: 16),
                  const SizedBox(height: 8),
                  ShimmerSkeleton(width: MediaQuery.of(context).size.width * 0.25, height: 12),
                ],
              ),
            ),
            const SizedBox(width: 12),
            const ShimmerSkeleton(width: 60, height: 20),
          ],
        ),
      ),
    );
  }
}

/// Shimmer list of multiple expense items
class ExpenseListSkeleton extends StatelessWidget {
  final int count;
  const ExpenseListSkeleton({super.key, this.count = 5});

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      physics: const NeverScrollableScrollPhysics(),
      shrinkWrap: true,
      itemCount: count,
      itemBuilder: (_, index) => const ExpenseCardSkeleton(),
    );
  }
}

/// Shimmer card for hero balance summary
class BalanceCardSkeleton extends StatelessWidget {
  const BalanceCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark
              ? AppColors.darkSurfaceCard
              : AppColors.lightSurfaceCard,
          borderRadius: AppRadius.lgBorder,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const ShimmerSkeleton(width: 120, height: 14),
            const SizedBox(height: 12),
            const ShimmerSkeleton(width: 180, height: 32),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: const [
                ShimmerSkeleton(width: 100, height: 16),
                ShimmerSkeleton(width: 100, height: 16),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Shimmer timeline for Person Ledger conversational chat
class PersonLedgerSkeleton extends StatelessWidget {
  const PersonLedgerSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        // Hero Balance Skeleton
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Theme.of(context).brightness == Brightness.dark
                ? AppColors.darkSurfaceCard
                : AppColors.lightSurfaceCard,
            borderRadius: AppRadius.lgBorder,
          ),
          child: Column(
            children: const [
              ShimmerSkeleton(width: 140, height: 14),
              SizedBox(height: 10),
              ShimmerSkeleton(width: 160, height: 30),
            ],
          ),
        ),
        const SizedBox(height: 24),
        // Timeline Bubbles
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            width: MediaQuery.of(context).size.width * 0.7,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark
                  ? AppColors.darkSurfaceSubtle
                  : AppColors.lightSurfaceSubtle,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                ShimmerSkeleton(width: 120, height: 14),
                SizedBox(height: 8),
                ShimmerSkeleton(width: 80, height: 18),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerRight,
          child: Container(
            width: MediaQuery.of(context).size.width * 0.7,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark
                  ? AppColors.darkSurfaceElevated
                  : const Color(0xFFE2E8F0),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: const [
                ShimmerSkeleton(width: 140, height: 14),
                SizedBox(height: 8),
                ShimmerSkeleton(width: 90, height: 18),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            width: MediaQuery.of(context).size.width * 0.65,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark
                  ? AppColors.darkSurfaceSubtle
                  : AppColors.lightSurfaceSubtle,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                ShimmerSkeleton(width: 110, height: 14),
                SizedBox(height: 8),
                ShimmerSkeleton(width: 70, height: 18),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Layout-matched skeleton for the Home Dashboard while trips/balances hydrate.
class DashboardSkeleton extends StatelessWidget {
  const DashboardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final borderColor = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final width = MediaQuery.sizeOf(context).width;

    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        const ShimmerSkeleton(
          width: double.infinity,
          height: 56,
          borderRadius: BorderRadius.all(Radius.circular(40)),
        ),
        const SizedBox(height: 16),
        Row(
          children: const [
            Expanded(
              child: ShimmerSkeleton(
                height: 44,
                borderRadius: BorderRadius.all(Radius.circular(22)),
              ),
            ),
            SizedBox(width: 10),
            Expanded(
              child: ShimmerSkeleton(
                height: 44,
                borderRadius: BorderRadius.all(Radius.circular(22)),
              ),
            ),
            SizedBox(width: 10),
            Expanded(
              child: ShimmerSkeleton(
                height: 44,
                borderRadius: BorderRadius.all(Radius.circular(22)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: AppRadius.xxlBorder,
            border: Border.all(color: borderColor, width: 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              ShimmerSkeleton(width: 110, height: 14),
              SizedBox(height: 12),
              ShimmerSkeleton(width: 185, height: 32),
              SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  ShimmerSkeleton(width: 110, height: 16),
                  ShimmerSkeleton(width: 110, height: 16),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        for (int i = 0; i < 2; i++) ...[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: AppRadius.xlBorder,
              border: Border.all(color: borderColor, width: 1),
            ),
            child: Row(
              children: [
                const ShimmerSkeleton(
                  width: 52,
                  height: 52,
                  borderRadius: AppRadius.lgBorder,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ShimmerSkeleton(width: width * 0.42, height: 16),
                      const SizedBox(height: 8),
                      ShimmerSkeleton(width: width * 0.28, height: 12),
                    ],
                  ),
                ),
                const ShimmerSkeleton(width: 68, height: 18),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

/// Layout-matched skeleton mirroring the Profile screen Hero + Bento + List rows.
class ProfileScreenSkeleton extends StatelessWidget {
  const ProfileScreenSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final borderColor = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;

    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: const [
            ShimmerSkeleton(width: 120, height: 32),
            ShimmerSkeleton(
              width: 40,
              height: 40,
              borderRadius: BorderRadius.all(Radius.circular(20)),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 20),
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: AppRadius.xxlBorder,
            border: Border.all(color: borderColor, width: 1),
          ),
          child: Column(
            children: const [
              ShimmerSkeleton(
                width: 88,
                height: 88,
                borderRadius: BorderRadius.all(Radius.circular(44)),
              ),
              SizedBox(height: 14),
              ShimmerSkeleton(width: 160, height: 24),
              SizedBox(height: 8),
              ShimmerSkeleton(
                width: 120,
                height: 22,
                borderRadius: BorderRadius.all(Radius.circular(11)),
              ),
              SizedBox(height: 8),
              ShimmerSkeleton(width: 190, height: 14),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Container(
                height: 128,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: AppRadius.xlBorder,
                  border: Border.all(color: borderColor, width: 1),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: const [
                    ShimmerSkeleton(
                      width: 56,
                      height: 56,
                      borderRadius: AppRadius.lgBorder,
                    ),
                    SizedBox(height: 12),
                    ShimmerSkeleton(width: 78, height: 15),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Container(
                height: 128,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: AppRadius.xlBorder,
                  border: Border.all(color: borderColor, width: 1),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: const [
                    ShimmerSkeleton(
                      width: 56,
                      height: 56,
                      borderRadius: AppRadius.lgBorder,
                    ),
                    SizedBox(height: 12),
                    ShimmerSkeleton(width: 92, height: 15),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: AppRadius.xlBorder,
            border: Border.all(color: borderColor, width: 1),
          ),
          child: Row(
            children: const [
              ShimmerSkeleton(width: 48, height: 48, borderRadius: AppRadius.lgBorder),
              SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ShimmerSkeleton(width: 170, height: 16),
                    SizedBox(height: 6),
                    ShimmerSkeleton(width: 130, height: 13),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        for (int i = 0; i < 4; i++) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: const [
                ShimmerSkeleton(width: 24, height: 24, borderRadius: AppRadius.smBorder),
                SizedBox(width: 16),
                ShimmerSkeleton(width: 160, height: 16),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: borderColor),
        ],
      ],
    );
  }
}

/// Layout-matched skeleton for Trip Detail summary + ledger list.
class TripDetailSkeleton extends StatelessWidget {
  const TripDetailSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final borderColor = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;

    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      shrinkWrap: true,
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: AppRadius.xxlBorder,
            border: Border.all(color: borderColor, width: 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              ShimmerSkeleton(width: 140, height: 18),
              SizedBox(height: 10),
              ShimmerSkeleton(width: 200, height: 32),
              SizedBox(height: 14),
              Row(
                children: [
                  ShimmerSkeleton(width: 90, height: 28, borderRadius: AppRadius.pillBorder),
                  SizedBox(width: 8),
                  ShimmerSkeleton(width: 90, height: 28, borderRadius: AppRadius.pillBorder),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        for (int i = 0; i < 4; i++) const ExpenseCardSkeleton(),
      ],
    );
  }
}

/// Layout-matched skeleton for the Notifications feed.
class NotificationsSkeleton extends StatelessWidget {
  final int count;
  const NotificationsSkeleton({super.key, this.count = 5});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final borderColor = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;

    return ListView.separated(
      physics: const NeverScrollableScrollPhysics(),
      shrinkWrap: true,
      padding: const EdgeInsets.all(16),
      itemCount: count,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, _) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: AppRadius.xlBorder,
          border: Border.all(color: borderColor, width: 1),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            ShimmerSkeleton(width: 40, height: 40, borderRadius: AppRadius.fullBorder),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ShimmerSkeleton(width: 180, height: 15),
                  SizedBox(height: 8),
                  ShimmerSkeleton(width: double.infinity, height: 13),
                  SizedBox(height: 6),
                  ShimmerSkeleton(width: 90, height: 11),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
