import 'package:flutter/material.dart';
import '../../theme/v3_palette.dart';

/// Apple Mac Mini Hero-Style App Opening Intro Animation for Kith v3.
/// Total duration: 1,150ms, non-blocking (runs alongside SQLite hydration),
/// with tap-anywhere to skip immediately and [skipIntro] for deterministic tests.
class KithV3HeroIntro extends StatefulWidget {
  final Widget child;
  final bool skipIntro;

  const KithV3HeroIntro({
    super.key,
    required this.child,
    this.skipIntro = false,
  });

  @override
  State<KithV3HeroIntro> createState() => _KithV3HeroIntroState();
}

class _KithV3HeroIntroState extends State<KithV3HeroIntro>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _emblemScale;
  late final Animation<double> _emblemOpacity;
  late final Animation<Offset> _wordmarkSlide;
  late final Animation<double> _wordmarkOpacity;
  late final Animation<Offset> _taglineSlide;
  late final Animation<double> _taglineOpacity;
  late final Animation<double> _introExitFade;
  late final Animation<Offset> _introExitSlide;
  late final Animation<double> _shellEnterOpacity;
  late final Animation<Offset> _shellEnterSlide;

  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _completed = widget.skipIntro;

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
      value: widget.skipIntro ? 1.0 : 0.0,
    );

    // Stage 1 (0ms - 420ms): Emblem scale 0.86 -> 1.0 & fade-in
    const stage1Curve = Interval(0.0, 0.365, curve: Curves.easeOutExpo);
    _emblemScale = Tween<double>(begin: 0.86, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: stage1Curve),
    );
    _emblemOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: stage1Curve),
    );

    // Stage 2 (220ms - 680ms): Masked Wordmark & Tagline (+90ms)
    const wordmarkCurve = Interval(0.191, 0.513, curve: Curves.easeOutQuart);
    _wordmarkSlide = Tween<Offset>(
      begin: const Offset(0, 0.45),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: wordmarkCurve));
    _wordmarkOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: wordmarkCurve),
    );

    const taglineCurve = Interval(0.270, 0.591, curve: Curves.easeOutQuart);
    _taglineSlide = Tween<Offset>(
      begin: const Offset(0, 0.45),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: taglineCurve));
    _taglineOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: taglineCurve),
    );

    // Stage 3 (720ms - 1,150ms): Hero dock into HomeV3Shell
    const stage3Curve = Interval(0.626, 1.0, curve: Curves.easeOutCubic);
    _introExitFade = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(parent: _controller, curve: stage3Curve),
    );
    _introExitSlide = Tween<Offset>(
      begin: Offset.zero,
      end: const Offset(0, -0.08),
    ).animate(CurvedAnimation(parent: _controller, curve: stage3Curve));

    _shellEnterOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: stage3Curve),
    );
    _shellEnterSlide = Tween<Offset>(
      begin: const Offset(0, 0.04),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: stage3Curve));

    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted && !_completed) {
        setState(() => _completed = true);
      }
    });

    if (!widget.skipIntro) {
      _controller.forward();
    }
  }

  void _skipNow() {
    if (_completed) return;
    _controller.value = 1.0;
    setState(() => _completed = true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_completed) {
      return widget.child;
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        // Stage 3: Staggered shell reveal underneath
        AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            return Opacity(
              opacity: _shellEnterOpacity.value,
              child: SlideTransition(
                position: _shellEnterSlide,
                child: child,
              ),
            );
          },
          child: widget.child,
        ),

        // Full-bleed Porcelain Hero Intro overlay (tap anywhere to skip)
        AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            return IgnorePointer(
              ignoring: _introExitFade.value <= 0.05,
              child: GestureDetector(
                key: const ValueKey('kith_v3_hero_intro_overlay'),
                behavior: HitTestBehavior.opaque,
                onTap: _skipNow,
                child: Opacity(
                  opacity: _introExitFade.value,
                  child: ColoredBox(
                    color: V3Palette.porcelain,
                    child: SlideTransition(
                      position: _introExitSlide,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 32),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Stage 1: Passport / Pin Emblem
                              Opacity(
                                opacity: _emblemOpacity.value,
                                child: Transform.scale(
                                  scale: _emblemScale.value,
                                  child: const _KithPassportEmblem(),
                                ),
                              ),
                              const SizedBox(height: 22),

                              // Stage 2: Masked "Roamore" Wordmark
                              ClipRect(
                                child: Opacity(
                                  opacity: _wordmarkOpacity.value,
                                  child: SlideTransition(
                                    position: _wordmarkSlide,
                                    child: const Text(
                                      'Roamore',
                                      style: TextStyle(
                                        fontSize: 42,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: -1.2,
                                        height: 1.0,
                                        color: V3Palette.black,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),

                              // Stage 2 (+90ms): Khaki hairline divider + editorial tagline
                              ClipRect(
                                child: Opacity(
                                  opacity: _taglineOpacity.value,
                                  child: SlideTransition(
                                    position: _taglineSlide,
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Container(
                                          width: 36,
                                          height: 1.5,
                                          color: V3Palette.khakiBeige,
                                        ),
                                        const SizedBox(height: 12),
                                        const Text(
                                          'Travel stories, shared plans & instant splits.',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w500,
                                            letterSpacing: -0.2,
                                            color: V3Palette.bodyInk,
                                          ),
                                        ),
                                      ],
                                    ),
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
              ),
            );
          },
        ),
      ],
    );
  }
}

class _KithPassportEmblem extends StatelessWidget {
  const _KithPassportEmblem();

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Container(
        width: 76,
        height: 76,
        decoration: BoxDecoration(
          color: V3Palette.card,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: V3Palette.borderStrong, width: 1.2),
          boxShadow: const [
            BoxShadow(
              color: Color(0x14000000),
              blurRadius: 22,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: V3Palette.stormyTeal,
                borderRadius: BorderRadius.circular(15),
              ),
              child: const Icon(
                Icons.explore_rounded,
                color: V3Palette.porcelain,
                size: 26,
              ),
            ),
            Positioned(
              top: 10,
              right: 10,
              child: Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: V3Palette.hunterGreen,
                  shape: BoxShape.circle,
                  border: Border.all(color: V3Palette.porcelain, width: 1.5),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
