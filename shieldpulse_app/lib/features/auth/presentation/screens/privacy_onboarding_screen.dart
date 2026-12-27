import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/storage/secure_storage_service.dart';
import '../../../../core/widgets/sp_components.dart';
import '../auth_controller.dart';

/// Concise privacy and consent walkthrough shown after profile setup or from You (Spec §9).
class PrivacyOnboardingScreen extends ConsumerWidget {
  const PrivacyOnboardingScreen({super.key});

  Future<void> _complete(
    BuildContext context,
    WidgetRef ref,
    String destination,
  ) async {
    final userId = ref.read(authControllerProvider).user?.id;
    if (userId != null) {
      try {
        await ref.read(secureStorageProvider).writePrivacyOnboardingSeen(userId);
      } catch (_) {}
    }
    if (context.mounted) {
      context.go(destination);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('How ShieldPulse protects you'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            Text(
              'Clear control over what you share',
              style: textTheme.headlineSmall,
            ),
            const SizedBox(height: 6),
            Text(
              'You stay in charge of your location, encryption keys, and who can see your safety updates.',
              style: textTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            const SpSurfaceCard(
              padding: EdgeInsets.all(16),
              child: Column(
                children: [
                  _ConsentItem(
                    icon: Icons.my_location_outlined,
                    title: 'Location sharing is opt-in',
                    body:
                        'GPS starts off. You choose when to share live location with a specific circle, and real coordinates are never fabricated.',
                  ),
                  Divider(height: 24),
                  _ConsentItem(
                    icon: Icons.enhanced_encryption_outlined,
                    title: 'End-to-end encrypted by default',
                    body:
                        'Live locations, drawn safe zones, and zone/journey alerts are encrypted on your phone with AES-256-GCM before leaving your device.',
                  ),
                  Divider(height: 24),
                  _ConsentItem(
                    icon: Icons.groups_outlined,
                    title: 'Only approved circle members',
                    body:
                        'Joining a circle requires explicit owner approval. Removing a member rotates the circle encryption key.',
                  ),
                  Divider(height: 24),
                  _ConsentItem(
                    icon: Icons.cloud_off_outlined,
                    title: 'Honest offline behavior',
                    body:
                        'If your connection drops, check-ins and SOS alerts queue safely on-device — and optional Dual-SIM GSM SMS keeps you reachable with zero internet.',
                  ),
                  Divider(height: 24),
                  _ConsentItem(
                    icon: Icons.pause_circle_outline_rounded,
                    title: 'Stop sharing anytime',
                    body:
                        'Toggle off location sharing from Home or Settings at any time to immediately erase your live ciphertext from the server.',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const SpBanner(
              icon: Icons.verified_user_outlined,
              title: 'Permissions are requested only when needed',
              subtitle:
                  'Location, camera (for QR scanning), microphone, SMS, and notification permissions can be adjusted anytime in Settings or Android Settings.',
              tone: SpTone.neutral,
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () => _complete(context, ref, '/dashboard'),
              child: const Text('Continue to Home'),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () => _complete(context, ref, '/circles'),
              child: const Text('Create or join a circle'),
            ),
            const SizedBox(height: 8),
            Text(
              'You can revisit this guide anytime from Settings.',
              style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _ConsentItem extends StatelessWidget {
  const _ConsentItem({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 19, color: scheme.onSurface),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 3),
              Text(body, style: Theme.of(context).textTheme.bodyMedium),
            ],
          ),
        ),
      ],
    );
  }
}
