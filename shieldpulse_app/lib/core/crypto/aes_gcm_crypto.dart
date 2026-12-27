import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Serialized AES-256-GCM encrypted payload for zero-knowledge transport.
///
/// The backend only ever sees this ciphertext envelope — never the symmetric
/// key and never plaintext normal location coordinates.
class EncryptedPayload {
  const EncryptedPayload({
    required this.nonceBase64,
    required this.ciphertextBase64,
    required this.macBase64,
    this.algorithm = 'AES-256-GCM',
  });

  final String nonceBase64;
  final String ciphertextBase64;
  final String macBase64;
  final String algorithm;

  Map<String, dynamic> toJson() => {
        'algorithm': algorithm,
        'nonce': nonceBase64,
        'ciphertext': ciphertextBase64,
        'mac': macBase64,
      };

  factory EncryptedPayload.fromJson(Map<String, dynamic> json) {
    return EncryptedPayload(
      algorithm: (json['algorithm'] as String?) ?? 'AES-256-GCM',
      nonceBase64: json['nonce'] as String,
      ciphertextBase64: json['ciphertext'] as String,
      macBase64: json['mac'] as String,
    );
  }
}

/// Client-side AES-256-GCM encryption utility skeleton for ShieldPulse Core.
///
/// Phase 1 establishes the verified cryptographic primitive layer so Phase 2
/// (Circle key exchange) and Phase 3 (Encrypted GPS location packets) build
/// directly on top of audited AEAD encryption.
class AesGcmCryptoService {
  AesGcmCryptoService({AesGcm? algorithm})
      : _algorithm = algorithm ?? AesGcm.with256bits();

  final AesGcm _algorithm;

  /// Generates a fresh 256-bit random symmetric key on-device.
  Future<SecretKey> generateKey() => _algorithm.newSecretKey();

  /// Exports a [SecretKey] to base64 for storage inside local secure storage.
  Future<String> exportKeyBase64(SecretKey secretKey) async {
    final bytes = await secretKey.extractBytes();
    return base64Encode(bytes);
  }

  /// Imports a 256-bit key from base64 retrieved from local secure storage.
  SecretKey importKeyBase64(String base64Key) {
    final bytes = base64Decode(base64Key);
    if (bytes.length != 32) {
      throw ArgumentError.value(
        bytes.length,
        'base64Key',
        'AES-256-GCM requires a 32-byte (256-bit) key.',
      );
    }
    return SecretKey(bytes);
  }

  /// Encrypts raw binary bytes (e.g., 10s black-box audio evidence) using
  /// AES-256-GCM with a random 96-bit nonce and optional AAD.
  Future<EncryptedPayload> encryptBytes({
    required Uint8List plaintext,
    required SecretKey secretKey,
    List<int> aad = const <int>[],
  }) async {
    final nonce = _algorithm.newNonce();
    final secretBox = await _algorithm.encrypt(
      plaintext,
      secretKey: secretKey,
      nonce: nonce,
      aad: aad,
    );
    return EncryptedPayload(
      nonceBase64: base64Encode(secretBox.nonce),
      ciphertextBase64: base64Encode(secretBox.cipherText),
      macBase64: base64Encode(secretBox.mac.bytes),
    );
  }

  /// Decrypts an [EncryptedPayload] back into raw binary bytes and verifies
  /// the AES-256-GCM authentication tag. Throws on tampering or wrong key.
  Future<Uint8List> decryptBytes({
    required EncryptedPayload payload,
    required SecretKey secretKey,
    List<int> aad = const <int>[],
  }) async {
    if (payload.algorithm != 'AES-256-GCM') {
      throw FormatException(
        'Unsupported AEAD algorithm: ${payload.algorithm}. Expected AES-256-GCM.',
      );
    }

    final nonceBytes = base64Decode(payload.nonceBase64);
    if (nonceBytes.length != 12) {
      throw FormatException(
        'Invalid AES-256-GCM nonce length: ${nonceBytes.length} bytes (expected 12).',
      );
    }

    final macBytes = base64Decode(payload.macBase64);
    if (macBytes.length != 16) {
      throw FormatException(
        'Invalid AES-256-GCM MAC length: ${macBytes.length} bytes (expected 16).',
      );
    }

    final cipherBytes = base64Decode(payload.ciphertextBase64);
    if (cipherBytes.isEmpty) {
      throw const FormatException('Encrypted ciphertext cannot be empty.');
    }

    final secretBox = SecretBox(
      Uint8List.fromList(cipherBytes),
      nonce: nonceBytes,
      mac: Mac(macBytes),
    );
    final clearBytes = await _algorithm.decrypt(
      secretBox,
      secretKey: secretKey,
      aad: aad,
    );
    return Uint8List.fromList(clearBytes);
  }

  /// Encrypts a UTF-8 string using AES-256-GCM with a random 96-bit nonce.
  Future<EncryptedPayload> encryptUtf8({
    required String plaintext,
    required SecretKey secretKey,
    List<int> aad = const <int>[],
  }) async {
    return encryptBytes(
      plaintext: Uint8List.fromList(utf8.encode(plaintext)),
      secretKey: secretKey,
      aad: aad,
    );
  }

  /// Decrypts an [EncryptedPayload] back into a UTF-8 string and verifies MAC.
  ///
  /// SP-004: Strictly validates algorithm, 96-bit (12-byte) nonce, and
  /// 128-bit (16-byte) authentication tag before attempting AEAD decryption.
  Future<String> decryptUtf8({
    required EncryptedPayload payload,
    required SecretKey secretKey,
    List<int> aad = const <int>[],
  }) async {
    final clearBytes = await decryptBytes(
      payload: payload,
      secretKey: secretKey,
      aad: aad,
    );
    return utf8.decode(clearBytes);
  }
}

final aesGcmCryptoProvider = Provider<AesGcmCryptoService>(
  (ref) => AesGcmCryptoService(),
);
