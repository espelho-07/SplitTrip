import 'package:flutter/material.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../engine/recap_curator_engine.dart';
import '../../theme/v3_palette.dart';
import '../widgets/v3_photo_widgets.dart';

/// Full-screen 60/120fps native Ken Burns Per-Trip Cinematic Story Player.
class TripCinematicRecapView extends StatefulWidget {
  final CinematicTripRecap recap;

  const TripCinematicRecapView({super.key, required this.recap});

  @override
  State<TripCinematicRecapView> createState() => _TripCinematicRecapViewState();
}

class _TripCinematicRecapViewState extends State<TripCinematicRecapView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _slideController;
  int _currentIndex = 0;
  bool _soundtrackOn = true;

  @override
  void initState() {
    super.initState();
    _slideController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 5),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          _advance(1);
        }
      });
    _slideController.forward();
  }

  @override
  void dispose() {
    _slideController.dispose();
    super.dispose();
  }

  void _advance(int delta) {
    final next = _currentIndex + delta;
    if (next < 0) {
      _slideController.forward(from: 0);
      return;
    }
    if (next >= widget.recap.slides.length) {
      Navigator.pop(context);
      return;
    }
    setState(() => _currentIndex = next);
    _slideController.forward(from: 0);
  }

  List<Color> _gradientForSlide(RecapSlide slide) {
    final raw = slide.photoPath ?? '';
    final idx = int.tryParse(raw.replaceFirst('gradient:', '')) ?? slide.dayNumber;
    return switch (idx % 4) {
      0 => const [Color(0xFF000000), Color(0xFF111827)],
      1 => const [Color(0xFF3C6E71), Color(0xFF284B4D)],
      2 => const [Color(0xFF415D43), Color(0xFF111827)],
      _ => const [Color(0xFF3C6E71), Color(0xFF000000)],
    };
  }

  @override
  Widget build(BuildContext context) {
    final slides = widget.recap.slides;
    final slide = slides[_currentIndex];
    final photo = slide.photoPath ?? '';
    final isRealMedia = photo.contains('/') ||
        photo.contains('\\') ||
        photo.startsWith('http://') ||
        photo.startsWith('https://');

    return Scaffold(
      backgroundColor: V3Palette.obsidian,
      body: Dismissible(
        key: const ValueKey('trip_recap_dismiss'),
        direction: DismissDirection.down,
        onDismissed: (_) => Navigator.pop(context),
        child: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Ken Burns Motion Layer
              RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _slideController,
                  builder: (context, child) {
                    final t = Curves.easeOutCubic.transform(_slideController.value);
                    final scale = slide.kenBurnsStartScale +
                        (slide.kenBurnsEndScale - slide.kenBurnsStartScale) * t;
                    final dx = slide.kenBurnsPanOffset.dx * t;
                    final dy = slide.kenBurnsPanOffset.dy * t;
                    return Transform.translate(
                      offset: Offset(dx, dy),
                      child: Transform.scale(scale: scale, child: child),
                    );
                  },
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 350),
                    child: isRealMedia
                        ? SizedBox.expand(
                            key: ValueKey(slide.id),
                            child: V3PhotoAttachmentTile(
                              path: photo,
                              borderRadius: 0,
                            ),
                          )
                        : Container(
                            key: ValueKey(slide.id),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: _gradientForSlide(slide),
                              ),
                            ),
                          ),
                  ),
                ),
              ),

              // Editorial Dark Scrim
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x990F172A),
                      Color(0x260F172A),
                      Color(0xE60F172A),
                    ],
                    stops: [0.0, 0.45, 1.0],
                  ),
                ),
              ),

              // Tap & Long-Press Gesture Layer
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onLongPressStart: (_) => _slideController.stop(),
                onLongPressEnd: (_) => _slideController.forward(),
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: () => _advance(-1),
                        child: const SizedBox.expand(),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: () => _advance(1),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ],
                ),
              ),

              // Top Segmented Progress Bars & Controls
              Positioned(
                top: 12,
                left: 16,
                right: 16,
                child: Column(
                  children: [
                    AnimatedBuilder(
                      animation: _slideController,
                      builder: (context, _) {
                        return Row(
                          children: [
                            for (int i = 0; i < slides.length; i++)
                              Expanded(
                                child: Container(
                                  height: 3,
                                  margin: const EdgeInsets.symmetric(horizontal: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.28),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: FractionallySizedBox(
                                    alignment: Alignment.centerLeft,
                                    widthFactor: i < _currentIndex
                                        ? 1.0
                                        : (i == _currentIndex
                                            ? _slideController.value
                                            : 0.0),
                                    child: Container(color: Colors.white),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Text(
                          widget.recap.emoji,
                          style: const TextStyle(fontSize: 20),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.recap.tripName,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                ),
                              ),
                              Text(
                                slide.locationLabel != null
                                    ? 'Day ${slide.dayNumber} • 📍 ${slide.locationLabel}'
                                    : widget.recap.dateRangeLabel,
                                style: const TextStyle(
                                  color: V3Palette.stormyTealLight,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Ambient Soundtrack',
                          onPressed: () =>
                              setState(() => _soundtrackOn = !_soundtrackOn),
                          icon: Icon(
                            _soundtrackOn
                                ? Icons.graphic_eq_rounded
                                : Icons.volume_off_rounded,
                            color: _soundtrackOn
                                ? V3Palette.oceanTeal
                                : Colors.white70,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close_rounded, color: Colors.white),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // Bottom Editorial Content
              Positioned(
                left: 22,
                right: 22,
                bottom: 34,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  child: slide.kind == RecapSlideKind.milestones
                      ? _MilestonesDeckCard(
                          key: ValueKey(slide.id),
                          recap: widget.recap,
                        )
                      : Column(
                          key: ValueKey(slide.id),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: V3Palette.oceanTeal,
                                borderRadius: BorderRadius.circular(100),
                              ),
                              child: Text(
                                slide.kind == RecapSlideKind.openingTitle
                                    ? 'KITH CINEMATIC RECAP'
                                    : 'DAY ${slide.dayNumber}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 10.5,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              slide.title,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.7,
                                height: 1.15,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              slide.subtitle,
                              style: const TextStyle(
                                color: Color(0xFFE2E8F0),
                                fontSize: 14.5,
                                height: 1.45,
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MilestonesDeckCard extends StatelessWidget {
  final CinematicTripRecap recap;

  const _MilestonesDeckCard({super.key, required this.recap});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xE60F172A),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0x33FFFFFF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'TRIP MILESTONES',
            style: TextStyle(
              color: V3Palette.stormyTealLight,
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${recap.tripName} Complete',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _MilestoneBox(label: 'Days', value: '${recap.totalDays}'),
              const SizedBox(width: 10),
              _MilestoneBox(
                label: 'Spots Visited',
                value: '${recap.spotsVisitedCount}',
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _MilestoneBox(label: 'Memories', value: '${recap.memoriesCount}'),
              const SizedBox(width: 10),
              _MilestoneBox(
                label: 'Total Spend',
                value: CurrencyFormatter.formatPaise(
                  recap.totalSpendPaise,
                  currencyCode: recap.currencyCode,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MilestoneBox extends StatelessWidget {
  final String label;
  final String value;

  const _MilestoneBox({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0x1AFFFFFF),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(
                color: Color(0xFFCBD5E1),
                fontSize: 11.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
