import 'dart:convert';

/// Parsed result of a scanned ShieldPulse Circle QR code.
///
/// Supports both:
/// - **Offline-ready direct pairing QR** (`shieldpulse://join?code=...&cid=...&name=...&kv=...&key=...`),
///   which carries the Circle's AES-256-GCM key for instant face-to-face pairing
///   even with zero internet (and queues server registration for reconnect).
/// - **Standard / legacy invite QR or manual code** (`SP-XXXX-XXXX`).
class ParsedInviteQr {
  const ParsedInviteQr({
    required this.inviteCode,
    this.circleId,
    this.circleName,
    this.keyVersion,
    this.circleKeyBase64,
    this.ownerName,
  });

  final String inviteCode;
  final String? circleId;
  final String? circleName;
  final int? keyVersion;
  final String? circleKeyBase64;
  final String? ownerName;

  /// True when the QR carries a valid 32-byte Circle Key for instant offline
  /// in-person pairing (Cellular Locate works immediately with zero internet).
  bool get hasOfflineKeyBundle {
    if (circleId == null ||
        circleId!.isEmpty ||
        circleKeyBase64 == null ||
        circleKeyBase64!.isEmpty) {
      return false;
    }
    try {
      final bytes = base64Url.decode(base64Url.normalize(circleKeyBase64!));
      return bytes.length == 32;
    } catch (_) {
      return false;
    }
  }

  List<int>? decodeCircleKeyBytes() {
    if (!hasOfflineKeyBundle) return null;
    try {
      final bytes = base64Url.decode(base64Url.normalize(circleKeyBase64!));
      return bytes.length == 32 ? bytes : null;
    } catch (_) {
      return null;
    }
  }
}

/// Encodes and parses ShieldPulse Circle invite & offline-pairing QR payloads.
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

  /// Encodes an in-person QR payload that works identically both **online** and
  /// **completely offline** (carries the 32-byte Circle Key in base64url).
  static String encodeOfflinePairingUri({
    required String inviteCode,
    required String circleId,
    required String circleName,
    required int keyVersion,
    required List<int> circleKeyBytes,
    String? ownerName,
  }) {
    final normalized = inviteCode.trim().toUpperCase().replaceAll(' ', '');
    final keyB64Url = base64UrlEncode(circleKeyBytes).replaceAll('=', '');
    return Uri(
      scheme: 'shieldpulse',
      host: 'join',
      queryParameters: {
        'code': normalized,
        'cid': circleId,
        'name': circleName,
        'kv': '$keyVersion',
        'key': keyB64Url,
        if (ownerName != null && ownerName.trim().isNotEmpty)
          'owner': ownerName.trim(),
      },
    ).toString();
  }

  /// Parses either an offline-pairing QR URI, a standard invite URI, or a raw
  /// `SP-XXXX-XXXX` invite code. Returns `null` if invalid.
  static ParsedInviteQr? parsePayload(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final upperRaw = trimmed.toUpperCase().replaceAll(' ', '');
    if (_inviteCodePattern.hasMatch(upperRaw)) {
      return ParsedInviteQr(inviteCode: upperRaw);
    }

    final uri = Uri.tryParse(trimmed);
    if (uri != null &&
        uri.scheme.toLowerCase() == 'shieldpulse' &&
        uri.host.toLowerCase() == 'join') {
      final code = uri.queryParameters['code']?.trim().toUpperCase();
      if (code != null && _inviteCodePattern.hasMatch(code)) {
        final cid = uri.queryParameters['cid']?.trim();
        final name = uri.queryParameters['name']?.trim();
        final kv = int.tryParse(uri.queryParameters['kv'] ?? '');
        final key = uri.queryParameters['key']?.trim();
        final owner = uri.queryParameters['owner']?.trim();
        return ParsedInviteQr(
          inviteCode: code,
          circleId: (cid != null && cid.isNotEmpty) ? cid : null,
          circleName: (name != null && name.isNotEmpty) ? name : null,
          keyVersion: (kv != null && kv >= 1) ? kv : 1,
          circleKeyBase64: (key != null && key.isNotEmpty) ? key : null,
          ownerName: (owner != null && owner.isNotEmpty) ? owner : null,
        );
      }
    }

    return null;
  }

  /// Extracts a normalized invite code from a scanned QR payload, or returns null.
  static String? parseInviteCode(String raw) => parsePayload(raw)?.inviteCode;
}
