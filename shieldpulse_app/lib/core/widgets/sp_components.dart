import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
export 'shieldpulse_logo.dart';

/// Meaningful, subtle haptic feedback helpers for tactile safety interactions.
abstract final class SpHaptics {
  static void selection() {
    HapticFeedback.selectionClick();
  }

  static void light() {
    HapticFeedback.lightImpact();
  }

  static void confirm() {
    HapticFeedback.mediumImpact();
  }

  static void heavy() {
    HapticFeedback.heavyImpact();
  }
}

/// Semantic tone for pills and banners (monochrome default, semantic only when meaningful).
enum SpTone {
  neutral,
  safe,
  attention,
  emergency,
  offline,
}

(Color fg, Color bg, Color border) _resolveToneColors(
  BuildContext context,
  SpTone tone,
) {
  final scheme = Theme.of(context).colorScheme;
  final status = context.statusColors;
  return switch (tone) {
    SpTone.neutral => (
        scheme.onSurface,
        scheme.surfaceContainer,
        scheme.outline,
      ),
    SpTone.safe => (
        status.safe,
        status.safeContainer,
        status.safe.withValues(alpha: 0.22),
      ),
    SpTone.attention => (
        status.attention,
        status.attentionContainer,
        status.attention.withValues(alpha: 0.25),
      ),
    SpTone.emergency => (
        status.emergency,
        status.emergencyContainer,
        status.emergency.withValues(alpha: 0.28),
      ),
    SpTone.offline => (
        status.offline,
        status.offlineContainer,
        status.offline.withValues(alpha: 0.20),
      ),
  };
}

/// Monochrome member avatar with initials and optional subtle status dot.
class SpAvatar extends StatelessWidget {
  const SpAvatar({
    super.key,
    required this.name,
    this.radius = 20,
    this.statusTone,
  });

  final String name;
  final double radius;
  final SpTone? statusTone;

  String get _initials {
    final parts =
        name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dotColor = statusTone == null
        ? null
        : _resolveToneColors(context, statusTone!).$1;

    return Semantics(
      label: name,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          CircleAvatar(
            radius: radius,
            backgroundColor: scheme.surfaceContainerHigh,
            foregroundColor: scheme.onSurface,
            child: Text(
              _initials,
              style: TextStyle(
                fontSize: radius * 0.72,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.2,
              ),
            ),
          ),
          if (dotColor != null)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                width: radius * 0.62,
                height: radius * 0.62,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                  border: Border.all(color: scheme.surface, width: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Crystalline Quietpane glass surface container (obsidian sheen in dark mode,
/// crisp bordered card in light mode).
class SpSurfaceCard extends StatelessWidget {
  const SpSurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.backgroundColor,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? backgroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(20);
    final effectiveBorder = borderColor ??
        (isDark ? Colors.white.withValues(alpha: 0.09) : scheme.outline);

    // Always wrap in Material so nested ListTiles / InkWells paint crisp ink splashes.
    return Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: isDark && backgroundColor == null
            ? const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF1B1B1F), Color(0xFF121215)],
              )
            : null,
        color: isDark && backgroundColor == null
            ? null
            : (backgroundColor ?? scheme.surface),
        border: Border.all(color: effectiveBorder, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: onTap == null
            ? Padding(padding: padding, child: child)
            : InkWell(
                onTap: onTap,
                borderRadius: radius,
                child: Padding(padding: padding, child: child),
              ),
      ),
    );
  }
}

/// Bespoke vector-drawn Quietpane crystal-hex "Q" emblem (zero raster images).
class QuietpaneBrandMark extends StatelessWidget {
  const QuietpaneBrandMark({
    super.key,
    this.size = 112,
    this.showSubtitle = false,
    this.showOrbitalRings = false,
  });

  final double size;
  final bool showSubtitle;
  final bool showOrbitalRings;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            painter: _QuietpaneCrystalLogoPainter(
              isDark: isDark,
              showOrbitalRings: showOrbitalRings,
            ),
          ),
        ),
        if (showSubtitle) ...[
          const SizedBox(height: 14),
          Text(
            'Quietpane',
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  letterSpacing: -0.6,
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 4),
          Text(
            'ZERO-KNOWLEDGE SAFETY',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  letterSpacing: 2.6,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ],
    );
  }
}

