import 'dart:math';

import 'package:flutter/material.dart';

import 'theme.dart';

/// Uppercase label above a group of cards.
class SectionLabel extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const SectionLabel(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, AppSpace.xl, 4, AppSpace.s),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text.toUpperCase(),
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
                color: AppColors.textMuted,
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Small rounded status chip, e.g. "GPS ON".
class StatusPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  const StatusPill({super.key, required this.label, required this.icon, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Text(label,
              style: TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w700, color: color, letterSpacing: 0.3)),
        ],
      ),
    );
  }
}

/// Rounded icon in a tinted square, used to lead list rows.
class IconBadge extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  const IconBadge(this.icon, {super.key, this.color = AppColors.accent, this.size = 40});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Icon(icon, color: color, size: size * 0.55),
    );
  }
}

/// A labelled number, e.g. "TRIP 42.1 km".
class StatTile extends StatelessWidget {
  final String label;
  final String value;
  final String? unit;
  final IconData icon;
  const StatTile({super.key, required this.label, required this.value, this.unit, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: AppColors.textMuted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(label.toUpperCase(),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1,
                          color: AppColors.textMuted)),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.m),
            Text.rich(
              TextSpan(children: [
                TextSpan(
                  text: value,
                  style: const TextStyle(
                      fontSize: 26, fontWeight: FontWeight.w800, fontFeatures: tabular),
                ),
                if (unit != null)
                  TextSpan(
                    text: ' $unit',
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textMuted),
                  ),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

/// Two-column grid whose rows size to their content, so tiles never clip
/// at large system font sizes.
class TwoColumn extends StatelessWidget {
  final List<Widget> children;
  const TwoColumn({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += 2) {
      if (i > 0) rows.add(const SizedBox(height: AppSpace.m));
      rows.add(IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: children[i]),
            const SizedBox(width: AppSpace.m),
            Expanded(child: i + 1 < children.length ? children[i + 1] : const SizedBox()),
          ],
        ),
      ));
    }
    return Column(children: rows);
  }
}

/// A card row with a leading badge, title, subtitle and optional trailing.
class InfoRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  const InfoRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.color = AppColors.accent,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.l, vertical: 14),
        child: Row(
          children: [
            IconBadge(icon, color: color),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          ],
        ),
      ),
    );
  }
}

/// A card containing rows separated by inset dividers.
class GroupCard extends StatelessWidget {
  final List<Widget> children;
  const GroupCard({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(const Divider(indent: 70));
      rows.add(children[i]);
    }
    return Card(clipBehavior: Clip.antiAlias, child: Column(children: rows));
  }
}

/// Speedometer arc with a needle-free fill, a max-speed tick and big numerals.
class SpeedGauge extends StatelessWidget {
  final double speed;
  final double maxSpeed;
  final double scaleMax;
  final String caption;
  const SpeedGauge({
    super.key,
    required this.speed,
    required this.maxSpeed,
    this.scaleMax = 180,
    required this.caption,
  });

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1.35,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: speed.clamp(0, scaleMax).toDouble()),
        duration: const Duration(milliseconds: 600),
        curve: Curves.easeOutCubic,
        builder: (context, v, _) => CustomPaint(
          painter: _GaugePainter(value: v, max: maxSpeed, scaleMax: scaleMax),
          child: Align(
            alignment: const Alignment(0, 0.15),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  v.round().toString(),
                  style: const TextStyle(
                    fontSize: 88,
                    height: 1,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -3,
                    fontFeatures: tabular,
                  ),
                ),
                const Text('km/h',
                    style: TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textMuted)),
                const SizedBox(height: 4),
                Text(caption, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  final double value;
  final double max;
  final double scaleMax;
  _GaugePainter({required this.value, required this.max, required this.scaleMax});

  static const _start = 150 * pi / 180;
  static const _sweep = 240 * pi / 180;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height * 0.58);
    final r = min(size.width / 2, size.height * 0.58) - 14;
    final rect = Rect.fromCircle(center: c, radius: r);

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14
      ..strokeCap = StrokeCap.round
      ..color = AppColors.surfaceHigh;
    canvas.drawArc(rect, _start, _sweep, false, track);

    final frac = (value / scaleMax).clamp(0.0, 1.0);
    if (frac > 0) {
      final fill = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 14
        ..strokeCap = StrokeCap.round
        // Sweep angles can't pass 2π, so rotate a 0…sweep gradient instead.
        ..shader = const SweepGradient(
          startAngle: 0,
          endAngle: _sweep,
          colors: [Color(0xFFFFB84D), AppColors.accent, Color(0xFFFF3B30)],
          transform: GradientRotation(_start),
        ).createShader(rect);
      canvas.drawArc(rect, _start, _sweep * frac, false, fill);
    }

    // Ticks every 20 km/h.
    final tick = Paint()
      ..color = AppColors.textMuted.withValues(alpha: 0.6)
      ..strokeWidth = 2;
    for (var k = 0; k <= scaleMax; k += 20) {
      final a = _start + _sweep * (k / scaleMax);
      final p1 = c + Offset(cos(a), sin(a)) * (r - 20);
      final p2 = c + Offset(cos(a), sin(a)) * (r - 28);
      canvas.drawLine(p1, p2, tick);
    }

    // Max-speed marker.
    if (max > 0) {
      final a = _start + _sweep * (max / scaleMax).clamp(0.0, 1.0);
      final p = c + Offset(cos(a), sin(a)) * r;
      canvas.drawCircle(p, 5, Paint()..color = AppColors.text);
    }
  }

  @override
  bool shouldRepaint(_GaugePainter old) =>
      old.value != value || old.max != max || old.scaleMax != scaleMax;
}

/// Horizontal progress bar used for service intervals.
class UsageBar extends StatelessWidget {
  final double fraction;
  final Color color;
  const UsageBar({super.key, required this.fraction, required this.color});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(100),
      child: LinearProgressIndicator(
        value: fraction.clamp(0.0, 1.0),
        minHeight: 8,
        backgroundColor: AppColors.surfaceHigh,
        valueColor: AlwaysStoppedAnimation(color),
      ),
    );
  }
}
