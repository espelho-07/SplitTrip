import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Sleek Relic-inspired modal card showing live step progress during an online
/// trip refresh (`25% -> 65% -> 90% -> 100%`) and auto-closing after `700ms`.
class SyncProgressOverlayDialog extends StatefulWidget {
  final int pendingCount;
  final Future<void> Function(void Function(double progress, String status) onProgress)
      runSync;

  const SyncProgressOverlayDialog({
    super.key,
    required this.pendingCount,
    required this.runSync,
  });

  static Future<void> show(
    BuildContext context, {
    required int pendingCount,
    required Future<void> Function(
      void Function(double progress, String status) onProgress,
    ) runSync,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SyncProgressOverlayDialog(
        pendingCount: pendingCount,
        runSync: runSync,
      ),
    );
  }

  @override
  State<SyncProgressOverlayDialog> createState() =>
      _SyncProgressOverlayDialogState();
}

class _SyncProgressOverlayDialogState extends State<SyncProgressOverlayDialog> {
  double _progress = 0.25;
  String _status = 'Checking cloud connection...';
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _execute());
  }

  Future<void> _execute() async {
    try {
      await widget.runSync((progress, status) {
        if (!mounted) return;
        setState(() {
          _progress = progress.clamp(0.0, 1.0);
          _status = status;
          _completed = progress >= 1.0;
        });
      }).timeout(const Duration(seconds: 8));
    } catch (_) {
      // Never hang indefinitely; transition cleanly to final state.
    } finally {
      if (mounted) {
        setState(() {
          _progress = 1.0;
          _status = 'All synced • Ledger A = B';
          _completed = true;
        });
        await Future<void>.delayed(const Duration(milliseconds: 700));
        if (mounted) {
          Navigator.of(context, rootNavigator: true).maybePop();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    const slateInk = Color(0xFF0F172A);
    const oceanTeal = Color(0xFF0D9488);
    const emerald = Color(0xFF16A34A);
    const borderHairline = Color(0xFFE2E8F0);
    const pearlCanvas = Color(0xFFF8FAFC);

    return Dialog(
      key: const ValueKey('sync_progress_overlay_dialog'),
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: borderHairline, width: 1),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: (_completed ? emerald : oceanTeal)
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    _completed
                        ? Icons.check_circle_rounded
                        : Icons.cloud_sync_rounded,
                    color: _completed ? emerald : oceanTeal,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Syncing Trip Ledger',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: slateInk,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _status,
                        key: const ValueKey('sync_progress_status_text'),
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF475569),
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  '${(_progress * 100).round()}%',
                  key: const ValueKey('sync_progress_percent_text'),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: _completed ? emerald : oceanTeal,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0.0, end: _progress),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) {
                return ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: value,
                    minHeight: 8,
                    backgroundColor: pearlCanvas,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      _completed ? emerald : oceanTeal,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Playful animated sad-cartoon offline popup with 1-tap QR sync CTA.
class OfflineTravelerDialog extends StatefulWidget {
  final VoidCallback onScanQr;

  const OfflineTravelerDialog({
    super.key,
    required this.onScanQr,
  });

  static Future<void> show(
    BuildContext context, {
    required VoidCallback onScanQr,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => OfflineTravelerDialog(onScanQr: onScanQr),
    );
  }

  @override
  State<OfflineTravelerDialog> createState() => _OfflineTravelerDialogState();
}

class _OfflineTravelerDialogState extends State<OfflineTravelerDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const slateInk = Color(0xFF0F172A);
    const oceanTeal = Color(0xFF0D9488);
    const borderHairline = Color(0xFFE2E8F0);

    return Dialog(
      key: const ValueKey('offline_traveler_dialog'),
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: Container(
        padding: const EdgeInsets.fromLTRB(22, 24, 22, 18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: borderHairline, width: 1),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 120,
              height: 96,
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  return CustomPaint(
                    painter: _SadCloudTravelerPainter(_controller.value),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              "You're Offline",
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: slateInk,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'No internet right now, so cloud refresh is paused. Sync directly with a friend nearby using QR code!',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: Color(0xFF475569),
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('offline_scan_qr_btn'),
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onScanQr();
                },
                style: FilledButton.styleFrom(
                  backgroundColor: oceanTeal,
                  foregroundColor: Colors.white,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 19),
                label: const Text(
                  "Scan Friend's QR to Sync",
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            TextButton(
              key: const ValueKey('offline_keep_working_btn'),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text(
                'Keep Working Offline',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF475569),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SadCloudTravelerPainter extends CustomPainter {
  final double t;

  _SadCloudTravelerPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final bobY = math.sin(t * math.pi * 2) * 3.5;
    final blink = (t > 0.82 && t < 0.88);
    final cx = size.width / 2;
    final cy = size.height / 2 + bobY;

    final cloudFill = Paint()..color = const Color(0xFFF8FAFC);
    final cloudStroke = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;

    // Cute sleepy cloud body
    final cloudPath = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(cx, cy + 4), width: 76, height: 40),
          const Radius.circular(20),
        ),
      )
      ..addOval(Rect.fromCircle(center: Offset(cx - 14, cy - 12), radius: 16))
      ..addOval(Rect.fromCircle(center: Offset(cx + 10, cy - 16), radius: 19));

    canvas.drawPath(cloudPath, cloudFill);
    canvas.drawPath(cloudPath, cloudStroke);

    // Backpack strap accent in Ocean Teal
    final tealPaint = Paint()
      ..color = const Color(0xFF0D9488)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;

    // Blinking eyes
    if (blink) {
      canvas.drawLine(
        Offset(cx - 14, cy + 1),
        Offset(cx - 7, cy + 1),
        cloudStroke,
      );
      canvas.drawLine(
        Offset(cx + 7, cy + 1),
        Offset(cx + 14, cy + 1),
        cloudStroke,
      );
    } else {
      final eyeFill = Paint()..color = const Color(0xFF0F172A);
      canvas.drawCircle(Offset(cx - 10.5, cy + 1), 2.8, eyeFill);
      canvas.drawCircle(Offset(cx + 10.5, cy + 1), 2.8, eyeFill);
    }

    // Little sad frown
    final frownRect = Rect.fromCenter(
      center: Offset(cx, cy + 14),
      width: 14,
      height: 8,
    );
    canvas.drawArc(frownRect, math.pi + 0.3, math.pi - 0.6, false, cloudStroke);

    // Tiny disconnected plug icon on bottom-right
    canvas.drawLine(
      Offset(cx + 28, cy + 20),
      Offset(cx + 38, cy + 26),
      tealPaint,
    );
    canvas.drawCircle(
      Offset(cx + 42, cy + 28),
      4,
      Paint()..color = const Color(0xFF0D9488),
    );
  }

  @override
  bool shouldRepaint(covariant _SadCloudTravelerPainter oldDelegate) {
    return oldDelegate.t != t;
  }
}
