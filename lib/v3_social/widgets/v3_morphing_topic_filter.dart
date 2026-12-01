import 'package:flutter/material.dart';
import '../theme/v3_palette.dart';

class V3TopicFilterOption<T> {
  final T value;
  final String label;
  final IconData? icon;

  const V3TopicFilterOption({
    required this.value,
    required this.label,
    this.icon,
  });
}

/// Circle-Menu style topic chip dropdown morph.
/// Tapping the active chip smoothly expands from its exact screen coordinates
/// ([RectTween] over a dimmed `#000000` 35% backdrop) into a multi-pill selector
/// grid, and shrinks back cleanly on selection or dismissal.
class V3MorphingTopicFilter<T> extends StatefulWidget {
  final List<V3TopicFilterOption<T>> options;
  final T selectedValue;
  final ValueChanged<T> onSelected;
  final String? prefixLabel;

  const V3MorphingTopicFilter({
    super.key,
    required this.options,
    required this.selectedValue,
    required this.onSelected,
    this.prefixLabel,
  });

  @override
  State<V3MorphingTopicFilter<T>> createState() => _V3MorphingTopicFilterState<T>();
}

class _V3MorphingTopicFilterState<T> extends State<V3MorphingTopicFilter<T>>
    with SingleTickerProviderStateMixin {
  final GlobalKey _chipKey = GlobalKey();
  late final AnimationController _controller;
  OverlayEntry? _overlayEntry;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      reverseDuration: const Duration(milliseconds: 220),
    );
  }

  @override
  void dispose() {
    _removeOverlay();
    _controller.dispose();
    super.dispose();
  }

  void _removeOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  Future<void> _closeOverlay() async {
    await _controller.reverse();
    _removeOverlay();
  }

  void _openOverlay() {
    final renderBox = _chipKey.currentContext?.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context);
    if (renderBox == null) return;

    final origin = renderBox.localToGlobal(Offset.zero);
    final chipRect = origin & renderBox.size;
    final screenSize = MediaQuery.of(context).size;
    final targetWidth = (screenSize.width - 32).clamp(240.0, 360.0);
    final targetLeft = origin.dx.clamp(16.0, screenSize.width - targetWidth - 16.0);
    final targetTop = (origin.dy + 4).clamp(56.0, screenSize.height - 260.0);
    final targetRect = Rect.fromLTWH(targetLeft, targetTop, targetWidth, 184.0);

    final rectAnim = RectTween(begin: chipRect, end: targetRect).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutQuart),
    );
    final fadeAnim = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );

    _overlayEntry = OverlayEntry(
      builder: (overlayCtx) {
        return AnimatedBuilder(
          animation: _controller,
          builder: (_, _) {
            final rect = rectAnim.value ?? targetRect;
            return Stack(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _closeOverlay,
                  child: Container(
                    color: Colors.black.withValues(alpha: 0.35 * fadeAnim.value),
                  ),
                ),
                Positioned.fromRect(
                  rect: rect,
                  child: Material(
                    color: Colors.transparent,
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: V3Palette.porcelain,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: V3Palette.borderStrong),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x26000000),
                            blurRadius: 24,
                            offset: Offset(0, 10),
                          ),
                        ],
                      ),
                      child: SingleChildScrollView(
                        physics: const NeverScrollableScrollPhysics(),
                        child: Opacity(
                          opacity: fadeAnim.value,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    widget.prefixLabel ?? 'Filter Topics',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: V3Palette.mutedInk,
                                    ),
                                  ),
                                  const Spacer(),
                                  GestureDetector(
                                    onTap: _closeOverlay,
                                    child: const Icon(
                                      Icons.close_rounded,
                                      size: 18,
                                      color: V3Palette.black,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final opt in widget.options)
                                    _buildOptionPill(opt),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    overlay.insert(_overlayEntry!);
    _controller.forward(from: 0.0);
  }

  Widget _buildOptionPill(V3TopicFilterOption<T> opt) {
    final isSelected = opt.value == widget.selectedValue;
    return GestureDetector(
      onTap: () async {
        widget.onSelected(opt.value);
        await _closeOverlay();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? V3Palette.stormyTeal : V3Palette.card,
          borderRadius: BorderRadius.circular(100),
          border: Border.all(
            color: isSelected ? V3Palette.stormyTeal : V3Palette.borderStrong,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (opt.icon != null) ...[
              Icon(
                opt.icon,
                size: 14,
                color: isSelected ? V3Palette.porcelain : V3Palette.stormyTeal,
              ),
              const SizedBox(width: 6),
            ],
            Text(
              opt.label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: isSelected ? V3Palette.porcelain : V3Palette.black,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeOpt = widget.options
        .where((o) => o.value == widget.selectedValue)
        .firstOrNull ??
        widget.options.first;

    return RepaintBoundary(
      child: GestureDetector(
        key: _chipKey,
        onTap: _openOverlay,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: V3Palette.porcelain,
            borderRadius: BorderRadius.circular(100),
            border: Border.all(color: V3Palette.borderStrong),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (activeOpt.icon != null) ...[
                Icon(activeOpt.icon, size: 15, color: V3Palette.stormyTeal),
                const SizedBox(width: 6),
              ],
              Text(
                activeOpt.label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: V3Palette.black,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 17,
                color: V3Palette.stormyTeal,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