class _QuietpaneCrystalLogoPainter extends CustomPainter {
  const _QuietpaneCrystalLogoPainter({
    required this.isDark,
    required this.showOrbitalRings,
  });

  final bool isDark;
  final bool showOrbitalRings;

  Offset _hexPoint(Offset center, double radius, int index) {
    final angle = (-90.0 + index * 60.0) * math.pi / 180.0;
    return Offset(
      center.dx + radius * math.cos(angle),
      center.dy + radius * math.sin(angle),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final center = Offset(size.width / 2, size.height / 2);
    final outerR = s * (showOrbitalRings ? 0.36 : 0.45);
    final midR = outerR * 0.80;
    final innerR = outerR * 0.60;
    final latticeR = innerR * 0.60;

    final fg = isDark ? Colors.white : const Color(0xFF111111);
    final bg = isDark ? const Color(0xFF050507) : Colors.white;

    // 1. Subtle obsidian ambient halo + orbital radar rings & crosshair hairlines
    if (showOrbitalRings) {
      final haloPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            fg.withValues(alpha: isDark ? 0.14 : 0.08),
            fg.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: s * 0.49));
      canvas.drawCircle(center, s * 0.49, haloPaint);

      final ringPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (s * 0.0045).clamp(0.6, 1.2)
        ..color = fg.withValues(alpha: 0.13);
      canvas.drawCircle(center, s * 0.43, ringPaint);
      canvas.drawCircle(
        center,
        s * 0.49,
        ringPaint..color = fg.withValues(alpha: 0.06),
      );
      // Precision crosshair axes
      final axisPaint = Paint()
        ..color = fg.withValues(alpha: 0.07)
        ..strokeWidth = (s * 0.004).clamp(0.5, 1.0);
      canvas.drawLine(
        Offset(center.dx - s * 0.5, center.dy),
        Offset(center.dx + s * 0.5, center.dy),
        axisPaint,
      );
      canvas.drawLine(
        Offset(center.dx, center.dy - s * 0.5),
        Offset(center.dx, center.dy + s * 0.5),
        axisPaint,
      );
    }

    final outerPts = List.generate(6, (i) => _hexPoint(center, outerR, i));
    final midPts = List.generate(6, (i) => _hexPoint(center, midR, i));
    final innerPts = List.generate(6, (i) => _hexPoint(center, innerR, i));
    final latticePts = List.generate(6, (i) => _hexPoint(center, latticeR, i));

    // 2. Photorealistic 3D multi-faceted cut-crystal hex ring (outer + inner bevels)
    // Light source from top-left (-45°): top-left facets catch brilliant specular light,
    // bottom-right facets fall into smoked obsidian glass.
    final facetPalette = isDark
        ? const [
            (Color(0xD9FFFFFF), Color(0x4594A3B8)), // 0: Top-Right
            (Color(0x88CBD5E1), Color(0x28334155)), // 1: Right
            (Color(0x5594A3B8), Color(0x201E293B)), // 2: Bottom-Right
            (Color(0x66CBD5E1), Color(0x26334155)), // 3: Bottom-Left
            (Color(0xB8E2E8F0), Color(0x3864748B)), // 4: Left
            (Color(0xF2FFFFFF), Color(0x55CBD5E1)), // 5: Top-Left (brightest)
          ]
        : const [
            (Color(0xCC262626), Color(0x45525252)),
            (Color(0x99333333), Color(0x33666666)),
            (Color(0x77404040), Color(0x22737373)),
            (Color(0x88333333), Color(0x33666666)),
            (Color(0xBB262626), Color(0x45525252)),
            (Color(0xE6111111), Color(0x66404040)),
          ];

