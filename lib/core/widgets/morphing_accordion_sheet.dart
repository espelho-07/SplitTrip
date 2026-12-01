import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'tactile_pressable.dart';
import '../design_system/motion.dart';
import 'offline_mode_notice_dialog.dart';
import '../theme/app_colors.dart';
import '../theme/app_elevation.dart';
import '../theme/app_typography.dart';
import '../utils/currency_formatter.dart';
import '../utils/haptic_feedback_helper.dart';
import '../../domain/enums/expense_category.dart';
import '../../domain/models/balance_summary.dart';
import '../../domain/models/trip.dart';

/// Top mode tabs supported inside [MorphingAccordionSheet].
enum MorphingFlowMode {
  trips('Trips'),
  expenses('Expenses'),
  settle('Settle');

  final String label;
  const MorphingFlowMode(this.label);

  static MorphingFlowMode fromString(String? raw) {
    switch ((raw ?? '').toLowerCase()) {
      case 'expenses':
      case 'expense':
        return MorphingFlowMode.expenses;
      case 'settle':
      case 'settlements':
        return MorphingFlowMode.settle;
      case 'trips':
      default:
        return MorphingFlowMode.trips;
    }
  }
}

/// Structured output emitted when the user submits [MorphingAccordionSheet].
class MorphingAccordionResult {
  final MorphingFlowMode mode;
  final String query;
  final ExpenseCategory? category;
  final Trip? selectedTrip;
  final DateTime? startDate;
  final DateTime? endDate;
  final int primaryCount;
  final int extraSharesCount;
  final Map<String, int> memberCounts;

  const MorphingAccordionResult({
    required this.mode,
    required this.query,
    this.category,
    this.selectedTrip,
    this.startDate,
    this.endDate,
    required this.primaryCount,
    required this.extraSharesCount,
    this.memberCounts = const {},
  });

  int get totalSplitCount {
    if (memberCounts.isNotEmpty) {
      return memberCounts.values.fold<int>(0, (sum, v) => sum + v);
    }
    return primaryCount + extraSharesCount;
  }

  bool get hasAnyFilter =>
      query.trim().isNotEmpty ||
      category != null ||
      selectedTrip != null ||
      startDate != null ||
      endDate != null ||
      totalSplitCount > 2;
}

/// Formats compact Airbnb-style date range labels such as `"10–12 Jan 2027"`.
String formatMorphingDateRange(DateTime? start, DateTime? end) {
  if (start == null) return 'Add dates';
  if (end == null ||
      (start.year == end.year &&
          start.month == end.month &&
          start.day == end.day)) {
    return DateFormat('d MMM yyyy').format(start);
  }
  final orderedStart = start.isBefore(end) ? start : end;
  final orderedEnd = start.isBefore(end) ? end : start;
  if (orderedStart.year == orderedEnd.year &&
      orderedStart.month == orderedEnd.month) {
    return '${orderedStart.day}–${orderedEnd.day} ${DateFormat('MMM yyyy').format(orderedStart)}';
  }
  if (orderedStart.year == orderedEnd.year) {
    return '${DateFormat('d MMM').format(orderedStart)} – ${DateFormat('d MMM yyyy').format(orderedEnd)}';
  }
  return '${DateFormat('d MMM yyyy').format(orderedStart)} – ${DateFormat('d MMM yyyy').format(orderedEnd)}';
}

/// Floating `56dp` stadium pill trigger (`BorderRadius.circular(40)`, `#FFFFFF`,
/// soft ambient elevation) with centered search icon and `"Find trip or add expense"`.
class MorphingSearchPillTrigger extends StatelessWidget {
  final String heroTag;
  final String label;
  final VoidCallback onTap;

