# Upstream Sources, Licenses, and Integration Notices

This document records every pinned third-party upstream source referenced by SHEBA (`示巴`), its exact Git commit, license obligations, integration boundaries, and clean-machine rebuild procedure. Machine-readable pins live in [versions.json](versions.json) and are enforced by `tests/upstream/verify.cjs`.

## 1. License & Boundary Separation

SHEBA is licensed under **GNU Affero General Public License v3.0 only (`AGPL-3.0-only`)** (see repository root [LICENSE](../LICENSE)). Upstream assets fall into three strictly separated categories whose licenses do **not** transfer across categories:

1. **Upstream Source Code (Open-Source Licensed)**: Only repositories with explicit OSI-approved open-source licenses (`AGPL-3.0` or `MIT`) pinned by immutable 40-character Git commit SHA are used. All original copyright headers and license texts are preserved, and corresponding source + build instructions are distributed with every release.
2. **Game Data & Media Assets (Not Covered by Code Licenses)**: FGO master data, localized text, servant portraits, icons, and community drop-rate datasets are fetched at runtime into user-local read-only caches (see P0.07) and are **never** treated as AGPL/MIT-licensed code or bundled into this repository.
3. **Online Services & External Closed-Source Tools**: Access to third-party APIs or shared-team services is subject to their own terms of service and is never assumed from open-source client code. **BBChannel**, its executable, its proprietary resource tables (`servant_info_*.json`, `master_info.json`), real user scripts, and real account captures are **never** bundled, redistributed, or directly modified by SHEBA. Upstream auto-updaters, ad SDKs, telemetry, and account backends are strictly excluded.

## 2. Pinned Primary Upstream Sources

| ID | Repository | Pinned Commit (40-char SHA) | License | Anchor | Read-Only Local Path (Gitignored) |
|---|---|---|---|---|---|
| `chaldea` | `chaldea-center/chaldea` | `980ee5c7664f8707dce58c3dc35e417f298eb74d` | `AGPL-3.0` | `pubspec.yaml` | `.local/upstream/chaldea/980ee5c7664f8707dce58c3dc35e417f298eb74d/` |
| `bond` | `Gulzar2000/fgo-bond-planner` | `7be84bf5977e43b0c9098f4ea8078c4a6f413e87` | `AGPL-3.0` | `engine.js` | `.local/upstream/bond/7be84bf5977e43b0c9098f4ea8078c4a6f413e87/` |
| `converter` | `NOBU1999/chaldea2bb` | `adf46057c70ab4410991b45a135e602aa33c527f` | `MIT` | `app/resources/js/convert.js` | `.local/upstream/converter/adf46057c70ab4410991b45a135e602aa33c527f/` |
| `capture` | `Ankler-wood/fgocapture` | `a95bdce8bebcde3c59d64a0e091eee70edf0f123` | `MIT` | `README.md` | `.local/upstream/capture/a95bdce8bebcde3c59d64a0e091eee70edf0f123/` |

> Note: `980ee5c7664f8707dce58c3dc35e417f298eb74d` is a pinned build commit (`version: 2.6.2+992` in `pubspec.yaml`), not a floating branch or release tag. None of the four repositories declare Git submodules (`.gitmodules` absent in all four).

### 2.1 `chaldea` (`chaldea-center/chaldea`)

- **Pinned Commit**: `980ee5c7664f8707dce58c3dc35e417f298eb74d`
- **License**: GNU Affero General Public License v3.0 (`LICENSE`, 35,184 bytes)
- **Retained Notice**: `Copyright (C) 2007 Free Software Foundation, Inc. <https://fsf.org/>` (AGPL-3.0 license text) and Chaldea Center contributors.
- **Target Files & Usage Scope**:
  - Laplace battle core (`lib/app/battle/{models,functions,utils}/`, `lib/app/battle/interactions/_delegate.dart`) + decoupled game-data models (`lib/models/gamedata/`, `lib/models/userdata/battle.dart`) behind `adapters/chaldea_laplace/`.
  - Reference business models for snapshot parsing (`mst_tables.dart`), upgrade costs (`item_center.dart`), event drop formulas (`event_input.dart`), SQ planning (`sq_plan.dart`), and summon rules (`gacha_parser.dart`).
  - **Excluded**: Chaldea UI pages, auto-updater, ad SDK (`flutter_gromore_ads`), analytics (`countly_flutter_np`), crash uploader (`catcher_2`), and personal Chaldea backup import.
