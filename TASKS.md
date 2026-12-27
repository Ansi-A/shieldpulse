# DROP v1 — Task Tracker

Ultra-lightweight, zero-analytics, offline Android file-sharing app (Kotlin + Jetpack Compose + MVVM, `minSdk 26`).

## Checklist (Phases 01–10)

- [~] 01. Multi-module Gradle setup & SDK/dependency hygiene check
- [ ] 02. Create `TASKS.md` & repo layout
- [ ] 03. AndroidManifest & SDK-gated permissions (Wi-Fi Aware/Direct/LAN)
- [ ] 04. `:core-protocol` wire framing, chunk hashes & resume codec + unit tests
- [ ] 05. `:core-transport` TCP + TLS 1.3 socket implementation + SAS pairing helper
- [ ] 06. `:discovery-local` discovery + QR/LAN bootstrap + capability fallbacks
- [ ] 07. SAF streaming engine (bounded buffers, no default compression, resume)
- [ ] 08. Minimal Compose UI & MVVM screens (Home, Discovery, Files, Confirm, Progress, Done)
- [ ] 09. Build-type-gated benchmark harness (discovery, connect, 100MB/1GB/10GB, MB/s)
- [ ] 10. Disconnect/tamper resume verification & APK size/RAM sanity check

## Verification Gates

- [ ] Gate A (Hygiene): Zero analytics, zero telemetry, zero ads, zero Google Play Services dependencies; `minSdk 26`; minimal dependency graph verified via Gradle configuration/dependency report.
- [ ] Gate B (Protocol Purity): `:core-protocol` compiles as pure Kotlin/JVM with zero Android dependencies and passes all framing, SHA-256 chunk verification, and resume codec unit tests.
- [ ] Gate C (Security & Transport): TLS 1.3 socket transport and explicit receiver approval + short SAS pairing helper verified via automated tests.
- [ ] Gate D (Discovery & Fallbacks): Wi-Fi Aware feature-check -> Wi-Fi Direct fallback -> LAN/QR bootstrap paths compile and pass unit tests.
- [ ] Gate E (Streaming & Resilience): SAF `ParcelFileDescriptor` streaming with bounded reusable buffers (256 KiB default, configurable, no default compression) passes disconnect and tamper-detection resume tests.
- [ ] Gate F (Build, Size & RAM): Debug/Release builds succeed, benchmark harness is gated out of release builds, and release APK size + runtime memory sanity checks are recorded.
