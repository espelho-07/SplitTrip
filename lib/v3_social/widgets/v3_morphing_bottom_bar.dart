import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import '../theme/v3_palette.dart';

class V3MorphingTabItem {
  final IconData icon;
  final IconData activeIcon;
  final String label;

  const V3MorphingTabItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
  });
}

/// Neuecast-style expanding & swipeable capsule bottom navigation bar.
/// Uses a critically damped [SpringDescription(mass: 1.0, stiffness: 380.0, damping: 28.0)]
/// for both tap transitions and horizontal finger-drag scrubbing.
class V3MorphingBottomBar extends StatefulWidget {
  final List<V3MorphingTabItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  const V3MorphingBottomBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
  });

  static const SpringDescription spring = SpringDescription(
    mass: 1.0,
    stiffness: 380.0,
    damping: 28.0,
  );

  @override
  State<V3MorphingBottomBar> createState() => _V3MorphingBottomBarState();
}

class _V3MorphingBottomBarState extends State<V3MorphingBottomBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _isDragging = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(
      vsync: this,
      value: widget.selectedIndex.toDouble(),
    );
  }

  @override
  void didUpdateWidget(covariant V3MorphingBottomBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isDragging && oldWidget.selectedIndex != widget.selectedIndex) {
      _animateToIndex(widget.selectedIndex);
    }
  }

  void _animateToIndex(int targetIndex, {double velocity = 0.0}) {
    final sim = SpringSimulation(
      V3MorphingBottomBar.spring,
      _controller.value,
      targetIndex.toDouble(),
      velocity,
    );
    _controller.animateWith(sim);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleDragUpdate(DragUpdateDetails details, double barWidth) {
    if (barWidth <= 0 || widget.items.length <= 1) return;
    final slotWidth = barWidth / widget.items.length;
    final deltaSlots = details.delta.dx / slotWidth;
    final nextVal = (_controller.value + deltaSlots).clamp(
      0.0,
      (widget.items.length - 1).toDouble(),
    );
    _controller.value = nextVal;
  }

  void _handleDragEnd(DragEndDetails details, double barWidth) {
    _isDragging = false;
    final target = _controller.value.round().clamp(0, widget.items.length - 1);
    final slotWidth = barWidth > 0 ? barWidth / widget.items.length : 80.0;
    final velocity = (details.primaryVelocity ?? 0.0) / slotWidth;
    _animateToIndex(target, velocity: velocity);
    if (target != widget.selectedIndex) {
      widget.onSelected(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final barWidth = constraints.maxWidth;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) {
                  _isDragging = true;
                  _controller.stop();
                },
                onHorizontalDragUpdate: (d) => _handleDragUpdate(d, barWidth),
                onHorizontalDragEnd: (d) => _handleDragEnd(d, barWidth),
                onHorizontalDragCancel: () {
                  _isDragging = false;
                  _animateToIndex(widget.selectedIndex);
                },
                child: Container(
                  height: 62,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  decoration: BoxDecoration(
                    color: V3Palette.porcelain,
                    borderRadius: BorderRadius.circular(100),
                    border: Border.all(color: V3Palette.borderStrong),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x14000000),
                        blurRadius: 18,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: AnimatedBuilder(
                    animation: _controller,
                    builder: (context, _) {
                      final activePos = _controller.value.clamp(
                        0.0,
                        (widget.items.length - 1).toDouble(),
                      );
                      return Row(
                        children: [
                          for (int i = 0; i < widget.items.length; i++)
                            _buildTabSlot(i, activePos),
                        ],
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildTabSlot(int index, double activePos) {
    final item = widget.items[index];
    final distance = (activePos - index).abs().clamp(0.0, 1.0);
    final activity = 1.0 - distance; // 1.0 when active, 0.0 when inactive
    final isSelected = activity > 0.5;

    return Expanded(
      flex: (100 + (activity * 75)).round(),
      child: GestureDetector(
        key: ValueKey('v3_morph_tab_$index'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          _animateToIndex(index);
          widget.onSelected(index);
        },
        child: Container(
          height: 48,
          decoration: BoxDecoration(
            color: Color.lerp(
              Colors.transparent,
              V3Palette.stormyTeal,
              activity,
            ),
            borderRadius: BorderRadius.circular(100),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isSelected ? item.activeIcon : item.icon,
                size: 20,
                color: Color.lerp(
                  V3Palette.mutedInk,
                  V3Palette.porcelain,
                  activity,
                ),
              ),
              if (activity > 0.25) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Opacity(
                    opacity: ((activity - 0.25) / 0.75).clamp(0.0, 1.0),
                    child: Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      softWrap: false,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: V3Palette.porcelain,
                      ),
                    ),
                  ),
                ),
              ] else
                SizedBox(
                  width: 1,
                  height: 1,
                  child: Opacity(
                    opacity: 0.0,
                    child: Text(item.label, softWrap: false),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
