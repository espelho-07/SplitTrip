import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../design_system/motion.dart';
import '../theme/app_colors.dart';
import '../theme/app_elevation.dart';
import '../theme/app_typography.dart';
import '../utils/haptic_feedback_helper.dart';
import 'tactile_pressable.dart';

/// Tactile circular `[-]` / `[+]` counter with `32dp` outlines, `48dp` minimum
/// hit targets, `0.92 -> 1.0` `120ms` spring feedback, haptics, and vertical
/// sliding numeric transitions.
class KithTactileStepper extends StatelessWidget {
  final String title;
  final String? subtitle;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;
  final String Function(int value)? valueFormatter;

  const KithTactileStepper({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    this.min = 0,
    this.max = 50,
    required this.onChanged,
    this.valueFormatter,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canDecrement = value > min;
    final canIncrement = value < max;
    final activeBorder = isDark ? Colors.white70 : AppColors.inkDim;
    final disabledBorder = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final disabledInk = isDark ? AppColors.darkTextMuted : AppColors.inkDim;
    final displayText = valueFormatter != null ? valueFormatter!(value) : '$value';

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: AppTypography.titleSmall(isDark: isDark),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: AppTypography.caption(isDark: isDark),
                ),
              ],
            ],
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _StepperCircleButton(
              icon: Icons.remove_rounded,
              enabled: canDecrement,
              borderColor: canDecrement ? activeBorder : disabledBorder,
              iconColor: canDecrement ? ink : disabledInk,
              tooltip: 'Decrease $title',
              onTap: canDecrement ? () => onChanged(value - 1) : null,
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 32),
              child: AnimatedSwitcher(
                duration: AppMotion.duration(context, const Duration(milliseconds: 160)),
                transitionBuilder: (child, anim) {
                  return FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.25),
                        end: Offset.zero,
                      ).animate(CurvedAnimation(
                        parent: anim,
                        curve: KithMotionTokens.standardCurve,
                      )),
                      child: child,
                    ),
                  );
                },
                child: Text(
                  displayText,
                  key: ValueKey<String>(displayText),
                  textAlign: TextAlign.center,
                  style: AppTypography.moneySmall(isDark: isDark),
                ),
              ),
            ),
            _StepperCircleButton(
              icon: Icons.add_rounded,
              enabled: canIncrement,
              borderColor: canIncrement ? activeBorder : disabledBorder,
              iconColor: canIncrement ? ink : disabledInk,
              tooltip: 'Increase $title',
              onTap: canIncrement ? () => onChanged(value + 1) : null,
            ),
          ],
        ),
      ],
    );
  }
}

class _StepperCircleButton extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final Color borderColor;
  final Color iconColor;
  final String tooltip;
  final VoidCallback? onTap;

  const _StepperCircleButton({
    required this.icon,
    required this.enabled,
    required this.borderColor,
    required this.iconColor,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TactilePressable(
      semanticsLabel: tooltip,
      enabled: enabled,
      pressedScale: 0.97,
      isPrimaryAction: false,
      onTap: onTap,
      child: SizedBox(
        width: 48,
        height: 48,
        child: Center(
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: borderColor, width: 1.2),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 16, color: iconColor),
          ),
        ),
      ),
    );
  }
}

/// Morphing accordion card:
/// - **Collapsed:** crisp `56dp` pill (`Radius 16`), muted prompt on left and bold summary on right.
/// - **Expanded:** `#FFFFFF` elevated card (`Radius 24`, padding `20dp`) with `22sp` bold header,
///   expanded body content, and optional `Clear all` + Teal-Emerald CTA footer.
class KithAccordionCard extends StatelessWidget {
  final bool isExpanded;
  final String collapsedLabel;
  final String collapsedValue;
  final String expandedTitle;
  final Widget body;
  final VoidCallback onTapCollapsed;
  final VoidCallback? onClear;
  final String? clearLabel;
  final VoidCallback? onActionPressed;
  final String? actionLabel;

