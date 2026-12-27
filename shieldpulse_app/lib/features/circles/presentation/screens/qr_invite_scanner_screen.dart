import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../../core/hardware/device_hardware_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../domain/invite_qr_codec.dart';

/// Live camera QR code scanner for joining a Trusted Safety Circle.
class QrInviteScannerScreen extends ConsumerStatefulWidget {
  const QrInviteScannerScreen({super.key});

  @override
  ConsumerState<QrInviteScannerScreen> createState() =>
      _QrInviteScannerScreenState();
}

class _QrInviteScannerScreenState extends ConsumerState<QrInviteScannerScreen>
    with WidgetsBindingObserver {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
  );
  bool _hasPopped = false;
  bool _torchEnabled = false;
  bool _requestingPermission = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ensureCameraPermission();
    });
  }

  Future<void> _ensureCameraPermission() async {
    if (_requestingPermission || !mounted) return;
    _requestingPermission = true;
    try {
      final hw = ref.read(deviceHardwareServiceProvider);
      final perms = await hw.checkRuntimePermissions();
      if (!perms.camera) {
        final granted = await hw.requestCameraPermission();
        if (granted && mounted && !_hasPopped) {
          await _controller.start();
        }
      }
    } catch (_) {
    } finally {
      _requestingPermission = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_hasPopped) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _controller.stop();
    } else if (state == AppLifecycleState.resumed) {
      _controller.start();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_hasPopped) return;
    for (final barcode in capture.barcodes) {
      final rawValue = barcode.rawValue;
      if (rawValue == null) continue;
      final inviteCode = InviteQrCodec.parseInviteCode(rawValue);
      if (inviteCode != null) {
        _hasPopped = true;
        Navigator.of(context).pop(inviteCode);
        return;
      }
    }
  }

  Future<void> _toggleTorch() async {
    await _controller.toggleTorch();
    if (!mounted) return;
    setState(() => _torchEnabled = !_torchEnabled);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.navyDeep,
      appBar: AppBar(
        title: const Text('Scan Circle QR Code'),
        actions: [
          IconButton(
            onPressed: _toggleTorch,
            icon: Icon(
              _torchEnabled ? Icons.flash_on_rounded : Icons.flash_off_rounded,
            ),
            tooltip: 'Toggle flashlight',
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error, child) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.videocam_off_outlined,
                            size: 40,
                            color: AppColors.statusAttention,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Camera Unavailable',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Allow Camera permission in Android settings or go back to type the SP-XXXX-XXXX invite code manually.',
                            style: Theme.of(context).textTheme.bodyMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _ensureCameraPermission,
                            icon: const Icon(Icons.camera_alt_outlined, size: 18),
                            label: const Text('Allow Camera Permission'),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('Enter Code Manually'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          // Responsive viewfinder overlay (adapts to portrait & landscape)
          IgnorePointer(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final side = math.min(
                  250.0,
                  math.min(constraints.maxWidth, constraints.maxHeight) * 0.52,
                );
                return Center(
                  child: Container(
                    width: side,
                    height: side,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: AppColors.primaryBlueLight,
                        width: 3,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 16,
            child: SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: AppColors.navyDeep.withValues(alpha: 0.88),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.navyBorder),
                ),
                child: const Text(
                  'Point your camera at a ShieldPulse Circle QR code to automatically fill and submit your join request.',
                  style: TextStyle(
                    color: AppColors.white,
                    fontSize: 13.5,
                    height: 1.4,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
