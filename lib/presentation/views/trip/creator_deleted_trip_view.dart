import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Expressive 60fps animated cartoon screen shown when a joined member opens
/// an active trip that was deleted by its creator (auto-completed read-only archive).
class CreatorDeletedTripView extends StatefulWidget {
  final String tripName;
  final VoidCallback onViewSummary;
  final VoidCallback onBackToTrips;
  final Future<void> Function()? onRequestReopen;
  final bool requestAlreadySent;

  const CreatorDeletedTripView({
    super.key,
    required this.tripName,
    required this.onViewSummary,
    required this.onBackToTrips,
    this.onRequestReopen,
    this.requestAlreadySent = false,
  });

  @override
  State<CreatorDeletedTripView> createState() => _CreatorDeletedTripViewState();
}

class _CreatorDeletedTripViewState extends State<CreatorDeletedTripView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late bool _requestSent;
  bool _isRequesting = false;

  @override
  void initState() {
    super.initState();
    _requestSent = widget.requestAlreadySent;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat(reverse: true);
  }

  Future<void> _handleRequestReopen() async {
    if (_requestSent || _isRequesting || widget.onRequestReopen == null) return;
    setState(() => _isRequesting = true);
    try {
      await widget.onRequestReopen!.call();
      if (mounted) {
        setState(() {
          _isRequesting = false;
          _requestSent = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isRequesting = false);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF8FAFC),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF0F172A)),
          onPressed: widget.onBackToTrips,
        ),
        title: Text(
          widget.tripName,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: Color(0xFF0F172A),
          ),
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFFFF),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF0F172A).withValues(alpha: 0.05),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 210,
                        height: 190,
                        child: AnimatedBuilder(
                          animation: _controller,
                          builder: (context, _) {
                            return CustomPaint(
                              painter: _KithTravelerCartoonPainter(
                                progress: _controller.value,
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Uff! Looking like this trip has been deleted',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'The creator ended and deleted this trip, so it has been automatically moved to your completed trips.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          color: Color(0xFF475569),
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 24),
                      if (widget.onRequestReopen != null) ...[
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            key: const Key('request_owner_reopen_btn'),
                            onPressed: (_requestSent || _isRequesting)
                                ? null
                                : _handleRequestReopen,
                            icon: Icon(
                              _requestSent
                                  ? Icons.check_circle_rounded
                                  : Icons.lock_open_rounded,
                              size: 18,
                            ),
                            label: Text(
                              _requestSent
                                  ? 'Reopen Request Sent ✓'
                                  : (_isRequesting
                                      ? 'Sending Request...'
                                      : 'Request Owner to Reopen'),
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _requestSent
                                  ? const Color(0xFF16A34A).withValues(alpha: 0.14)
                                  : const Color(0xFF0D9488),
                              foregroundColor: _requestSent
                                  ? const Color(0xFF16A34A)
                                  : Colors.white,
                              disabledBackgroundColor:
                                  const Color(0xFF16A34A).withValues(alpha: 0.14),
                              disabledForegroundColor: const Color(0xFF16A34A),
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 14,
                              ),
                              shape: const StadiumBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      SizedBox(
                        width: double.infinity,
                        child: widget.onRequestReopen != null
                            ? OutlinedButton(
                                onPressed: widget.onViewSummary,
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFF0F172A),
                                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 24,
                                    vertical: 14,
                                  ),
                                  shape: const StadiumBorder(),
                                ),
                                child: const Text(
                                  'View Final Hisab & Summary',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              )
                            : ElevatedButton(
                                onPressed: widget.onViewSummary,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF0D9488),
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 24,
                                    vertical: 15,
                                  ),
                                  shape: const StadiumBorder(),
                                ),
                                child: const Text(
                                  'View Final Hisab & Summary',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                      ),
                      const SizedBox(height: 10),
                      TextButton(
                        onPressed: widget.onBackToTrips,
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFF475569),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                        ),
                        child: const Text(
                          'Back to Trips',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _KithTravelerCartoonPainter extends CustomPainter {
  final double progress;

  const _KithTravelerCartoonPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final wave = math.sin(progress * math.pi * 2);
    final bobY = wave * 4.0;
    final bubbleBobY = math.cos(progress * math.pi * 2) * 3.5;

    final cx = size.width / 2;
    final groundY = size.height - 16;

    // Soft shadow on ground
    final shadowPaint = Paint()
      ..color = const Color(0xFF0F172A).withValues(alpha: 0.08);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx, groundY),
        width: 118 - wave * 4,
        height: 14,
      ),
      shadowPaint,
    );

    // Closed hard-shell luggage on right side
    final luggageRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(cx + 22, groundY - 64 + bobY * 0.3, 44, 54),
      const Radius.circular(10),
    );
    canvas.drawRRect(
      luggageRect,
      Paint()..color = const Color(0xFF0D9488),
    );
    canvas.drawRRect(
      luggageRect,
      Paint()
        ..color = const Color(0xFF0F172A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );
    // Luggage handle
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(cx + 35, groundY - 78 + bobY * 0.3, 18, 16),
        const Radius.circular(4),
      ),
      Paint()
        ..color = const Color(0xFF0F172A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );
    // Luggage straps
    canvas.drawLine(
      Offset(cx + 34, groundY - 62 + bobY * 0.3),
      Offset(cx + 34, groundY - 12 + bobY * 0.3),
      Paint()
        ..color = const Color(0xFFD97706)
        ..strokeWidth = 3,
    );
    canvas.drawLine(
      Offset(cx + 54, groundY - 62 + bobY * 0.3),
      Offset(cx + 54, groundY - 12 + bobY * 0.3),
      Paint()
        ..color = const Color(0xFFD97706)
        ..strokeWidth = 3,
    );

    // Traveler body (Ocean Teal jacket)
    final bodyCenterY = groundY - 56 + bobY;
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx - 14, bodyCenterY), width: 48, height: 54),
      const Radius.circular(18),
    );
    canvas.drawRRect(bodyRect, Paint()..color = const Color(0xFF0F172A));

    // Legs
    final legPaint = Paint()
      ..color = const Color(0xFF334155)
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(cx - 24, groundY - 30 + bobY * 0.5),
      Offset(cx - 24, groundY - 6),
      legPaint,
    );
    canvas.drawLine(
      Offset(cx - 4, groundY - 30 + bobY * 0.5),
      Offset(cx - 4, groundY - 6),
      legPaint,
    );

    // Folded travel map in left hand
    final mapPath = Path()
      ..moveTo(cx - 56, bodyCenterY - 8)
      ..lineTo(cx - 42, bodyCenterY - 16)
      ..lineTo(cx - 28, bodyCenterY - 10)
      ..lineTo(cx - 28, bodyCenterY + 14)
      ..lineTo(cx - 42, bodyCenterY + 8)
      ..lineTo(cx - 56, bodyCenterY + 16)
      ..close();
    canvas.drawPath(mapPath, Paint()..color = const Color(0xFFFEF3C7));
    canvas.drawPath(
      mapPath,
      Paint()
        ..color = const Color(0xFF0F172A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    // Route squiggle on map
    canvas.drawLine(
      Offset(cx - 50, bodyCenterY + 4),
      Offset(cx - 34, bodyCenterY - 4),
      Paint()
        ..color = const Color(0xFF0D9488)
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round,
    );

    // Traveler head
    final headCenter = Offset(cx - 14, bodyCenterY - 44);
    canvas.drawCircle(headCenter, 23, Paint()..color = const Color(0xFFFDE68A));
    canvas.drawCircle(
      headCenter,
      23,
      Paint()
        ..color = const Color(0xFF0F172A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );

    // Playful "Uff!" expression: wide eyes & raised brows & small 'o' mouth
    final eyePaint = Paint()..color = const Color(0xFF0F172A);
    canvas.drawCircle(Offset(headCenter.dx - 7, headCenter.dy - 2), 2.8, eyePaint);
    canvas.drawCircle(Offset(headCenter.dx + 7, headCenter.dy - 2), 2.8, eyePaint);

    // Raised brows
    final browPaint = Paint()
      ..color = const Color(0xFF0F172A)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(headCenter.dx - 11, headCenter.dy - 10),
      Offset(headCenter.dx - 4, headCenter.dy - 12),
      browPaint,
    );
    canvas.drawLine(
      Offset(headCenter.dx + 4, headCenter.dy - 12),
      Offset(headCenter.dx + 11, headCenter.dy - 10),
      browPaint,
    );

    // Small 'o' mouth for "Uff!"
    canvas.drawCircle(
      Offset(headCenter.dx, headCenter.dy + 9),
      3.5,
      Paint()
        ..color = const Color(0xFF0F172A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );

    // Floating "Uff!" speech bubble
    final bubbleRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(cx - 72, 12 + bubbleBobY, 54, 28),
      const Radius.circular(14),
    );
    canvas.drawRRect(bubbleRect, Paint()..color = const Color(0xFFFFFFFF));
    canvas.drawRRect(
      bubbleRect,
      Paint()
        ..color = const Color(0xFFD97706)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    final textPainter = TextPainter(
      text: const TextSpan(
        text: 'Uff!',
        style: TextStyle(
          color: Color(0xFFD97706),
          fontSize: 13,
          fontWeight: FontWeight.w800,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    textPainter.paint(
      canvas,
      Offset(
        bubbleRect.center.dx - textPainter.width / 2,
        bubbleRect.center.dy - textPainter.height / 2,
      ),
    );
  }

  @override
  bool shouldRepaint(covariant _KithTravelerCartoonPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
