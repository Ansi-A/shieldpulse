import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../storage/secure_storage_service.dart';

/// On-device X25519 identity keypair.
///
/// The private seed remains strictly inside Android EncryptedSharedPreferences.
/// Only [publicKeyBase64] is uploaded to the ShieldPulse backend.
class DeviceIdentityKeyPair {
  const DeviceIdentityKeyPair({
    required this.keyPair,
    required this.publicKeyBase64,
    required this.fingerprint,
  });

  final SimpleKeyPair keyPair;
  final String publicKeyBase64;
  final String fingerprint;
}

/// Zero-knowledge end-to-end key exchange for Trusted Safety Circles.
///
/// Protocol:
/// 1. Each device holds a local X25519 identity keypair.
/// 2. Circle owners generate a random 256-bit AES-256-GCM symmetric Circle Key.
/// 3. To share the Circle Key with an approved member (or back up for self),
///    the sender creates an ephemeral X25519 keypair, derives a wrapping key via
///    ECDH(ephemeral_priv, recipient_pub) -> HKDF-SHA256, and encrypts the
///    32-byte Circle Key using AES-256-GCM bound to both public keys via AAD.
/// 4. The backend stores ONLY the resulting JSON ciphertext envelope.
class CircleKeyExchangeService {
  CircleKeyExchangeService({
    required SecureStorageService secureStorage,
    X25519? x25519,
    AesGcm? aesGcm,
    Sha256? sha256,
  })  : _secureStorage = secureStorage,
        _x25519 = x25519 ?? X25519(),
        _aesGcm = aesGcm ?? AesGcm.with256bits(),
        _sha256 = sha256 ?? Sha256();

  static const String envelopeAlgorithm = 'X25519-HKDF-SHA256-AES256-GCM';
  static final List<int> _hkdfInfoV1 = utf8.encode('shieldpulse-circle-key-v1');
  static final List<int> _hkdfInfoV2 = utf8.encode('shieldpulse-circle-key-v2');

  final SecureStorageService _secureStorage;
  final X25519 _x25519;
  final AesGcm _aesGcm;
  final Sha256 _sha256;
  final Map<String, DeviceIdentityKeyPair> _identityCache =
      <String, DeviceIdentityKeyPair>{};
  final Map<String, Future<DeviceIdentityKeyPair>> _inFlightIdentity =
      <String, Future<DeviceIdentityKeyPair>>{};

  /// Evicts cached in-memory identity keypair(s) on logout or account switch.
  void clearCachedIdentity([String? userId]) {
    if (userId != null) {
      _identityCache.remove(userId);
      _inFlightIdentity.remove(userId);
    } else {
      _identityCache.clear();
      _inFlightIdentity.clear();
    }
  }

  /// Loads or lazily generates the local X25519 identity keypair for [userId].
  ///
  /// Caches the resolved identity per [userId] in memory and deduplicates
  /// concurrent lookups. Failed lookups are never cached so callers can retry.
  Future<DeviceIdentityKeyPair> ensureIdentityKeyPair(String userId) {
    final cached = _identityCache[userId];
    if (cached != null) {
      return Future<DeviceIdentityKeyPair>.value(cached);
    }
    final inFlight = _inFlightIdentity[userId];
    if (inFlight != null) {
      return inFlight;
    }

    final future = _loadOrGenerateIdentityKeyPair(userId);
    _inFlightIdentity[userId] = future;
    return future.then((identity) {
      if (identical(_inFlightIdentity[userId], future)) {
        _inFlightIdentity.remove(userId);
        _identityCache[userId] = identity;
      }
      return identity;
    }, onError: (Object error, StackTrace stackTrace) {
      if (identical(_inFlightIdentity[userId], future)) {
        _inFlightIdentity.remove(userId);
      }
      Error.throwWithStackTrace(error, stackTrace);
    });
  }