- **I/O Contract**: Accepts versioned read-only catalog data, immutable formation/scenario inputs, and explicit decision queues (`BattleDecisionPort`); outputs deterministic minimum-roll (`attackRateRandomMin = 900`) per-action traces without network access or dialogs.
- **Regression Coverage**: `adapters/chaldea_laplace/test/` (P0.03 contract), P0.04 3-wave differential golden test + missing-skill/missing-decision/offline tests, P5.01–P5.03 battle tests.

### 2.2 `bond` (`Gulzar2000/fgo-bond-planner`)

- **Pinned Commit**: `7be84bf5977e43b0c9098f4ea8078c4a6f413e87`
- **License**: GNU Affero General Public License v3.0 (`LICENSE`, 35,184 bytes; `SPDX-License-Identifier: AGPL-3.0-or-later` in `engine.js`)
- **Retained Notice**: `fgo-bond-planner` contributors, GNU AGPL v3.0 or later.
- **Target Files & Usage Scope**:
  - Pure computation engine `engine.js` (`createBondEngine().plan`, `readCapture`) behind `adapters/bond_js/`.
  - **Excluded**: Web UI (`index.html`, `app.js`), Android wrapper, auto-updater (`app-update.js`, `Update Planner.*`), bundled portraits/catalog dumps.
- **I/O Contract**: Consumes projected JSON catalog, verified account bond state, and sanitized formal config (`autoLanterns: 0`, `manualLanterns: []`, `lanternCatchUpIds: []`, `allowFixed15: false`); rejects any unexpected `feeds`. Under Windows QuickJS (`quickjs_c_bridge.dll`, compiled 2021-04-10), requires a pure-ES2020 polyfill shim for `Array.prototype.at`, `Array.prototype.findLastIndex`, and `Object.hasOwn`; `readCaptureText()` (`atob`/`TextDecoder`) is bypassed by Dart-side P1.02 decoding.
- **Regression Coverage**: `adapters/bond_js/test/` (P0.03 contract), P0.05 embedded QuickJS vs Node probe using `tests/fixtures/bond/synthetic_quartz_threshold.json`, P3.01–P3.02 tests.

### 2.3 `converter` (`NOBU1999/chaldea2bb`)

- **Pinned Commit**: `adf46057c70ab4410991b45a135e602aa33c527f`
- **License**: MIT License (`LICENSE`, 1,101 bytes; `SPDX-License-Identifier: MIT` in `app/resources/js/convert.js`; third-party notices in `NOTICE.md`)
- **Retained Notice**: `Copyright (c) 2026 chaldea2bb contributors` (MIT License).
- **Target Files & Usage Scope**:
  - Pure conversion core `app/resources/js/convert.js` (`createContext`, `convertTeam`, `roundsFromWaveTurns`, `checkFineConfig`, `fineToStrategies`, `MAX_VERIFIED_BUILD = 992`) behind `adapters/converter_js/`.
  - **Excluded**: Neutralino desktop shell (`neutralino.js`, `bridge.js`, `server.mjs`, `app.js`), CLI filesystem scanner (`src/chaldea2bb.mjs`), and any BBChannel files.
- **I/O Contract**: Consumes Chaldea-compatible base skill/function/TD/MC tables plus user-supplied local BB mapping tables and explicit `server` + `waveTurns`; emits draft script JSON + warnings, audited independently by SHEBA for lossless round-trip export. Packaged as an ES2020 IIFE asset with SHA-256 verification for embedded QuickJS.
- **Regression Coverage**: `adapters/converter_js/test/` (P0.03 contract), P0.05 embedded QuickJS vs Node probe using `tests/fixtures/converter/synthetic_3wave_team.json`, P6.02–P6.04 tests.

