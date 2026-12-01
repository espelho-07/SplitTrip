import 'package:flutter/material.dart';
import '../../../../core/design_system/motion.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/utils/haptic_feedback_helper.dart';
import '../../../../domain/models/trip.dart';

enum TripStatusFilter {
  all('All'),
  active('Active'),
  completed('Completed');

  final String label;
  const TripStatusFilter(this.label);

  String getLocalizedLabel(AppLocalizations l10n) {
    switch (this) {
      case TripStatusFilter.all:
        return l10n.tripFilterStatusAll;
      case TripStatusFilter.active:
        return l10n.tripFilterStatusActive;
      case TripStatusFilter.completed:
        return l10n.tripFilterStatusCompleted;
    }
  }
}

enum TripDateFilter {
  allTime('All time'),
  thisMonth('This month'),
  last3Months('Last 3 months'),
  thisYear('This year');

  final String label;
  const TripDateFilter(this.label);

  String getLocalizedLabel(AppLocalizations l10n) {
    switch (this) {
      case TripDateFilter.allTime:
        return l10n.tripFilterDateAllTime;
      case TripDateFilter.thisMonth:
        return l10n.tripFilterDateThisMonth;
      case TripDateFilter.last3Months:
        return l10n.tripFilterDateLast3Months;
      case TripDateFilter.thisYear:
        return l10n.tripFilterDateThisYear;
    }
  }
}

enum TripSortFilter {
  newestFirst('Newest first'),
  oldestFirst('Oldest first'),
  highestExpense('Highest expense'),
  lowestExpense('Lowest expense');

  final String label;
  const TripSortFilter(this.label);

  String getLocalizedLabel(AppLocalizations l10n) {
    switch (this) {
      case TripSortFilter.newestFirst:
        return l10n.tripFilterSortNewest;
      case TripSortFilter.oldestFirst:
        return l10n.tripFilterSortOldest;
      case TripSortFilter.highestExpense:
        return l10n.tripFilterSortHighest;
      case TripSortFilter.lowestExpense:
        return l10n.tripFilterSortLowest;
    }
  }
}

/// Immutable filter criteria model for Kith Trips page
class TripFilterCriteria {
  final TripStatusFilter status;
  final TripDateFilter date;
  final TripSortFilter sort;

  const TripFilterCriteria({
    this.status = TripStatusFilter.all,
    this.date = TripDateFilter.allTime,
    this.sort = TripSortFilter.newestFirst,
  });

  int get activeFilterCount {
    int count = 0;
    if (status != TripStatusFilter.all) count++;
    if (date != TripDateFilter.allTime) count++;
    if (sort != TripSortFilter.newestFirst) count++;
    return count;
  }

  bool get isFiltered => activeFilterCount > 0;

  TripFilterCriteria copyWith({
    TripStatusFilter? status,
    TripDateFilter? date,
    TripSortFilter? sort,
  }) {
    return TripFilterCriteria(
      status: status ?? this.status,
      date: date ?? this.date,
      sort: sort ?? this.sort,
    );
  }

  /// Filters and sorts a given list of trips based on this criteria
  List<Trip> filterAndSort(List<Trip> trips, {Map<String, int> tripTotalsPaise = const {}}) {
    final now = DateTime.now();
    var filtered = trips.where((trip) {
      // 1. Status filter
      if (status == TripStatusFilter.active) {
        if (!trip.lifecycleState.isActive && !trip.lifecycleState.isCompleting) {
          return false;
        }
      } else if (status == TripStatusFilter.completed) {
        if (!trip.lifecycleState.isCompleted) {
          return false;
        }
      }

      // 2. Date filter
      final tripDate = trip.completedAt ?? trip.startedAt;
      if (date == TripDateFilter.thisMonth) {
        if (tripDate.year != now.year || tripDate.month != now.month) {
          return false;
        }
      } else if (date == TripDateFilter.last3Months) {
        final threeMonthsAgo = DateTime(now.year, now.month - 3, now.day);
        if (tripDate.isBefore(threeMonthsAgo)) {
          return false;
        }
      } else if (date == TripDateFilter.thisYear) {
        if (tripDate.year != now.year) {
          return false;
        }
      }

      return true;
    }).toList();

    // 3. Sort filter
    filtered.sort((a, b) {
      switch (sort) {
        case TripSortFilter.newestFirst:
          final aDate = a.completedAt ?? a.startedAt;
          final bDate = b.completedAt ?? b.startedAt;
          return bDate.compareTo(aDate);
        case TripSortFilter.oldestFirst:
          final aDate = a.completedAt ?? a.startedAt;
          final bDate = b.completedAt ?? b.startedAt;
          return aDate.compareTo(bDate);
        case TripSortFilter.highestExpense:
          final aTotal = tripTotalsPaise[a.id] ?? 0;
          final bTotal = tripTotalsPaise[b.id] ?? 0;
          return bTotal.compareTo(aTotal);
        case TripSortFilter.lowestExpense:
          final aTotal = tripTotalsPaise[a.id] ?? 0;
          final bTotal = tripTotalsPaise[b.id] ?? 0;
          return aTotal.compareTo(bTotal);
      }
    });

    return filtered;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TripFilterCriteria &&
          runtimeType == other.runtimeType &&
          status == other.status &&
          date == other.date &&
          sort == other.sort;

  @override
  int get hashCode => status.hashCode ^ date.hashCode ^ sort.hashCode;
}

/// Premium bottom sheet for filtering & sorting Kith trips
class TripFilterSheet extends StatefulWidget {
  final TripFilterCriteria initialCriteria;
  final ValueChanged<TripFilterCriteria> onApply;

