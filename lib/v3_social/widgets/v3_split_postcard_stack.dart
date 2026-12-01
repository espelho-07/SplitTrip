import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import '../theme/v3_palette.dart';

class V3PostcardPreviewItem {
  final String title;
  final String subtitle;
  final int gradientIndex;

  const V3PostcardPreviewItem({
    required this.title,
    required this.subtitle,
    this.gradientIndex = 0,
  });
}

/// Airbnb-style split postcard fan for Goa Trip Story & Cinematic Recap headers.
/// Renders layered postcards (`-4deg`, `0deg`, `+4deg`) that split apart with
/// [SpringSimulation] on tap/drag to reveal the trip summary and launch recap.
class V3SplitPostcardStack extends StatefulWidget {
  final String badgeLabel;
  final String title;
  final String subtitle;
  final List<V3PostcardPreviewItem> cards;
  final VoidCallback onLaunchRecap;

  const V3SplitPostcardStack({
    super.key,
    required this.badgeLabel,
    required this.title,
    required this.subtitle,
    required this.cards,
    required this.onLaunchRecap,
  });

  @override
  State<V3SplitPostcardStack> createState() => _V3SplitPostcardStackState();
}

class _V3SplitPostcardStackState extends State<V3SplitPostcardStack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _splitController;
  bool _isSplit = false;

  static const SpringDescription _fanSpring = SpringDescription(
    mass: 1.0,
    stiffness: 320.0,
    damping: 24.0,
  );

  @override
  void initState() {
    super.initState();
    _splitController = AnimationController.unbounded(vsync: this, value: 0.0);
  }

  @override
  void dispose() {
    _splitController.dispose();
    super.dispose();
  }

  void _toggleFan([bool? forceSplit]) {
    final next = forceSplit ?? !_isSplit;
    setState(() => _isSplit = next);
    final sim = SpringSimulation(
      _fanSpring,
      _splitController.value,
      next ? 1.0 : 0.0,
      0.0,
    );
    _splitController.animateWith(sim);
  }

  List<Color> _cardColors(int index) {
    return switch (index % 3) {
      0 => const [Color(0xFF000000), Color(0xFF111827)],
      1 => const [Color(0xFF3C6E71), Color(0xFF284B4D)],
      _ => const [Color(0xFF415D43), Color(0xFF111827)],
    };
  }

  @override
  Widget build(BuildContext context) {
    final visibleCards = widget.cards.take(3).toList();
    if (visibleCards.isEmpty) return const SizedBox.shrink();

    return RepaintBoundary(
      child: GestureDetector(
        onTap: () {
          if (_isSplit) {
            widget.onLaunchRecap();
          } else {
            _toggleFan(true);
          }
        },
        onHorizontalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0).abs() > 80) {
            _toggleFan(!_isSplit);
          }
        },
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: V3Palette.porcelain,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: V3Palette.borderStrong),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0D000000),
                blurRadius: 14,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              SizedBox(
                width: 112,
                height: 86,
                child: AnimatedBuilder(
                  animation: _splitController,
                  builder: (context, _) {
                    final t = _splitController.value.clamp(0.0, 1.3);
                    return Stack(
                      alignment: Alignment.center,
                      children: [
                        for (int i = 0; i < visibleCards.length; i++)
                          _buildFannedCard(i, visibleCards.length, visibleCards[i], t),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: V3Palette.oceanTealSoft,
                        borderRadius: BorderRadius.circular(100),
                      ),
                      child: Text(
                        widget.badgeLabel,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: V3Palette.stormyTeal,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      widget.title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: V3Palette.black,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _isSplit
                          ? 'Tap again to watch full story →'
                          : widget.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: _isSplit ? FontWeight.w700 : FontWeight.w500,
                        color: _isSplit
                            ? V3Palette.stormyTeal
                            : V3Palette.mutedInk,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: widget.onLaunchRecap,
                icon: const Icon(
                  Icons.play_circle_filled_rounded,
                  color: V3Palette.stormyTeal,
                  size: 30,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFannedCard(
    int index,
    int total,
    V3PostcardPreviewItem item,
    double splitT,
  ) {
    final centeredIdx = index - (total - 1) / 2.0; // -1, 0, +1
    final baseAngleDeg = centeredIdx * 4.0;
    final splitAngleDeg = centeredIdx * 11.0;
    final angleRad =
        (baseAngleDeg + (splitAngleDeg - baseAngleDeg) * splitT) * (math.pi / 180.0);
    final dx = centeredIdx * (5.0 + splitT * 20.0);
    final dy = centeredIdx.abs() * (2.0 + splitT * 4.0);

    return Transform.translate(
      offset: Offset(dx, dy),
      child: Transform.rotate(
        angle: angleRad,
        child: Container(
          width: 62,
          height: 76,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: _cardColors(item.gradientIndex),
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: V3Palette.porcelain, width: 1.5),
            boxShadow: const [
              BoxShadow(
                color: Color(0x22000000),
                blurRadius: 8,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 8.5,
                fontWeight: FontWeight.w700,
                color: V3Palette.porcelain,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
