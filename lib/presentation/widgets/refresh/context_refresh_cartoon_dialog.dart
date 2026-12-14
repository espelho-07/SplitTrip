import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'repeated_refresh_helper.dart';

/// Context-aware sweet custom-drawn Kith cartoon dialog shown when a user
/// pulls to refresh 2+ times within 12 seconds on the same screen.
class ContextRefreshCartoonDialog extends StatefulWidget {
  final RefreshContextKey contextKey;
  final VoidCallback? onPrimaryAction;
  final VoidCallback? onSecondaryAction;

  const ContextRefreshCartoonDialog({
    super.key,
    required this.contextKey,
    this.onPrimaryAction,
    this.onSecondaryAction,
  });

  static Future<void> show(
    BuildContext context, {
    required RefreshContextKey contextKey,
    VoidCallback? onPrimaryAction,
    VoidCallback? onSecondaryAction,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => ContextRefreshCartoonDialog(
        contextKey: contextKey,
        onPrimaryAction: onPrimaryAction,
        onSecondaryAction: onSecondaryAction,
      ),
    );
  }

  @override
  State<ContextRefreshCartoonDialog> createState() =>
      _ContextRefreshCartoonDialogState();
}

class _ContextRefreshCartoonDialogState
    extends State<ContextRefreshCartoonDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String headline;
    final String body;
    final String primaryLabel;
    final IconData? primaryIcon;
    final Color primaryColor;
    final String? secondaryLabel;
    final String? tertiaryLabel;

    switch (widget.contextKey) {
      case RefreshContextKey.tripDetail:
        headline = 'Looking like some expenses are missing?';
        body =
            "Feeling stuck waiting for updates? Sync the entire trip ledger directly offline by scanning your friend's QR code!";
        primaryLabel = "Scan Friend's QR";
        primaryIcon = Icons.qr_code_scanner_rounded;
        primaryColor = const Color(0xFF0D9488);
        secondaryLabel = 'Show My QR';
        tertiaryLabel = 'Got it';
      case RefreshContextKey.tripsHome:
        headline = "Waiting for a friend's trip to appear?";
        body =
            'If a friend created a trip offline or nearby, scan their Trip Invite QR to join and pull all expenses immediately.';
        primaryLabel = 'Join Trip via QR';
        primaryIcon = Icons.qr_code_scanner_rounded;
        primaryColor = const Color(0xFF0D9488);
        secondaryLabel = 'Create New Trip';
        tertiaryLabel = 'Close';
      case RefreshContextKey.paymentsHistory:
        headline = 'Waiting for a payment update?';
        body =
            "If your friend's payment status hasn't updated yet, sync directly via QR while together or check pending alerts.";
        primaryLabel = 'Sync via QR';
        primaryIcon = Icons.qr_code_scanner_rounded;
        primaryColor = const Color(0xFF0D9488);
        secondaryLabel = null;
        tertiaryLabel = 'Got it';
      case RefreshContextKey.profileNotifications:
        headline = 'Everything is up to date! ✓';
        body =
            'Your Kith profile, trips, and local ledger are safely saved and synced on your device.';
        primaryLabel = 'Awesome, Done';
        primaryIcon = Icons.check_circle_outline_rounded;
        primaryColor = const Color(0xFF0F172A);
        secondaryLabel = null;
        tertiaryLabel = null;
    }

    return Dialog(
      key: Key('context_refresh_cartoon_${widget.contextKey.name}'),
      backgroundColor: const Color(0xFFFFFFFF),
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 136,
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) => CustomPaint(
                  key: const Key('context_refresh_cartoon_paint'),
                  painter: _ContextRefreshCartoonPainter(
                    contextKey: widget.contextKey,
                    progress: _controller.value,
                  ),
                  size: const Size(double.infinity, 136),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              headline,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              body,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13.5,
                color: Color(0xFF475569),
                height: 1.4,
              ),
            ),
            const SizedBox(height: 18),
            ElevatedButton.icon(
              key: const Key('context_refresh_primary_btn'),
              onPressed: () {
                Navigator.of(context).pop();
                widget.onPrimaryAction?.call();
              },
              icon: Icon(primaryIcon, size: 18),
              label: Text(primaryLabel),
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryColor,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(100),
                ),
                textStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (secondaryLabel != null) ...[
              const SizedBox(height: 8),
              ElevatedButton(
                key: const Key('context_refresh_secondary_btn'),
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onSecondaryAction?.call();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF1F5F9),
                  foregroundColor: const Color(0xFF0F172A),
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(100),
                  ),
                ),
                child: Text(
                  secondaryLabel,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
            if (tertiaryLabel != null) ...[
              const SizedBox(height: 4),
              TextButton(
                key: const Key('context_refresh_dismiss_btn'),
                onPressed: () => Navigator.of(context).pop(),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF64748B),
                ),
                child: Text(
                  tertiaryLabel,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ContextRefreshCartoonPainter extends CustomPainter {
  final RefreshContextKey contextKey;
  final double progress;

  _ContextRefreshCartoonPainter({
    required this.contextKey,
    required this.progress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final lift = math.sin(progress * math.pi) * 3.0;

    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, cy + 8), width: 214, height: 108),
      Paint()..color = const Color(0xFFF8FAFC),
    );

    final stroke = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round;

    // Traveler character on the left
    final tPos = Offset(cx - 32, cy + 4 - lift * 0.4);
    canvas.drawCircle(
      tPos + const Offset(0, -22),
      15,
      Paint()..color = const Color(0xFFFDE68A),
    );
    canvas.drawCircle(tPos + const Offset(0, -22), 15, stroke);
    final bodyColor = contextKey == RefreshContextKey.profileNotifications
        ? const Color(0xFF16A34A)
        : const Color(0xFF0D9488);
    final body = RRect.fromRectAndRadius(
      Rect.fromCenter(center: tPos + const Offset(0, 12), width: 32, height: 34),
      const Radius.circular(13),
    );
    canvas.drawRRect(body, Paint()..color = bodyColor);
    canvas.drawRRect(body, stroke);
    canvas.drawArc(
      Rect.fromCenter(center: tPos + const Offset(0, -19), width: 10, height: 6),
      0.1,
      math.pi - 0.2,
      false,
      stroke,
    );

    // Context-specific prop on the right
    final propCenter = Offset(cx + 42, cy - 2);
    switch (contextKey) {
      case RefreshContextKey.tripDetail:
        // Magnifying glass + #0D9488 QR card
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: propCenter, width: 34, height: 34),
            const Radius.circular(8),
          ),
          Paint()..color = const Color(0xFF0D9488),
        );
        canvas.drawCircle(
          propCenter + const Offset(-12, -10),
          12,
          Paint()..color = Colors.white.withValues(alpha: 0.9),
        );
        canvas.drawCircle(propCenter + const Offset(-12, -10), 12, stroke);
      case RefreshContextKey.tripsHome:
        // Map & compass
        final mapRect = RRect.fromRectAndRadius(
          Rect.fromCenter(center: propCenter, width: 38, height: 28),
          const Radius.circular(6),
        );
        canvas.drawRRect(mapRect, Paint()..color = const Color(0xFFFEF3C7));
        canvas.drawRRect(mapRect, stroke);
        canvas.drawCircle(
          propCenter + const Offset(12, 12),
          11,
          Paint()..color = const Color(0xFF0D9488),
        );
      case RefreshContextKey.paymentsHistory:
        // Gentle reminder bell + QR badge
        canvas.drawCircle(
          propCenter + const Offset(0, -6),
          14,
          Paint()..color = const Color(0xFFFEF3C7),
        );
        canvas.drawCircle(propCenter + const Offset(0, -6), 14, stroke);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: propCenter + const Offset(16, 12), width: 20, height: 20),
            const Radius.circular(5),
          ),
          Paint()..color = const Color(0xFF0D9488),
        );
      case RefreshContextKey.profileNotifications:
        // Chai/coffee cup + #16A34A checkmark badge
        final cup = RRect.fromRectAndRadius(
          Rect.fromCenter(center: propCenter + const Offset(-4, 6), width: 24, height: 22),
          const Radius.circular(6),
        );
        canvas.drawRRect(cup, Paint()..color = Colors.white);
        canvas.drawRRect(cup, stroke);
        canvas.drawCircle(
          propCenter + const Offset(14, -14),
          12,
          Paint()..color = const Color(0xFF16A34A),
        );
    }
  }

  @override
  bool shouldRepaint(covariant _ContextRefreshCartoonPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.contextKey != contextKey;
}
