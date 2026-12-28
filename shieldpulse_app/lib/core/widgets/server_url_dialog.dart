import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../config/app_config.dart';
import '../network/api_client.dart';

/// Opens a working dialog so testers on a physical Android phone can point the
/// app at a local LAN FastAPI server (e.g. `http://192.168.1.42:8000`).
Future<void> showServerUrlDialog(BuildContext context, WidgetRef ref) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _ServerUrlDialog(),
  );
}

class _ServerUrlDialog extends ConsumerStatefulWidget {
  const _ServerUrlDialog();

  @override
  ConsumerState<_ServerUrlDialog> createState() => _ServerUrlDialogState();
}

class _ServerUrlDialogState extends ConsumerState<_ServerUrlDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: ref.read(apiBaseUrlProvider));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Backend Server URL'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Enter your ShieldPulse server address '
                '(e.g. http://192.168.1.10:8000 or your HTTPS tunnel URL).',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _controller,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'API Base URL',
                  hintText: 'http://192.168.1.10:8000',
                  prefixIcon: Icon(Icons.dns_outlined),
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Server URL is required.';
                  }
                  if (!AppConfig.isValidHttpUrl(value)) {
                    return 'Must start with http:// or https://';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await ref.read(apiBaseUrlProvider.notifier).resetToDefault();
            if (context.mounted) {
              Navigator.of(context).pop();
            }
          },
          child: const Text('Reset Default'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () async {
            if (!_formKey.currentState!.validate()) return;
            await ref
                .read(apiBaseUrlProvider.notifier)
                .setBaseUrl(_controller.text);
            if (context.mounted) {
              Navigator.of(context).pop();
            }
          },
          style: FilledButton.styleFrom(
            minimumSize: const Size(88, 42),
          ),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