  const KithAccordionCard({
    super.key,
    required this.isExpanded,
    required this.collapsedLabel,
    required this.collapsedValue,
    required this.expandedTitle,
    required this.body,
    required this.onTapCollapsed,
    this.onClear,
    this.clearLabel = 'Clear all',
    this.onActionPressed,
    this.actionLabel,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final border = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;

    return AnimatedContainer(
      duration: AppMotion.duration(context, KithMotionTokens.accordionDuration),
      curve: KithMotionTokens.standardCurve,
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(isExpanded ? 24 : 16),
        border: Border.all(color: border, width: 1.0),
        boxShadow: isDark
            ? AppElevation.darkCard
            : (isExpanded ? AppElevation.lightFloating : AppElevation.lightCard),
      ),
      child: AnimatedSize(
        duration: AppMotion.duration(context, KithMotionTokens.accordionDuration),
        curve: KithMotionTokens.standardCurve,
        alignment: Alignment.topCenter,
        child: isExpanded
            ? Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      expandedTitle,
                      style: AppTypography.sectionHeader(isDark: isDark).copyWith(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 16),
                    body,
                    if (onClear != null || (actionLabel != null && onActionPressed != null)) ...[
                      const SizedBox(height: 18),
                      Divider(
                        height: 1,
                        thickness: 1,
                        color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          if (onClear != null)
                            GestureDetector(
                              onTap: () {
                                HapticHelper.selection();
                                onClear!();
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                                child: Text(
                                  clearLabel ?? 'Clear all',
                                  style: AppTypography.bodyMedium(isDark: isDark).copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: isDark
                                        ? AppColors.darkTextPrimary
                                        : AppColors.inkPrimary,
                                    decoration: TextDecoration.underline,
                                  ),
                                ),
                              ),
                            ),
                          const Spacer(),
                          if (actionLabel != null && onActionPressed != null)
                            KithTactileScale(
                              onTap: onActionPressed,
                              child: Container(
                                height: 48,
                                padding: const EdgeInsets.symmetric(horizontal: 22),
                                decoration: BoxDecoration(
                                  color: AppColors.rauschPrimary,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  actionLabel!,
                                  style: AppTypography.buttonText(color: Colors.white),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              )
            : Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () {
                    HapticHelper.selection();
                    onTapCollapsed();
                  },
                  child: Container(
                    height: 56,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      children: [
                        Text(
                          collapsedLabel,
                          style: AppTypography.bodyMedium(isDark: isDark).copyWith(
                            color: isDark
                                ? AppColors.darkTextSecondary
                                : AppColors.inkSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const Spacer(),
                        Flexible(
                          child: Text(
                            collapsedValue,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.bodyMedium(isDark: isDark).copyWith(
                              fontWeight: FontWeight.w600,
                              color: isDark
                                  ? AppColors.darkTextPrimary
                                  : AppColors.inkPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

/// Interactive `Dates | Flexible` range selector with animated `#222222` spring
/// endpoints (`0.7 -> 1.0` `200ms`), `#F7F7F7` range highlight bands, and
/// optional `#EBF7EC` / `#008A05` available highlight circles.
class KithAnimatedDateRangePicker extends StatefulWidget {
  final DateTime? startDate;
  final DateTime? endDate;
  final void Function(DateTime? start, DateTime? end) onRangeChanged;
  final Set<DateTime>? availableHighlights;

  const KithAnimatedDateRangePicker({
    super.key,
    this.startDate,
    this.endDate,
    required this.onRangeChanged,
    this.availableHighlights,
  });

  @override
  State<KithAnimatedDateRangePicker> createState() => _KithAnimatedDateRangePickerState();
}

class _KithAnimatedDateRangePickerState extends State<KithAnimatedDateRangePicker> {
  int _tabIndex = 0; // 0 = Dates, 1 = Flexible
  late DateTime _visibleMonth;
  String _selectedFlexibleOption = 'Week';

  @override
  void initState() {
    super.initState();
    final base = widget.startDate ?? DateTime.now();
    _visibleMonth = DateTime(base.year, base.month);
  }

  DateTime _dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  bool _isSameDay(DateTime? a, DateTime? b) {
    if (a == null || b == null) return false;
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  void _selectDay(DateTime day) {
    HapticHelper.selection();
    final d = _dayOnly(day);
    final s = widget.startDate != null ? _dayOnly(widget.startDate!) : null;
    final e = widget.endDate != null ? _dayOnly(widget.endDate!) : null;

    if (s == null || e != null || d.isBefore(s)) {
      widget.onRangeChanged(d, null);
    } else if (_isSameDay(s, d)) {
      widget.onRangeChanged(d, d);
    } else {
      widget.onRangeChanged(s, d);
    }
  }

  void _applyFlexible(String preset) {
    HapticHelper.selection();
    setState(() => _selectedFlexibleOption = preset);
    final now = _dayOnly(DateTime.now());
    switch (preset) {
      case 'Weekend':
        final daysToFri = (DateTime.friday - now.weekday + 7) % 7;
        final fri = now.add(Duration(days: daysToFri));
        widget.onRangeChanged(fri, fri.add(const Duration(days: 2)));
        break;
      case 'Month':
        widget.onRangeChanged(now, now.add(const Duration(days: 30)));
        break;
      case '±3 days':
        widget.onRangeChanged(now, now.add(const Duration(days: 3)));
        break;
      case 'Week':
      default:
        widget.onRangeChanged(now, now.add(const Duration(days: 7)));
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaceSubtle = isDark ? AppColors.darkSurfaceSubtle : AppColors.canvasBackground;
    final activePillBg = isDark ? AppColors.darkSurfaceElevated : Colors.white;
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final secondary = isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Top Segmented Bar: Dates | Flexible
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: surfaceSubtle,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            children: [
              _SegmentTab(
                label: 'Dates',
                selected: _tabIndex == 0,
                activeBg: activePillBg,
                ink: ink,
                muted: secondary,
                onTap: () {
                  HapticHelper.selection();
                  setState(() => _tabIndex = 0);
                },
              ),
              _SegmentTab(
                label: 'Flexible',
                selected: _tabIndex == 1,
                activeBg: activePillBg,
                ink: ink,
                muted: secondary,
                onTap: () {
                  HapticHelper.selection();
                  setState(() => _tabIndex = 1);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        AnimatedCrossFade(
          duration: AppMotion.duration(context, const Duration(milliseconds: 220)),
          crossFadeState:
              _tabIndex == 0 ? CrossFadeState.showFirst : CrossFadeState.showSecond,
          firstChild: _buildCalendarGrid(context, isDark),
          secondChild: _buildFlexibleView(context, isDark),
        ),
      ],
    );
  }

  Widget _buildFlexibleView(BuildContext context, bool isDark) {
    final options = const ['Weekend', 'Week', 'Month', '±3 days'];
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'How long would you like to travel?',
          style: AppTypography.titleSmall(isDark: isDark),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: options.map((opt) {
            final selected = _selectedFlexibleOption == opt;
            return KithTactileScale(
              onTap: () => _applyFlexible(opt),
              child: AnimatedContainer(
                duration: AppMotion.duration(context, const Duration(milliseconds: 180)),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                decoration: BoxDecoration(
                  color: selected
                      ? (isDark ? AppColors.darkSurfaceElevated : AppColors.canvasBackground)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: selected
                        ? ink
                        : (isDark ? AppColors.darkBorderSubtle : AppColors.borderStrong),
                    width: selected ? 1.5 : 1.0,
                  ),
                ),
                child: Text(
                  opt,
                  style: AppTypography.bodyMedium(isDark: isDark).copyWith(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: ink,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildCalendarGrid(BuildContext context, bool isDark) {
    final daysInMonth = DateUtils.getDaysInMonth(_visibleMonth.year, _visibleMonth.month);
    final firstWeekday = DateTime(_visibleMonth.year, _visibleMonth.month, 1).weekday;
    final leadingBlanks = (firstWeekday - 1) % 7;
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final secondary = isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary;
    final rangeBandColor = isDark ? AppColors.darkSurfaceSubtle : AppColors.canvasBackground;
    final start = widget.startDate != null ? _dayOnly(widget.startDate!) : null;
    final end = widget.endDate != null ? _dayOnly(widget.endDate!) : null;
    final today = _dayOnly(DateTime.now());

    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(
              icon: Icon(Icons.chevron_left_rounded, color: ink),
              onPressed: () {
                HapticHelper.selection();
                setState(() {
                  _visibleMonth = DateTime(_visibleMonth.year, _visibleMonth.month - 1);
                });
              },
            ),
            Text(
              DateFormat('MMMM yyyy').format(_visibleMonth),
              style: AppTypography.titleSmall(isDark: isDark),
            ),
            IconButton(
              icon: Icon(Icons.chevron_right_rounded, color: ink),
              onPressed: () {
                HapticHelper.selection();
                setState(() {
                  _visibleMonth = DateTime(_visibleMonth.year, _visibleMonth.month + 1);
                });
              },
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: const ['M', 'T', 'W', 'T', 'F', 'S', 'S']
              .map(
                (label) => Expanded(
                  child: Center(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.inkSecondary,
                      ),
                    ),
                  ),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 6),
        GridView.builder(
          physics: const NeverScrollableScrollPhysics(),
          shrinkWrap: true,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            mainAxisSpacing: 4,
            childAspectRatio: 1.05,
          ),
          itemCount: leadingBlanks + daysInMonth,
          itemBuilder: (context, index) {
            if (index < leadingBlanks) {
              return const SizedBox.shrink();
            }
            final dayNum = index - leadingBlanks + 1;
            final date = DateTime(_visibleMonth.year, _visibleMonth.month, dayNum);
            final isStart = _isSameDay(date, start);
            final isEnd = _isSameDay(date, end);
            final isEndpoint = isStart || isEnd;
            final inRange = start != null &&
                end != null &&
                date.isAfter(start) &&
                date.isBefore(end);
            final isAvailableHighlight =
                _isSameDay(date, today) ||
                (widget.availableHighlights?.any((h) => _isSameDay(h, date)) ?? false);

            return GestureDetector(
              onTap: () => _selectDay(date),
              child: Container(
                decoration: BoxDecoration(
                  color: inRange ? rangeBandColor : Colors.transparent,
                  borderRadius: BorderRadius.horizontal(
                    left: isStart ? const Radius.circular(20) : Radius.zero,
                    right: isEnd ? const Radius.circular(20) : Radius.zero,
                  ),
                ),
                alignment: Alignment.center,
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: isEndpoint ? 0.7 : 1.0, end: 1.0),
                  duration: AppMotion.duration(context, KithMotionTokens.datePopDuration),
                  curve: KithMotionTokens.popCurve,
                  key: ValueKey<String>('$dayNum-$isEndpoint'),
                  builder: (context, scale, child) {
                    return Transform.scale(scale: scale, child: child);
                  },
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isEndpoint
                          ? (isDark ? Colors.white : AppColors.inkPrimary)
                          : (isAvailableHighlight
                              ? AppColors.successSoftTint
                              : Colors.transparent),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '$dayNum',
                      style: AppTypography.bodyMedium(isDark: isDark).copyWith(
                        fontSize: 13.5,
                        fontWeight: isEndpoint || isAvailableHighlight
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: isEndpoint
                            ? (isDark ? AppColors.inkPrimary : Colors.white)
                            : (isAvailableHighlight
                                ? AppColors.airbnbSuccess
                                : (date.isBefore(today) ? secondary.withValues(alpha: 0.65) : ink)),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _SegmentTab extends StatelessWidget {
  final String label;
  final bool selected;
  final Color activeBg;
  final Color ink;
  final Color muted;
  final VoidCallback onTap;

  const _SegmentTab({
    required this.label,
    required this.selected,
    required this.activeBg,
    required this.ink,
    required this.muted,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.duration(context, const Duration(milliseconds: 180)),
          curve: KithMotionTokens.standardCurve,
          height: 38,
          decoration: BoxDecoration(
            color: selected ? activeBg : Colors.transparent,
            borderRadius: BorderRadius.circular(20),
            boxShadow: selected
                ? [
                    const BoxShadow(
                      color: Color(0x0F000000),
                      blurRadius: 8,
                      offset: Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? ink : muted,
            ),
          ),
        ),
      ),
    );
  }
}

/// Interactive `DraggableScrollableSheet` container with `Radius 24` top sheet
/// rounding, a centered `36dp x 4dp` `#DDDDDD` drag handle pill, and an optional
/// hovering dark `#222222` action pill (`BorderRadius.circular(24)`).
class KithDraggableBottomSheet extends StatelessWidget {
  final ScrollableWidgetBuilder builder;
  final double initialChildSize;
  final double minChildSize;
  final double maxChildSize;
  final String? floatingPillLabel;
  final IconData? floatingPillIcon;
  final VoidCallback? onFloatingPillTap;

  const KithDraggableBottomSheet({
    super.key,
    required this.builder,
    this.initialChildSize = 0.62,
    this.minChildSize = 0.25,
    this.maxChildSize = 0.94,
    this.floatingPillLabel,
    this.floatingPillIcon,
    this.onFloatingPillTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final handleColor = isDark ? AppColors.darkBorderStrong : AppColors.divider;

    return Stack(
      children: [
        DraggableScrollableSheet(
          initialChildSize: initialChildSize,
          minChildSize: minChildSize,
          maxChildSize: maxChildSize,
          snap: true,
          builder: (context, scrollController) {
            return Container(
              decoration: BoxDecoration(
                color: sheetBg,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.10),
                    blurRadius: 24,
                    offset: const Offset(0, -4),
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
                    child: builder(context, scrollController),
                  ),
                ],
              ),
            );
          },
        ),
        if (floatingPillLabel != null && onFloatingPillTap != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 20,
            child: Center(
              child: KithTactileScale(
                onTap: onFloatingPillTap,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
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
                        floatingPillLabel!,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: isDark ? AppColors.inkPrimary : Colors.white,
                        ),
                      ),
                      if (floatingPillIcon != null) ...[
                        const SizedBox(width: 6),
                        Icon(
                          floatingPillIcon,
                          size: 16,
                          color: isDark ? AppColors.inkPrimary : Colors.white,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
