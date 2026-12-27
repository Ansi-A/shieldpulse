# ShieldPulse / Quietpane — Remediation Master Tracker

**Baseline Established:** 2026-12-28  
**Git Baseline Commit:** `chore: establish audited baseline before P0 remediation` (201 files)  
**Baseline Backup:** `/tmp/shieldpulse_baseline_20261228.tar.gz` (1.2 MB)  
**Starting Test Baseline (Full Suites):**
- Backend (`pytest`): **29 passed, 0 failed** (9 files)
- Flutter (`flutter analyze`): **0 issues**
- Flutter (`flutter test` — all 8 files): **130 passed, 2 FAILED** (`132` executed cases from `91` definitions):
  - `responsive_layout_reliability_test.dart:790` (`dashboard_screen.dart:2232:44` `RenderFlex` overflow)
  - `theme_and_permissions_regression_test.dart:294` (expected 6 info icons, found 7)
- Android Kotlin (`:app:compileReleaseKotlin`): **BUILD SUCCESSFUL**

---

## Batch Plan & Status

| Batch | Scope | Finding IDs | Status |
| :--- | :--- | :--- | :--- |
| **P0-1** | Server-side Safety Watchdog Isolation & Idempotency | `QP-ADV-001`, `QP-ADV-014` | `VERIFIED` |
| **P0-2** | Reconnecting Recipient SOS Sync, Notifications & Receipts | `QP-ADV-004`, `QP-ADV-009` | `NOT STARTED` |
| **P0-3** | Dead-Man Switch Logout Disarm, Low-Batt Classification & Offline SOS UI Honesty | `QP-ADV-006`, `QP-ADV-007` | `NOT STARTED` |
| **P0-4** | Background Covert SOS Durable Outbox & Retry | `QP-ADV-005` | `NOT STARTED` |
| **P0-5** | Durable E2EE Key Rotation & Invite Code Rotation | `QP-ADV-002`, `QP-ADV-017` | `NOT STARTED` |
| **P0-6** | Authenticated SMS Ping Protocol (`SP-LOC-REQ` & `SP-LOC-RES`) | `QP-ADV-003`, `QP-ADV-019`, `QP-ADV-042` | `NOT STARTED` |
| **P0-7** | Guardian Peer-Zone Dedup TTL & Clock-Skew/SMS-Pin Integrity | `QP-ADV-008`, `QP-ADV-029`, `QP-ADV-030`, `QP-ADV-031`, `QP-ADV-032` | `NOT STARTED` |
| **P1-1** | Emergency Privacy, Concurrency & Deterministic Fall AI | `QP-ADV-010`, `QP-ADV-011`, `QP-ADV-012`, `QP-ADV-015`, `QP-ADV-028B`, `QP-ADV-028C` | `NOT STARTED` |
| **P1-2** | Crypto Downgrade, Ownership Transfer, Native Storage & Lock-Screen Privacy | `QP-ADV-016`, `QP-ADV-018`, `QP-ADV-020` | `NOT STARTED` |
| **P1-3** | Multi-Circle Trips, Dashboard Overflow, UI Honesty & Consent Alignment | `QP-ADV-013`, `QP-ADV-028`, `QP-ADV-033`, `QP-ADV-034B`, `QP-ADV-034C` | `NOT STARTED` |
| **P2-1** | Backend Auth/RBAC Hardening, Encrypted Drift, Stealth & Remaining Medium/Low | `QP-ADV-021`–`QP-ADV-027`, `QP-ADV-034`, `QP-ADV-034D`–`QP-ADV-044` | `NOT STARTED` |

---

## Complete Finding Register (All 44 Verified Defects)

| ID | Severity | Batch | Dependencies | Status | Test Status | Evidence / Report |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `QP-ADV-001` | Critical | P0-1 | None | `VERIFIED` | 33/33 Backend Pass (4 new) | [BATCH_P0-1.md](./BATCH_REPORTS/BATCH_P0-1.md) |
| `QP-ADV-002` | Critical | P0-5 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-003` | Critical | P0-6 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-004` | Critical | P0-2 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-005` | Critical | P0-4 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-006` | Critical | P0-3 | P0-1 | `NOT STARTED` | Pending | — |
| `QP-ADV-007` | Critical | P0-3 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-008` | Critical | P0-7 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-009` | Critical | P0-2 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-010` | High | P1-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-011` | High | P1-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-012` | High | P1-1 | P0-1 | `NOT STARTED` | Pending | — |
| `QP-ADV-013` | High | P1-3 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-014` | High | P0-1 | None | `VERIFIED` | 33/33 Backend Pass (4 new) | [BATCH_P0-1.md](./BATCH_REPORTS/BATCH_P0-1.md) |
| `QP-ADV-015` | High | P1-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-016` | High | P1-2 | P0-5 | `NOT STARTED` | Pending | — |
| `QP-ADV-017` | High | P0-5 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-018` | High | P1-2 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-019` | High | P0-6 | P0-6 | `NOT STARTED` | Pending | — |
| `QP-ADV-020` | High | P1-2 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-021` | Medium | P2-1 | P1-2 | `NOT STARTED` | Pending | — |
| `QP-ADV-022` | Medium | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-023` | Medium | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-024` | Medium | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-025` | Medium | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-026` | Medium | P2-1 | P0-5 | `NOT STARTED` | Pending | — |
| `QP-ADV-027` | Medium | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-028` | High | P1-3 | None | `NOT STARTED` | Failing (Baseline) | — |
| `QP-ADV-028B` | High | P1-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-028C` | High | P1-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-029` | High | P0-7 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-030` | High | P0-7 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-031` | High | P0-7 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-032` | High | P0-7 | P0-6 | `NOT STARTED` | Pending | — |
| `QP-ADV-033` | High | P1-3 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-034` | Medium | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-034B` | High | P1-3 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-034C` | High | P1-3 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-034D` | Medium | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-034E` | Medium | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-035` | Medium | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-036` | Medium | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-037` | Medium | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-038` | Medium | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-039` | Medium | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-040` | Medium | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-041` | Medium | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-042` | Low | P0-6 | P0-6 | `NOT STARTED` | Pending | — |
| `QP-ADV-043` | Low | P2-1 | None | `NOT STARTED` | Pending | — |
| `QP-ADV-044` | Low | P2-1 | None | `NOT STARTED` | Pending | — |
