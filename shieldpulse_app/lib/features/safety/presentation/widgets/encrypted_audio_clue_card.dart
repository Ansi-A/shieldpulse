import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/crypto/aes_gcm_crypto.dart';
import '../../../../core/hardware/device_hardware_service.dart';
import '../../../../core/storage/secure_storage_service.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../auth/presentation/auth_controller.dart';
import '../../data/safety_repository.dart';
import '../safety_controller.dart';

/// Displays zero-knowledge AES-256-GCM encrypted 10-second black-box audio clues
/// attached to an SOS event, decrypting and verifying the MAC locally on-device
/// before native playback.
class EncryptedAudioClueCard extends ConsumerStatefulWidget {
  const EncryptedAudioClueCard({
    super.key,
    required this.sosEventId,
  });

  final String sosEventId;

  @override
  ConsumerState<EncryptedAudioClueCard> createState() =>
      _EncryptedAudioClueCardState();
}

class _EncryptedAudioClueCardState
    extends ConsumerState<EncryptedAudioClueCard> {
  List<SosAudioClueRecord>? _clues;
  bool _loading = true;
  String? _playingClueId;
  String? _statusMessage;
  bool _isTamperError = false;
  late final DeviceHardwareService _hardwareService;

  @override
  void initState() {
    super.initState();
    _hardwareService = ref.read(deviceHardwareServiceProvider);
    _loadClues();
  }

  @override
  void dispose() {
    _hardwareService.stopAudioPlayback();
    super.dispose();
  }

  Future<void> _loadClues() async {
    try {
      final list = await ref
          .read(safetyRepositoryProvider)
          .fetchAudioClues(widget.sosEventId);
      if (mounted) {
        setState(() {
          _clues = list;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _clues = const [];
          _loading = false;
        });
      }
    }
  }

  Future<void> _togglePlay(SosAudioClueRecord clue) async {
    final hw = ref.read(deviceHardwareServiceProvider);
    if (_playingClueId == clue.id) {
      await hw.stopAudioPlayback();
      if (mounted) {
        setState(() {
          _playingClueId = null;
          _statusMessage = null;
        });
      }
      return;
    }

    setState(() {
      _statusMessage = 'Verifying AES-256-GCM tag & decrypting...';
      _isTamperError = false;
    });

    try {
      final user = ref.read(authControllerProvider).user;
      if (user == null) {
        throw StateError('Not signed in.');
      }
      final keyB64 = await ref.read(secureStorageProvider).readCircleKey(
            user.id,
            clue.circleId,
            keyVersion: clue.keyVersion,
          );
      if (keyB64 == null || keyB64.isEmpty) {
        throw StateError('Circle encryption key (v${clue.keyVersion}) not synced on this device.');
      }

      final crypto = ref.read(aesGcmCryptoProvider);
      final secretKey = crypto.importKeyBase64(keyB64);
      final aad = utf8.encode(
        'quietpane:audio-clue:v1:circle:${clue.circleId}:event:${clue.safetyEventId}',
      );
      final decryptedBytes = await crypto.decryptBytes(
        payload: EncryptedPayload(
          algorithm: clue.algorithm,
          nonceBase64: clue.nonceB64,
          ciphertextBase64: clue.ciphertextB64,
          macBase64: clue.macB64,
        ),
        secretKey: secretKey,
        aad: aad,
      );

      final started = await hw.playAudioBytes(decryptedBytes);
      if (!mounted) return;
      if (started) {
        setState(() {
          _playingClueId = clue.id;
          _statusMessage = 'Playing decrypted audio (${clue.durationSeconds}s) · AES-256-GCM verified';
          _isTamperError = false;
        });
      } else {
        setState(() {
          _playingClueId = null;
          _statusMessage = 'Decrypted cleanly, but audio playback is unavailable on this device.';
          _isTamperError = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      final isMacFailure = e.toString().toLowerCase().contains('mac') ||
          e.toString().toLowerCase().contains('authentication');
      setState(() {
        _playingClueId = null;
        _isTamperError = true;
        _statusMessage = isMacFailure
            ? 'INTEGRITY FAILURE: Ciphertext tampered or wrong key — playback blocked!'
            : 'Unable to decrypt audio clue: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(audioClueRefreshTickProvider, (_, __) {
      _loadClues();
    });
    if (_loading) {
      return const SizedBox.shrink();
    }
    final clues = _clues ?? const [];
    if (clues.isEmpty) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 1),
          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(Icons.graphic_eq_rounded, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Encrypted Black-Box Audio Clue',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              const SpStatusPill(
                label: 'E2EE',
                icon: Icons.lock_outline_rounded,
                tone: SpTone.safe,
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final clue in clues)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: cs.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: cs.outlineVariant),
              ),
              child: Row(
                children: [
                  IconButton.filledTonal(
                    onPressed: () => _togglePlay(clue),
                    icon: Icon(
                      _playingClueId == clue.id
                          ? Icons.stop_rounded
                          : Icons.play_arrow_rounded,
                    ),
                    tooltip: _playingClueId == clue.id ? 'Stop' : 'Decrypt & Play',
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${clue.durationSeconds}s ambient clip · Key v${clue.keyVersion}',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        Text(
                          '${(clue.byteSize / 1024).toStringAsFixed(1)} KB encrypted · Server cannot listen',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (_statusMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                _statusMessage!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: _isTamperError ? cs.error : cs.onSurfaceVariant,
                      fontWeight: _isTamperError ? FontWeight.w600 : null,
                    ),
              ),
            ),
        ],
      ),
    );
  }
}
