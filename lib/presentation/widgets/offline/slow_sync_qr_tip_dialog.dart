import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../data/services/sync_service.dart';

/// Smart-timed cartoon prompt shown when cloud sync takes > 4s on trip open
/// (or > 3s / times out during pull-to-refresh), offering instant offline QR sync.
class SlowSyncQrTipDialog extends StatefulWidget {
  final SyncService? syncService;
  final VoidCallback onScanQrNow;

  const SlowSyncQrTipDialog({
    super.key,
    this.syncService,
    required this.onScanQrNow,
  });

  static Future<void> show(
    BuildContext context, {
    SyncService? syncService,
    required VoidCallback onScanQrNow,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => SlowSyncQrTipDialog(
        syncService: syncService,
        onScanQrNow: onScanQrNow,
      ),
    );
  }

  @override
  State<SlowSyncQrTipDialog> createState() => _SlowSyncQrTipDialogState();
}

class _SlowSyncQrTipDialogState extends State<SlowSyncQrTipDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  StreamSubscription<SyncStatus>? _statusSub;
  Timer? _autoDismissTimer;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..forward();

    final syncSvc = widget.syncService;
    if (syncSvc != null) {
      _statusSub = syncSvc.statusStream.listen((status) {
        if (!mounted) return;
        if (status == SyncStatus.synced && !_completed) {
          setState(() => _completed = true);
          _autoDismissTimer?.cancel();
          _autoDismissTimer = Timer(const Duration(milliseconds: 650), () {
            if (mounted) {
              Navigator.of(context).maybePop();
            }
          });
        }
      });
    }
  }

  @override
  void dispose() {
    _autoDismissTimer?.cancel();
    _statusSub?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pct = widget.syncService?.syncProgressPercent ?? 62;
    return Dialog(
      key: const Key('slow_sync_qr_tip_dialog'),
      backgroundColor: const Color(0xFFFFFFFF),
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                key: const Key('slow_sync_live_pill'),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: _completed
                      ? const Color(0xFF16A34A).withValues(alpha: 0.12)
                      : const Color(0xFF0D9488).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _completed
                          ? Icons.check_circle_rounded
                          : Icons.sync_rounded,
                      size: 15,
                      color: _completed
                          ? const Color(0xFF16A34A)
                          : const Color(0xFF0D9488),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _completed
                          ? 'Cloud Sync Complete • 100% ✓'
                          : 'Cloud sync in progress • $pct%',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: _completed
                            ? const Color(0xFF16A34A)
                            : const Color(0xFF0D9488),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 136,
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) => CustomPaint(
                  key: const Key('slow_sync_qr_cartoon_paint'),
                  painter: SlowSyncQrCartoonPainter(
                    progress: _controller.value,
                  ),
                  size: const Size(double.infinity, 136),
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Cloud taking a moment? Sync instantly via QR!',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              "You don't have to wait for the server. If your trip mate is nearby, just scan each other's QR code to sync all expenses & settlements in seconds.",
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                color: Color(0xFF475569),
                height: 1.4,
              ),
            ),
            const SizedBox(height: 18),
            ElevatedButton.icon(
              key: const Key('slow_sync_scan_qr_now_btn'),
              onPressed: () {
                Navigator.of(context).pop();
                widget.onScanQrNow();
              },
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
              label: const Text("Scan Friend's QR Now"),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0D9488),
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
            const SizedBox(height: 8),
            ElevatedButton(
              key: const Key('slow_sync_wait_cloud_btn'),
              onPressed: () => Navigator.of(context).pop(),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFF1F5F9),
                foregroundColor: const Color(0xFF0F172A),
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(100),
                ),
              ),
              child: const Text(
                'Wait for Cloud Sync',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Vector cartoon illustration: friendly Kith traveler holding a glowing
/// #0D9488 QR phone screen next to a slowly loading cloud hourglass.
class SlowSyncQrCartoonPainter extends CustomPainter {
  final double progress;

  SlowSyncQrCartoonPainter({this.progress = 1.0});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final lift = math.sin(progress * math.pi) * 3.0;

    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, cy + 8), width: 216, height: 108),
      Paint()..color = const Color(0xFFF8FAFC),
    );

    final stroke = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round;

    // Left: Friendly traveler holding glowing #0D9488 QR phone screen
    final tPos = Offset(cx - 40, cy + 4 - lift * 0.4);
    canvas.drawCircle(
      tPos + const Offset(0, -22),
      15,
      Paint()..color = const Color(0xFFFDE68A),
    );
    canvas.drawCircle(tPos + const Offset(0, -22), 15, stroke);
    final body = RRect.fromRectAndRadius(
      Rect.fromCenter(center: tPos + const Offset(0, 12), width: 32, height: 34),
      const Radius.circular(13),
    );
    canvas.drawRRect(body, Paint()..color = const Color(0xFF0D9488));
    canvas.drawRRect(body, stroke);
    canvas.drawArc(
      Rect.fromCenter(center: tPos + const Offset(0, -19), width: 10, height: 6),
      0.1,
      math.pi - 0.2,
      false,
      stroke,
    );

    // Glowing QR phone card next to traveler
    final phoneCenter = Offset(cx + 2, cy - 2 - lift);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: phoneCenter, width: 36, height: 48),
        const Radius.circular(9),
      ),
      Paint()..color = const Color(0xFF0D9488).withValues(alpha: 0.16),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: phoneCenter, width: 28, height: 40),
        const Radius.circular(7),
      ),
      Paint()..color = const Color(0xFF0D9488),
    );
    canvas.drawRect(
      Rect.fromCenter(center: phoneCenter, width: 14, height: 14),
      Paint()..color = Colors.white,
    );

    // Right: Slow cloud with hourglass
    final cloudCenter = Offset(cx + 56, cy + 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: cloudCenter, width: 56, height: 34),
        const Radius.circular(17),
      ),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: cloudCenter, width: 56, height: 34),
        const Radius.circular(17),
      ),
      stroke,
    );
    // Hourglass inside cloud
    final hgTop = Path()
      ..moveTo(cloudCenter.dx - 7, cloudCenter.dy - 8)
      ..lineTo(cloudCenter.dx + 7, cloudCenter.dy - 8)
      ..lineTo(cloudCenter.dx, cloudCenter.dy)
      ..close();
    final hgBot = Path()
      ..moveTo(cloudCenter.dx, cloudCenter.dy)
      ..lineTo(cloudCenter.dx - 7, cloudCenter.dy + 8)
      ..lineTo(cloudCenter.dx + 7, cloudCenter.dy + 8)
      ..close();
    canvas.drawPath(hgTop, Paint()..color = const Color(0xFFD97706));
    canvas.drawPath(hgBot, Paint()..color = const Color(0xFFD97706));
  }

  @override
  bool shouldRepaint(covariant SlowSyncQrCartoonPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