    for (int i = 0; i < 6; i++) {
      final next = (i + 1) % 6;
      final (cStart, cEnd) = facetPalette[i];

      // Outer bevel trapezoid (outer -> mid)
      final outerBevel = Path()
        ..moveTo(outerPts[i].dx, outerPts[i].dy)
        ..lineTo(outerPts[next].dx, outerPts[next].dy)
        ..lineTo(midPts[next].dx, midPts[next].dy)
        ..lineTo(midPts[i].dx, midPts[i].dy)
        ..close();

      canvas.drawPath(
        outerBevel,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [cStart, cEnd],
          ).createShader(outerBevel.getBounds()),
      );

      // Inner refractive bevel (mid -> inner) with inverted sheen for glass depth
      final innerBevel = Path()
        ..moveTo(midPts[i].dx, midPts[i].dy)
        ..lineTo(midPts[next].dx, midPts[next].dy)
        ..lineTo(innerPts[next].dx, innerPts[next].dy)
        ..lineTo(innerPts[i].dx, innerPts[i].dy)
        ..close();

      canvas.drawPath(
        innerBevel,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.bottomRight,
            end: Alignment.topLeft,
            colors: [
              cStart.withValues(alpha: cStart.a * 0.55),
              cEnd.withValues(alpha: cEnd.a * 0.45),
            ],
          ).createShader(innerBevel.getBounds()),
      );

      // Internal diagonal crystal refraction line across each facet
      canvas.drawLine(
        outerPts[i],
        innerPts[next],
        Paint()
          ..color = fg.withValues(alpha: 0.24)
          ..strokeWidth = (s * 0.007).clamp(0.5, 1.3),
      );
      canvas.drawLine(
        outerPts[i],
        innerPts[i],
        Paint()
          ..color = fg.withValues(alpha: 0.45)
          ..strokeWidth = (s * 0.009).clamp(0.6, 1.6),
      );
    }

    // Specular outer rim stroke
    final outerHex = Path()..moveTo(outerPts[0].dx, outerPts[0].dy);
    for (int i = 1; i < 6; i++) {
      outerHex.lineTo(outerPts[i].dx, outerPts[i].dy);
    }
    outerHex.close();
    canvas.drawPath(
      outerHex,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (s * 0.014).clamp(0.9, 2.4)
        ..strokeJoin = StrokeJoin.round
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            fg.withValues(alpha: 0.95),
            fg.withValues(alpha: 0.38),
            fg.withValues(alpha: 0.72),
          ],
        ).createShader(outerHex.getBounds()),
    );

    // 3. Inner obsidian vault chamber with radial depth
    final innerHex = Path()..moveTo(innerPts[0].dx, innerPts[0].dy);
    for (int i = 1; i < 6; i++) {
      innerHex.lineTo(innerPts[i].dx, innerPts[i].dy);
    }
    innerHex.close();
    canvas.drawPath(
      innerHex,
      Paint()
        ..shader = RadialGradient(
          colors: [
            isDark ? const Color(0xFF151924) : const Color(0xFFF3F4F6),
            bg,
          ],
        ).createShader(Rect.fromCircle(center: center, radius: innerR)),
    );
    canvas.drawPath(
      innerHex,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (s * 0.012).clamp(0.8, 2.0)
        ..color = fg.withValues(alpha: 0.65),
    );

    // 4. Inner zero-knowledge cryptographic lattice + glowing central energy core
    final meshPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (s * 0.007).clamp(0.5, 1.4)
      ..color = fg.withValues(alpha: 0.42);
    for (int i = 0; i < 6; i++) {
      final next = (i + 1) % 6;
      final opposite = (i + 2) % 6;
      canvas.drawLine(latticePts[i], latticePts[next], meshPaint);
      canvas.drawLine(center, latticePts[i], meshPaint);
      canvas.drawLine(
        latticePts[i],
        latticePts[opposite],
        meshPaint..color = fg.withValues(alpha: 0.16),
      );
      meshPaint.color = fg.withValues(alpha: 0.42);
    }

    for (final pt in latticePts) {
      canvas.drawCircle(
        pt,
        (s * 0.026).clamp(1.5, 4.6),
        Paint()..color = fg.withValues(alpha: 0.22),
      );
      canvas.drawCircle(
        pt,
        (s * 0.015).clamp(1.1, 2.8),
        Paint()..color = fg.withValues(alpha: 0.95),
      );
    }

    // Soft multi-layered glowing central core
    canvas.drawCircle(
      center,
      (s * 0.11).clamp(4.5, 18.0),
      Paint()
        ..shader = RadialGradient(
          colors: [
            fg.withValues(alpha: 0.45),
            fg.withValues(alpha: 0.10),
            fg.withValues(alpha: 0.0),
          ],
        ).createShader(
          Rect.fromCircle(center: center, radius: (s * 0.11).clamp(4.5, 18.0)),
        ),
    );
    canvas.drawCircle(
      center,
      (s * 0.044).clamp(2.2, 8.0),
      Paint()..color = fg,
    );

    // 5. Sculpted 3D crystalline "Q" glass prism tail
    final tailStart = Offset(center.dx + outerR * 0.14, center.dy + outerR * 0.22);
    final tailEnd = Offset(center.dx + outerR * 0.96, center.dy + outerR * 0.95);
    final dir = tailEnd - tailStart;
    final len = dir.distance;
    final perp = Offset(-dir.dy / len, dir.dx / len) * (outerR * 0.19);

    final tailPath = Path()
      ..moveTo(tailStart.dx + perp.dx, tailStart.dy + perp.dy)
      ..lineTo(tailEnd.dx + perp.dx * 0.88, tailEnd.dy + perp.dy * 0.88)
      ..lineTo(tailEnd.dx - perp.dx * 0.88, tailEnd.dy - perp.dy * 0.88)
      ..lineTo(tailStart.dx - perp.dx, tailStart.dy - perp.dy)
      ..close();

    // Soft shadow beneath crystal Q tail
    canvas.save();
    canvas.translate(s * 0.012, s * 0.018);
    canvas.drawPath(
      tailPath,
      Paint()..color = Colors.black.withValues(alpha: isDark ? 0.65 : 0.22),
    );
    canvas.restore();

    // Base dark glass fill + metallic specular gradient + internal ridge facet
    canvas.drawPath(
      tailPath,
      Paint()..color = bg.withValues(alpha: 0.90),
    );
    canvas.drawPath(
      tailPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [
            fg.withValues(alpha: 0.72),
            fg.withValues(alpha: 0.18),
            fg.withValues(alpha: 0.42),
          ],
        ).createShader(tailPath.getBounds()),
    );
    // Crisp specular center ridge along the prism
    canvas.drawLine(
      tailStart,
      tailEnd,
      Paint()
        ..color = fg.withValues(alpha: 0.55)
        ..strokeWidth = (s * 0.008).clamp(0.6, 1.5),
    );
    canvas.drawPath(
      tailPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (s * 0.016).clamp(1.0, 2.5)
        ..strokeJoin = StrokeJoin.round
        ..color = fg.withValues(alpha: 0.94),
    );
  }

  @override
  bool shouldRepaint(covariant _QuietpaneCrystalLogoPainter oldDelegate) =>
      oldDelegate.isDark != isDark ||
      oldDelegate.showOrbitalRings != showOrbitalRings;
}

