import 'dart:ui' show lerpDouble;
import 'package:flutter/material.dart';
import '../design_system/motion.dart';
import '../theme/app_colors.dart';
import 'tactile_pressable.dart';

/// Multi-snap draggable bottom sheet (`0.14`, `0.55`, `0.94`) with a pure white
/// elevated `Radius 24` surface, centered `36dp x 4dp` `#DDDDDD` drag handle,
/// and a floating `#222222` pill toggle (`BorderRadius.circular(24)`) above the
/// bottom edge that animates scale and opacity as the sheet expands/collapses.
class TactileBottomSheet extends StatefulWidget {
  final ScrollableWidgetBuilder builder;
  final double initialChildSize;
  final double minChildSize;
  final double maxChildSize;
  final List<double> snapSizes;
  final bool showFloatingToggle;
  final String collapsedToggleLabel;
  final IconData collapsedToggleIcon;
  final String expandedToggleLabel;
  final IconData expandedToggleIcon;
  final VoidCallback? onFloatingToggleTap;
  final DraggableScrollableController? controller;
  final double floatingToggleBottomOffset;

  const TactileBottomSheet({
    super.key,
    required this.builder,
    this.initialChildSize = 0.55,
    this.minChildSize = 0.14,
    this.maxChildSize = 0.94,
    this.snapSizes = const [0.14, 0.55, 0.94],
    this.showFloatingToggle = true,
    this.collapsedToggleLabel = 'Summary',
    this.collapsedToggleIcon = Icons.layers_outlined,
    this.expandedToggleLabel = 'Balances',
    this.expandedToggleIcon = Icons.account_balance_wallet_outlined,
    this.onFloatingToggleTap,
    this.controller,
    this.floatingToggleBottomOffset = 20.0,
  });

  @override
  State<TactileBottomSheet> createState() => _TactileBottomSheetState();
}

class _TactileBottomSheetState extends State<TactileBottomSheet> {
  DraggableScrollableController? _internalController;
  late double _currentExtent;

  DraggableScrollableController get _effectiveController =>
      widget.controller ?? (_internalController ??= DraggableScrollableController());

  @override
  void initState() {
    super.initState();
    _currentExtent = widget.initialChildSize;
  }

  @override
  void dispose() {
    _internalController?.dispose();
    super.dispose();
  }

  void _handleDefaultToggleTap() {
    if (widget.onFloatingToggleTap != null) {
      widget.onFloatingToggleTap!();
      return;
    }

    final controller = _effectiveController;
    final target = _currentExtent < 0.40
        ? widget.initialChildSize
        : (_currentExtent < 0.80 ? widget.maxChildSize : widget.minChildSize);

    if (controller.isAttached) {
      controller.animateTo(
        target,
        duration: AppMotion.duration(context, const Duration(milliseconds: 280)),
        curve: KithMotionTokens.standardCurve,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetSurface = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final hairline = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final handleColor = isDark ? AppColors.darkBorderStrong : AppColors.divider;

    // Hide/compress floating pill smoothly when sheet nears full expansion
    final fadeStart = (widget.maxChildSize - 0.16).clamp(0.50, widget.maxChildSize);
    final expandProgress = ((_currentExtent - fadeStart) /
            (widget.maxChildSize - fadeStart).clamp(0.01, 1.0))
        .clamp(0.0, 1.0);
    final toggleOpacity = 1.0 - expandProgress;
    final toggleScale = lerpDouble(1.0, 0.84, expandProgress) ?? 1.0;

    final isNearCollapsed = _currentExtent <= ((widget.minChildSize + widget.initialChildSize) / 2);
    final toggleLabel = isNearCollapsed
        ? widget.collapsedToggleLabel
        : widget.expandedToggleLabel;
    final toggleIcon = isNearCollapsed
        ? widget.collapsedToggleIcon
        : widget.expandedToggleIcon;

    return Stack(
      children: [
        NotificationListener<DraggableScrollableNotification>(
          onNotification: (notification) {
            if ((notification.extent - _currentExtent).abs() > 0.004) {
              setState(() => _currentExtent = notification.extent);
            }
            return false;
          },
          child: DraggableScrollableSheet(
            controller: _effectiveController,
            initialChildSize: widget.initialChildSize,
            minChildSize: widget.minChildSize,
            maxChildSize: widget.maxChildSize,
            snap: true,
            snapSizes: widget.snapSizes,
            builder: (ctx, scrollController) {
              return Container(
                decoration: BoxDecoration(
                  color: sheetSurface,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                  border: Border(top: BorderSide(color: hairline, width: 1.0)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.48 : 0.10),
                      blurRadius: 24,
                      offset: const Offset(0, -6),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    const SizedBox(height: 10),
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: handleColor,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: widget.builder(ctx, scrollController),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        if (widget.showFloatingToggle)
          Positioned(
            left: 0,
            right: 0,
            bottom: widget.floatingToggleBottomOffset,
            child: IgnorePointer(
              ignoring: toggleOpacity < 0.08,
              child: Center(
                child: AnimatedOpacity(
                  opacity: toggleOpacity,
                  duration: AppMotion.duration(
                    context,
                    const Duration(milliseconds: 140),
                  ),
                  child: AnimatedScale(
                    scale: toggleScale,
                    duration: AppMotion.duration(
                      context,
                      const Duration(milliseconds: 160),
                    ),
                    curve: KithMotionTokens.standardCurve,
                    child: TactilePressable(
                      pressedScale: 0.97,
                      onTap: _handleDefaultToggleTap,
                      semanticsLabel: toggleLabel,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white : AppColors.inkPrimary,
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x28000000),
                              blurRadius: 16,
                              offset: Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              toggleLabel,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: isDark ? AppColors.inkPrimary : Colors.white,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Icon(
                              toggleIcon,
                              size: 16,
                              color: isDark ? AppColors.inkPrimary : Colors.white,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