  const MorphingSearchPillTrigger({
    super.key,
    required this.heroTag,
    this.label = 'Find trip or add expense',
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final border = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;

    return Semantics(
      button: true,
      label: label,
      child: KithTactileScale(
        pressedScale: 0.97,
        onTap: onTap,
        child: Hero(
          tag: heroTag,
          createRectTween: (begin, end) =>
              MaterialRectCenterArcTween(begin: begin, end: end),
          child: Material(
            color: Colors.transparent,
            child: Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(40),
                border: Border.all(color: border, width: 1.0),
                boxShadow: isDark
                    ? AppElevation.darkCard
                    : AppElevation.lightSearchPill,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.search_rounded, size: 20, color: ink),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodyMedium(isDark: isDark).copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: ink,
                        letterSpacing: -0.2,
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

/// Full-screen layered `#F7F7F7` hero-morphing accordion overlay with:
/// - `320ms` (`Curves.easeOutCubic`) shared-element Hero transition from [MorphingSearchPillTrigger]
/// - Top bar with `X` close circle and animated `Trips` | `Expenses` | `Settle` underline tabs
/// - Step 1 (`"What's this for?"` -> collapsed `56dp` `"For"` summary pill)
/// - Step 2 (Custom `Dates` | `Flexible` animated date-range calendar -> collapsed `"When"` pill)
/// - Step 3 (`"Who's splitting?"` circular `32dp` `0.90 -> 1.0` spring steppers + vertical digit slide)
/// - Sticky `"Clear all"` + Teal-Emerald CTA footer
class MorphingAccordionSheet extends StatefulWidget {
  final String heroTag;
  final MorphingFlowMode initialMode;
  final List<Trip> trips;
  final Map<String, BalanceSummary> tripBalances;
  final String initialQuery;
  final DateTime? initialStartDate;
  final DateTime? initialEndDate;
  final DateTime? initialCalendarMonth;
  final Future<void> Function(MorphingAccordionResult result)? onSubmitted;

  const MorphingAccordionSheet({
    super.key,
    this.heroTag = 'kith_search_pill_hero',
    this.initialMode = MorphingFlowMode.trips,
    this.trips = const [],
    this.tripBalances = const {},
    this.initialQuery = '',
    this.initialStartDate,
    this.initialEndDate,
    this.initialCalendarMonth,
    this.onSubmitted,
  });

  /// Launches [MorphingAccordionSheet] via a shared-element `320ms`
  /// `Curves.easeOutCubic` Hero route over a dimmed scrim.
  static Future<MorphingAccordionResult?> show(
    BuildContext context, {
    String heroTag = 'kith_search_pill_hero',
    MorphingFlowMode initialMode = MorphingFlowMode.trips,
    List<Trip> trips = const [],
    Map<String, BalanceSummary> tripBalances = const {},
    String initialQuery = '',
    DateTime? initialStartDate,
    DateTime? initialEndDate,
    Future<void> Function(MorphingAccordionResult result)? onSubmitted,
  }) {
    HapticHelper.light();
    return Navigator.of(context, rootNavigator: false).push<MorphingAccordionResult?>(
      PageRouteBuilder<MorphingAccordionResult?>(
        opaque: false,
        barrierDismissible: true,
        barrierColor: Colors.transparent,
        transitionDuration: const Duration(milliseconds: 320),
        reverseTransitionDuration: const Duration(milliseconds: 280),
        pageBuilder: (_, _, _) => MorphingAccordionSheet(
          heroTag: heroTag,
          initialMode: initialMode,
          trips: trips,
          tripBalances: tripBalances,
          initialQuery: initialQuery,
          initialStartDate: initialStartDate,
          initialEndDate: initialEndDate,
          onSubmitted: onSubmitted,
        ),
        transitionsBuilder: (ctx, animation, _, child) {
          if (AppMotion.prefersReducedMotion(ctx)) {
            return child;
          }
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return Stack(
            children: [
              FadeTransition(
                opacity: curved,
                child: ColoredBox(
                  color: const Color(0x5C000000),
                  child: const SizedBox.expand(),
                ),
              ),
              FadeTransition(
                opacity: CurvedAnimation(
                  parent: animation,
                  curve: const Interval(0.08, 1.0, curve: Curves.easeOutCubic),
                ),
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.035),
                    end: Offset.zero,
                  ).animate(curved),
                  child: child,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  State<MorphingAccordionSheet> createState() => _MorphingAccordionSheetState();
}

class _MorphingAccordionSheetState extends State<MorphingAccordionSheet> {
  late MorphingFlowMode _mode;
  int _activeStep = 0; // 0: For, 1: When, 2: Who
  late final TextEditingController _queryController;
  ExpenseCategory? _selectedCategory;
  Trip? _selectedTrip;
  DateTime? _startDate;
  DateTime? _endDate;
  int _primaryMembersCount = 2;
  int _extraSharesCount = 0;
  final Map<String, int> _memberCounts = {};

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _queryController = TextEditingController(text: widget.initialQuery);
    _startDate = widget.initialStartDate;
    _endDate = widget.initialEndDate;
    if (widget.trips.isNotEmpty) {
      _selectedTrip = widget.trips.firstWhere(
        (t) => t.lifecycleState.isActive || t.lifecycleState.isCompleting,
        orElse: () => widget.trips.first,
      );
      if (widget.initialMode == MorphingFlowMode.trips && widget.initialQuery.isEmpty) {
        _selectedTrip = null;
      } else {
        _seedMembersForTrip(_selectedTrip);
      }
    }
  }

  void _seedMembersForTrip(Trip? trip) {
    _memberCounts.clear();
    if (trip == null) return;
    for (final member in trip.members) {
      _memberCounts[member.id] = 1;
    }
    _primaryMembersCount = trip.members.length.clamp(1, 50);
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  String get _step1Summary {
    final text = _queryController.text.trim();
    if (text.isNotEmpty && _selectedCategory != null) {
      return '$text · ${_selectedCategory!.displayName}';
    }
    if (text.isNotEmpty) return text;
    if (_selectedTrip != null && _selectedCategory != null) {
      return '${_selectedTrip!.name} · ${_selectedCategory!.displayName}';
    }
    if (_selectedTrip != null) return _selectedTrip!.name;
    if (_selectedCategory != null) return _selectedCategory!.displayName;
    return _mode == MorphingFlowMode.expenses
        ? 'Add title & category'
        : (_mode == MorphingFlowMode.settle ? 'Pick trip to settle' : "I'm flexible");
  }

  String get _step2Summary => formatMorphingDateRange(_startDate, _endDate);

  String get _step3Summary {
    final total = _memberCounts.isNotEmpty
        ? _memberCounts.values.fold<int>(0, (s, v) => s + v)
        : (_primaryMembersCount + _extraSharesCount);
    if (total <= 0) return 'Add members';
    return '$total splitting';
  }

  void _handleClearAll() {
    HapticHelper.selection();
    setState(() {
      _queryController.clear();
      _selectedCategory = null;
      _selectedTrip = null;
      _startDate = null;
      _endDate = null;
      _primaryMembersCount = 2;
      _extraSharesCount = 0;
      _memberCounts.clear();
      _activeStep = 0;
    });
  }

  Future<void> _handleSubmit() async {
    HapticHelper.light();
    final result = MorphingAccordionResult(
      mode: _mode,
      query: _queryController.text.trim(),
      category: _selectedCategory,
      selectedTrip: _selectedTrip,
      startDate: _startDate,
      endDate: _endDate,
      primaryCount: _primaryMembersCount,
      extraSharesCount: _extraSharesCount,
      memberCounts: Map<String, int>.from(_memberCounts),
    );

    if (widget.onSubmitted != null) {
      await widget.onSubmitted!(result);
      if (mounted && _mode == MorphingFlowMode.expenses) {
        await OfflineModeNoticeDialog.showOncePerOfflineSessionIfNeeded(context);
      }
      return;
    }
    if (mounted) {
      Navigator.of(context).pop(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canvas = isDark ? AppColors.darkBackground : AppColors.canvasBackground;
    final cardBg = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final hairline = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;

    final filteredTrips = _filterTrips();
    final primaryCtaLabel = _mode == MorphingFlowMode.expenses
        ? 'Add Expense'
        : (_mode == MorphingFlowMode.settle ? 'Settle Up' : 'Search Trips');
    final primaryCtaIcon = _mode == MorphingFlowMode.expenses
        ? Icons.check_rounded
        : Icons.search_rounded;

    return Scaffold(
      backgroundColor: canvas,
      body: SafeArea(
        child: Column(
          children: [
            // ─── Top Bar: Circular Close (X) + Hero Morph Bar & Animated Tabs ───
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Row(
                children: [
                  Semantics(
                    button: true,
                    label: 'Close',
                    child: KithTactileScale(
                      pressedScale: 0.90,
                      onTap: () => Navigator.of(context).pop(),
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: cardBg,
                              shape: BoxShape.circle,
                              border: Border.all(color: hairline, width: 1.0),
                              boxShadow: isDark
                                  ? AppElevation.darkCard
                                  : AppElevation.lightCard,
                            ),
                            alignment: Alignment.center,
                            child: Icon(Icons.close_rounded, size: 19, color: ink),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _AnimatedModeTabBar(
                      mode: _mode,
                      isDark: isDark,
                      onModeChanged: (next) {
                        HapticHelper.selection();
                        setState(() => _mode = next);
                      },
                    ),
                  ),
                  const SizedBox(width: 40),
                ],
              ),
            ),

            // ─── 3-Step Morphing Accordion Stack ───
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                children: [
                  _MorphStepCard(
                    isExpanded: _activeStep == 0,
                    collapsedLabel: 'For',
                    collapsedValue: _step1Summary,
                    expandedTitle: "What's this for?",
                    isDark: isDark,
                    heroTag: widget.heroTag,
                    onTapCollapsed: () => setState(() => _activeStep = 0),
                    body: _buildStep1Body(isDark, filteredTrips),
                  ),
                  const SizedBox(height: 12),
                  _MorphStepCard(
                    isExpanded: _activeStep == 1,
                    collapsedLabel: 'When',
                    collapsedValue: _step2Summary,
                    expandedTitle: "When's your trip?",
                    isDark: isDark,
                    onTapCollapsed: () => setState(() => _activeStep = 1),
                    body: Column(
                      children: [
                        _MorphDateRangeCalendar(
                          startDate: _startDate,
                          endDate: _endDate,
                          initialMonth: widget.initialCalendarMonth,
                          isDark: isDark,
                          onRangeChanged: (start, end) {
                            setState(() {
                              _startDate = start;
                              _endDate = end;
                            });
                          },
                        ),
                        const SizedBox(height: 14),
                        Align(
                          alignment: Alignment.centerRight,
                          child: KithTactileScale(
                            onTap: () => setState(() => _activeStep = 2),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: isDark ? Colors.white : AppColors.inkPrimary,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                'Next: Split crew',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: isDark ? AppColors.inkPrimary : Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _MorphStepCard(
                    isExpanded: _activeStep == 2,
                    collapsedLabel: 'Who',
                    collapsedValue: _step3Summary,
                    expandedTitle: "Who's splitting?",
                    isDark: isDark,
                    onTapCollapsed: () => setState(() => _activeStep = 2),
                    body: _buildStep3Body(isDark),
                  ),
                ],
              ),
            ),

            // ─── Sticky Bottom Bar: Underlined "Clear all" + Teal-Emerald CTA ───
            Container(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
              decoration: BoxDecoration(
                color: cardBg,
                border: Border(top: BorderSide(color: hairline, width: 1.0)),
              ),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: _handleClearAll,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
                      child: Text(
                        'Clear all',
                        style: AppTypography.bodyMedium(isDark: isDark).copyWith(
                          fontWeight: FontWeight.w600,
                          color: ink,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  KithTactileScale(
                    pressedScale: 0.94,
                    onTap: _handleSubmit,
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 22),
                      decoration: BoxDecoration(
                        color: AppColors.rauschPrimary,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(primaryCtaIcon, size: 18, color: Colors.white),
                          const SizedBox(width: 8),
                          Text(
                            primaryCtaLabel,
                            style: AppTypography.buttonText(color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Trip> _filterTrips() {
    final q = _queryController.text.trim().toLowerCase();
    if (q.isEmpty) return widget.trips;
    return widget.trips
        .where((t) =>
            t.name.toLowerCase().contains(q) ||
            (t.description?.toLowerCase().contains(q) ?? false))
        .toList();
  }

  Widget _buildStep1Body(bool isDark, List<Trip> filteredTrips) {
    final subtle = isDark ? AppColors.darkSurfaceSubtle : AppColors.canvasBackground;
    final hairline = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final muted = isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Rounded Input Field (#F7F7F7 fill, Radius 14)
        Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: subtle,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: hairline, width: 1.0),
          ),
          child: Row(
            children: [
              Icon(Icons.search_rounded, size: 20, color: ink),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _queryController,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => setState(() => _activeStep = 1),
                  textInputAction: TextInputAction.next,
                  style: AppTypography.bodyMedium(isDark: isDark).copyWith(
                    color: ink,
                    fontWeight: FontWeight.w500,
                  ),
                  decoration: InputDecoration(
                    hintText: _mode == MorphingFlowMode.expenses
                        ? 'Expense title or trip (e.g. Goa Hotel)'
                        : 'Find trip, destination, or note',
                    hintStyle: AppTypography.bodyMedium(isDark: isDark).copyWith(
                      color: isDark ? AppColors.darkTextMuted : AppColors.inkDim,
                    ),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                    fillColor: Colors.transparent,
                  ),
                ),
              ),
              if (_queryController.text.isNotEmpty)
                IconButton(
                  icon: Icon(Icons.close_rounded, size: 18, color: muted),
                  onPressed: () {
                    _queryController.clear();
                    setState(() {});
                  },
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Horizontal Quick-Select Category Cards
        Text(
          'Categories',
          style: AppTypography.caption(isDark: isDark).copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 78,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: ExpenseCategory.values.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (_, index) {
              final category = ExpenseCategory.values[index];
              final selected = _selectedCategory == category;
              return KithTactileScale(
                pressedScale: 0.92,
                onTap: () {
                  HapticHelper.selection();
                  setState(() {
                    _selectedCategory = selected ? null : category;
                  });
                },
                child: AnimatedContainer(
                  duration: AppMotion.duration(
                    context,
                    const Duration(milliseconds: 180),
                  ),
                  curve: Curves.easeOutCubic,
                  width: 92,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: selected
                        ? (isDark
                            ? AppColors.darkSurfaceElevated
                            : AppColors.canvasBackground)
                        : (isDark
                            ? AppColors.darkSurfaceSubtle
                            : AppColors.cardSurface),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: selected ? ink : hairline,
                      width: selected ? 1.5 : 1.0,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(category.emoji, style: const TextStyle(fontSize: 20)),
                      const SizedBox(height: 4),
                      Text(
                        category.displayName.split(' ').first,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected ? ink : muted,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),

        if (filteredTrips.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            _mode == MorphingFlowMode.settle ? 'Trips with balances' : 'Your trips',
            style: AppTypography.caption(isDark: isDark).copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          for (final trip in filteredTrips.take(3)) ...[
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () {
                HapticHelper.selection();
                setState(() {
                  _selectedTrip = trip;
                  _seedMembersForTrip(trip);
                  _activeStep = 1;
                });
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: _selectedTrip?.id == trip.id
                      ? (isDark
                          ? AppColors.darkSurfaceElevated
                          : AppColors.rauschSoftTint)
                      : subtle,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _selectedTrip?.id == trip.id
                        ? AppColors.rauschPrimary
                        : Colors.transparent,
                    width: 1.3,
                  ),
                ),
                child: Row(
                  children: [
                    Text(trip.emoji, style: const TextStyle(fontSize: 20)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            trip.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.titleSmall(isDark: isDark),
                          ),
                          Text(
                            '${trip.members.length} members',
                            style: AppTypography.caption(isDark: isDark),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      CurrencyFormatter.formatPaise(
                        widget.tripBalances[trip.id]?.currentUserNetBalanceInPaise ?? 0,
                        currencyCode: trip.currencyCode,
                        showSign: true,
                      ),
                      style: AppTypography.moneySmall(isDark: isDark),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],

        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: KithTactileScale(
            onTap: () => setState(() => _activeStep = 1),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
              decoration: BoxDecoration(
                color: isDark ? Colors.white : AppColors.inkPrimary,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                'Confirm & pick dates',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isDark ? AppColors.inkPrimary : Colors.white,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStep3Body(bool isDark) {
    final hairline = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final selectedTrip = _selectedTrip;

    if (selectedTrip != null && selectedTrip.members.isNotEmpty) {
      return Column(
        children: [
          for (int i = 0; i < selectedTrip.members.length; i++) ...[
            if (i > 0) Divider(height: 14, thickness: 1, color: hairline),
            _MorphTactileStepperRow(
              title: selectedTrip.members[i].displayName,
              subtitle: 'Split share',
              value: _memberCounts[selectedTrip.members[i].id] ?? 1,
              min: 0,
              max: 12,
              isDark: isDark,
              onChanged: (next) {
                setState(() {
                  _memberCounts[selectedTrip.members[i].id] = next;
                });
              },
            ),
          ],
        ],
      );
    }

    return Column(
      children: [
        _MorphTactileStepperRow(
          title: 'Travelers',
          subtitle: 'People splitting costs on this trip',
          value: _primaryMembersCount,
          min: 0,
          max: 30,
          isDark: isDark,
          onChanged: (next) => setState(() => _primaryMembersCount = next),
        ),
        Divider(height: 16, thickness: 1, color: hairline),
        _MorphTactileStepperRow(
          title: 'Extra shares',
          subtitle: 'Optional added weight or room shares',
          value: _extraSharesCount,
          min: 0,
          max: 20,
          isDark: isDark,
          onChanged: (next) => setState(() => _extraSharesCount = next),
        ),
      ],
    );
  }
}

class _AnimatedModeTabBar extends StatelessWidget {
  final MorphingFlowMode mode;
  final bool isDark;
  final ValueChanged<MorphingFlowMode> onModeChanged;

  const _AnimatedModeTabBar({
    required this.mode,
    required this.isDark,
    required this.onModeChanged,
  });

  @override
  Widget build(BuildContext context) {
    final modes = MorphingFlowMode.values;
    final selectedIndex = modes.indexOf(mode);
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final muted = isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary;

    return LayoutBuilder(
      builder: (context, constraints) {
        final tabWidth = constraints.maxWidth / modes.length;
        return SizedBox(
          height: 38,
          child: Stack(
            children: [
              Row(
                children: List.generate(modes.length, (i) {
                  final selected = i == selectedIndex;
                  return Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onModeChanged(modes[i]),
                      child: Center(
                        child: Text(
                          modes[i].label,
                          style: AppTypography.bodyMedium(isDark: isDark).copyWith(
                            fontSize: 15,
                            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                            color: selected ? ink : muted,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
              AnimatedPositioned(
                duration: AppMotion.duration(
                  context,
                  const Duration(milliseconds: 240),
                ),
                curve: Curves.easeOutCubic,
                bottom: 0,
                left: (selectedIndex * tabWidth) + (tabWidth * 0.22),
                width: tabWidth * 0.56,
                height: 2.5,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: ink,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MorphStepCard extends StatelessWidget {
  final bool isExpanded;
  final String collapsedLabel;
  final String collapsedValue;
  final String expandedTitle;
  final Widget body;
  final bool isDark;
  final String? heroTag;
  final VoidCallback onTapCollapsed;

  const _MorphStepCard({
    required this.isExpanded,
    required this.collapsedLabel,
    required this.collapsedValue,
    required this.expandedTitle,
    required this.body,
    required this.isDark,
    this.heroTag,
    required this.onTapCollapsed,
  });

  @override
  Widget build(BuildContext context) {
    final cardBg = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final hairline = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final secondary = isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary;

    final card = AnimatedContainer(
      duration: AppMotion.duration(context, const Duration(milliseconds: 280)),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(isExpanded ? 24 : 16),
        border: Border.all(color: hairline, width: 1.0),
        boxShadow: isDark
            ? AppElevation.darkCard
            : (isExpanded ? AppElevation.lightFloating : AppElevation.lightCard),
      ),
      child: AnimatedSize(
        duration: AppMotion.duration(context, const Duration(milliseconds: 280)),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: AnimatedSwitcher(
          duration: AppMotion.duration(context, const Duration(milliseconds: 220)),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: isExpanded
              ? Padding(
                  key: ValueKey('expanded-$collapsedLabel'),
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
                    ],
                  ),
                )
              : Material(
                  key: ValueKey('collapsed-$collapsedLabel'),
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
                              color: secondary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              collapsedValue,
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.bodyMedium(isDark: isDark).copyWith(
                                fontWeight: FontWeight.w600,
                                color: ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );

    if (heroTag != null && isExpanded) {
      return Hero(
        tag: heroTag!,
        createRectTween: (begin, end) =>
            MaterialRectCenterArcTween(begin: begin, end: end),
        child: Material(color: Colors.transparent, child: card),
      );
    }
    return card;
  }
}

class _MorphDateRangeCalendar extends StatefulWidget {
  final DateTime? startDate;
  final DateTime? endDate;
  final DateTime? initialMonth;
  final bool isDark;
  final void Function(DateTime? start, DateTime? end) onRangeChanged;

  const _MorphDateRangeCalendar({
    required this.startDate,
    required this.endDate,
    this.initialMonth,
    required this.isDark,
    required this.onRangeChanged,
  });

  @override
  State<_MorphDateRangeCalendar> createState() => _MorphDateRangeCalendarState();
}

class _MorphDateRangeCalendarState extends State<_MorphDateRangeCalendar> {
  int _tabIndex = 0; // 0 = Dates, 1 = Flexible
  late DateTime _visibleMonth;
  String _selectedFlexible = 'Weekend';

  @override
  void initState() {
    super.initState();
    final base = widget.initialMonth ?? widget.startDate ?? DateTime.now();
    _visibleMonth = DateTime(base.year, base.month);
  }

  DateTime _dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  bool _sameDay(DateTime? a, DateTime? b) =>
      a != null && b != null && a.year == b.year && a.month == b.month && a.day == b.day;

  void _tapDay(DateTime day) {
    HapticFeedback.selectionClick();
    final d = _dayOnly(day);
    final s = widget.startDate != null ? _dayOnly(widget.startDate!) : null;
    final e = widget.endDate != null ? _dayOnly(widget.endDate!) : null;

    if (s == null || e != null || d.isBefore(s)) {
      widget.onRangeChanged(d, null);
    } else if (_sameDay(s, d)) {
      widget.onRangeChanged(d, d);
    } else {
      widget.onRangeChanged(s, d);
    }
  }

  void _applyFlexible(String option) {
    HapticFeedback.selectionClick();
    setState(() => _selectedFlexible = option);
    final now = _dayOnly(DateTime.now());
    switch (option) {
      case 'Weekend':
        final offset = (DateTime.friday - now.weekday + 7) % 7;
        final fri = now.add(Duration(days: offset));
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
    final subtle = widget.isDark ? AppColors.darkSurfaceSubtle : AppColors.canvasBackground;
    final pillBg = widget.isDark ? AppColors.darkSurfaceElevated : Colors.white;
    final ink = widget.isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final muted = widget.isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary;

    return Column(
      children: [
        // Segmented Pill Toggle (Dates | Flexible)
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: subtle,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            children: [
              _CalendarModeSegment(
                label: 'Dates',
                selected: _tabIndex == 0,
                activeBg: pillBg,
                ink: ink,
                muted: muted,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _tabIndex = 0);
                },
              ),
              _CalendarModeSegment(
                label: 'Flexible',
                selected: _tabIndex == 1,
                activeBg: pillBg,
                ink: ink,
                muted: muted,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _tabIndex = 1);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        AnimatedSwitcher(
          duration: AppMotion.duration(context, const Duration(milliseconds: 220)),
          switchInCurve: Curves.easeOutCubic,
          child: _tabIndex == 0
              ? _buildMonthGrid(context)
              : _buildFlexibleOptions(context),
        ),
      ],
    );
  }

  Widget _buildFlexibleOptions(BuildContext context) {
    final options = const ['Weekend', 'Week', 'Month', '±3 days'];
    final ink = widget.isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final subtle = widget.isDark ? AppColors.darkSurfaceElevated : AppColors.canvasBackground;

    return Column(
      key: const ValueKey('flexible-picker'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'How flexible are your dates?',
          style: AppTypography.titleSmall(isDark: widget.isDark),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: options.map((opt) {
            final selected = _selectedFlexible == opt;
            return KithTactileScale(
              onTap: () => _applyFlexible(opt),
              child: AnimatedContainer(
                duration: AppMotion.duration(context, const Duration(milliseconds: 180)),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                decoration: BoxDecoration(
                  color: selected ? subtle : Colors.transparent,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: selected
                        ? ink
                        : (widget.isDark
                            ? AppColors.darkBorderSubtle
                            : AppColors.borderStrong),
                    width: selected ? 1.5 : 1.0,
                  ),
                ),
                child: Text(
                  opt,
                  style: AppTypography.bodyMedium(isDark: widget.isDark).copyWith(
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

  Widget _buildMonthGrid(BuildContext context) {
    final daysInMonth =
        DateUtils.getDaysInMonth(_visibleMonth.year, _visibleMonth.month);
    final firstWeekday =
        DateTime(_visibleMonth.year, _visibleMonth.month, 1).weekday;
    final leadingBlanks = (firstWeekday - 1) % 7;

    final start = widget.startDate != null ? _dayOnly(widget.startDate!) : null;
    final end = widget.endDate != null ? _dayOnly(widget.endDate!) : null;
    final hasRange = start != null && end != null && !_sameDay(start, end);
    final bandColor =
        widget.isDark ? AppColors.darkSurfaceSubtle : AppColors.canvasBackground;
    final ink = widget.isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final muted = widget.isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary;
    final circleActive = widget.isDark ? Colors.white : AppColors.inkPrimary;
    final circleActiveText = widget.isDark ? AppColors.inkPrimary : Colors.white;

    return Column(
      key: ValueKey('month-grid-${_visibleMonth.year}-${_visibleMonth.month}'),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(
              icon: Icon(Icons.chevron_left_rounded, color: ink),
              onPressed: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _visibleMonth =
                      DateTime(_visibleMonth.year, _visibleMonth.month - 1);
                });
              },
            ),
            Text(
              DateFormat('MMMM yyyy').format(_visibleMonth),
              style: AppTypography.titleSmall(isDark: widget.isDark),
            ),
            IconButton(
              icon: Icon(Icons.chevron_right_rounded, color: ink),
              onPressed: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _visibleMonth =
                      DateTime(_visibleMonth.year, _visibleMonth.month + 1);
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
            childAspectRatio: 1.08,
          ),
          itemCount: leadingBlanks + daysInMonth,
          itemBuilder: (context, index) {
            if (index < leadingBlanks) return const SizedBox.shrink();
            final day = index - leadingBlanks + 1;
            final date = DateTime(_visibleMonth.year, _visibleMonth.month, day);
            final isStart = _sameDay(date, start);
            final isEnd = _sameDay(date, end);
            final isEndpoint = isStart || isEnd;
            final inBetween =
                hasRange && date.isAfter(start) && date.isBefore(end);

            return GestureDetector(
              onTap: () => _tapDay(date),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Smooth animated connecting band (#F7F7F7)
                  if (hasRange && (inBetween || isStart || isEnd))
                    Positioned.fill(
                      child: AnimatedContainer(
                        duration: AppMotion.duration(
                          context,
                          const Duration(milliseconds: 220),
                        ),
                        curve: Curves.easeOutCubic,
                        margin: EdgeInsets.only(
                          left: isStart ? 18 : 0,
                          right: isEnd ? 18 : 0,
                          top: 2,
                          bottom: 2,
                        ),
                        color: bandColor,
                      ),
                    ),
                  // Circular endpoint pop (0.65 -> 1.0, 220ms spring)
                  TweenAnimationBuilder<double>(
                    key: ValueKey('day-pop-$day-$isEndpoint'),
                    tween: Tween<double>(
                      begin: isEndpoint ? 0.65 : 1.0,
                      end: 1.0,
                    ),
                    duration: AppMotion.duration(
                      context,
                      const Duration(milliseconds: 220),
                    ),
                    curve: Curves.easeOutBack,
                    builder: (context, scale, child) =>
                        Transform.scale(scale: scale, child: child),
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isEndpoint ? circleActive : Colors.transparent,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '$day',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight:
                              isEndpoint ? FontWeight.w700 : FontWeight.w500,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: isEndpoint
                              ? circleActiveText
                              : (inBetween ? ink : muted),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _CalendarModeSegment extends StatelessWidget {
  final String label;
  final bool selected;
  final Color activeBg;
  final Color ink;
  final Color muted;
  final VoidCallback onTap;

  const _CalendarModeSegment({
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
          duration: AppMotion.duration(context, const Duration(milliseconds: 200)),
          curve: Curves.easeOutCubic,
          height: 36,
          decoration: BoxDecoration(
            color: selected ? activeBg : Colors.transparent,
            borderRadius: BorderRadius.circular(20),
            boxShadow: selected
                ? const [
                    BoxShadow(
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
              fontSize: 13.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? ink : muted,
            ),
          ),
        ),
      ),
    );
  }
}

class _MorphTactileStepperRow extends StatelessWidget {
  final String title;
  final String subtitle;
  final int value;
  final int min;
  final int max;
  final bool isDark;
  final ValueChanged<int> onChanged;

  const _MorphTactileStepperRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.min,
    required this.max,
    required this.isDark,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final canDecrement = value > min;
    final canIncrement = value < max;
    final activeBorder = isDark ? Colors.white70 : AppColors.inkDim; // #B0B0B0
    final disabledBorder =
        isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle; // #EBEBEB
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final disabledInk = isDark ? AppColors.darkTextMuted : AppColors.inkDim;

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AppTypography.titleSmall(isDark: isDark)),
              const SizedBox(height: 2),
              Text(subtitle, style: AppTypography.caption(isDark: isDark)),
            ],
          ),
        ),
        _SpringStepperButton(
          icon: Icons.remove_rounded,
          enabled: canDecrement,
          borderColor: canDecrement ? activeBorder : disabledBorder,
          iconColor: canDecrement ? ink : disabledInk,
          semanticsLabel: 'Decrease $title',
          onTap: canDecrement ? () => onChanged(value - 1) : null,
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 32),
          child: AnimatedSwitcher(
            duration: AppMotion.duration(
              context,
              const Duration(milliseconds: 180),
            ),
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.35),
                  end: Offset.zero,
                ).animate(CurvedAnimation(
                  parent: anim,
                  curve: Curves.easeOutCubic,
                )),
                child: child,
              ),
            ),
            child: Text(
              '$value',
              key: ValueKey<int>(value),
              textAlign: TextAlign.center,
              style: AppTypography.moneySmall(isDark: isDark),
            ),
          ),
        ),
        _SpringStepperButton(
          icon: Icons.add_rounded,
          enabled: canIncrement,
          borderColor: canIncrement ? activeBorder : disabledBorder,
          iconColor: canIncrement ? ink : disabledInk,
          semanticsLabel: 'Increase $title',
          onTap: canIncrement ? () => onChanged(value + 1) : null,
        ),
      ],
    );
  }
}

class _SpringStepperButton extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final Color borderColor;
  final Color iconColor;
  final String semanticsLabel;
  final VoidCallback? onTap;

  const _SpringStepperButton({
    required this.icon,
    required this.enabled,
    required this.borderColor,
    required this.iconColor,
    required this.semanticsLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TactilePressable(
      semanticsLabel: semanticsLabel,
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
              border: Border.all(color: borderColor, width: 1.0),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 16, color: iconColor),
          ),
        ),
      ),
    );
  }
}