  Future<DeviceIdentityKeyPair> _loadOrGenerateIdentityKeyPair(
    String userId,
  ) async {
    final storedSeed = await _secureStorage.readIdentityPrivateKey(userId);
    SimpleKeyPair keyPair;
    if (storedSeed != null && storedSeed.isNotEmpty) {
      final seedBytes = base64Decode(storedSeed);
      keyPair = await _x25519.newKeyPairFromSeed(seedBytes);
    } else {
      keyPair = await _x25519.newKeyPair();
      final seedBytes = await keyPair.extractPrivateKeyBytes();
      await _secureStorage.writeIdentityPrivateKey(
        userId,
        base64Encode(seedBytes),
      );
    }

    final publicKey = await keyPair.extractPublicKey();
    final fingerprint = await computeFingerprint(publicKey.bytes);
    return DeviceIdentityKeyPair(
      keyPair: keyPair,
      publicKeyBase64: base64Encode(publicKey.bytes),
      fingerprint: fingerprint,
    );
  }

  /// Generates a fresh 256-bit symmetric AES-256-GCM key for a new circle.
  Future<SecretKey> generateCircleKey() => _aesGcm.newSecretKey();

  List<int> _buildV2Aad({
    required List<int> ephemeralPubBytes,
    required List<int> recipientPubBytes,
    required List<int> senderPubBytes,
    String? circleId,
    int? keyVersion,
  }) {
    final contextSuffix = utf8.encode(
      ':${circleId ?? ''}:v${keyVersion ?? 1}',
    );
    return <int>[
      ...ephemeralPubBytes,
      ...recipientPubBytes,
      ...senderPubBytes,
      ...contextSuffix,
    ];
  }

  /// Encrypts [circleKey] to [recipientPublicKeyBase64] as an opaque JSON envelope.
  ///
  /// SP-004: When [senderIdentity] is supplied (default in production flows),
  /// produces an authenticated `envelope_version: 2` envelope combining
  /// ephemeral ECDH + static-static sender ECDH into HKDF-SHA256 and binding
  /// `(ephemeralPub, recipientPub, senderPub, circleId, keyVersion)` into AAD.
  Future<String> sealCircleKeyForRecipient({
    required SecretKey circleKey,
    required String recipientPublicKeyBase64,
    DeviceIdentityKeyPair? senderIdentity,
    String? circleId,
    int keyVersion = 1,
  }) async {
    final recipientPubBytes = base64Decode(recipientPublicKeyBase64.trim());
    if (recipientPubBytes.length != 32) {
      throw ArgumentError('Recipient X25519 public key must be 32 bytes.');
    }

    final recipientPublicKey = SimplePublicKey(
      recipientPubBytes,
      type: KeyPairType.x25519,
    );

    final ephemeralKeyPair = await _x25519.newKeyPair();
    final ephemeralPublicKey = await ephemeralKeyPair.extractPublicKey();

    final ephemeralShared = await _x25519.sharedSecretKey(
      keyPair: ephemeralKeyPair,
      remotePublicKey: recipientPublicKey,
    );

    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
    final circleKeyBytes = await circleKey.extractBytes();
    final nonce = _aesGcm.newNonce();

    if (senderIdentity != null) {
      final senderPubKey = await senderIdentity.keyPair.extractPublicKey();
      final staticShared = await _x25519.sharedSecretKey(
        keyPair: senderIdentity.keyPair,
        remotePublicKey: recipientPublicKey,
      );
      final combinedIkm = SecretKey(<int>[
        ...(await ephemeralShared.extractBytes()),
        ...(await staticShared.extractBytes()),
      ]);
      final wrappingKey = await hkdf.deriveKey(
        secretKey: combinedIkm,
        nonce: <int>[...ephemeralPublicKey.bytes, ...senderPubKey.bytes],
        info: _hkdfInfoV2,
      );
      final aad = _buildV2Aad(
        ephemeralPubBytes: ephemeralPublicKey.bytes,
        recipientPubBytes: recipientPubBytes,
        senderPubBytes: senderPubKey.bytes,
        circleId: circleId,
        keyVersion: keyVersion,
      );
      final box = await _aesGcm.encrypt(
        circleKeyBytes,
        secretKey: wrappingKey,
        nonce: nonce,
        aad: aad,
      );
      return jsonEncode({
        'envelope_version': 2,
        'algorithm': envelopeAlgorithm,
        'sender_public_key': base64Encode(senderPubKey.bytes),
        if (circleId != null) 'circle_id': circleId,
        'key_version': keyVersion,
        'ephemeral_public_key': base64Encode(ephemeralPublicKey.bytes),
        'nonce': base64Encode(box.nonce),
        'ciphertext': base64Encode(box.cipherText),
        'mac': base64Encode(box.mac.bytes),
      });
    }

    // Legacy v1 unauthenticated ephemeral-only seal (retained for tests/compat).
    final wrappingKey = await hkdf.deriveKey(
      secretKey: ephemeralShared,
      nonce: ephemeralPublicKey.bytes,
      info: _hkdfInfoV1,
    );
    final aad = <int>[...ephemeralPublicKey.bytes, ...recipientPubBytes];
    final box = await _aesGcm.encrypt(
      circleKeyBytes,
      secretKey: wrappingKey,
      nonce: nonce,
      aad: aad,
    );

    return jsonEncode({
      'envelope_version': 1,
      'algorithm': envelopeAlgorithm,
      'ephemeral_public_key': base64Encode(ephemeralPublicKey.bytes),
      'nonce': base64Encode(box.nonce),
      'ciphertext': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    });
  }