  const TripFilterSheet({
    super.key,
    required this.initialCriteria,
    required this.onApply,
  });

  static Future<TripFilterCriteria?> show(
    BuildContext context, {
    required TripFilterCriteria initialCriteria,
    required ValueChanged<TripFilterCriteria> onApply,
  }) {
    return showModalBottomSheet<TripFilterCriteria>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => TripFilterSheet(
        initialCriteria: initialCriteria,
        onApply: onApply,
      ),
    );
  }

  @override
  State<TripFilterSheet> createState() => _TripFilterSheetState();
}

class _TripFilterSheetState extends State<TripFilterSheet> {
  late TripStatusFilter _status;
  late TripDateFilter _date;
  late TripSortFilter _sort;
  RangeValues _budgetRange = const RangeValues(0, 100);

  @override
  void initState() {
    super.initState();
    _status = widget.initialCriteria.status;
    _date = widget.initialCriteria.date;
    _sort = widget.initialCriteria.sort;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = context.l10n;
    final currentCriteria = TripFilterCriteria(status: _status, date: _date, sort: _sort);
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final sheetBg = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final hairline = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;

    return Container(
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: hairline, width: 1)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.55 : 0.14),
            blurRadius: 28,
            offset: const Offset(0, -8),
          ),
        ],
      ),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 12,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Drag handle (36dp x 4dp #DDDDDD)
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkBorderStrong : AppColors.divider,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Header Row
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  l10n.tripFilterTitle,
                  style: AppTypography.sectionHeader(isDark: isDark),
                ),
                if (currentCriteria.isFiltered || _budgetRange.start > 0 || _budgetRange.end < 100)
                  GestureDetector(
                    onTap: () {
                      HapticHelper.light();
                      setState(() {
                        _status = TripStatusFilter.all;
                        _date = TripDateFilter.allTime;
                        _sort = TripSortFilter.newestFirst;
                        _budgetRange = const RangeValues(0, 100);
                      });
                    },
                    child: Text(
                      l10n.tripFilterClear,
                      style: AppTypography.bodyMedium(isDark: isDark).copyWith(
                        fontWeight: FontWeight.w600,
                        color: ink,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
              ],
            ),

            const SizedBox(height: 20),

            // Animated Equalizer Expense Distribution Histogram
            _buildSectionTitle('EXPENSE DISTRIBUTION', isDark),
            const SizedBox(height: 10),
            _ExpenseDistributionEqualizer(
              range: _budgetRange,
              isDark: isDark,
              onChanged: (next) {
                HapticHelper.selection();
                setState(() => _budgetRange = next);
              },
            ),

            const SizedBox(height: 20),

            // 1. Status Section
            _buildSectionTitle(l10n.tripFilterStatusHeader.toUpperCase(), isDark),
            const SizedBox(height: 10),
            _buildChoiceRow<TripStatusFilter>(
              options: TripStatusFilter.values,
              selected: _status,
              labelOf: (val) => val.getLocalizedLabel(l10n),
              onSelected: (val) {
                HapticHelper.selection();
                setState(() => _status = val);
              },
              isDark: isDark,
            ),

            const SizedBox(height: 20),

            // 2. Date Section
            _buildSectionTitle(l10n.tripFilterDateHeader.toUpperCase(), isDark),
            const SizedBox(height: 10),
            _buildChoiceWrap<TripDateFilter>(
              options: TripDateFilter.values,
              selected: _date,
              labelOf: (val) => val.getLocalizedLabel(l10n),
              onSelected: (val) {
                HapticHelper.selection();
                setState(() => _date = val);
              },
              isDark: isDark,
            ),

            const SizedBox(height: 20),

            // 3. Sort Section
            _buildSectionTitle(l10n.tripFilterSortHeader.toUpperCase(), isDark),
            const SizedBox(height: 10),
            _buildChoiceWrap<TripSortFilter>(
              options: TripSortFilter.values,
              selected: _sort,
              labelOf: (val) => val.getLocalizedLabel(l10n),
              onSelected: (val) {
                HapticHelper.selection();
                setState(() => _sort = val);
              },
              isDark: isDark,
            ),

            const SizedBox(height: 24),

            // Action Buttons (Airbnb hairline cancel + Rausch Coral CTA Radius 12)
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      HapticHelper.light();
                      Navigator.of(context).pop();
                    },
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      side: BorderSide(
                        color: isDark ? AppColors.darkBorderStrong : AppColors.borderStrong,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      l10n.tripFilterCancelBtn,
                      style: AppTypography.bodyMedium(isDark: isDark).copyWith(
                        fontWeight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: KithTactileScale(
                    onTap: () {
                      HapticHelper.medium();
                      final criteria = TripFilterCriteria(
                        status: _status,
                        date: _date,
                        sort: _sort,
                      );
                      widget.onApply(criteria);
                      Navigator.of(context).pop(criteria);
                    },
                    child: Container(
                      height: 48,
                      decoration: BoxDecoration(
                        color: AppColors.rauschPrimary,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        currentCriteria.isFiltered
                            ? l10n.tripFilterApplyCount(currentCriteria.activeFilterCount)
                            : l10n.tripFilterApplyBtn,
                        style: AppTypography.buttonText(color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionTitle(String title, bool isDark) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.8,
        color: isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary,
      ),
    );
  }

  Widget _buildChoiceRow<T>({
    required List<T> options,
    required T selected,
    required String Function(T) labelOf,
    required ValueChanged<T> onSelected,
    required bool isDark,
  }) {
    final activeInk = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    return Row(
      children: options.map((opt) {
        final isSelected = opt == selected;
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4.0),
            child: GestureDetector(
              onTap: () => onSelected(opt),
              child: AnimatedContainer(
                duration: AppMotion.duration(context, const Duration(milliseconds: 180)),
                curve: KithMotionTokens.standardCurve,
                padding: const EdgeInsets.symmetric(vertical: 11),
                decoration: BoxDecoration(
                  color: isSelected
                      ? (isDark ? AppColors.darkSurfaceElevated : AppColors.canvasBackground)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isSelected
                        ? activeInk
                        : (isDark ? AppColors.darkBorderSubtle : AppColors.borderStrong),
                    width: isSelected ? 1.5 : 1.0,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  labelOf(opt),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: isSelected
                        ? activeInk
                        : (isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary),
                  ),
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildChoiceWrap<T>({
    required List<T> options,
    required T selected,
    required String Function(T) labelOf,
    required ValueChanged<T> onSelected,
    required bool isDark,
  }) {
    final activeInk = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: options.map((opt) {
        final isSelected = opt == selected;
        return GestureDetector(
          onTap: () => onSelected(opt),
          child: AnimatedContainer(
            duration: AppMotion.duration(context, const Duration(milliseconds: 180)),
            curve: KithMotionTokens.standardCurve,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: isSelected
                  ? (isDark ? AppColors.darkSurfaceElevated : AppColors.canvasBackground)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isSelected
                    ? activeInk
                    : (isDark ? AppColors.darkBorderSubtle : AppColors.borderStrong),
                width: isSelected ? 1.5 : 1.0,
              ),
            ),
            child: Text(
              labelOf(opt),
              style: TextStyle(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected
                    ? activeInk
                    : (isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

/// Animated equalizer bar histogram visualizer with dual-thumb range filter.
class _ExpenseDistributionEqualizer extends StatelessWidget {
  final RangeValues range;
  final bool isDark;
  final ValueChanged<RangeValues> onChanged;

  const _ExpenseDistributionEqualizer({
    required this.range,
    required this.isDark,
    required this.onChanged,
  });

  static const List<double> _heights = [
    0.22, 0.36, 0.54, 0.78, 0.92, 1.0, 0.85, 0.68, 0.82, 0.60, 0.42, 0.28,
  ];

  @override
  Widget build(BuildContext context) {
    final activeBarColor = isDark ? AppColors.rauschPrimary : AppColors.inkPrimary;
    final inactiveBarColor = isDark ? AppColors.darkSurfaceSubtle : AppColors.borderSubtle;

    return Column(
      children: [
        SizedBox(
          height: 52,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: List.generate(_heights.length, (i) {
              final bucketPct = (i / (_heights.length - 1)) * 100.0;
              final inRange = bucketPct >= range.start && bucketPct <= range.end;
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: AnimatedContainer(
                    duration: AppMotion.duration(context, const Duration(milliseconds: 220)),
                    curve: KithMotionTokens.standardCurve,
                    height: 10 + (_heights[i] * 38),
                    decoration: BoxDecoration(
                      color: inRange ? activeBarColor : inactiveBarColor,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: activeBarColor,
            inactiveTrackColor: inactiveBarColor,
            thumbColor: isDark ? Colors.white : AppColors.cardSurface,
            overlayColor: AppColors.rauschPrimary.withValues(alpha: 0.12),
            trackHeight: 2.5,
          ),
          child: RangeSlider(
            values: range,
            min: 0,
            max: 100,
            divisions: 10,
            onChanged: onChanged,
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Min · ₹${(range.start * 500).round()}',
              style: AppTypography.caption(isDark: isDark).copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              range.end >= 100 ? 'Max · ₹50,000+' : 'Max · ₹${(range.end * 500).round()}',
              style: AppTypography.caption(isDark: isDark).copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
