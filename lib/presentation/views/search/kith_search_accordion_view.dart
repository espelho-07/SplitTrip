import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../core/design_system/motion.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_elevation.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../core/widgets/kith_tactile_controls.dart';
import '../../../domain/models/trip.dart';
import '../../viewmodels/home_viewmodel.dart';

/// Morphing multi-step search & quick-action accordion sheet (`Trips`,
/// `Expenses`, `Settle`) launched from the floating stadium `KithSearchBar`
/// pill or the bottom bar's Center Brand Emblem.
class KithSearchAccordionView extends StatefulWidget {
  final String initialTab;
  final String heroTag;

  const KithSearchAccordionView({
    super.key,
    this.initialTab = 'trips',
    this.heroTag = 'kith_search_pill_hero',
  });

  @override
  State<KithSearchAccordionView> createState() =>
      _KithSearchAccordionViewState();
}

class _KithSearchAccordionViewState extends State<KithSearchAccordionView> {
  static const List<String> _modes = ['Trips', 'Expenses', 'Settle'];
  late int _modeIndex;
  int _expandedStep = 0; // 0: Where, 1: When, 2: Who
  late final TextEditingController _queryController;
  DateTime? _startDate;
  DateTime? _endDate;
  int _crewCount = 2;
  Trip? _selectedTrip;

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController();
    final lower = widget.initialTab.toLowerCase();
    if (lower == 'expenses') {
      _modeIndex = 1;
    } else if (lower == 'settle') {
      _modeIndex = 2;
    } else {
      _modeIndex = 0;
    }
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  void _clearAll() {
    HapticHelper.selection();
    setState(() {
      _queryController.clear();
      _startDate = null;
      _endDate = null;
      _crewCount = 2;
      _selectedTrip = null;
      _expandedStep = 0;
    });
  }

  String _formatDateSummary() {
    if (_startDate == null) return 'Add dates';
    final fmt = DateFormat('d MMM');
    if (_endDate == null || _startDate == _endDate) {
      return fmt.format(_startDate!);
    }
    return '${fmt.format(_startDate!)} – ${fmt.format(_endDate!)}';
  }