  /// Unseals a received JSON envelope using [userId]'s on-device X25519 private key.
  ///
  /// SP-004: Strictly validates byte lengths, verifies [expectedSenderPublicKeyBase64],
  /// [expectedCircleId], and [expectedKeyVersion] on v2 authenticated envelopes,
  /// and supports legacy v1 envelopes unless [requireAuthenticatedSender] is true.
  Future<SecretKey> unsealCircleKey({
    required String envelopeJson,
    required String userId,
    String? expectedSenderPublicKeyBase64,
    String? expectedCircleId,
    int? expectedKeyVersion,
    bool requireAuthenticatedSender = false,
  }) async {
    final decoded = jsonDecode(envelopeJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Encrypted key envelope must be a JSON object.');
    }
    final parsed = decoded;
    if (parsed['algorithm'] != envelopeAlgorithm) {
      throw const FormatException('Unsupported encrypted key envelope algorithm.');
    }

    final envelopeVersion = (parsed['envelope_version'] as num?)?.toInt() ?? 1;
    if (envelopeVersion != 1 && envelopeVersion != 2) {
      throw FormatException('Unsupported key envelope version: $envelopeVersion.');
    }
    if (requireAuthenticatedSender && envelopeVersion < 2) {
      throw const FormatException(
        'Unauthenticated legacy key envelope rejected by policy.',
      );
    }

    final identity = await ensureIdentityKeyPair(userId);
    final myPubKey = await identity.keyPair.extractPublicKey();

    final ephemeralPubBytes =
        base64Decode(parsed['ephemeral_public_key'] as String);
    final nonce = base64Decode(parsed['nonce'] as String);
    final cipherText = base64Decode(parsed['ciphertext'] as String);
    final macBytes = base64Decode(parsed['mac'] as String);

    if (ephemeralPubBytes.length != 32) {
      throw const FormatException('Invalid ephemeral_public_key length (expected 32).');
    }
    if (nonce.length != 12) {
      throw const FormatException('Invalid envelope nonce length (expected 12).');
    }
    if (macBytes.length != 16) {
      throw const FormatException('Invalid envelope MAC length (expected 16).');
    }
    if (cipherText.isEmpty) {
      throw const FormatException('Envelope ciphertext cannot be empty.');
    }

    final ephemeralShared = await _x25519.sharedSecretKey(
      keyPair: identity.keyPair,
      remotePublicKey: SimplePublicKey(
        ephemeralPubBytes,
        type: KeyPairType.x25519,
      ),
    );

    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
    late final SecretKey wrappingKey;
    late final List<int> aad;

    if (envelopeVersion == 2) {
      final senderPubB64 = parsed['sender_public_key'] as String?;
      if (senderPubB64 == null || senderPubB64.trim().isEmpty) {
        throw const FormatException('v2 envelope missing sender_public_key.');
      }
      if (expectedSenderPublicKeyBase64 != null &&
          senderPubB64.trim() != expectedSenderPublicKeyBase64.trim()) {
        throw const FormatException(
          'Key envelope sender public key does not match expected circle owner.',
        );
      }

      final envelopeCircleId = parsed['circle_id'] as String?;
      if (expectedCircleId != null &&
          envelopeCircleId != null &&
          envelopeCircleId != expectedCircleId) {
        throw const FormatException(
          'Key envelope circle_id mismatch — possible cross-circle replay.',
        );
      }

      final envelopeKeyVersion = (parsed['key_version'] as num?)?.toInt() ?? 1;
      if (expectedKeyVersion != null && envelopeKeyVersion != expectedKeyVersion) {
        throw FormatException(
          'Key envelope key_version mismatch (expected v$expectedKeyVersion, got v$envelopeKeyVersion).',
        );
      }

      final senderPubBytes = base64Decode(senderPubB64.trim());
      if (senderPubBytes.length != 32) {
        throw const FormatException('Invalid sender_public_key length (expected 32).');
      }

      final staticShared = await _x25519.sharedSecretKey(
        keyPair: identity.keyPair,
        remotePublicKey: SimplePublicKey(
          senderPubBytes,
          type: KeyPairType.x25519,
        ),
      );
      final combinedIkm = SecretKey(<int>[
        ...(await ephemeralShared.extractBytes()),
        ...(await staticShared.extractBytes()),
      ]);
      wrappingKey = await hkdf.deriveKey(
        secretKey: combinedIkm,
        nonce: <int>[...ephemeralPubBytes, ...senderPubBytes],
        info: _hkdfInfoV2,
      );
      aad = _buildV2Aad(
        ephemeralPubBytes: ephemeralPubBytes,
        recipientPubBytes: myPubKey.bytes,
        senderPubBytes: senderPubBytes,
        circleId: envelopeCircleId,
        keyVersion: envelopeKeyVersion,
      );
    } else {
      wrappingKey = await hkdf.deriveKey(
        secretKey: ephemeralShared,
        nonce: ephemeralPubBytes,
        info: _hkdfInfoV1,
      );
      aad = <int>[...ephemeralPubBytes, ...myPubKey.bytes];
    }

    final clearKeyBytes = await _aesGcm.decrypt(
      SecretBox(
        Uint8List.fromList(cipherText),
        nonce: nonce,
        mac: Mac(macBytes),
      ),
      secretKey: wrappingKey,
      aad: aad,
    );

    if (clearKeyBytes.length != 32) {
      throw const FormatException('Unsealed circle key is not 256 bits.');
    }
    return SecretKey(clearKeyBytes);
  }

