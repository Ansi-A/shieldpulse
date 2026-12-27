<div align="center">

<img src="shieldpulse_app/assets/brand/shieldpulse_logo.svg" width="88" alt="ShieldPulse Logo" />

# ShieldPulse

**Zero-Knowledge, Offline-Resilient Personal Safety & Trusted Circle Platform**

[![Flutter](https://img.shields.io/badge/Flutter-Android%20(arm64%2029MB)-02569B?style=flat-square&logo=flutter&logoColor=white)](https://flutter.dev)
[![Kotlin](https://img.shields.io/badge/Android%20Native-Kotlin-7F52FF?style=flat-square&logo=kotlin&logoColor=white)](https://kotlinlang.org)
[![FastAPI](https://img.shields.io/badge/Backend-FastAPI%20%2B%20WebSockets-009688?style=flat-square&logo=fastapi&logoColor=white)](https://fastapi.tiangolo.com)
[![Crypto](https://img.shields.io/badge/Crypto-X25519%20%2B%20AES--256--GCM-111111?style=flat-square)](#zero-knowledge-cryptography--blind-relay-protocol)
[![Tests](https://img.shields.io/badge/Automated%20Tests-149%20Passing-2E7D32?style=flat-square)](#testing--verification)
[![Local First](https://img.shields.io/badge/Deployment-100%25%20Local%20LAN%20%2F%20Zero%20Cloud-455A64?style=flat-square)](#local-development-quick-start)

[Architecture](#system-architecture) • [Zero-Knowledge Crypto](#zero-knowledge-cryptography--blind-relay-protocol) • [Covert Hardware SOS](#covert-hardware-sos--offline-failover-flow) • [Offline SMS GPS Ping](#zero-internet-offline-sms-location-ping) • [Quick Start](#local-development-quick-start)

</div>

---

> **ShieldPulse** combines a modern, Life360-style live safety map with **true zero-knowledge end-to-end encryption**, **screen-off covert hardware SOS**, **15-second encrypted black-box audio**, **on-device LightGBM location intelligence**, and **zero-internet Dual-SIM GSM SMS failover & remote GPS retrieval** — running completely locally with zero paid cloud APIs.

---

## Table of Contents

1. [Why ShieldPulse?](#why-shieldpulse)
2. [System Architecture](#system-architecture)
3. [Zero-Knowledge Cryptography & Blind-Relay Protocol](#zero-knowledge-cryptography--blind-relay-protocol)
4. [Covert Hardware SOS & Offline Failover Flow](#covert-hardware-sos--offline-failover-flow)
5. [Zero-Internet Offline SMS Location Ping](#zero-internet-offline-sms-location-ping)
6. [Core Capabilities](#core-capabilities)
7. [Technology Stack](#technology-stack)
8. [Repository Structure](#repository-structure)
9. [Local Development Quick Start](#local-development-quick-start)
10. [Testing & Verification](#testing--verification)
11. [Security Model & Honest Limitations](#security-model--honest-limitations)

---

## Why ShieldPulse?

Mainstream personal-safety apps force an unacceptable trade-off: either surrender your plaintext GPS history to a cloud vendor, or lose protection the moment mobile data drops.

| Capability | Life360 / Find My | bSafe / Noonlight | Legacy SMS Anti-Theft | **ShieldPulse** |
| :--- | :---: | :---: | :---: | :---: |
| Live Map, Safe Zones & Battery % | Yes | Partial | No | **Yes (Full-color OSM)** |
| True Zero-Knowledge Blind-Relay Server | No | No | No | **Yes (X25519 + AES-256-GCM)** |
| Independent Per-SOS Tracking (`sos_id`) | No | No | No | **Yes (Backend + Mobile)** |
| Screen-Off Covert Hardware Volume Combo | No | No | No | **Yes (`Vol Down ×3 + Vol Up ×1`)** |
| 15s E2EE Black-Box Audio Evidence | No | Plaintext Cloud | No | **Yes (AES-256-GCM + KeyStore)** |
| Zero-Internet Dual-SIM Offline SMS SOS | No | No | Partial | **Yes (Auto-failover + SIM picker)** |
| Authenticated Offline SMS GPS Retrieval | No | No | Static PIN | **Yes (Circle-Key HMAC-SHA256)** |
| On-Device ML (GPS Quality & Geofence Filter) | Cloud | No | No | **Yes (Local LightGBM)** |

---

## System Architecture

ShieldPulse is built as a **local-first, blind-relay architecture**: all sensitive user payloads (GPS coordinates, battery %, Safe Zone polygons, alerts, and 15-second SOS audio clips) are encrypted on-device before leaving the phone. The FastAPI server relays ciphertext over HTTP & WebSockets and never possesses circle decryption keys.

```mermaid
%%{init: {'theme': 'base', 'themeVariables': { 'fontFamily': 'Inter, Segoe UI, sans-serif', 'fontSize': '13px', 'primaryColor': '#181B22', 'primaryTextColor': '#F8FAFC', 'primaryBorderColor': '#334155', 'lineColor': '#64748B', 'secondaryColor': '#0F172A', 'tertiaryColor': '#F8FAFC' }}}%%
flowchart LR
    subgraph PhoneA["📱 Android Phone A — Protected Member"]
        direction TB
        UIA["🗺️ Flutter 4-Tab Hub\nOSM Map • Draggable Sheet • SOS"]
        CryptoA["🔒 On-Device Crypto Vault\nX25519 • HKDF • AES-256-GCM"]
        MLA["🧠 On-Device LightGBM ML\nGPS Quality & Geofence Filter"]
        CacheA["💾 Drift / SQLite\nOffline Cache & Retry Queue"]
        NativeA["⚡ Native Android Kotlin Layer\n• Screen-Off Volume Trigger\n• 15s E2EE Black-Box Audio\n• AndroidKeyStore Key Wrap\n• Dual-SIM SMS & GPS Ping"]
        UIA --> CryptoA
        UIA --> MLA
        UIA --> CacheA
        UIA <--> NativeA
    end

    subgraph Relay["🖥️ Local FastAPI Blind Relay (LAN)"]
        direction TB
        Auth["🔑 Auth & Identity\nArgon2id • JWT • X25519 PubKeys"]
        SOS["🚨 Per-SOS Engine\nIndependent sos_id Lifecycle"]
        WS["📡 WebSocket Sync Hub\nLive Event Push"]
        DB[("🗄️ SQLite / Postgres\nCiphertext Blobs Only")]
        Auth --> DB
        SOS --> DB
        WS <--> DB
    end

    subgraph PhoneB["📱 Android Phone B — Guardian"]
        direction TB
        CryptoB["🔓 Client-Side Decryption\nAES-256-GCM + GCM Tag Verify"]
        UIB["🗺️ Guardian Hub\nLive Pins • Audio Player • Swipe SOS"]
        NativeB["🛰️ Native SMS Ping Engine\nSigned SP-LOC-REQ • Auto Map Pin"]
        CryptoB --> UIB
        NativeB --> UIB
    end

    CryptoA <==>|"Encrypted Envelopes + WS"| WS
    CryptoA <-->|"Auth & SOS Events"| SOS
    WS <==>|"Ciphertext Only"| CryptoB
    SOS <-->|"SOS Receipts"| CryptoB
    NativeA <==>|"📶 Zero-Internet 2G/GSM SMS\nOffline SOS & SP-LOC Ping"| NativeB

    classDef uiNode fill:#181B22,stroke:#475569,color:#F8FAFC,stroke-width:1.5px
    classDef cryptoNode fill:#0B0D12,stroke:#94A3B8,color:#FFFFFF,stroke-width:1.8px
    classDef mlNode fill:#1E293B,stroke:#38BDF8,color:#E0F2FE,stroke-width:1.5px
    classDef nativeNode fill:#1C1917,stroke:#F59E0B,color:#FEF3C7,stroke-width:1.5px
    classDef serverNode fill:#111827,stroke:#64748B,color:#F1F5F9,stroke-width:1.5px
    classDef sosNode fill:#450A0A,stroke:#EF4444,color:#FEE2E2,stroke-width:1.8px

    class UIA,UIB,CacheA uiNode
    class CryptoA,CryptoB cryptoNode
    class MLA mlNode
    class NativeA,NativeB nativeNode
    class Auth,WS,DB serverNode
    class SOS sosNode
```

---

## Zero-Knowledge Cryptography & Blind-Relay Protocol

Every device generates a persistent **X25519** identity keypair on-device (private key stored exclusively in Android `EncryptedSharedPreferences`). Circle symmetric **AES-256-GCM** keys are wrapped per member via ECDH + HKDF-SHA256 and never touch the backend in plaintext.

```mermaid
%%{init: {'theme': 'base', 'themeVariables': { 'fontFamily': 'Inter, Segoe UI, sans-serif', 'actorBkg': '#181B22', 'actorTextColor': '#F8FAFC', 'actorBorder': '#475569', 'signalColor': '#475569', 'signalTextColor': '#0F172A', 'noteBkgColor': '#F8FAFC', 'noteTextColor': '#0F172A', 'noteBorderColor': '#CBD5E1' }}}%%
sequenceDiagram
    autonumber
    participant Owner as 📱 Circle Owner (Phone A)
    participant Server as 🖥️ FastAPI Blind Relay (Zero Knowledge)
    participant Member as 📱 Joining Member (Phone B)

    rect rgba(15, 23, 42, 0.05)
        Note over Owner,Member: Phase 1 — QR Join & X25519 End-to-End Key Exchange
        Member->>Server: Join via QR / Invite Code + Publish X25519 Public Key
        Owner->>Server: Fetch Pending Request + Member X25519 Public Key
        Note over Owner: ECDH(OwnerPriv, MemberPub) → HKDF-SHA256<br/>Seal 256-bit Circle AES Key inside Envelope
        Owner->>Server: Approve Member + Upload Sealed Key Envelope
        Member->>Server: Download Sealed Key Envelope
        Note over Member: Unseal 256-bit Circle AES Key On-Device<br/>Wrap Copy in Hardware AndroidKeyStore
    end

    rect rgba(16, 185, 129, 0.07)
        Note over Owner,Member: Phase 2 — Blind-Relay Encrypted Telemetry & 15s SOS Audio
        Member->>Member: Encrypt (GPS + Battery % / Safe Zone / 15s Audio)<br/>AES-256-GCM + 96-bit Nonce + AAD
        Member->>Server: Upload Ciphertext + Nonce + 128-bit GCM Tag
        Server-->>Owner: Push WebSocket Event (Ciphertext Only — Server Cannot Read)
        Owner->>Owner: Verify GCM Tag & Decrypt Locally → Plot Pin / Play Audio
    end
```

---

## Covert Hardware SOS & Offline Failover Flow

Triggering **`Vol Down ×3 → Vol Up ×1`** (within `2.1s`, `16s` cooldown, max `5` per incident) adapts seamlessly to every phone state and network condition:

```mermaid
%%{init: {'theme': 'base', 'themeVariables': { 'fontFamily': 'Inter, Segoe UI, sans-serif', 'fontSize': '13px' }}}%%
flowchart TD
    Trigger(["🔘 Hardware Combo: Vol Down ×3 → Vol Up ×1\n(Within 2.1s • 16s Cooldown • Max 5/Incident)"])
    Buzz1["📳 Stage 1 Alarm-Priority Vibration\n100ms Single Buzz — Combo Acknowledged"]
    State{"📱 Current Phone State?"}

    Open["App Open in Foreground\n🎭 Instant Fake-Off / Calculator Cover\n(Hidden from Android Recents)"]
    ClosedOn["App Closed — Screen ON\n🔒 Instant GLOBAL_ACTION_LOCK_SCREEN\n(Zero App Launch • Zero Flicker)"]
    ScreenOff["Screen Completely OFF\n🎧 Silent Looping AudioTrack + VOLUME_CHANGED\n(Stays Pitch-Black & Silent)"]

    NetCheck{"🌐 Internet / Local LAN\nReachable?"}
    HttpSOS["🚨 Native HTTP POST /api/v1/safety/sos\n(4.5s Fast Timeout + 40s PARTIAL_WAKE_LOCK)"]
    SmsSOS["📶 Instant Dual-SIM Offline GSM SMS\n(SIM 2 Default + Auto Default-SIM Retry\n+ Last-Known Google Maps GPS Link)"]

    Buzz2["📳 Stage 2 Confirmation Vibration\nDouble-Buzz (120ms – 80ms – 200ms) — SOS Sent!"]
    AudioCheck{"🎙️ 15s Encrypted SOS Audio\nToggle ON?"}
    AudioRec["🔒 Record 15s AAC → Encrypt AES-256-GCM\n(AndroidKeyStore Keys) → Delete Temp → Upload"]

    Trigger --> Buzz1 --> State
    State -->|"Foreground"| Open --> NetCheck
    State -->|"Background"| ClosedOn --> NetCheck
    State -->|"Locked / Off"| ScreenOff --> NetCheck

    NetCheck -->|"Online"| HttpSOS
    NetCheck -->|"Offline (Fast-Path)"| SmsSOS
    HttpSOS -->|"2xx Accepted"| Buzz2
    HttpSOS -->|"Unreachable"| SmsSOS
    SmsSOS -->|"Dispatched"| Buzz2

    Buzz2 --> AudioCheck
    AudioCheck -->|"Yes & Online"| AudioRec

    classDef triggerNode fill:#7F1D1D,stroke:#EF4444,color:#FFFFFF,stroke-width:2px
    classDef stateNode fill:#181B22,stroke:#475569,color:#F8FAFC,stroke-width:1.5px
    classDef decisionNode fill:#1E293B,stroke:#94A3B8,color:#F8FAFC,stroke-width:1.5px
    classDef successNode fill:#14532D,stroke:#22C55E,color:#DCFCE7,stroke-width:1.8px
    classDef smsNode fill:#78350F,stroke:#F59E0B,color:#FEF3C7,stroke-width:1.8px
    classDef cryptoNode fill:#0B0D12,stroke:#CBD5E1,color:#FFFFFF,stroke-width:1.5px

    class Trigger,HttpSOS triggerNode
    class Open,ClosedOn,ScreenOff,Buzz1 stateNode
    class State,NetCheck,AudioCheck decisionNode
    class Buzz2 successNode
    class SmsSOS smsNode
    class AudioRec cryptoNode
```

---

## Zero-Internet Offline SMS Location Ping

When a protected family member's mobile data runs out or they enter a zero-internet zone (2G cellular bars only), a Guardian can retrieve their live GPS coordinates directly over GSM SMS — with **cryptographic proof** that prevents strangers or spoofed numbers from tracking anyone.

```mermaid
%%{init: {'theme': 'base', 'themeVariables': { 'fontFamily': 'Inter, Segoe UI, sans-serif', 'actorBkg': '#181B22', 'actorTextColor': '#F8FAFC', 'actorBorder': '#475569', 'signalColor': '#475569', 'signalTextColor': '#0F172A', 'noteBkgColor': '#F8FAFC', 'noteTextColor': '#0F172A', 'noteBorderColor': '#CBD5E1' }}}%%
sequenceDiagram
    autonumber
    participant Guardian as 📱 Guardian Phone (Father)
    participant GSM as 📶 2G/GSM Cellular SMS (Zero Internet)
    participant Protected as 📱 Protected Phone (Child — Offline)

    rect rgba(245, 158, 11, 0.08)
        Note over Guardian,Protected: Step 1 — Cryptographically Signed Offline Ping Request
        Note over Guardian: Unseal Circle AES-256 Key (AndroidKeyStore)<br/>hmac12 = HMAC-SHA256(circleKey, "SP-LOC-REQ:" + epochMin)[0..9]
        Guardian->>GSM: Send SMS: "SP-LOC-REQ:<epochMin>:<hmac12>"
        GSM->>Protected: Deliver to SmsLocationPingReceiver
    end

    rect rgba(15, 23, 42, 0.05)
        Note over Protected: Step 2 — Zero-Trust Verification & Satellite GPS Wake
        Note over Protected: ✓ Opt-in Consent Toggle ON<br/>✓ 45s Rate Limit & ±10 min Replay Window<br/>✓ Constant-Time HMAC-SHA256 Match (Rejects Strangers)<br/>✓ Acquire Fresh Satellite GPS Fix (7s, Fallback Last-Known) + Battery %
    end

    rect rgba(34, 197, 94, 0.08)
        Note over Guardian,Protected: Step 3 — Transparent Reply & Automatic Map Pin
        Protected->>GSM: Reply SMS: "SP-LOC-RES:33.68440,73.04790|Bat:72%|https://maps.google.com/..."
        Protected->>Protected: 🔔 Show Notification: "Offline location shared via SMS"
        GSM->>Guardian: Deliver Reply SMS
        Guardian->>Guardian: 🔔 High-Priority Alert + 📍 Auto-Plot "SMS Pin" on Home Map
    end
```

---

## Core Capabilities

### 1. Life360-Style Full-Screen Map Hub & 4-Tab Navigation
- **4 clean tabs:** **Home** (full-screen OpenStreetMap + snapping `DraggableScrollableSheet` across Compact `0.22` ↔ Half `0.48` ↔ Full `0.88`), **Circle**, **Activity**, and **Settings**.
- **Interactive Home controls:** Single tappable `ShieldPulseLogo` (opens live encryption & connection status sheet), custom animated ECG `ShieldPulseLoader` (respects reduced motion), live member pins with name tags, tappable `Live GPS On/Off` pill, and real encrypted battery % per member.
- **Responsive by design:** Verified with automated layout tests across narrow (`320×640`), landscape (`844×390`, `640×360`), and `1.6x` accessibility text scaling with zero `RenderFlex` overflows and zero duplicate `GlobalKey` errors.

### 2. Independent Per-SOS Tracking & Escalation
- Every SOS event carries its own UUID (`sos_id`) and independent delivery lifecycle: **Queued Locally → Accepted by Server → Delivered to Recipient → Acknowledged → Resolved**.
- Resolving SOS #1 **never** cancels or hides SOS #2 (enforced on both backend `POST /api/v1/safety/sos/{event_id}/resolve` and Flutter `activeSosById`).
- **Clean Home SOS UX:** Multiple actionable alerts sit in a horizontal swipeable carousel (`1 / N • Swipe`), while already-acknowledged peer alerts collapse into a compact tray with swipe-to-hide (`Dismissible`).
- **Anti-spam & audio safety:** 3-second animated countdown modal (cancel or send immediately), 16-second minimum cooldown between SOS dispatches, and a max 5 active SOS cap per incident.

### 3. Screen-Off Covert Hardware SOS & 15-Second E2EE Black-Box Audio
- **Hardware trigger:** `Vol Down ×3 → Vol Up ×1` within `2.1s` works in **all three phone states**:
  - **App open:** Instantly covers the screen with your chosen disguise (**Fake-Off** or **Calculator**) and excludes the app from Android Recents.
  - **App closed (screen ON):** Fires native background SOS + immediately locks the real screen via `GLOBAL_ACTION_LOCK_SCREEN` with zero app flicker.
  - **Screen completely OFF:** Captures volume clicks reliably on Samsung One UI / Android 13–14 via local silent `MediaSession` + zero-amplitude looping `AudioTrack` + `VOLUME_CHANGED_ACTION` receiver (torn down immediately on `ACTION_SCREEN_ON`, restoring exact original volume).
- **Two-stage alarm-priority pocket vibration (`USAGE_ALARM`):** 1 short buzz (`100 ms`) acknowledges the combo; a distinct double-buzz (`120 ms – 80 ms – 200 ms`) confirms SOS acceptance or offline SMS dispatch.
- **Optional 15s Encrypted Black-Box Audio:** Toggleable in Settings; records 15s AAC/M4A ambient audio after SOS (even with screen off), encrypts per circle with AES-256-GCM using AndroidKeyStore-wrapped keys, deletes the temporary plaintext file immediately, and attaches the encrypted clue to the SOS event (preserved even if the SOS is resolved early).

### 4. Dual-SIM Offline GSM SMS Failover & Remote GPS Ping
- Live Android `SubscriptionManager` SIM detector (e.g., `SIM 1 · Jazz`, `SIM 2 · Zong`), up to 5 emergency SMS recipients, instant `ConnectivityManager` offline fast-path, and automatic retry via the system default SIM if the preferred slot fails.
- Opt-in **Offline SMS Location Ping** allows trusted Circle members to retrieve fresh satellite GPS + battery % with zero internet on either phone.

### 5. Safe Zones, Monitored Trips, Check-Ins & On-Device ML
- Draw **circular or polygon Safe Zones** (encrypted before upload) with entry/exit alerts, Origin → Destination **Monitored Trips**, **Timed Safety Check-Ins**, **Pulse Moments**, and **Rule-Based Driving Detection**.
- **On-device LightGBM ML** scores GPS observation quality and filters geofence boundary jitter locally without ever uploading location histories to cloud AI. Deterministic SOS paths never depend on ML.

### 6. Just-in-Time Permissions & Unified Readiness Dashboard
- Features request permissions automatically when used (e.g., Camera on opening QR scanner, Microphone when enabling 15s SOS audio, SMS when enabling offline SMS/ping).
- **Settings → Permissions** displays all 6 permissions (Screen-Off Hardware SOS, Location, Notifications, Microphone, SIM SMS, Camera) with live `Active` / `Turn On` pills and `!` explanation dialogs.

---

## Technology Stack

| Layer | Technologies |
| :--- | :--- |
| **Mobile App** | Flutter, Dart, Riverpod, GoRouter, Material 3, Drift (SQLite), `flutter_map` (OpenStreetMap), `geolocator`, `mobile_scanner`, `qr_flutter`, `dio`, `web_socket_channel`, `flutter_local_notifications` |
| **Native Android** | Kotlin, `AccessibilityService`, `MediaSession` + `AudioTrack`, `BroadcastReceiver` (`SMS_RECEIVED`, `VOLUME_CHANGED_ACTION`), `SmsManager` / `SubscriptionManager`, `MediaRecorder` / `MediaPlayer`, `AndroidKeyStore`, `VibrationAttributes` |
| **Backend** | Python 3.10+, FastAPI, SQLAlchemy, Pydantic, Uvicorn, WebSockets, SQLite (local) / PostgreSQL-compatible, Argon2id, JWT |
| **Cryptography** | X25519 ECDH, HKDF-SHA256, AES-256-GCM (96-bit nonce, 128-bit tag, AAD), HMAC-SHA256, Android `EncryptedSharedPreferences`, Hardware `AndroidKeyStore` |
| **On-Device ML** | LightGBM decision-tree JSON inference in pure Dart (GPS quality scoring & geofence jitter filtering) |

---

## Repository Structure

```text
SheildPulse/
├── README.md
├── SHIELDPULSE_CORE_MASTER_GUIDE.md
├── TASKS.md
├── report.md
├── docs/                                # Stabilization, responsive layout & ML audit docs
├── shieldpulse_backend/                 # Local FastAPI blind-relay server
│   ├── app/
│   │   ├── main.py                      # FastAPI entry point & WebSocket hub
│   │   ├── models/                      # SQLAlchemy models (users, circles, safety, audio clues, locations, zones)
│   │   ├── routers/                     # Auth, Circles, Safety (per-SOS & audio), Locations, Zones, WS
│   │   ├── schemas/                     # Pydantic v2 request/response schemas
│   │   └── services/                    # Security (Argon2id, JWT), WebSocket manager
│   └── tests/                           # 24 automated pytest integration & security tests
└── shieldpulse_app/                     # Flutter + Native Android Kotlin mobile app
    ├── assets/brand/                    # ShieldPulse SVG logo & ML model JSONs
    ├── android/app/src/main/kotlin/com/shieldpulse/shieldpulse_app/
    │   ├── MainActivity.kt              # MethodChannel/EventChannel bridge & runtime permissions
    │   ├── CovertComboDetector.kt       # 3x Vol Down + 1x Vol Up (2.1s window, 16s cooldown)
    │   ├── QuietpaneHardwareTriggerService.kt # Screen-off volume listener, native SOS, alarm haptics
    │   ├── NativeBlackBoxAudioHelper.kt # AndroidKeyStore key wrap + 15s E2EE audio uploader
    │   ├── OfflineSmsHelper.kt          # Dual-SIM GSM SMS dispatcher & SIM detector
    │   └── SmsLocationPingReceiver.kt   # Circle-HMAC SMS ping verifier, GPS wake & reply plotter
    ├── lib/
    │   ├── core/                        # Theme, router, crypto, storage, preferences, hardware bridge, ML
    │   └── features/                    # auth, dashboard, circles, maps, safety, activity, you
    └── test/                            # 125 automated Flutter unit, widget & responsive layout tests
```

---

## Local Development Quick Start

ShieldPulse runs **100% locally** over your laptop's Wi-Fi/LAN — no cloud account, Firebase, Redis, or paid API keys required.

### 1. Start the Local FastAPI Backend
```bash
cd shieldpulse_backend
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```

### 2. Run Live on a USB-Connected Android Phone
```bash
cd shieldpulse_app
flutter pub get
flutter run --dart-define=API_BASE_URL=http://$(hostname -I | awk '{print $1}'):8000
```

### 3. Build & Install the Compact 29 MB Release APK (`arm64-v8a`)
```bash
cd shieldpulse_app
flutter build apk --release --split-per-abi --target-platform android-arm64 \
  --dart-define=API_BASE_URL=http://$(hostname -I | awk '{print $1}'):8000
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

### 4. First-Time Phone Setup for Full Demo
1. Sign up on two phones connected to the same Wi-Fi LAN and join the same **Trusted Circle** via QR code (Owner approves → E2EE Circle key syncs automatically).
2. In **Settings → Permissions**, enable **Quietpane Hardware SOS** (Android Accessibility) for screen-off volume-combo SOS.
3. In **Settings**, optionally configure **Offline GSM SMS Fallback** (choose SIM 1 / SIM 2 and add up to 5 emergency numbers), **15s encrypted SOS audio**, and **Allow offline SMS location ping**.

---

## Testing & Verification

All automated suites pass cleanly:

| Suite | Command | Result |
| :--- | :--- | :--- |
| **Backend (FastAPI + SQLite)** | `cd shieldpulse_backend && .venv/bin/pytest -q` | **24 passed** |
| **Flutter Static Analysis** | `cd shieldpulse_app && flutter analyze` | **No issues found** |
| **Flutter Unit, Widget & Responsive Matrix** | `cd shieldpulse_app && flutter test` | **125 passed** |
| **Android Native Kotlin Compile** | `cd shieldpulse_app/android && ./gradlew :app:compileDebugKotlin` | **BUILD SUCCESSFUL** |

---

## Security Model & Honest Limitations

### What ShieldPulse Protects
- **Zero-Knowledge Server:** Even with full read access to the backend SQLite/PostgreSQL database, an attacker only sees AES-256-GCM ciphertext, nonces, and GCM tags — never plaintext GPS coordinates, Safe Zone shapes, battery percentages, or 15s audio clues.
- **Hardware-Backed Key Wrapping:** Circle keys synced to native Android for background audio encryption and SMS HMAC verification are wrapped using hardware-backed `AndroidKeyStore` AES-256-GCM keys before touching disk.
- **Tamper & Replay Resistance:** AES-256-GCM authentication tags with Associated Authenticated Data (AAD) reject ciphertext modification; SMS location pings enforce constant-time HMAC-SHA256 verification, a ±10-minute timestamp window, and a 45-second rate limit.

### Honest Engineering Limitations (Local Prototype Scope)
- **Local LAN Cleartext HTTP:** `network_security_config.xml` permits cleartext HTTP/WS strictly for local laptop LAN testing. Any public/cloud deployment must enforce HTTPS/WSS (`cleartextTrafficPermitted="false"`) and TLS certificate pinning.
- **Zero-Balance SIM Constraint:** Direct GSM SMS failover and offline SMS location pings require active cellular signal and SIM SMS capability/balance on the sending device (telecom carriers block outgoing SMS on zero-balance SIMs; a future hosted tier can add a server-side SMS gateway for Wi-Fi-only users).
- **Play Store Policy Note:** `SEND_SMS` / `RECEIVE_SMS` and `AccessibilityService` require Google Play policy declarations for public store distribution; they operate natively without restriction on local Android APKs.
