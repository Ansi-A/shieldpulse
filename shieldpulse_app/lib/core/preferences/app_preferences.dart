import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../hardware/device_hardware_service.dart';
import '../storage/secure_storage_service.dart';

/// Persisted UI and on-device intelligence preferences (Spec §20–21, §35).
class AppPreferencesState {
  const AppPreferencesState({
    this.themeMode = ThemeMode.dark,
    this.reducedMotion = false,
    this.smartLocationMlEnabled = true,
    this.impactDetectionEnabled = false,
    this.sosAudioEnabled = true,
    this.offlineSmsFallbackEnabled = false,
    this.offlineSmsPingEnabled = false,
    this.offlineSmsNumbers = const [],
    this.offlineSmsSimSlot = 1,
    this.screenPrivacyEnabled = false,
  });

  static const int maxOfflineSmsNumbers = 5;

  final ThemeMode themeMode;
  final bool reducedMotion;

  /// Controls local on-device LightGBM GPS quality scoring & Safe Zone
  /// false-alert filtering. Emergency SOS is strictly unaffected.
  final bool smartLocationMlEnabled;

  /// Opt-in 50 Hz accelerometer/gyroscope Fall & Crash Impact Detector.
  /// Off by default (zero sensor battery drain unless enabled). Never sends SOS
  /// silently — always opens a 15-second cancellable "Are you okay?" check.
  final bool impactDetectionEnabled;

  /// Controls optional 15-second AES-256-GCM ambient audio attachment after SOS.
  final bool sosAudioEnabled;

  /// Optional SIM-based offline GSM SMS fallback when internet is cut during SOS.
  final bool offlineSmsFallbackEnabled;

  /// Opt-in consent toggle allowing trusted Circle members to retrieve this
  /// device's GPS coordinates via authenticated SMS when offline.
  final bool offlineSmsPingEnabled;
  final List<String> offlineSmsNumbers;

  /// Legacy single-number convenience accessor.
  String get offlineSmsNumber =>
      offlineSmsNumbers.isEmpty ? '' : offlineSmsNumbers.first;

  /// Preferred SIM slot for offline GSM SMS (`1` = SIM 2 default, `0` = SIM 1, `-1` = Auto).
  final int offlineSmsSimSlot;

  /// Optional Android `FLAG_SECURE` toggle (blocks screenshots & recents preview).
  /// Off by default so users can take screenshots freely unless enabled.
  final bool screenPrivacyEnabled;

  AppPreferencesState copyWith({
    ThemeMode? themeMode,
    bool? reducedMotion,
    bool? smartLocationMlEnabled,
    bool? impactDetectionEnabled,
    bool? sosAudioEnabled,
    bool? offlineSmsFallbackEnabled,
    bool? offlineSmsPingEnabled,
    List<String>? offlineSmsNumbers,
    int? offlineSmsSimSlot,
    bool? screenPrivacyEnabled,
  }) {
    return AppPreferencesState(
      themeMode: themeMode ?? this.themeMode,
      reducedMotion: reducedMotion ?? this.reducedMotion,
      smartLocationMlEnabled:
          smartLocationMlEnabled ?? this.smartLocationMlEnabled,
      impactDetectionEnabled:
          impactDetectionEnabled ?? this.impactDetectionEnabled,
      sosAudioEnabled: sosAudioEnabled ?? this.sosAudioEnabled,
      offlineSmsFallbackEnabled:
          offlineSmsFallbackEnabled ?? this.offlineSmsFallbackEnabled,
      offlineSmsPingEnabled:
          offlineSmsPingEnabled ?? this.offlineSmsPingEnabled,
      offlineSmsNumbers: offlineSmsNumbers ?? this.offlineSmsNumbers,
      offlineSmsSimSlot: offlineSmsSimSlot ?? this.offlineSmsSimSlot,
      screenPrivacyEnabled: screenPrivacyEnabled ?? this.screenPrivacyEnabled,
    );
  }
}

class AppPreferencesController extends Notifier<AppPreferencesState> {
  @override
  AppPreferencesState build() {
    Future.microtask(_hydrate);
    return const AppPreferencesState();
  }

