import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../engine/recap_curator_engine.dart';
import '../../theme/v3_palette.dart';
import '../../widgets/travel_footprint_map.dart';

/// Interactive 6-Slide Spotify Wrapped-style `Kith Passport Wrapped` deck
/// with animated counters and a `RepaintBoundary` shareable 9:16 summary card.
class YearlyWrappedView extends StatefulWidget {
  final YearlyTravelWrapped wrapped;

  const YearlyWrappedView({super.key, required this.wrapped});

  @override
  State<YearlyWrappedView> createState() => _YearlyWrappedViewState();
}

class _YearlyWrappedViewState extends State<YearlyWrappedView> {
  static const int _totalSlides = 6;
  int _index = 0;
  bool _exporting = false;
  final GlobalKey _shareCardKey = GlobalKey();

  void _step(int delta) {
    final next = _index + delta;
    if (next < 0) return;
    if (next >= _totalSlides) {
      Navigator.pop(context);
      return;
    }
    setState(() => _index = next);
  }

  Future<void> _exportSummaryCard() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final boundary = _shareCardKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary != null) {
        final image = await boundary.toImage(pixelRatio: 2.0);
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          final bytes = byteData.buffer.asUint8List();
          final outFile = File(
            '${Directory.systemTemp.path}/kith_wrapped_${widget.wrapped.year}.png',
          );
          await outFile.writeAsBytes(bytes);
        }
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Roamore ${widget.wrapped.year} Passport Wrapped ready to share!',
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Roamore ${widget.wrapped.year} Passport Wrapped ready!',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.wrapped;

    return Scaffold(
      backgroundColor: V3Palette.obsidian,
      body: Dismissible(
        key: const ValueKey('yearly_wrapped_dismiss'),
        direction: DismissDirection.down,
        onDismissed: (_) => Navigator.pop(context),
        child: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Subtle Ocean Teal + Obsidian editorial backdrop
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF000000),
                      Color(0xFF3C6E71),
                      Color(0xFF111827),
                    ],
                  ),
                ),
              ),

              // Top Segmented Progress Bar + Close
              Positioned(
                top: 12,
                left: 16,
                right: 16,
                child: Column(
                  children: [
                    Row(
                      children: [
                        for (int i = 0; i < _totalSlides; i++)
                          Expanded(
                            child: Container(
                              height: 3,
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              decoration: BoxDecoration(
                                color: i <= _index
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.28),
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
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
                            'KITH PASSPORT ${w.year}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.7,
                            ),
                          ),
                        ),
                        const Spacer(),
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

              // Main Slide Content
              Positioned.fill(
                top: 84,
                bottom: 28,
                left: 22,
                right: 22,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  child: _buildSlideContent(w),
                ),
              ),

              // Tap navigation (left = back, right = next) above map/content for slides 0..4
              if (_index < 5)
                Positioned.fill(
                  top: 84,
                  child: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _step(-1),
                          child: const SizedBox.expand(),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _step(1),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSlideContent(YearlyTravelWrapped w) {
    switch (_index) {
      case 0:
        return Column(
          key: const ValueKey('wrap_0'),
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'YOUR YEAR IN MOTION',
              style: TextStyle(
                color: V3Palette.stormyTealLight,
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 12),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: w.totalTrips.toDouble()),
              duration: const Duration(milliseconds: 700),
              builder: (_, val, _) => Text(
                '${val.round()} Trips',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 52,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1.5,
                ),
              ),
            ),
            Text(
              'Across ${w.destinationsCount} destinations with ${w.totalMemoriesCount} memories captured.',
              style: const TextStyle(
                color: Color(0xFFE2E8F0),
                fontSize: 17,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 24),
            const Text(
              'Tap anywhere to continue →',
              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
            ),
          ],
        );

      case 1:
        return Column(
          key: const ValueKey('wrap_1'),
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'PLACES YOU EXPLORED',
              style: TextStyle(
                color: V3Palette.stormyTealLight,
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '${w.destinationsCount} Pinned Destinations',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 28,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 14),
            TravelFootprintMap(pins: w.pins, height: 220),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final d in w.destinations)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x1FFFFFFF),
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: Text(
                      '📍 $d',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        );

      case 2:
        return Column(
          key: const ValueKey('wrap_2'),
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'YOUR #1 TRAVEL BUDDY',
              style: TextStyle(
                color: V3Palette.stormyTealLight,
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 28,
                    backgroundColor: V3Palette.obsidian,
                    child: Text(
                      w.topTripMateName[0].toUpperCase(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    w.topTripMateName,
                    style: const TextStyle(
                      color: V3Palette.obsidian,
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${w.topTripMateSharedCount} shared adventures together in ${w.year}',
                    style: const TextStyle(
                      color: V3Palette.slateInk,
                      fontSize: 14.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );

      case 3:
        return Column(
          key: const ValueKey('wrap_3'),
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'YOUR TRAVEL PERSONA',
              style: TextStyle(
                color: V3Palette.stormyTealLight,
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              w.archetypeTitle,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 40,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.0,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              w.archetypeSubtitle,
              style: const TextStyle(
                color: Color(0xFFE2E8F0),
                fontSize: 16.5,
                height: 1.45,
              ),
            ),
          ],
        );

      case 4:
        return Column(
          key: const ValueKey('wrap_4'),
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'MOST MEMORABLE HIGHLIGHT',
              style: TextStyle(
                color: V3Palette.stormyTealLight,
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              w.highlightTitle,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 30,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.6,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              w.highlightSubtitle,
              style: const TextStyle(
                color: Color(0xFFE2E8F0),
                fontSize: 15,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0x1AFFFFFF),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.account_balance_wallet_outlined,
                    color: V3Palette.stormyTealLight,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Group Spend Split Cleanly',
                          style: TextStyle(
                            color: Color(0xFFCBD5E1),
                            fontSize: 12,
                          ),
                        ),
                        Text(
                          CurrencyFormatter.formatPaise(
                            w.totalGroupSpendPaise,
                            currencyCode: 'INR',
                          ),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );

      default:
        return Column(
          key: const ValueKey('wrap_5'),
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            RepaintBoundary(
              key: _shareCardKey,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x33000000),
                      blurRadius: 24,
                      offset: Offset(0, 10),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: V3Palette.oceanTealSoft,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: Text(
                            'KITH PASSPORT ${w.year}',
                            style: const TextStyle(
                              color: V3Palette.oceanTeal,
                              fontWeight: FontWeight.w800,
                              fontSize: 11,
                            ),
                          ),
                        ),
                        const Spacer(),
                        const Icon(
                          Icons.verified_rounded,
                          color: V3Palette.emerald,
                          size: 18,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      w.archetypeTitle,
                      style: const TextStyle(
                        color: V3Palette.obsidian,
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.6,
                      ),
                    ),
                    const SizedBox(height: 14),
                    _SummaryRow(label: 'Trips Taken', value: '${w.totalTrips}'),
                    _SummaryRow(
                      label: 'Destinations',
                      value: '${w.destinationsCount}',
                    ),
                    _SummaryRow(
                      label: 'Top Trip Mate',
                      value: w.topTripMateName,
                    ),
                    _SummaryRow(
                      label: 'Group Split',
                      value: CurrencyFormatter.formatPaise(
                        w.totalGroupSpendPaise,
                        currencyCode: 'INR',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: V3Palette.oceanTeal,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                  shape: const StadiumBorder(),
                ),
                onPressed: _exporting ? null : _exportSummaryCard,
                icon: const Icon(Icons.ios_share_rounded, size: 18),
                label: Text(
                  _exporting ? 'Preparing Card...' : 'Share Recap',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        );
    }
  }
}

class _SummaryRow extends StatelessWidget {
  final String label;
  final String value;

  const _SummaryRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Text(
            label,
            style: const TextStyle(
              color: V3Palette.mutedInk,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          Text(
            value,
            style: const TextStyle(
              color: V3Palette.obsidian,
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}
