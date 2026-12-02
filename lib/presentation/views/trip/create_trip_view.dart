import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../core/design_system/kith_responsive.dart';
import '../../../core/design_system/relic_primitives.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/services/kith_contacts_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../core/widgets/kith_components.dart';
import '../../../core/widgets/member_avatar.dart';
import '../../../data/services/sync_service.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../viewmodels/create_trip_viewmodel.dart';
import '../../viewmodels/home_viewmodel.dart';
import '../../widgets/progress/progress.dart';

/// Relic-inspired, tactile Create New Trip experience for Kith.
///
/// Uses the Pearl Canvas (`#F8FAFC`), Elevated Card (`#FFFFFF`), Slate Ink
/// (`#0F172A`), Ocean Teal (`#0D9488`), and `1px` hairline border (`#E2E8F0`)
/// palette with zero pink accents.
class CreateTripView extends StatefulWidget {
  const CreateTripView({super.key});

  @override
  State<CreateTripView> createState() => _CreateTripViewState();
}

class _CreateTripViewState extends State<CreateTripView> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _friendController = TextEditingController();
  bool _showEmojiTray = false;

  static const Color _teal = Color(0xFF0D9488);
  static const Color _tealLight = Color(0xFF14B8A6);

  List<Map<String, String>> _getTripIdeas() => const [
    {'name': 'Goa Beach Trip', 'emoji': '🏖️', 'gradient': '0'},
    {'name': 'Manali Trek', 'emoji': '🏔️', 'gradient': '1'},
    {'name': 'Jaipur Weekend', 'emoji': '🏛️', 'gradient': '2'},
    {'name': 'Coorg Getaway', 'emoji': '🏕️', 'gradient': '3'},
    {'name': 'Roadtrip', 'emoji': '🚗', 'gradient': '4'},
    {'name': 'Birthday Bash', 'emoji': '🎉', 'gradient': '5'},
  ];

  static const List<String> _emojis = [
    '✈️', '🏖️', '🏔️', '🏛️', '🏕️', '🚗',
    '🌴', '🎿', '🎉', '🏠', '☕', '🛳️',
    '🌲', '🧳', '🛵', '🎸', '🍹', '🏰',
    '🌊', '🚴', '⛺', '🎳', '🍔', '🗼',
  ];

  static const List<Map<String, String>> _currencies = [
    {'code': 'INR', 'symbol': '₹', 'label': '₹ INR (Indian Rupee)'},
    {'code': 'USD', 'symbol': r'$', 'label': r'$ USD (US Dollar)'},
    {'code': 'EUR', 'symbol': '€', 'label': '€ EUR (Euro)'},
    {'code': 'GBP', 'symbol': '£', 'label': '£ GBP (British Pound)'},
    {'code': 'JPY', 'symbol': '¥', 'label': '¥ JPY (Japanese Yen)'},
    {'code': 'AED', 'symbol': 'AED', 'label': 'AED (UAE Dirham)'},
    {'code': 'THB', 'symbol': '฿', 'label': '฿ THB (Thai Baht)'},
    {'code': 'SGD', 'symbol': r'S$', 'label': r'S$ SGD (Singapore Dollar)'},
  ];

  @override
  void initState() {
    super.initState();
    _nameController.addListener(() {
      if (!mounted) return;
      final createVm = context.read<CreateTripViewModel>();
      if (createVm.name != _nameController.text) {
        createVm.setName(_nameController.text);
      }
    });
    _friendController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _friendController.dispose();
    super.dispose();
  }

  void _applyTripIdea(Map<String, String> idea) {
    HapticHelper.light();
    final name = idea['name']!;
    final emoji = idea['emoji']!;
    final gradIndex = int.tryParse(idea['gradient'] ?? '0') ?? 0;

    _nameController.text = name;
    _nameController.selection = TextSelection.collapsed(offset: name.length);
    final createVm = context.read<CreateTripViewModel>();
    createVm.setName(name);
    createVm.setEmoji(emoji, userPicked: false);
    createVm.setCoverGradientIndex(gradIndex);
  }

  void _addFriend() {
    final text = _friendController.text.trim();
    if (text.isNotEmpty) {
      context.read<CreateTripViewModel>().addFriendName(text);
      _friendController.clear();
      HapticHelper.light();
    }
  }

  Future<void> _pickContact() async {
    HapticHelper.light();
    try {
      final contact = await KithContactsService.pickContact();
      if (contact != null && contact.name.trim().isNotEmpty && mounted) {
        context.read<CreateTripViewModel>().addFriendName(contact.name.trim());
        HapticHelper.medium();
      }
    } catch (e) {
      debugPrint('[CreateTripView] Failed to pick contact: $e');
    }
  }

  Future<void> _pickDateRange(CreateTripViewModel createVm, bool isDark) async {
    HapticHelper.light();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final initialRange = (createVm.startDate != null && createVm.endDate != null)
        ? DateTimeRange(start: createVm.startDate!, end: createVm.endDate!)
        : DateTimeRange(
            start: today,
            end: today.add(const Duration(days: 3)),
          );

    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(today.year - 1),
      lastDate: DateTime(today.year + 3),
      initialDateRange: initialRange,
      builder: (ctx, child) {
        final base = Theme.of(ctx);
        return Theme(
          data: base.copyWith(
            colorScheme: base.colorScheme.copyWith(
              primary: _teal,
              onPrimary: Colors.white,
              secondary: _tealLight,
            ),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );

    if (picked != null && mounted) {
      createVm.setDateRange(picked.start, picked.end);
      HapticHelper.selection();
    }
  }

  String _formatDateRange(DateTime start, DateTime end) {
    final fmt = DateFormat('MMM d');
    final days = end.difference(start).inDays + 1;
    final dayLabel = days == 1 ? '1 day' : '$days days';
    return '${fmt.format(start)} – ${fmt.format(end)} • $dayLabel';
  }

  Future<void> _handleCreate() async {
    final createVm = context.read<CreateTripViewModel>();
    final authVm = context.read<AuthViewModel>();
    final homeVm = context.read<HomeViewModel>();
    final l10n = context.l10n;

    if (createVm.isCreating) return;

    final user = authVm.currentUser;
    if (user == null) return;

    if (!createVm.isValid) {
      HapticHelper.medium();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n.createTripErrName),
          backgroundColor: AppColors.negativeRedDark,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final stages = [
      ProgressStage(
        label: l10n.createTripStageInit,
        description: l10n.createTripStageInitDesc,
      ),
      ProgressStage(
        label: l10n.createTripStageMember,
        description: l10n.createTripStageMemberDesc,
      ),
      ProgressStage(
        label: l10n.createTripStageSpace,
        description: l10n.createTripStageSpaceDesc,
      ),
      ProgressStage(
        label: l10n.createTripStageSync,
        description: l10n.createTripStageSyncDesc,
      ),
    ];

    final stageNotifier = ValueNotifier<int>(0);
    final isDarkNow = Theme.of(context).brightness == Brightness.dark;

    HapticHelper.medium();
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dCtx) {
        return ValueListenableBuilder<int>(
          valueListenable: stageNotifier,
          builder: (ctx, activeStage, _) {
            return Dialog(
              backgroundColor:
                  isDarkNow ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard,
              shape: const RoundedRectangleBorder(borderRadius: AppRadius.lgBorder),
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: KithStageProgress(
                  title: l10n.createTripProgressTitle,
                  stages: stages,
                  currentStageIndex: activeStage,
                ),
              ),
            );
          },
        );
      },
    );

    final trip = await createVm.createTrip(user);

    if (mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      stageNotifier.dispose();

      if (trip != null) {
        homeVm.addTripLocally(trip, user.id);
        _nameController.clear();
        _friendController.clear();
        createVm.reset();
        context.pushReplacement('/trip/${trip.id}');
        final syncService = Provider.of<SyncService?>(context, listen: false);
        if (syncService?.currentStatus == SyncStatus.offline ||
            syncService?.currentStatus == SyncStatus.pending) {
          KithSuccessToast.show(
            context,
            "Trip saved on this device. It will sync when you're online. ✓",
          );
        } else {
          KithSuccessToast.show(context, '${l10n.tripsTitle} ✓');
        }
      } else {
        HapticHelper.error();
        final err = createVm.errorMessage ?? l10n.statusErrorGeneral;
        showDialog<void>(
          context: context,
          builder: (errCtx) => AlertDialog(
            title: Text(l10n.statusErrorGeneral),
            content: Text('$err ${l10n.createTripDiscardDesc}'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(errCtx),
                child: Text(l10n.createTripDiscardKeep),
              ),
              FilledButton(
                onPressed: () {
                  Navigator.pop(errCtx);
                  _handleCreate();
                },
                child: Text(l10n.actionRetry),
              ),
            ],
          ),
        );
      }
    } else {
      stageNotifier.dispose();
    }
  }

  Future<bool> _showDiscardDialog(
    BuildContext context,
    bool isDark,
    AppLocalizations l10n,
  ) async {
    final shouldPop = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.lgBorder),
        backgroundColor:
            isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard,
        title: Text(
          l10n.createTripDiscardTitle,
          style: AppTypography.titleLarge(isDark: isDark),
        ),
        content: Text(
          l10n.createTripDiscardDesc,
          style: AppTypography.bodyMedium(isDark: isDark),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.createTripDiscardKeep),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.negativeRedDark,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.createTripDiscardConfirm),
          ),
        ],
      ),
    );
    return shouldPop ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final createVm = context.watch<CreateTripViewModel>();
    final authVm = Provider.of<AuthViewModel?>(context, listen: false);
    final l10n = context.l10n;
    final hasUnsavedData =
        createVm.name.trim().isNotEmpty ||
        createVm.friendNames.isNotEmpty ||
        createVm.startDate != null;

    return PopScope(
      canPop: !hasUnsavedData,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final shouldPop = await _showDiscardDialog(context, isDark, l10n);
        if (shouldPop && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor:
            isDark ? AppColors.darkBackground : RelicColors.canvas,
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          bottom: false,
          child: KithResponsiveShell(
            child: Column(
              children: [
                _buildTopBar(context, isDark, hasUnsavedData, l10n),
                Expanded(
                  child: ListView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    physics: const BouncingScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      context.kithHorizontalPadding,
                      10.0,
                      context.kithHorizontalPadding,
                      28.0,
                    ),
                    children: [
                      _buildTripNameCard(createVm, isDark),
                      const SizedBox(height: 14),
                      _buildTripDatesCard(createVm, isDark),
                      const SizedBox(height: 14),
                      _buildCurrencySection(createVm, isDark, l10n),
                      const SizedBox(height: 14),
                      _buildCrewSection(
                        createVm,
                        isDark,
                        ownerName: authVm?.currentUser?.displayName ?? 'You',
                      ),
                    ],
                  ),
                ),
                _buildStickyBottomDeck(context, createVm, isDark, l10n),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    bool isDark,
    bool hasUnsavedData,
    AppLocalizations l10n,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          RelicTactileScale(
            onTap: () async {
              HapticHelper.light();
              if (hasUnsavedData) {
                final shouldPop = await _showDiscardDialog(context, isDark, l10n);
                if (shouldPop && context.mounted) Navigator.of(context).pop();
              } else {
                Navigator.of(context).pop();
              }
            },
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurfaceCard : Colors.white,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isDark
                      ? AppColors.darkBorderSubtle
                      : AppColors.borderSubtle,
                ),
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.close_rounded,
                size: 19,
                color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              l10n.createTripAppbarTitle,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color:
                    isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
                letterSpacing: -0.3,
              ),
            ),
          ),
          const SizedBox(width: 40),
        ],
      ),
    );
  }

  /// 1. Dynamic Trip Hero Header & Interactive Icon/Emoji Picker
  Widget _buildTripNameCard(
    CreateTripViewModel createVm,
    bool isDark,
  ) {
    final ideas = _getTripIdeas();
    final border = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final hasTitle = createVm.name.trim().isNotEmpty;

    return RelicCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'WHERE ARE YOU GOING?',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color:
                        isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
                  ),
                ),
              ),
              if (_showEmojiTray)
                Text(
                  'Tap to pick icon',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: _teal,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),

          // Dynamic Destination Badge + Trip Name Field
          Row(
            children: [
              RelicTactileScale(
                onTap: () {
                  HapticHelper.light();
                  setState(() => _showEmojiTray = !_showEmojiTray);
                },
                child: Semantics(
                  button: true,
                  label: 'Pick trip icon',
                  child: AnimatedContainer(
                    key: const Key('create_trip_destination_badge'),
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: hasTitle || _showEmojiTray
                            ? [
                                _teal.withValues(alpha: isDark ? 0.28 : 0.14),
                                _tealLight.withValues(
                                    alpha: isDark ? 0.14 : 0.06),
                              ]
                            : [
                                isDark
                                    ? const Color(0xFF18222C)
                                    : const Color(0xFFF1F5F9),
                                isDark
                                    ? const Color(0xFF141C24)
                                    : const Color(0xFFF8FAFC),
                              ],
                      ),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _showEmojiTray || hasTitle
                            ? _teal
                            : border,
                        width: _showEmojiTray ? 1.5 : 1.0,
                      ),
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          transitionBuilder: (child, anim) => ScaleTransition(
                            scale: anim,
                            child: child,
                          ),
                          child: Text(
                            createVm.emoji,
                            key: ValueKey<String>(createVm.emoji),
                            style: const TextStyle(fontSize: 26),
                          ),
                        ),
                        Positioned(
                          right: 3,
                          bottom: 3,
                          child: Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF0F172A)
                                  : Colors.white,
                              shape: BoxShape.circle,
                              border: Border.all(color: border, width: 0.8),
                            ),
                            child: Icon(
                              _showEmojiTray
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.edit_rounded,
                              size: 9,
                              color: _teal,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Container(
                  height: 52,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color:
                        isDark ? const Color(0xFF18222C) : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: border, width: 1.0),
                  ),
                  alignment: Alignment.center,
                  child: TextField(
                    key: const Key('create_trip_name_field'),
                    controller: _nameController,
                    keyboardType: TextInputType.text,
                    textInputAction: TextInputAction.next,
                    showCursor: true,
                    enableInteractiveSelection: true,
                    textCapitalization: TextCapitalization.words,
                    onChanged: (val) => createVm.setName(val),
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: isDark
                          ? AppColors.darkTextPrimary
                          : AppColors.inkPrimary,
                    ),
                    decoration: KithInputDecoration.borderless(
                      hintText: 'e.g. Goa Trip, Manali Trek...',
                      hintStyle: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: isDark
                            ? AppColors.darkTextMuted
                            : AppColors.inkDim,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),

          // Animated Emoji/Icon Picker Tray
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: _showEmojiTray
                ? Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF161E27)
                            : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: border),
                      ),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _emojis.map((emoji) {
                          final isSelected = createVm.emoji == emoji;
                          return RelicTactileScale(
                            onTap: () {
                              HapticHelper.selection();
                              createVm.setEmoji(emoji, userPicked: true);
                              setState(() => _showEmojiTray = false);
                            },
                            child: Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? _teal.withValues(
                                        alpha: isDark ? 0.28 : 0.12)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                                border: isSelected
                                    ? Border.all(color: _teal, width: 1.5)
                                    : null,
                              ),
                              alignment: Alignment.center,
                              child: Text(emoji,
                                  style: const TextStyle(fontSize: 20)),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),

          const SizedBox(height: 12),

          // Quick ideas horizontal chips with right-edge padding & BouncingScrollPhysics
          Row(
            children: [
              Text(
                'Quick ideas:',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isDark ? AppColors.darkTextMuted : AppColors.inkDim,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.only(right: 12),
                  child: Row(
                    children: ideas.map((idea) {
                      final isActive =
                          createVm.name.trim() == idea['name'];
                      return Padding(
                        padding: const EdgeInsets.only(right: 8.0),
                        child: RelicTactileScale(
                          onTap: () => _applyTripIdea(idea),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: isActive
                                  ? _teal.withValues(alpha: isDark ? 0.24 : 0.12)
                                  : (isDark
                                      ? const Color(0xFF18222C)
                                      : const Color(0xFFF1F5F9)),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: isActive
                                    ? _teal
                                    : (isDark
                                        ? AppColors.darkBorderSubtle
                                        : AppColors.borderSubtle),
                                width: 1.0,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(idea['emoji']!,
                                    style: const TextStyle(fontSize: 12.5)),
                                const SizedBox(width: 5),
                                Text(
                                  idea['name']!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isActive
                                        ? (isDark ? _tealLight : _teal)
                                        : (isDark
                                            ? AppColors.darkTextPrimary
                                            : AppColors.inkPrimary),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 2. Clean Trip Dates Selector Pill (Optional)
  Widget _buildTripDatesCard(CreateTripViewModel createVm, bool isDark) {
    final border = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final hasDates = createVm.startDate != null && createVm.endDate != null;

    return RelicCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'TRIP DATES (OPTIONAL)',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
            ),
          ),
          const SizedBox(height: 10),
          RelicTactileScale(
            onTap: () => _pickDateRange(createVm, isDark),
            child: Container(
              key: const Key('create_trip_dates_selector'),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: hasDates
                    ? _teal.withValues(alpha: isDark ? 0.16 : 0.08)
                    : (isDark
                        ? const Color(0xFF18222C)
                        : const Color(0xFFF8FAFC)),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: hasDates ? _teal.withValues(alpha: 0.45) : border,
                  width: 1.0,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.calendar_today_rounded,
                    size: 17,
                    color: hasDates
                        ? _teal
                        : (isDark
                            ? AppColors.darkTextSecondary
                            : AppColors.inkMuted),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      hasDates
                          ? _formatDateRange(
                              createVm.startDate!, createVm.endDate!)
                          : 'Starts today • Tap to set trip dates',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight:
                            hasDates ? FontWeight.w700 : FontWeight.w500,
                        color: hasDates
                            ? (isDark ? _tealLight : _teal)
                            : (isDark
                                ? AppColors.darkTextSecondary
                                : AppColors.inkMuted),
                      ),
                    ),
                  ),
                  if (hasDates)
                    GestureDetector(
                      key: const Key('create_trip_dates_clear'),
                      onTap: () {
                        HapticHelper.light();
                        createVm.clearDateRange();
                      },
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: isDark ? _tealLight : _teal,
                        ),
                      ),
                    )
                  else
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: isDark
                          ? AppColors.darkTextMuted
                          : AppColors.inkDim,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 3. Base Currency Dropdown
  Widget _buildCurrencySection(
    CreateTripViewModel createVm,
    bool isDark,
    AppLocalizations l10n,
  ) {
    final border = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final fieldFill =
        isDark ? const Color(0xFF18222C) : const Color(0xFFF8FAFC);
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final muted = isDark ? AppColors.darkTextMuted : AppColors.inkMuted;

    final selectedCode =
        _currencies.any((c) => c['code'] == createVm.currencyCode)
            ? createVm.currencyCode
            : _currencies.first['code']!;

    return RelicCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.createTripBaseCurrency.toUpperCase(),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: muted,
            ),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: const Key('create_trip_currency_dropdown'),
            initialValue: selectedCode,
            isExpanded: true,
            icon: Icon(
              Icons.keyboard_arrow_down_rounded,
              color: isDark ? _tealLight : _teal,
            ),
            dropdownColor:
                isDark ? AppColors.darkSurfaceElevated : Colors.white,
            borderRadius: BorderRadius.circular(14),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
            decoration: InputDecoration(
              filled: true,
              fillColor: fieldFill,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: border, width: 1.0),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _teal, width: 1.5),
              ),
            ),
            items: _currencies.map((curr) {
              return DropdownMenuItem<String>(
                value: curr['code']!,
                child: Text(
                  curr['label']!,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
              );
            }).toList(),
            onChanged: (value) {
              if (value != null) {
                HapticHelper.selection();
                createVm.setCurrencyCode(value);
              }
            },
          ),
        ],
      ),
    );
  }

  /// 4. Interactive Crew Chips & Contact Picker (`ADD FRIENDS`)
  Widget _buildCrewSection(
    CreateTripViewModel createVm,
    bool isDark, {
    required String ownerName,
  }) {
    final border = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final ownerShort = ownerName.trim().split(RegExp(r'\s+')).first;
    final ownerLabel = ownerShort.isEmpty ? 'You' : '$ownerShort (You)';

    return RelicCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'ADD FRIENDS (OPTIONAL)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color:
                        isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: _teal.withValues(alpha: isDark ? 0.22 : 0.10),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '${createVm.friendNames.length + 1} crew',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isDark ? _tealLight : _teal,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Add friends now or invite them later via QR / link.',
            style: TextStyle(
              fontSize: 12,
              color:
                  isDark ? AppColors.darkTextSecondary : AppColors.inkMuted,
            ),
          ),
          const SizedBox(height: 12),

          // Direct Name Input + 44dp Contacts Picker + Tactile + Add Button
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 46,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF18222C)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: border, width: 1.0),
                  ),
                  alignment: Alignment.center,
                  child: TextField(
                    key: const Key('create_trip_friend_field'),
                    controller: _friendController,
                    keyboardType: TextInputType.text,
                    textInputAction: TextInputAction.done,
                    showCursor: true,
                    enableInteractiveSelection: true,
                    textCapitalization: TextCapitalization.words,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: isDark
                          ? AppColors.darkTextPrimary
                          : AppColors.inkPrimary,
                    ),
                    decoration: KithInputDecoration.borderless(
                      hintText: "Friend's name...",
                      hintStyle: TextStyle(
                        fontSize: 13,
                        color:
                            isDark ? AppColors.darkTextMuted : AppColors.inkDim,
                      ),
                    ),
                    onSubmitted: (_) => _addFriend(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              RelicTactileScale(
                onTap: _pickContact,
                child: Semantics(
                  button: true,
                  label: 'Pick friend from contacts',
                  child: Container(
                    height: 44,
                    width: 44,
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF18222C)
                          : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: border, width: 1.0),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.contacts_rounded,
                      color: isDark
                          ? AppColors.darkTextPrimary
                          : AppColors.inkPrimary,
                      size: 20,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              RelicTactileScale(
                onTap: _addFriend,
                child: Container(
                  key: const Key('create_trip_add_friend_btn'),
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: _teal,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_rounded, color: Colors.white, size: 18),
                      SizedBox(width: 4),
                      Text(
                        'Add',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          // Animated Crew Avatar Pills: Locked Owner + Removable Friends
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  // Locked host chip
                  Container(
                    padding: const EdgeInsets.fromLTRB(5, 4, 10, 4),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF18222C)
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        MemberAvatar(name: ownerName, size: 22),
                        const SizedBox(width: 6),
                        Text(
                          ownerLabel,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isDark
                                ? AppColors.darkTextPrimary
                                : AppColors.inkPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (final name in createVm.friendNames)
                    Container(
                      padding: const EdgeInsets.fromLTRB(5, 4, 8, 4),
                      decoration: BoxDecoration(
                        color: _teal.withValues(alpha: isDark ? 0.18 : 0.10),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: _teal.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          MemberAvatar(name: name, size: 22),
                          const SizedBox(width: 6),
                          Text(
                            name,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: isDark ? _tealLight : _teal,
                            ),
                          ),
                          const SizedBox(width: 5),
                          GestureDetector(
                            onTap: () {
                              HapticHelper.light();
                              createVm.removeFriendName(name);
                            },
                            child: Icon(
                              Icons.close_rounded,
                              size: 14,
                              color: isDark ? _tealLight : _teal,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Sticky Bottom CTA with keyboard-safe AnimatedPadding
  Widget _buildStickyBottomDeck(
    BuildContext context,
    CreateTripViewModel createVm,
    bool isDark,
    AppLocalizations l10n,
  ) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurfaceCard : Colors.white,
          border: Border(
            top: BorderSide(
              color: isDark
                  ? AppColors.darkBorderSubtle
                  : AppColors.borderSubtle,
              width: 1,
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          child: KithButton(
            label: l10n.createTripSubmitBtn,
            icon: Icons.arrow_forward_rounded,
            isLoading: createVm.isCreating,
            isFullWidth: true,
            height: 50,
            onPressed: createVm.isValid && !createVm.isCreating
                ? () {
                    HapticHelper.medium();
                    _handleCreate();
                  }
                : null,
          ),
        ),
      ),
    );
  }
}
