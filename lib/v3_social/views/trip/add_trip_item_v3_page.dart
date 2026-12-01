import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../domain/enums/expense_category.dart';
import '../../../domain/enums/split_type.dart';
import '../../../domain/models/trip.dart';
import '../../models/v3_models.dart';
import '../../state/v3_social_controller.dart';
import '../../theme/v3_palette.dart';
import '../../widgets/v3_morphing_bottom_bar.dart';
import '../widgets/v3_photo_widgets.dart';

enum AddTripStudioTab {
  expenseSplit,
  diaryNote,
  liveMoment,
  stayOrPlace,
}

/// Unified Full-Screen "Add to Trip" Creation Studio for Kith v3.
/// Preserves shared state (day, photos, trip) across `Expense Split`,
/// `Diary & Note`, `Live Moment`, and `Stay / Place` modes.
class AddTripItemV3Page extends StatefulWidget {
  final Trip trip;
  final AddTripStudioTab initialTab;

  const AddTripItemV3Page({
    super.key,
    required this.trip,
    this.initialTab = AddTripStudioTab.expenseSplit,
  });

  @override
  State<AddTripItemV3Page> createState() => _AddTripItemV3PageState();
}

class _AddTripItemV3PageState extends State<AddTripItemV3Page> {
  late AddTripStudioTab _activeTab;

  // Shared state across tabs
  int _selectedDay = 1;
  final List<String> _photoPaths = [];

  // Expense Split state
  final _expTitleController = TextEditingController();
  final _expAmountController = TextEditingController();
  final _partialController = TextEditingController();
  ExpenseCategory _category = ExpenseCategory.food;
  late String _paidByMemberId;
  int _splitModeIndex = 0; // 0: Equal, 1: Exact ₹, 2: Partial Advance
  final Map<String, TextEditingController> _exactControllers = {};

  // Diary & Note state
  final _diaryTitleController = TextEditingController();
  final _diaryBodyController = TextEditingController();
  String _mood = 'Sunny';
  late DiaryVisibility _diaryVisibility;

  // Live Moment state
  final _spotController = TextEditingController();
  final _momentCaptionController = TextEditingController();
  MomentVisibility _momentVisibility = MomentVisibility.publicCommunity;

