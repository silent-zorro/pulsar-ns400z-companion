import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../ui/theme.dart';

/// Live lean angle with this ride's maximum each side. Refreshes on its
/// own ten times a second, independent of the GPS-driven rebuilds.
class LeanCard extends StatefulWidget {
  final BikeAppState app;
  const LeanCard({super.key, required this.app});

  @override
  State<LeanCard> createState() => _LeanCardState();
}

class _LeanCardState extends State<LeanCard> {
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (mounted && widget.app.lean.running) setState(() {});
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.app.lean;
    final live = m.lean;
    final t = Theme.of(context).textTheme;
    Widget side(String label, double v) => Column(
          children: [
            Text(label, style: t.bodySmall),
            Text('${v.round()}°',
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, fontFeatures: tabular)),
          ],
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.l),
        child: Column(
          children: [
            Row(
              children: [
                const Icon(Icons.screen_rotation_alt, size: 16, color: AppColors.textMuted),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text('LEAN ANGLE',
                      style: TextStyle(
                          fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1, color: AppColors.textMuted)),
                ),
                if (!m.running) Text('starts with GPS', style: t.bodySmall),
              ],
            ),
            const SizedBox(height: AppSpace.m),
            Row(
              children: [
                side('MAX L', m.maxLeft),
                Expanded(
                  child: SizedBox(
                    height: 90,
                    child: CustomPaint(
                      painter: _LeanPainter(live),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 30),
                          child: Text(
                            live.abs() < 1 ? '0°' : '${live.abs().round()}° ${live < 0 ? 'L' : 'R'}',
                            style: const TextStyle(
                                fontSize: 26, fontWeight: FontWeight.w800, fontFeatures: tabular),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                side('MAX R', m.maxRight),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A half-dial with a bike-like line tilted to the current lean.
class _LeanPainter extends CustomPainter {
  final double lean;
  _LeanPainter(this.lean);

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height - 4);
    final r = min(size.width / 2, size.height) - 6;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round
      ..color = AppColors.surfaceHigh;
    final rect = Rect.fromCircle(center: c, radius: r);
    // ±60° around straight up.
    canvas.drawArc(rect, -pi / 2 - pi / 3, 2 * pi / 3, false, track);
    final a = lean.clamp(-60.0, 60.0) * pi / 180;
    final fill = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round
      ..color = lean.abs() > 45 ? AppColors.bad : AppColors.accent;
    if (a.abs() > 0.01) canvas.drawArc(rect, -pi / 2, a, false, fill);
    final tip = c + Offset(sin(a), -cos(a)) * (r - 12);
    canvas.drawLine(
        c,
        tip,
        Paint()
          ..color = AppColors.text
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(_LeanPainter old) => old.lean != lean;
}