  void _executePrimaryAction(List<Trip> filteredTrips) {
    HapticHelper.light();
    final targetTrip = _selectedTrip ?? (filteredTrips.isNotEmpty ? filteredTrips.first : null);
    if (_modeIndex == 1) {
      if (targetTrip != null) {
        context.pushReplacement('/trip/${targetTrip.id}/add-expense');
        return;
      }
      context.pushReplacement('/create-trip');
      return;
    }

    if (_modeIndex == 2) {
      if (targetTrip != null) {
        context.pushReplacement('/trip/${targetTrip.id}');
        return;
      }
      context.pop();
      return;
    }

    // Trips mode
    if (targetTrip != null &&
        (_queryController.text.trim().isNotEmpty || _selectedTrip != null)) {
      context.pushReplacement('/trip/${targetTrip.id}');
      return;
    }
    context.pushReplacement('/create-trip');
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final homeVm = Provider.of<HomeViewModel?>(context);
    final allTrips = homeVm?.trips ?? const <Trip>[];
    final query = _queryController.text.trim().toLowerCase();
    final filteredTrips = allTrips.where((t) {
      final matchesQuery = query.isEmpty || t.name.toLowerCase().contains(query);
      final matchesCrew = t.members.length >= (_crewCount > 1 ? 1 : 0);
      final matchesDates = _startDate == null || !t.createdAt.isBefore(_startDate!.subtract(const Duration(days: 365)));
      return matchesQuery && matchesCrew && matchesDates;
    }).toList();

    final canvas = isDark ? AppColors.darkBackground : AppColors.canvasBackground;
    final cardSurface = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final muted = isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary;

    final primaryActionText = _modeIndex == 1
        ? 'Log Expense'
        : (_modeIndex == 2
            ? 'Review Balances'
            : (filteredTrips.isNotEmpty &&
                    (query.isNotEmpty || _selectedTrip != null)
                ? 'Open Trip'
                : 'Plan Trip'));

    return Scaffold(
      backgroundColor: canvas,
      body: SafeArea(
        child: Column(
          children: [
            // Top bar: close button + Trips | Expenses | Settle mode tabs
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Row(
                children: [
                  Hero(
                    tag: widget.heroTag,
                    child: Material(
                      color: Colors.transparent,
                      child: KithTactileScale(
                        onTap: () => context.pop(),
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: cardSurface,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isDark
                                  ? AppColors.darkBorderSubtle
                                  : AppColors.borderSubtle,
                            ),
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
                  const SizedBox(width: 8),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: List.generate(_modes.length, (idx) {
                          final selected = _modeIndex == idx;
                          return Padding(
                            padding: const EdgeInsets.only(right: 18),
                            child: GestureDetector(
                              onTap: () {
                                HapticHelper.selection();
                                setState(() => _modeIndex = idx);
                              },
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _modes[idx],
                                    style: AppTypography.bodyMedium(isDark: isDark)
                                        .copyWith(
                                      fontSize: 15,
                                      fontWeight: selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: selected ? ink : muted,
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  AnimatedContainer(
                                    duration: AppMotion.duration(
                                      context,
                                      const Duration(milliseconds: 200),
                                    ),
                                    curve: KithMotionTokens.standardCurve,
                                    height: 2,
                                    width: selected ? 26 : 0,
                                    decoration: BoxDecoration(
                                      color: ink,
                                      borderRadius: BorderRadius.circular(1),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Accordion stack
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                children: [
                  KithAccordionCard(
                    isExpanded: _expandedStep == 0,
                    collapsedLabel: _modeIndex == 1
                        ? 'Which trip'
                        : (_modeIndex == 2 ? 'Settle where' : 'Where'),
                    collapsedValue: _selectedTrip?.name ??
                        (_queryController.text.trim().isNotEmpty
                            ? _queryController.text.trim()
                            : "I'm flexible"),
                    expandedTitle: _modeIndex == 1
                        ? 'Which trip expense?'
                        : (_modeIndex == 2 ? 'Settle which trip?' : 'Where?'),
                    onTapCollapsed: () => setState(() => _expandedStep = 0),
                    body: _buildWhereBody(
                      context,
                      isDark: isDark,
                      trips: filteredTrips,
                      homeVm: homeVm,
                    ),
                  ),
                  const SizedBox(height: 12),
                  KithAccordionCard(
                    isExpanded: _expandedStep == 1,
                    collapsedLabel: 'When',
                    collapsedValue: _formatDateSummary(),
                    expandedTitle: "When's your trip?",
                    onTapCollapsed: () => setState(() => _expandedStep = 1),
                    body: KithAnimatedDateRangePicker(
                      startDate: _startDate,
                      endDate: _endDate,
                      onRangeChanged: (start, end) {
                        setState(() {
                          _startDate = start;
                          _endDate = end;
                        });
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  KithAccordionCard(
                    isExpanded: _expandedStep == 2,
                    collapsedLabel: 'Who',
                    collapsedValue: '$_crewCount crew',
                    expandedTitle: "Who's coming?",
                    onTapCollapsed: () => setState(() => _expandedStep = 2),
                    body: Column(
                      children: [
                        KithTactileStepper(
                          title: 'Travelers',
                          subtitle: 'People splitting expenses on this trip',
                          value: _crewCount,
                          min: 1,
                          max: 24,
                          onChanged: (next) => setState(() => _crewCount = next),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // Footer: Clear all + Primary Rausch Coral CTA
            Container(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
              decoration: BoxDecoration(
                color: cardSurface,
                border: Border(
                  top: BorderSide(
                    color: isDark
                        ? AppColors.darkBorderSubtle
                        : AppColors.borderSubtle,
                  ),
                ),
              ),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: _clearAll,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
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
                    onTap: () => _executePrimaryAction(filteredTrips),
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
                          Icon(
                            _modeIndex == 1
                                ? Icons.add_rounded
                                : Icons.search_rounded,
                            size: 18,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            primaryActionText,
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

  Widget _buildWhereBody(
    BuildContext context, {
    required bool isDark,
    required List<Trip> trips,
    required HomeViewModel? homeVm,
  }) {
    final border = isDark ? AppColors.darkBorderStrong : AppColors.borderStrong;
    final subtle = isDark ? AppColors.darkSurfaceSubtle : AppColors.canvasBackground;
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final secondary = isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: subtle,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border, width: 1.0),
          ),
          child: Row(
            children: [
              Icon(Icons.search_rounded, size: 20, color: ink),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _queryController,
                  onChanged: (_) => setState(() {}),
                  style: AppTypography.bodyMedium(isDark: isDark).copyWith(
                    color: ink,
                    fontWeight: FontWeight.w500,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Search destinations or trips',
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
                  icon: Icon(Icons.close_rounded, size: 18, color: secondary),
                  onPressed: () {
                    _queryController.clear();
                    setState(() {});
                  },
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (trips.isNotEmpty) ...[
          Text(
            'Your Trips',
            style: AppTypography.caption(isDark: isDark).copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          for (final trip in trips.take(4)) ...[
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () {
                HapticHelper.selection();
                setState(() {
                  _selectedTrip = trip;
                  _queryController.text = trip.name;
                  _expandedStep = 1;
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
                    width: 1.2,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: isDark
                            ? AppColors.darkSurfaceCard
                            : AppColors.cardSurface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      alignment: Alignment.center,
                      child: Text(trip.emoji, style: const TextStyle(fontSize: 20)),
                    ),
                    const SizedBox(width: 12),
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
                          const SizedBox(height: 2),
                          Text(
                            '${trip.members.length} travelers · ${trip.currencyCode}',
                            style: AppTypography.caption(isDark: isDark),
                          ),
                        ],
                      ),
                    ),
                    if (homeVm != null) ...[
                      Text(
                        CurrencyFormatter.formatPaise(
                          homeVm.tripBalances[trip.id]?.currentUserNetBalanceInPaise ?? 0,
                          currencyCode: trip.currencyCode,
                          showSign: true,
                        ),
                        style: AppTypography.moneySmall(isDark: isDark),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ] else ...[
          Text(
            'Popular Destinations',
            style: AppTypography.caption(isDark: isDark).copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: const ['Goa', 'Manali', 'Jaipur', 'Udaipur', 'Pondicherry']
                .map((place) => _PlaceChip(
                      label: place,
                      isDark: isDark,
                      onTap: () {
                        HapticHelper.selection();
                        setState(() {
                          _queryController.text = place;
                          _expandedStep = 1;
                        });
                      },
                    ))
                .toList(),
          ),
        ],
      ],
    );
  }
}

class _PlaceChip extends StatelessWidget {
  final String label;
  final bool isDark;
  final VoidCallback onTap;

  const _PlaceChip({
    required this.label,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return KithTactileScale(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurfaceSubtle : AppColors.canvasBackground,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
          ),
        ),
        child: Text(
          label,
          style: AppTypography.bodyMedium(isDark: isDark).copyWith(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