  // Stay / Place state
  bool _isStayMode = true;
  final _stayOrPlaceNameController = TextEditingController();
  final _areaOrTipController = TextEditingController();
  final _checkInController = TextEditingController(text: 'Fri 2 PM');
  final _checkOutController = TextEditingController(text: 'Sun 11 AM');

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
    _paidByMemberId = widget.trip.members.first.id;
    for (final m in widget.trip.members) {
      _exactControllers[m.id] = TextEditingController();
    }
    _diaryVisibility = context.read<V3SocialController>().defaultDiaryVisibility;
  }

  @override
  void dispose() {
    _expTitleController.dispose();
    _expAmountController.dispose();
    _partialController.dispose();
    for (final c in _exactControllers.values) {
      c.dispose();
    }
    _diaryTitleController.dispose();
    _diaryBodyController.dispose();
    _spotController.dispose();
    _momentCaptionController.dispose();
    _stayOrPlaceNameController.dispose();
    _areaOrTipController.dispose();
    _checkInController.dispose();
    _checkOutController.dispose();
    super.dispose();
  }

  int get _parsedTotalPaise {
    final rupees = double.tryParse(_expAmountController.text.trim()) ?? 0.0;
    return (rupees * 100).round();
  }

  void _showSavedBanner(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: V3Palette.hunterGreen,
        content: Text(
          message,
          style: const TextStyle(
            color: V3Palette.porcelain,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  void _handleSave(V3SocialController controller) {
    switch (_activeTab) {
      case AddTripStudioTab.expenseSplit:
        final title = _expTitleController.text.trim();
        final totalPaise = _parsedTotalPaise;
        if (title.isEmpty || totalPaise <= 0) return;

        Map<String, int>? exactMap;
        if (_splitModeIndex == 1) {
          exactMap = {
            for (final m in widget.trip.members)
              m.id: ((double.tryParse(_exactControllers[m.id]?.text ?? '') ?? 0) *
                      100)
                  .round(),
          };
        }
        final partialPaise = _splitModeIndex == 2
            ? ((double.tryParse(_partialController.text.trim()) ?? 0) * 100)
                .round()
            : null;

        controller.addCustomExpense(
          trip: widget.trip,
          title: title,
          totalPaise: totalPaise,
          paidByMemberId: _paidByMemberId,
          splitType: _splitModeIndex == 1 ? SplitType.exact : SplitType.equal,
          exactSplitsPaise: exactMap,
          category: _category,
          isPartialPaymentEnabled: _splitModeIndex == 2,
          initialPaidPaise: partialPaise,
          receiptPhotoPath: _photoPaths.isNotEmpty ? _photoPaths.first : null,
        );
        _showSavedBanner('Expense "$title" saved & queued');
        if (Navigator.of(context).canPop()) Navigator.of(context).pop(true);

      case AddTripStudioTab.diaryNote:
        final title = _diaryTitleController.text.trim();
        if (title.isEmpty) return;
        final note = _diaryBodyController.text.trim().isEmpty
            ? 'Mood: $_mood'
            : '${_diaryBodyController.text.trim()} • $_mood';
        controller.addDiaryEntry(
          tripId: widget.trip.id,
          dayNumber: _selectedDay,
          title: title,
          bodyNote: note,
          photoPaths: [..._photoPaths],
          visibility: _diaryVisibility,
        );
        _showSavedBanner('Diary note "$title" added to Day $_selectedDay');
        if (Navigator.of(context).canPop()) Navigator.of(context).pop(true);

      case AddTripStudioTab.liveMoment:
        final spot = _spotController.text.trim();
        if (spot.isEmpty) return;
        controller.dropMoment(
          locationSpot: spot,
          caption: _momentCaptionController.text.trim(),
          photoPath: _photoPaths.isNotEmpty ? _photoPaths.first : 'gradient:1',
          visibility: _momentVisibility,
        );
        _showSavedBanner('Live Moment at $spot posted');
        if (Navigator.of(context).canPop()) Navigator.of(context).pop(true);

      case AddTripStudioTab.stayOrPlace:
        final name = _stayOrPlaceNameController.text.trim();
        if (name.isEmpty) return;
        if (_isStayMode) {
          controller.addOrUpdateStay(
            TripStayPlan(
              id: 'stay_${DateTime.now().microsecondsSinceEpoch}',
              tripId: widget.trip.id,
              stayName: name,
              area: _areaOrTipController.text.trim(),
              checkInLabel: _checkInController.text.trim(),
              checkOutLabel: _checkOutController.text.trim(),
            ),
          );
          _showSavedBanner('Stay "$name" saved to trip plan');
        } else {
          controller.addPlaceToTrip(
            tripId: widget.trip.id,
            name: name,
            shortTip: _areaOrTipController.text.trim(),
          );
          _showSavedBanner('Place "$name" pinned to trip');
        }
        if (Navigator.of(context).canPop()) Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.read<V3SocialController>();

    return Scaffold(
      backgroundColor: V3Palette.canvas,
      appBar: AppBar(
        title: Text('Add to ${widget.trip.name}'),
      ),
      body: Column(
        children: [
          V3MorphingBottomBar(
            selectedIndex: _activeTab.index,
            onSelected: (idx) => setState(
              () => _activeTab = AddTripStudioTab.values[idx],
            ),
            items: const [
              V3MorphingTabItem(
                icon: Icons.receipt_long_outlined,
                activeIcon: Icons.receipt_long_rounded,
                label: 'Expense',
              ),
              V3MorphingTabItem(
                icon: Icons.menu_book_outlined,
                activeIcon: Icons.menu_book_rounded,
                label: 'Diary',
              ),
              V3MorphingTabItem(
                icon: Icons.camera_alt_outlined,
                activeIcon: Icons.camera_alt_rounded,
                label: 'Moment',
              ),
              V3MorphingTabItem(
                icon: Icons.hotel_outlined,
                activeIcon: Icons.hotel_rounded,
                label: 'Stay/Spot',
              ),
            ],
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 110),
              children: [
                if (_activeTab == AddTripStudioTab.expenseSplit)
                  _buildExpenseStudio()
                else if (_activeTab == AddTripStudioTab.diaryNote)
                  _buildDiaryStudio()
                else if (_activeTab == AddTripStudioTab.liveMoment)
                  _buildMomentStudio()
                else
                  _buildStayOrPlaceStudio(),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: V3Palette.black,
              foregroundColor: V3Palette.porcelain,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            onPressed: () => _handleSave(controller),
            child: Text(
              _ctaLabel,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
          ),
        ),
      ),
    );
  }

  String get _ctaLabel => switch (_activeTab) {
        AddTripStudioTab.expenseSplit => 'Save Expense Split',
        AddTripStudioTab.diaryNote => 'Save Diary Entry',
        AddTripStudioTab.liveMoment => 'Post Live Moment',
        AddTripStudioTab.stayOrPlace =>
          _isStayMode ? 'Save Stay' : 'Save Spot to Visit',
      };

  String _categoryLabel(ExpenseCategory cat) => switch (cat) {
        ExpenseCategory.food => 'Food',
        ExpenseCategory.stay => 'Stay',
        ExpenseCategory.transport => 'Travel',
        ExpenseCategory.activities => 'Activity',
        ExpenseCategory.shopping => 'Shopping',
        _ => 'General',
      };

  Widget _buildExpenseStudio() {
    final totalPaise = _parsedTotalPaise;
    final perMember = widget.trip.members.isEmpty
        ? 0
        : totalPaise ~/ widget.trip.members.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: V3Palette.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: V3Palette.borderStrong),
          ),
          child: Column(
            children: [
              TextField(
                controller: _expAmountController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                textAlign: TextAlign.center,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.w900,
                  color: V3Palette.black,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
                decoration: const InputDecoration(
                  hintText: '₹ 0',
                  border: InputBorder.none,
                ),
              ),
              TextField(
                controller: _expTitleController,
                decoration: const InputDecoration(
                  labelText: 'What was this for?',
                  hintText: 'e.g. Anjuna Beach Shack Dinner',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final cat in [
              ExpenseCategory.food,
              ExpenseCategory.stay,
              ExpenseCategory.transport,
              ExpenseCategory.activities,
              ExpenseCategory.shopping,
            ])
              ChoiceChip(
                label: Text(_categoryLabel(cat)),
                selected: _category == cat,
                selectedColor: V3Palette.stormyTeal,
                labelStyle: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: _category == cat ? V3Palette.porcelain : V3Palette.black,
                ),
                onSelected: (_) => setState(() => _category = cat),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: V3Palette.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: V3Palette.borderStrong),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Split Mode',
                style: TextStyle(fontWeight: FontWeight.w800, color: V3Palette.black),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final entry in [
                    (0, 'Equal'),
                    (1, 'Exact ₹'),
                    (2, 'Partial'),
                  ])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: GestureDetector(
                          onTap: () => setState(() => _splitModeIndex = entry.$1),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 9),
                            decoration: BoxDecoration(
                              color: _splitModeIndex == entry.$1
                                  ? V3Palette.stormyTeal
                                  : V3Palette.porcelain,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: V3Palette.borderStrong),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              entry.$2,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: _splitModeIndex == entry.$1
                                    ? V3Palette.porcelain
                                    : V3Palette.black,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              AnimatedSize(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutQuart,
                child: Column(
                  children: [
                    if (_splitModeIndex == 2)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: TextField(
                          controller: _partialController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Advance Paid Now (₹)',
                          ),
                        ),
                      ),
                    for (final m in widget.trip.members)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                m.displayName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: V3Palette.bodyInk,
                                ),
                              ),
                            ),
                            if (_splitModeIndex == 1)
                              SizedBox(
                                width: 90,
                                child: TextField(
                                  controller: _exactControllers[m.id],
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    prefixText: '₹',
                                    isDense: true,
                                  ),
                                ),
                              )
                            else
                              Text(
                                CurrencyFormatter.formatPaise(
                                  perMember,
                                  currencyCode: widget.trip.currencyCode,
                                ),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: V3Palette.hunterGreen,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        V3PhotoPickerStrip(
          photoPaths: _photoPaths,
          onChanged: (next) => setState(() {
            _photoPaths
              ..clear()
              ..addAll(next);
          }),
        ),
      ],
    );
  }

  Widget _buildDiaryStudio() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (int d = 1; d <= 7; d++) ...[
                ChoiceChip(
                  label: Text('Day $d'),
                  selected: _selectedDay == d,
                  selectedColor: V3Palette.stormyTeal,
                  labelStyle: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: _selectedDay == d ? V3Palette.porcelain : V3Palette.black,
                  ),
                  onSelected: (_) => setState(() => _selectedDay = d),
                ),
                const SizedBox(width: 6),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: V3Palette.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: V3Palette.borderStrong),
          ),
          child: Column(
            children: [
              TextField(
                controller: _diaryTitleController,
                decoration: const InputDecoration(
                  labelText: 'Memory Title',
                  hintText: 'e.g. Sunset above Chapora Fort',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _diaryBodyController,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Story / Journal Note',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            for (final mood in ['Sunny', 'Breezy', 'Cozy', 'Adventurous'])
              ChoiceChip(
                label: Text(mood),
                selected: _mood == mood,
                selectedColor: V3Palette.hunterGreen,
                labelStyle: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: _mood == mood ? V3Palette.porcelain : V3Palette.black,
                ),
                onSelected: (_) => setState(() => _mood = mood),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            for (final v in DiaryVisibility.values)
              ChoiceChip(
                label: Text(v.pickerLabel),
                selected: _diaryVisibility == v,
                selectedColor: V3Palette.stormyTeal,
                labelStyle: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: _diaryVisibility == v
                      ? V3Palette.porcelain
                      : V3Palette.black,
                ),
                onSelected: (_) => setState(() => _diaryVisibility = v),
              ),
          ],
        ),
        const SizedBox(height: 12),
        V3PhotoPickerStrip(
          photoPaths: _photoPaths,
          onChanged: (next) => setState(() {
            _photoPaths
              ..clear()
              ..addAll(next);
          }),
        ),
      ],
    );
  }

  Widget _buildMomentStudio() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        V3PhotoPickerStrip(
          photoPaths: _photoPaths,
          onChanged: (next) => setState(() {
            _photoPaths
              ..clear()
              ..addAll(next);
          }),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: V3Palette.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: V3Palette.borderStrong),
          ),
          child: Column(
            children: [
              TextField(
                controller: _spotController,
                decoration: const InputDecoration(
                  labelText: '📍 Spot Name',
                  hintText: 'e.g. Anjuna Cliff',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _momentCaptionController,
                decoration: const InputDecoration(
                  labelText: '1-Line Micro-Caption',
                  hintText: 'Golden hour breeze & chai',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: ChoiceChip(
                label: const Text('Trip Circle'),
                selected: _momentVisibility == MomentVisibility.tripOnly,
                onSelected: (_) => setState(
                  () => _momentVisibility = MomentVisibility.tripOnly,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ChoiceChip(
                label: const Text('Public'),
                selected: _momentVisibility == MomentVisibility.publicCommunity,
                onSelected: (_) => setState(
                  () => _momentVisibility = MomentVisibility.publicCommunity,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildStayOrPlaceStudio() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: ChoiceChip(
                label: const Text('Stay'),
                selected: _isStayMode,
                selectedColor: V3Palette.stormyTeal,
                labelStyle: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: _isStayMode ? V3Palette.porcelain : V3Palette.black,
                ),
                onSelected: (_) => setState(() => _isStayMode = true),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ChoiceChip(
                label: const Text('Spot to Visit'),
                selected: !_isStayMode,
                selectedColor: V3Palette.stormyTeal,
                labelStyle: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: !_isStayMode ? V3Palette.porcelain : V3Palette.black,
                ),
                onSelected: (_) => setState(() => _isStayMode = false),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: V3Palette.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: V3Palette.borderStrong),
          ),
          child: Column(
            children: [
              TextField(
                controller: _stayOrPlaceNameController,
                decoration: InputDecoration(
                  labelText: _isStayMode ? 'Stay Name' : 'Spot Name',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _areaOrTipController,
                decoration: InputDecoration(
                  labelText: _isStayMode ? 'Area / Neighborhood' : 'Short Tip',
                ),
              ),
              if (_isStayMode) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _checkInController,
                        decoration: const InputDecoration(labelText: 'Check-In'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _checkOutController,
                        decoration: const InputDecoration(labelText: 'Check-Out'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
