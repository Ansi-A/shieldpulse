/// Runtime configuration for ShieldPulse Core.
///
/// Configure the backend URL at build/run time for local LAN testing:
/// ```bash
/// flutter run --dart-define=API_BASE_URL=http://192.168.1.42:8000
/// ```
///
/// Defaults to `http://10.0.2.2:8000` (Android emulator host loopback).
/// Users can also override this URL at runtime from the Server URL dialog
/// stored in local secure storage (useful for physical Android phones on Wi-Fi).
abstract final class AppConfig {
  static const String defaultApiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8000',
  );

  static const String apiV1Path = '/api/v1';

  static const Duration connectTimeout = Duration(seconds: 12);
  static const Duration receiveTimeout = Duration(seconds: 15);

  /// Normalizes a user-supplied server URL (trims whitespace & trailing slash).
  static String normalizeBaseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return defaultApiBaseUrl;
    }
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  /// Validates that [raw] is a syntactically valid http(s) origin URL.
  static bool isValidHttpUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null) return false;
    final hasScheme = uri.scheme == 'http' || uri.scheme == 'https';
    return hasScheme && uri.host.isNotEmpty;
  }
}