  /// Persists the symmetric AES-256-GCM circle key locally in secure storage.
  Future<void> saveCircleKey({
    required String userId,
    required String circleId,
    required SecretKey circleKey,
    int keyVersion = 1,
  }) async {
    final bytes = await circleKey.extractBytes();
    await _secureStorage.writeCircleKey(
      userId,
      circleId,
      base64Encode(bytes),
      keyVersion: keyVersion,
    );
  }

  /// Reads a cached symmetric circle key from local secure storage, if present.
  Future<SecretKey?> loadCircleKey({
    required String userId,
    required String circleId,
    int? keyVersion,
  }) async {
    final encoded = await _secureStorage.readCircleKey(
      userId,
      circleId,
      keyVersion: keyVersion,
    );
    if (encoded == null || encoded.isEmpty) return null;
    final bytes = base64Decode(encoded);
    if (bytes.length != 32) return null;
    return SecretKey(bytes);
  }

  Future<void> deleteCircleKey({
    required String userId,
    required String circleId,
    int maxVersion = 10,
  }) {
    return _secureStorage.deleteCircleKey(
      userId,
      circleId,
      maxVersion: maxVersion,
    );
  }

  /// Computes a short human-verifiable SHA-256 fingerprint (`XXXX-XXXX-XXXX-XXXX`).
  Future<String> computeFingerprint(List<int> bytes) async {
    final hash = await _sha256.hash(bytes);
    final hex = hash.bytes
        .take(8)
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join();
    return '${hex.substring(0, 4)}-${hex.substring(4, 8)}-'
        '${hex.substring(8, 12)}-${hex.substring(12, 16)}';
  }

  Future<String> computePublicKeyFingerprint(String publicKeyBase64) async {
    final bytes = base64Decode(publicKeyBase64.trim());
    return computeFingerprint(bytes);
  }

  Future<String> computeSecretKeyFingerprint(SecretKey secretKey) async {
    final bytes = await secretKey.extractBytes();
    return computeFingerprint(bytes);
  }
}

final circleKeyExchangeProvider = Provider<CircleKeyExchangeService>((ref) {
  return CircleKeyExchangeService(
    secureStorage: ref.read(secureStorageProvider),
  );
});
