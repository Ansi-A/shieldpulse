import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/widgets/server_url_dialog.dart';
import '../../../../core/widgets/sp_components.dart';

/// Quietpane obsidian-glass entry screen.
class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final serverUrl = ref.watch(apiBaseUrlProvider);

    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight:
                    (constraints.maxHeight - 32).clamp(0.0, double.infinity),
              ),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton.icon(
                          onPressed: () => showServerUrlDialog(context, ref),
                          icon: const Icon(Icons.dns_outlined, size: 17),
                          label: const Text('Server'),
                        ),
                      ],
                    ),
                    const Spacer(),
                    const Center(
                      child: ShieldPulseLogo(
                        size: 120,
                        showWordmark: true,
                        showTagline: true,
                      ),
                    ),
                    const SizedBox(height: 22),
                    Text(
                      'The people who matter,\nalways within reach.',
                      textAlign: TextAlign.center,
                      style: textTheme.headlineMedium?.copyWith(
                        letterSpacing: -0.6,
                        height: 1.18,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Calm, private safety built on trust — never surveillance. One scan connects your circle, and protection holds even when the internet drops.',
                      textAlign: TextAlign.center,
                      style: textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 24),
                    const SpSurfaceCard(
                      padding: EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: Column(
                        children: [
                          _PrivacyPoint(
                            icon: Icons.lock_outline_rounded,
                            text:
                                'Private by design — only the people you choose can see you.',
                          ),
                          SizedBox(height: 10),
                          _PrivacyPoint(
                            icon: Icons.qr_code_2_rounded,
                            text:
                                'One QR scan connects your circle in seconds.',
                          ),
                          SizedBox(height: 10),
                          _PrivacyPoint(
                            icon: Icons.cell_tower_rounded,
                            text:
                                'Stays with you offline via Cellular Backup & pocket SOS.',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 28),
                    const Spacer(),
                    FilledButton(
                      onPressed: () => context.push('/register'),
                      child: const Text('Create account'),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton(
                      onPressed: () => context.push('/login'),
                      child: const Text('Sign in'),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      serverUrl,
                      style: textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PrivacyPoint extends StatelessWidget {
  const _PrivacyPoint({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: scheme.onSurface),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurface,
                ),
          ),
        ),
      ],
    );
  }
}
