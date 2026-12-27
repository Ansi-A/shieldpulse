import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/server_url_dialog.dart';
import '../../../../core/widgets/sp_components.dart';
import '../../../maps/presentation/encrypted_map_controller.dart';
import '../../../safety/data/safety_repository.dart';
import '../../../safety/presentation/safety_controller.dart';
import '../auth_controller.dart';

/// User Profile setup & management screen backed by `PUT /api/v1/users/me`.
///
/// Used both during initial onboarding (`isOnboarding: true`) and as the
/// Profile tab inside the bottom navigation shell (`isOnboarding: false`).
class ProfileSetupScreen extends ConsumerStatefulWidget {
  const ProfileSetupScreen({
    super.key,
    this.isOnboarding = true,
  });

  final bool isOnboarding;

  @override
  ConsumerState<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends ConsumerState<ProfileSetupScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;
  late final TextEditingController _emergencyNoteController;
  String? _syncedUserKey;

  @override
  void initState() {
    super.initState();
    final user = ref.read(authControllerProvider).user;
    _nameController = TextEditingController(text: user?.fullName ?? '');
    _phoneController = TextEditingController(text: user?.phoneNumber ?? '');
    _emergencyNoteController =
        TextEditingController(text: user?.emergencyNote ?? '');
    _syncedUserKey = _userSyncKey(user);
  }

  String _userSyncKey(dynamic user) {
    if (user == null) return '';
    return '${user.id}|${user.fullName}|${user.phoneNumber ?? ''}|${user.emergencyNote ?? ''}';
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _emergencyNoteController.dispose();
    super.dispose();
  }

  Future<void> _saveProfile() async {
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) return;

    final ok = await ref.read(authControllerProvider.notifier).updateProfile(
          fullName: _nameController.text,
          phoneNumber: _phoneController.text,
          emergencyNote: _emergencyNoteController.text,
        );

    if (!mounted) return;
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Safety profile saved.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      if (widget.isOnboarding) {
        context.go('/privacy-onboarding');
      }
    }
  }

  /// SP-007: Guard logout if an unsent offline SOS or active SOS exists so
  /// emergency events are never silently discarded; stop live GPS first.
  Future<void> _signOut() async {
    final safetyState = ref.read(safetyControllerProvider);
    final pendingSos =
        await ref.read(safetyRepositoryProvider).getPendingOfflineSosState();

    if (!mounted) return;
    if (pendingSos.hasPendingSos || safetyState.isSosActive) {
      final isUnsent = pendingSos.hasPendingSos || safetyState.isSosQueuedLocally;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          title: Text(
            isUnsent ? 'Unsent Emergency SOS Pending' : 'Active Emergency SOS',
          ),
          content: Text(
            isUnsent
                ? 'You have an unsent Emergency SOS waiting in the offline queue. Signing out now will discard it before it reaches your circles. Are you sure you want to sign out?'
                : 'Your Emergency SOS is still active in your circles. Signing out will stop live GPS and notifications on this device. Are you sure you want to sign out?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Stay Signed In'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.statusEmergency,
                minimumSize: const Size(120, 42),
              ),
              child: Text(isUnsent ? 'Discard & Sign Out' : 'Sign Out'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    // Stop active live GPS sharing cleanly while the outgoing token is still valid.
    final mapState = ref.read(encryptedMapControllerProvider);
    if (mapState.isSharingLive) {
      await ref.read(encryptedMapControllerProvider.notifier).stopLiveSharing();
    }

    await ref.read(authControllerProvider.notifier).logout();
    if (mounted) {
      context.go('/login');
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authControllerProvider);
    final user = authState.user;
    final serverUrl = ref.watch(apiBaseUrlProvider);

    final nextKey = _userSyncKey(user);
    if (nextKey != _syncedUserKey) {
      _syncedUserKey = nextKey;
      _nameController.text = user?.fullName ?? '';
      _phoneController.text = user?.phoneNumber ?? '';
      _emergencyNoteController.text = user?.emergencyNote ?? '';
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.isOnboarding ? 'Profile setup' : 'Profile & emergency info',
        ),
        actions: [
          if (widget.isOnboarding)
            TextButton(
              onPressed: authState.isSubmitting
                  ? null
                  : () => context.go('/privacy-onboarding'),
              child: const Text('Skip'),
            ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Account header card (Monochrome light-first)
              SpSurfaceCard(
                child: Row(
                  children: [
                    SpAvatar(
                      name: user?.fullName ?? 'ShieldPulse Member',
                      radius: 26,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            user?.fullName ?? 'ShieldPulse Member',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            user?.email ?? '',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              const SpBanner(
                icon: Icons.visibility_outlined,
                title: 'Who can see this information',
                subtitle:
                    'Your name and optional phone appear to approved members of your circles. Your emergency ICE note is attached when you trigger SOS.',
                tone: SpTone.neutral,
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Emergency Profile Details',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'This information helps trusted circle members identify and assist you during an emergency.',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 18),
                        if (authState.errorMessage != null) ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: context.statusColors.emergencyContainer,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: context.statusColors.emergency
                                    .withValues(alpha: 0.35),
                              ),
                            ),
                            child: Text(
                              authState.errorMessage!,
                              style: TextStyle(
                                color: context.statusColors.emergency,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                        TextFormField(
                          controller: _nameController,
                          textCapitalization: TextCapitalization.words,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Full Name',
                            prefixIcon: Icon(Icons.person_outline_rounded),
                          ),
                          validator: (value) {
                            if ((value?.trim().length ?? 0) < 2) {
                              return 'Full name must be at least 2 characters.';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: _phoneController,
                          keyboardType: TextInputType.phone,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Phone Number',
                            hintText: '+1 555 019 2834',
                            prefixIcon: Icon(Icons.phone_outlined),
                          ),
                          validator: (value) {
                            final trimmed = value?.trim() ?? '';
                            if (trimmed.isNotEmpty && trimmed.length < 7) {
                              return 'Enter a valid phone number or leave blank.';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: _emergencyNoteController,
                          maxLines: 3,
                          maxLength: 500,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: const InputDecoration(
                            labelText: 'Emergency / Medical Note',
                            hintText:
                                'Allergies, blood type, ICE instructions (optional)',
                            alignLabelWithHint: true,
                            prefixIcon: Padding(
                              padding: EdgeInsets.only(bottom: 42),
                              child: Icon(Icons.medical_information_outlined),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed:
                              authState.isSubmitting ? null : _saveProfile,
                          icon: authState.isSubmitting
                              ? const ShieldPulseLoader(
                                  size: 18,
                                  showBackground: false,
                                )
                              : const Icon(Icons.check_circle_outline_rounded),
                          label: Text(
                            widget.isOnboarding
                                ? 'Save & Continue to Dashboard'
                                : 'Save Profile Changes',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (!widget.isOnboarding) ...[
                const SizedBox(height: 20),
                Card(
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.dns_outlined),
                        title: const Text('Backend Server URL'),
                        subtitle: Text(serverUrl),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => showServerUrlDialog(context, ref),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(
                          Icons.logout_rounded,
                          color: AppColors.statusEmergency,
                        ),
                        title: const Text(
                          'Sign Out',
                          style: TextStyle(
                            color: AppColors.statusEmergency,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: const Text(
                          'Removes local JWT token and cached profile',
                        ),
                        onTap: _signOut,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
