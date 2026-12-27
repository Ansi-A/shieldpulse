import 'package:material_ui/material_ui.dart';

/// Monochrome, light-first, Google-inspired color tokens for ShieldPulse.
///
/// Palette:
/// - Predominantly monochrome (#FFFFFF, #F5F5F5, #E5E5E5, #171717, #111111)
/// - Restrained semantic colors reserved strictly for meaningful safety states:
///   Confirmed Safe (green), Attention (amber), Emergency (restrained red),
///   Offline/Unavailable (neutral grey).
abstract final class AppColors {
  // Primary Monochrome Palette (Light-first)
  static const Color white = Color(0xFFFFFFFF);
  static const Color nearBlack = Color(0xFF111111);
  static const Color textPrimaryLight = Color(0xFF171717);
  static const Color textSecondaryLight = Color(0xFF666666);
  static const Color textMutedLight = Color(0xFF888888);
  static const Color surfaceLight = Color(0xFFF5F5F5);
  static const Color surfaceSubtle = Color(0xFFFAFAFA);
  static const Color borderLight = Color(0xFFE5E5E5);

  // Quietpane Obsidian Glass Dark Palette (Signature Default)
  static const Color darkBackground = Color(0xFF09090B);
  static const Color darkSurface = Color(0xFF111114);
  static const Color darkElevated = Color(0xFF1A1A1F);
  static const Color darkBorder = Color(0xFF27272A);
  static const Color textPrimaryDark = Color(0xFFF4F4F5);
  static const Color textSecondaryDark = Color(0xFFA1A1AA);
  static const Color textMutedDark = Color(0xFF71717A);

  // Backwards-compatible aliases mapped cleanly onto the monochrome tokens
  // so every screen stays visually unified without breaking legacy references.
  static const Color navyDeep = nearBlack;
  static const Color navySurface = darkSurface;
  static const Color navyElevated = darkElevated;
  static const Color navyBorder = darkBorder;
  static const Color offWhite = surfaceLight;
  static const Color slateBorder = borderLight;
  static const Color primaryBlue = nearBlack;
  static const Color primaryBlueLight = Color(0xFF404040);
  static const Color primaryBlueSoft = Color(0xFFEDEDED);

  // Restrained Semantic Safety Status Colors
  static const Color statusSafe = Color(0xFF15803D);
  static const Color statusSafeContainer = Color(0xFFECFDF3);

  static const Color statusAttention = Color(0xFFB45309);
  static const Color statusAttentionContainer = Color(0xFFFEF7E6);

  static const Color statusEmergency = Color(0xFFB91C1C);
  static const Color statusEmergencyContainer = Color(0xFFFEF2F2);

  static const Color statusOffline = Color(0xFF525252);
  static const Color statusOfflineContainer = Color(0xFFF3F4F6);
}

/// ThemeExtension exposing semantic ShieldPulse status colors to widgets.
@immutable
class ShieldPulseStatusColors extends ThemeExtension<ShieldPulseStatusColors> {
  const ShieldPulseStatusColors({
    required this.safe,
    required this.safeContainer,
    required this.attention,
    required this.attentionContainer,
    required this.emergency,
    required this.emergencyContainer,
    required this.offline,
    required this.offlineContainer,
  });

  final Color safe;
  final Color safeContainer;
  final Color attention;
  final Color attentionContainer;
  final Color emergency;
  final Color emergencyContainer;
  final Color offline;
  final Color offlineContainer;

  static const ShieldPulseStatusColors light = ShieldPulseStatusColors(
    safe: AppColors.statusSafe,
    safeContainer: AppColors.statusSafeContainer,
    attention: AppColors.statusAttention,
    attentionContainer: AppColors.statusAttentionContainer,
    emergency: AppColors.statusEmergency,
    emergencyContainer: AppColors.statusEmergencyContainer,
    offline: AppColors.statusOffline,
    offlineContainer: AppColors.statusOfflineContainer,
  );

  static const ShieldPulseStatusColors dark = ShieldPulseStatusColors(
    safe: Color(0xFF34D399),
    safeContainer: Color(0xFF0A241B),
    attention: Color(0xFFFBBF24),
    attentionContainer: Color(0xFF261D0A),
    emergency: Color(0xFFFF453A),
    emergencyContainer: Color(0xFF2B0E11),
    offline: Color(0xFF9AA1B0),
    offlineContainer: Color(0xFF171A22),
  );

  @override
  ShieldPulseStatusColors copyWith({
    Color? safe,
    Color? safeContainer,
    Color? attention,
    Color? attentionContainer,
    Color? emergency,
    Color? emergencyContainer,
    Color? offline,
    Color? offlineContainer,
  }) {
    return ShieldPulseStatusColors(
      safe: safe ?? this.safe,
      safeContainer: safeContainer ?? this.safeContainer,
      attention: attention ?? this.attention,
      attentionContainer: attentionContainer ?? this.attentionContainer,
      emergency: emergency ?? this.emergency,
      emergencyContainer: emergencyContainer ?? this.emergencyContainer,
      offline: offline ?? this.offline,
      offlineContainer: offlineContainer ?? this.offlineContainer,
    );
  }

  @override
  ShieldPulseStatusColors lerp(
    covariant ThemeExtension<ShieldPulseStatusColors>? other,
    double t,
  ) {
    if (other is! ShieldPulseStatusColors) {
      return this;
    }
    return ShieldPulseStatusColors(
      safe: Color.lerp(safe, other.safe, t) ?? safe,
      safeContainer:
          Color.lerp(safeContainer, other.safeContainer, t) ?? safeContainer,
      attention: Color.lerp(attention, other.attention, t) ?? attention,
      attentionContainer:
          Color.lerp(attentionContainer, other.attentionContainer, t) ??
              attentionContainer,
      emergency: Color.lerp(emergency, other.emergency, t) ?? emergency,
      emergencyContainer:
          Color.lerp(emergencyContainer, other.emergencyContainer, t) ??
              emergencyContainer,
      offline: Color.lerp(offline, other.offline, t) ?? offline,
      offlineContainer:
          Color.lerp(offlineContainer, other.offlineContainer, t) ??
              offlineContainer,
    );
  }
}

extension ShieldPulseThemeContext on BuildContext {
  ShieldPulseStatusColors get statusColors =>
      Theme.of(this).extension<ShieldPulseStatusColors>() ??
      ShieldPulseStatusColors.light;
}