  Future<void> _hydrate() async {
    try {
      final storage = ref.read(secureStorageProvider);
      final rawTheme = await storage.readThemeMode();
      final reduced = await storage.readReducedMotion();
      final smartMl = await storage.readSmartLocationMlEnabled();
      final impactDetect = await storage.readImpactDetectionEnabled();
      final sosAudio = await storage.readSosAudioEnabled();
      final offlineSms = await storage.readOfflineSmsEnabled();
      final offlineSmsPing = await storage.readOfflineSmsPingEnabled();
      final offlineSmsNums = await storage.readOfflineSmsNumbers();
      final offlineSmsSlot = await storage.readOfflineSmsSimSlot();
      final screenPrivacy = await storage.readScreenPrivacyEnabled();
      final mode = switch (rawTheme) {
        'light' => ThemeMode.light,
        'system' => ThemeMode.system,
        _ => ThemeMode.dark,
      };
      state = AppPreferencesState(
        themeMode: mode,
        reducedMotion: reduced,
        smartLocationMlEnabled: smartMl,
        impactDetectionEnabled: impactDetect,
        sosAudioEnabled: sosAudio,
        offlineSmsFallbackEnabled: offlineSms,
        offlineSmsPingEnabled: offlineSmsPing,
        offlineSmsNumbers: offlineSmsNums,
        offlineSmsSimSlot: offlineSmsSlot,
        screenPrivacyEnabled: screenPrivacy,
      );
      await ref
          .read(deviceHardwareServiceProvider)
          .setScreenPrivacyEnabled(screenPrivacy);
    } catch (_) {
      // Ignore in headless unit/widget test environments without platform channels.
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
    try {
      final serialized = switch (mode) {
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
        ThemeMode.light => 'light',
      };
      await ref.read(secureStorageProvider).writeThemeMode(serialized);
    } catch (_) {}
  }

  Future<void> setReducedMotion(bool enabled) async {
    state = state.copyWith(reducedMotion: enabled);
    try {
      await ref.read(secureStorageProvider).writeReducedMotion(enabled);
    } catch (_) {}
  }

  Future<void> setSmartLocationMlEnabled(bool enabled) async {
    state = state.copyWith(smartLocationMlEnabled: enabled);
    try {
      await ref
          .read(secureStorageProvider)
          .writeSmartLocationMlEnabled(enabled);
    } catch (_) {}
  }

  Future<void> setImpactDetectionEnabled(bool enabled) async {
    state = state.copyWith(impactDetectionEnabled: enabled);
    try {
      await ref
          .read(secureStorageProvider)
          .writeImpactDetectionEnabled(enabled);
    } catch (_) {}
  }

  Future<void> setSosAudioEnabled(bool enabled) async {
    state = state.copyWith(sosAudioEnabled: enabled);
    try {
      await ref.read(secureStorageProvider).writeSosAudioEnabled(enabled);
    } catch (_) {}
  }

  Future<void> setOfflineSmsFallbackEnabled(bool enabled) async {
    // Unified No-Internet Cellular Backup powers BOTH automatic offline SOS
    // dispatch AND two-way on-demand Cellular Locate replies.
    state = state.copyWith(
      offlineSmsFallbackEnabled: enabled,
      offlineSmsPingEnabled: enabled,
    );
    try {
      final storage = ref.read(secureStorageProvider);
      await storage.writeOfflineSmsEnabled(enabled);
      await storage.writeOfflineSmsPingEnabled(enabled);
    } catch (_) {}
  }

  Future<void> setOfflineSmsPingEnabled(bool enabled) async {
    state = state.copyWith(offlineSmsPingEnabled: enabled);
    try {
      await ref.read(secureStorageProvider).writeOfflineSmsPingEnabled(enabled);
    } catch (_) {}
  }

  Future<void> setScreenPrivacyEnabled(bool enabled) async {
    state = state.copyWith(screenPrivacyEnabled: enabled);
    try {
      await ref
          .read(secureStorageProvider)
          .writeScreenPrivacyEnabled(enabled);
      await ref
          .read(deviceHardwareServiceProvider)
          .setScreenPrivacyEnabled(enabled);
    } catch (_) {}
  }

  Future<void> setOfflineSmsNumber(String number) async {
    await addOfflineSmsNumber(number);
  }

  Future<void> addOfflineSmsNumber(String number) async {
    final trimmed = number.trim();
    if (trimmed.isEmpty) return;
    if (state.offlineSmsNumbers.contains(trimmed)) return;
    if (state.offlineSmsNumbers.length >=
        AppPreferencesState.maxOfflineSmsNumbers) {
      return;
    }
    final updated = [...state.offlineSmsNumbers, trimmed];
    state = state.copyWith(offlineSmsNumbers: updated);
    try {
      await ref.read(secureStorageProvider).writeOfflineSmsNumbers(updated);
    } catch (_) {}
  }

  Future<void> removeOfflineSmsNumber(String number) async {
    final updated = state.offlineSmsNumbers
        .where((n) => n != number)
        .toList(growable: false);
    state = state.copyWith(offlineSmsNumbers: updated);
    try {
      await ref.read(secureStorageProvider).writeOfflineSmsNumbers(updated);
    } catch (_) {}
  }

  Future<void> setOfflineSmsSimSlot(int slot) async {
    final normalized = (slot == -1 || slot == 0 || slot == 1) ? slot : 1;
    state = state.copyWith(offlineSmsSimSlot: normalized);
    try {
      await ref.read(secureStorageProvider).writeOfflineSmsSimSlot(normalized);
    } catch (_) {}
  }
}

final appPreferencesProvider =
    NotifierProvider<AppPreferencesController, AppPreferencesState>(
  AppPreferencesController.new,
);
