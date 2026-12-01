import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/design_system/kith_responsive.dart';
import '../../../core/localization/app_localizations.dart';
import '../../../core/services/kith_contacts_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_elevation.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../core/widgets/kith_components.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../viewmodels/create_trip_viewmodel.dart';
import '../../viewmodels/home_viewmodel.dart';
import '../../widgets/progress/progress.dart';
import '../../../data/services/sync_service.dart';

/// Energetic, rich, and visually refined Create Trip Experience for Kith.
/// Features interactive live hero preview, mode selection, gradient palette, and crew builder,
/// with compact small-to-medium card sizing for optimal ergonomics.
class CreateTripView extends StatefulWidget {
  const CreateTripView({super.key});

  @override
  State<CreateTripView> createState() => _CreateTripViewState();
}


class _CreateTripViewState extends State<CreateTripView> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _friendController = TextEditingController();
  bool _showEmojiTray = false;

  List<Map<String, String>> _getTripIdeas(AppLocalizations l10n) => [
    {'name': l10n.translate('trip_idea_goa'), 'emoji': '🏖️', 'gradient': '0'},
    {'name': l10n.translate('trip_idea_manali'), 'emoji': '🏔️', 'gradient': '1'},
    {'name': l10n.translate('trip_idea_weekend'), 'emoji': '🍕', 'gradient': '2'},
    {'name': l10n.translate('trip_idea_roadtrip'), 'emoji': '🚗', 'gradient': '3'},
    {'name': l10n.translate('trip_idea_birthday'), 'emoji': '🎉', 'gradient': '4'},
    {'name': l10n.translate('trip_idea_camping'), 'emoji': '🏕️', 'gradient': '5'},
    {'name': l10n.translate('trip_idea_euro'), 'emoji': '✈️', 'gradient': '0'},
  ];

  static const List<String> _emojis = [
    '✈️', '🏖️', '🏔️', '🍕', '🚗', '🌴',
    '🏕️', '🎿', '🎉', '🏠', '☕', '🛳️',
    '🌲', '🧳', '🛵', '🎸', '🍹', '🏰',
    '🌊', '🚴', '⛺', '🎳', '🍔', '🗼'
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
      if (mounted) {
        final createVm = context.read<CreateTripViewModel>();
        if (createVm.name != _nameController.text) {
          createVm.setName(_nameController.text);
        }
      }
    });
    _friendController.addListener(() {
      if (mounted) {
        setState(() {});
      }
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
    final createVm = context.read<CreateTripViewModel>();
    createVm.setName(name);
    createVm.setEmoji(emoji);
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
      if (contact != null && contact.name.trim().isNotEmpty) {
        if (mounted) {
          context.read<CreateTripViewModel>().addFriendName(contact.name.trim());
          HapticHelper.medium();
        }
      }
    } catch (e) {
      debugPrint('[CreateTripView] Failed to pick contact: $e');
    }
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
      ProgressStage(label: l10n.createTripStageInit, description: l10n.createTripStageInitDesc),
      ProgressStage(label: l10n.createTripStageMember, description: l10n.createTripStageMemberDesc),
      ProgressStage(label: l10n.createTripStageSpace, description: l10n.createTripStageSpaceDesc),
      ProgressStage(label: l10n.createTripStageSync, description: l10n.createTripStageSyncDesc),
    ];

    final stageNotifier = ValueNotifier<int>(0);
    final isDarkNow = Theme.of(context).brightness == Brightness.dark;

    HapticHelper.medium();
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dCtx) {
        return ValueListenableBuilder<int>(
          valueListenable: stageNotifier,
          builder: (ctx, activeStage, _) {
            return Dialog(
              backgroundColor: isDarkNow ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard,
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
      Navigator.of(context, rootNavigator: true).pop(); // Close progress dialog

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
        showDialog(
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
    }
  }

  Future<bool> _showDiscardDialog(BuildContext context, bool isDark, AppLocalizations l10n) async {
    final shouldPop = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.lgBorder),
        backgroundColor: isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard,
        title: Text(l10n.createTripDiscardTitle, style: AppTypography.titleLarge(isDark: isDark)),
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
            style: FilledButton.styleFrom(backgroundColor: AppColors.negativeRedDark),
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
    final l10n = context.l10n;
    final hasUnsavedData = createVm.name.trim().isNotEmpty || createVm.friendNames.isNotEmpty;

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
        backgroundColor: isDark ? AppColors.darkBackground : AppColors.canvasBackground,
        resizeToAvoidBottomInset: true,
        body: SafeArea(
          child: KithResponsiveShell(
            child: Column(
              children: [
                // 1. TOP APP BAR
                _buildTopBar(context, isDark, hasUnsavedData, l10n),

                // 2. SCROLLABLE FORM CONTENT (Simple, Clear & Intuitive)
                Expanded(
                  child: ListView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    physics: const BouncingScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      context.kithHorizontalPadding,
                      10.0,
                      context.kithHorizontalPadding,
                      28.0,
                    ),
                    children: [
                      // STEP 1: TRIP NAME & EMOJI (Clear Primary Focus)
                      _buildTripNameCard(createVm, isDark, l10n),

                      const SizedBox(height: 16),

                      // STEP 2: BASE CURRENCY DROPDOWN
                      _buildCurrencySection(createVm, isDark, l10n),

                      const SizedBox(height: 16),

                      // STEP 3: ADD FRIENDS (Optional)
                      _buildCrewSection(createVm, isDark, l10n),
                    ],
                  ),
                ),

                // 4. STICKY BOTTOM ACTION DECK
                _buildStickyBottomDeck(context, createVm, isDark, l10n),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, bool isDark, bool hasUnsavedData, AppLocalizations l10n) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          InkWell(
            onTap: () async {
              HapticHelper.light();
              if (hasUnsavedData) {
                final shouldPop = await _showDiscardDialog(context, isDark, l10n);
                if (shouldPop && context.mounted) Navigator.of(context).pop();
              } else {
                Navigator.of(context).pop();
              }
            },
            borderRadius: BorderRadius.circular(100),
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB),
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
                color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
                letterSpacing: -0.3,
              ),
            ),
          ),
          const SizedBox(width: 40),
        ],
      ),
    );
  }

  /// STEP 1: Trip Name & Emoji Card (Clear, focused & friendly)
  Widget _buildTripNameCard(
    CreateTripViewModel createVm,
    bool isDark,
    AppLocalizations l10n,
  ) {
    final ideas = _getTripIdeas(l10n);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface,
        borderRadius: AppRadius.xlBorder,
        border: Border.all(
          color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
          width: 1.0,
        ),
        boxShadow: isDark ? AppElevation.darkCard : AppElevation.lightCard,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'WHERE ARE YOU GOING?',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
            ),
          ),
          const SizedBox(height: 12),

          // Main input row: [Emoji Button] [Trip Name Input]
          Row(
            children: [
              GestureDetector(
                onTap: () {
                  HapticHelper.light();
                  setState(() => _showEmojiTray = !_showEmojiTray);
                },
                child: Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF18222C) : AppColors.surface1,
                    borderRadius: AppRadius.buttonBorder,
                    border: Border.all(
                      color: _showEmojiTray
                          ? AppColors.rauschPrimary
                          : (isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle),
                      width: _showEmojiTray ? 1.5 : 1.0,
                    ),
                  ),
                  child: Center(
                    child: Text(createVm.emoji, style: const TextStyle(fontSize: 26)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Container(
                  height: 50,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF18222C) : AppColors.surface1,
                    borderRadius: AppRadius.buttonBorder,
                    border: Border.all(
                      color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
                      width: 1.0,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: TextField(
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
                      color: isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A),
                    ),
                    decoration: KithInputDecoration.borderless(
                      hintText: 'e.g. Goa Trip, Manali Trek...',
                      hintStyle: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: isDark ? AppColors.darkTextMuted : const Color(0xFF94A3B8),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),

          // Collapsible Emoji Picker
          if (_showEmojiTray) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF161E27) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _emojis.map((emoji) {
                  final isSelected = createVm.emoji == emoji;
                  return GestureDetector(
                    onTap: () {
                      HapticHelper.selection();
                      createVm.setEmoji(emoji);
                      setState(() => _showEmojiTray = false);
                    },
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppColors.rauschPrimary.withValues(alpha: isDark ? 0.28 : 0.14)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                        border: isSelected
                            ? Border.all(color: AppColors.rauschPrimary, width: 1.5)
                            : null,
                      ),
                      child: Center(
                        child: Text(emoji, style: const TextStyle(fontSize: 20)),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ],

          const SizedBox(height: 12),

          // Quick 1-tap popular suggestions
          Row(
            children: [
              Text(
                'Quick ideas:',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isDark ? AppColors.darkTextMuted : const Color(0xFF94A3B8),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: Row(
                    children: ideas.map((idea) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 6.0),
                        child: InkWell(
                          onTap: () => _applyTripIdea(idea),
                          borderRadius: BorderRadius.circular(16),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xFF18222C) : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: isDark ? const Color(0x1FFFFFFF) : const Color(0xFFE2E8F0),
                                width: 0.8,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(idea['emoji']!, style: const TextStyle(fontSize: 12)),
                                const SizedBox(width: 4),
                                Text(
                                  idea['name']!,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: isDark ? AppColors.darkTextPrimary : const Color(0xFF334155),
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

  /// STEP 2: Base Currency Dropdown
  Widget _buildCurrencySection(
    CreateTripViewModel createVm,
    bool isDark,
    AppLocalizations l10n,
  ) {
    final surface = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final border = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final fieldFill = isDark ? const Color(0xFF18222C) : AppColors.surface1;
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final muted = isDark ? AppColors.darkTextMuted : AppColors.inkMuted;
    const tealAccent = Color(0xFF0D9488);

    final selectedCode = _currencies.any((c) => c['code'] == createVm.currencyCode)
        ? createVm.currencyCode
        : _currencies.first['code']!;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: AppRadius.xlBorder,
        border: Border.all(color: border, width: 1.0),
        boxShadow: isDark ? AppElevation.darkCard : AppElevation.lightCard,
      ),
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
              color: isDark ? const Color(0xFF2DD4BF) : const Color(0xFF0F766E),
            ),
            dropdownColor: isDark ? AppColors.darkSurfaceElevated : AppColors.cardSurface,
            borderRadius: BorderRadius.circular(14),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
            decoration: InputDecoration(
              filled: true,
              fillColor: fieldFill,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: border, width: 1.0),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: tealAccent, width: 1.5),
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

  /// STEP 3: Invite Friends (Optional, direct & clean)
  Widget _buildCrewSection(
    CreateTripViewModel createVm,
    bool isDark,
    AppLocalizations l10n,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface,
        borderRadius: AppRadius.xlBorder,
        border: Border.all(
          color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
          width: 1.0,
        ),
        boxShadow: isDark ? AppElevation.darkCard : AppElevation.lightCard,
      ),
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
                    color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.rauschPrimary.withValues(alpha: 0.12),
                  borderRadius: AppRadius.insetBorder,
                ),
                child: Text(
                  '${createVm.friendNames.length + 1} crew',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.rauschPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'You can add friends now or invite them anytime later via QR / link.',
            style: TextStyle(
              fontSize: 12,
              color: isDark ? AppColors.darkTextSecondary : AppColors.inkMuted,
            ),
          ),
          const SizedBox(height: 12),

          // Direct Name Input + Add Button
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 46,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF18222C) : AppColors.surface1,
                    borderRadius: AppRadius.buttonBorder,
                    border: Border.all(
                      color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
                      width: 1.0,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: TextField(
                    controller: _friendController,
                    keyboardType: TextInputType.text,
                    textInputAction: TextInputAction.done,
                    showCursor: true,
                    enableInteractiveSelection: true,
                    textCapitalization: TextCapitalization.words,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
                    ),
                    decoration: KithInputDecoration.borderless(
                      hintText: "Friend's name...",
                      hintStyle: TextStyle(
                        fontSize: 13,
                        color: isDark ? AppColors.darkTextMuted : AppColors.inkDim,
                      ),
                    ),
                    onSubmitted: (_) => _addFriend(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: _pickContact,
                child: Container(
                  height: 46,
                  width: 46,
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF18222C) : AppColors.surface1,
                    borderRadius: AppRadius.buttonBorder,
                    border: Border.all(
                      color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
                      width: 1.0,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.contacts_rounded,
                    color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
                    size: 20,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: _addFriend,
                child: Container(
                  height: 46,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    color: AppColors.rauschPrimary,
                    borderRadius: AppRadius.buttonBorder,
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_rounded, color: Colors.white, size: 20),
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

          // Friend Chips
          if (createVm.friendNames.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: createVm.friendNames.map((name) {
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFF14B8A6).withValues(alpha: isDark ? 0.18 : 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: const Color(0xFF14B8A6).withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.person_outline_rounded, size: 14, color: Color(0xFF14B8A6)),
                      const SizedBox(width: 4),
                      Text(
                        name,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: isDark ? const Color(0xFF2DD4BF) : const Color(0xFF0D9488),
                        ),
                      ),
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: () {
                          HapticHelper.light();
                          createVm.removeFriendName(name);
                        },
                        child: const Icon(Icons.close_rounded, size: 14, color: Color(0xFF14B8A6)),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }


  /// Sticky Bottom Action Deck
  Widget _buildStickyBottomDeck(
    BuildContext context,
    CreateTripViewModel createVm,
    bool isDark,
    AppLocalizations l10n,
  ) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkBackground : AppColors.cardSurface,
        border: Border(
          top: BorderSide(
            color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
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
    );
  }
}
