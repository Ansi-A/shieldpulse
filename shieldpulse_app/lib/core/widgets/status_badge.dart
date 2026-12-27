import 'package:material_ui/material_ui.dart';

import '../../features/safety/domain/safety_decision_engine.dart';
import '../theme/app_colors.dart';

/// Restrained semantic status pill using ShieldPulse status colors.
/// Always pairs an icon + clear label so status is never color-only (§35).
class SafetyStatusBadge extends StatelessWidget {
  const SafetyStatusBadge({
    super.key,
    required this.status,
    required this.label,
  });

  final SafetyStatus status;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.statusColors;
    final (Color fg, Color bg, IconData icon) = switch (status) {
      SafetyStatus.safe => (
          palette.safe,
          palette.safeContainer,
          Icons.check_circle_outline_rounded,
        ),
      SafetyStatus.attention => (
          palette.attention,
          palette.attentionContainer,
          Icons.error_outline_rounded,
        ),
      SafetyStatus.emergency => (
          palette.emergency,
          palette.emergencyContainer,
          Icons.sos_rounded,
        ),
      SafetyStatus.offline => (
          palette.offline,
          palette.offlineContainer,
          Icons.shield_outlined,
        ),
    };

    return Semantics(
      label: 'Safety status: $label',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: fg.withValues(alpha: 0.22)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: fg),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                maxLines: 2,
                style: TextStyle(
                  color: fg,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.05,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