### 2.4 `capture` (`Ankler-wood/fgocapture`)

- **Pinned Commit**: `a95bdce8bebcde3c59d64a0e091eee70edf0f123`
- **License**: MIT License (`LICENSE`, 1,089 bytes; transitive packaging notices in `THIRD-PARTY-NOTICES.md`)
- **Retained Notice**: `Copyright (c) 2026 Ankler-wood` (MIT License).
- **Target Files & Usage Scope**:
  - Public CLI flags (`--out`, `--only`, `--duration`, `--auto-stop`, `--list`, `--clean`) and documented output file format (`README.md`, `capture.py`, `fgo_addon.py`) behind `adapters/fgocapture/`.
  - **Excluded**: Never commits or reads `auth.json` / `auth_full.json`; never bundles unverified binaries. Note that upstream's prebuilt `FGOCapture.exe` bundles MIT/Apache/PSF components plus PyInstaller (GPL-2.0-or-later with bootloader exception) and unused mitmproxy transitive LGPL packages (`urwid` LGPL-2.1+, `ldap3` LGPL-3.0, `pydivert` LGPL-3.0); any standalone distribution must undergo P7.04 license & clean-machine review.
- **I/O Contract**: Invoked only on explicit user action with fixed argv (no shell) into an isolated task output directory; SHEBA monitors output stability (mitigating non-atomic writes in `fgo_addon.py`/`capture.py`), parses plaintext or Base64/URL-encoded JSON via whitelist mapping, and ignores credentials/logs.
- **Regression Coverage**: `adapters/fgocapture/test/` (P0.03 contract), P1.02 parser tests using `tests/fixtures/account/synthetic_cn_snapshot_*`, P1.04 fake-runner bridge tests.

## 3. Pinned Transitive Git Dependencies (from `chaldea/pubspec.lock`)

| Package | Repository | Ref / Resolved Commit SHA | Version | License | Role in SHEBA |
|---|---|---|---|---|---|
| `flutter_js` | `https://github.com/ElvynForge/flutter_js.git` | `migrate-to-spm` -> `94bb036a50ad79aa95b0a7fb67c1ddd560774f40` | `0.8.7` | `MIT` (`Copyright (c) 2019 Ábner Oliveira`) | Embedded QuickJS runtime on Windows x64 (`windows/shared/quickjs_c_bridge.dll`, 677,376 B, PE32+ x64, built 2021-04-10 from `abner/quickjs-c-bridge`, QuickJS MIT; depends on `KERNEL32.dll`, `VCRUNTIME140.dll`, `VCRUNTIME140_1.dll`, Windows UCRT). Note: `jsSetMemoryLimit` is absent from the Windows DLL export table; always keep `memoryLimit: null`. |
| `intl_utils` | `https://github.com/chaldea-center/intl_utils.git` | `2acf43f948b2058c840a08c5de9492e290215ac8` | `2.8.17` | `BSD-3-Clause` | Chaldea `dev_dependency` only; **not** used by SHEBA. |

## 4. Clean-Machine Rebuild & Upgrade Protocol

To reconstruct the read-only upstream checkouts on any clean machine strictly from `upstream/versions.json` (never floating branches):

```powershell
node tests/upstream/verify.cjs --print-rebuild
```

After cloning each pinned commit into `.local/upstream/<id>/<sha>/`, verify every SHA, license, anchor, adapter pin, and synthetic fixture digest:

```powershell
node tests/upstream/verify.cjs --require-checkouts
node --test tests/upstream/upstream.test.cjs
```

### Upgrade Procedure

1. Clone the candidate commit into a new directory `.local/upstream/<id>/<new_sha>/` without touching the current pinned checkout.
2. Diff source files and `LICENSE` / notice files; check for new submodules or transitive Git dependencies.
3. Rebuild the corresponding adapter and run all differential and negative tests using the frozen synthetic fixtures.
4. Update `upstream/versions.json`, `upstream/NOTICES.md`, `docs/handoff/03-MODULES.md` license links, adapter pin constants, and regression fixtures in a single atomic commit. On any failure, retain the previous pinned commit.
