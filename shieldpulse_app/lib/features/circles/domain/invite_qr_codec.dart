/// Encodes and parses ShieldPulse Circle invite QR payloads.
///
/// Format: `shieldpulse://join?code=SP-XXXX-XXXX`
/// Also accepts raw `SP-XXXX-XXXX` strings for convenience.
abstract final class InviteQrCodec {
  static final RegExp _inviteCodePattern = RegExp(r'^SP-[A-Z0-9]{4}-[A-Z0-9]{4}$');

  static String encodeInviteUri(String inviteCode) {
    final normalized = inviteCode.trim().toUpperCase().replaceAll(' ', '');
    return Uri(
      scheme: 'shieldpulse',
      host: 'join',
      queryParameters: {'code': normalized},
    ).toString();
  }

  /// Extracts a normalized invite code from a scanned QR payload, or returns null.
  static String? parseInviteCode(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final upperRaw = trimmed.toUpperCase().replaceAll(' ', '');
    if (_inviteCodePattern.hasMatch(upperRaw)) {
      return upperRaw;
    }

    final uri = Uri.tryParse(trimmed);
    if (uri != null &&
        uri.scheme.toLowerCase() == 'shieldpulse' &&
        uri.host.toLowerCase() == 'join') {
      final code = uri.queryParameters['code']?.trim().toUpperCase();
      if (code != null && _inviteCodePattern.hasMatch(code)) {
        return code;
      }
    }

    return null;
  }
}