/// Consistent section header with optional trailing action.
class SpSectionHeader extends StatelessWidget {
  const SpSectionHeader({
    super.key,
    required this.title,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        if (actionLabel != null && onAction != null)
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(48, 36),
            ),
            child: Text(actionLabel!),
          ),
      ],
    );
  }
}

/// Non-color-only compact status indicator (icon + label).
class SpStatusPill extends StatelessWidget {
  const SpStatusPill({
    super.key,
    required this.label,
    required this.icon,
    this.tone = SpTone.neutral,
  });

  final String label;
  final IconData icon;
  final SpTone tone;

  @override
  Widget build(BuildContext context) {
    final (fg, bg, border) = _resolveToneColors(context, tone);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              maxLines: 2,
              style: TextStyle(
                color: fg,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Actionable banner for Offline, Permission Denied, Error, or Info states.
class SpBanner extends StatelessWidget {
  const SpBanner({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.tone = SpTone.neutral,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final SpTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final (fg, bg, border) = _resolveToneColors(context, tone);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(icon, color: fg, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: fg,
                    fontWeight: FontWeight.w600,
                    fontSize: 13.5,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ],
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                foregroundColor: fg,
                minimumSize: const Size(48, 36),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

/// Structured empty state answering: what belongs here, why it's empty, and next action (§33).
class SpEmptyState extends StatelessWidget {
  const SpEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String description;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SpSurfaceCard(
      backgroundColor: scheme.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 22, color: scheme.onSurface),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            description,
            style: Theme.of(context).textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

/// Clean bottom-sheet header with grab handle and title.
class SpSheetHeader extends StatelessWidget {
  const SpSheetHeader({
    super.key,
    required this.title,
    this.subtitle,
  });

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: Container(
            width: 36,
            height: 4,
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: scheme.outline,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
        Text(title, style: Theme.of(context).textTheme.headlineSmall),
        if (subtitle != null && subtitle!.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(subtitle!, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ],
    );
  }
}

/// Visual 5-stage Emergency SOS delivery progress stepper (honest delivery reporting).
class SpSosDeliveryStepper extends StatelessWidget {
  const SpSosDeliveryStepper({
    super.key,
    required this.activeStepIndex,
    required this.isQueuedOffline,
  });

  /// 0=Queued, 1=Server, 2=Delivered, 3=Acknowledged, 4=Resolved
  final int activeStepIndex;
  final bool isQueuedOffline;

  static const _labels = [
    'Queued',
    'Server',
    'Delivered',
    'Acked',
    'Resolved',
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final status = context.statusColors;
    final activeColor = isQueuedOffline ? status.attention : status.emergency;

    return Row(
      children: [
        for (int i = 0; i < _labels.length; i++) ...[
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: i <= activeStepIndex
                        ? activeColor
                        : scheme.outline.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  _labels[i],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight:
                        i == activeStepIndex ? FontWeight.w700 : FontWeight.w500,
                    color: i <= activeStepIndex
                        ? scheme.onSurface
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (i < _labels.length - 1) const SizedBox(width: 4),
        ],
      ],
    );
  }
}

/// Reduced-motion-aware animated transition for state and status switches.
class SpAnimatedState extends StatelessWidget {
  const SpAnimatedState({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: child,
    );
  }
}

/// Calm monochrome loading skeleton block (respects reduced motion, zero battery drain).
class SpSkeletonBox extends StatelessWidget {
  const SpSkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = 8,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final box = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
    if (MediaQuery.disableAnimationsOf(context)) return box;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.45, end: 1.0),
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeOut,
      builder: (context, opacity, child) => Opacity(
        opacity: opacity,
        child: child,
      ),
      child: box,
    );
  }
}

/// Monochrome skeleton card replacing generic circular spinners during initial loads.
class SpSkeletonCard extends StatelessWidget {
  const SpSkeletonCard({
    super.key,
    this.lines = 2,
    this.showAvatar = true,
  });

  final int lines;
  final bool showAvatar;

  @override
  Widget build(BuildContext context) {
    return SpSurfaceCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showAvatar) ...[
            const SpSkeletonBox(width: 40, height: 40, radius: 999),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SpSkeletonBox(width: 140, height: 14, radius: 6),
                for (int i = 0; i < lines; i++) ...[
                  const SizedBox(height: 8),
                  SpSkeletonBox(
                    width: i == lines - 1 ? 190 : double.infinity,
                    height: 11,
                    radius: 6,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Vertical group of calm monochrome skeleton cards.
class SpSkeletonList extends StatelessWidget {
  const SpSkeletonList({
    super.key,
    this.count = 3,
  });

  final int count;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (int i = 0; i < count; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          const SpSkeletonCard(),
        ],
      ],
    );
  }
}

/// Formats a UTC timestamp into crisp human-readable relative time.
String formatRelativeTime(DateTime timestamp) {
  final diff = DateTime.now().toUtc().difference(timestamp.toUtc());
  if (diff.inSeconds < 45) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  final local = timestamp.toLocal();
  return '${local.day}/${local.month}/${local.year}';
}
