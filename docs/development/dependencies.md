# SHEBA Direct Dependencies

This ledger tracks every direct pub dependency introduced into `app/` and
`packages/*`, along with its pinned lockfile version, license, Windows x64
verification status, rationale, and replacement cost.

## `app/` (`sheba`)

| Package | Constraint | Locked Version | License | Purpose | Replacement Cost |
|---|---|---|---|---|---|
| `material_ui` | `^1.1.0` | `1.14.0` | BSD-3-Clause | Official standalone Flutter Material library (required in Flutter 3.50.0 where `package:flutter/material.dart` is deprecated). | Low (official Flutter UI kit). |
| `sqlite3` | `^3.0.0` | `3.9.3` | MIT (SQLite C engine: Public Domain) | Desktop SQLite FFI engine with Dart Native Assets (`hook/build.dart` fetches SHA-256-verified Windows x64 `sqlite3.dll` and bundles via `app/windows/CMakeLists.txt`). Supports transactions, ordered migrations, WAL mode, and `VACUUM INTO` backups. | Low (fully encapsulated behind `StoragePort` in `app/lib/data/sqlite_storage.dart`). |
| `path` | `^1.9.1` | `1.9.1` | BSD-3-Clause | Platform-safe path joining for portable `userdata/` database paths and tests. | Trivial. |
| `sheba_account` | `path: ../packages/account` | `0.1.0` | AGPL-3.0-only | Three-layer account identity (`AccountKey` <-> `(region, channel, gameUserId)`), SQLite v3 migration, immutable Layer-2 snapshots, Layer-3 plan revisions & idempotent executions, and `VACUUM INTO` verified portability archives. | Internal domain package. |
| `sheba_adapter_bond_js` | `path: ../adapters/bond_js` | `0.1.0` | AGPL-3.0-only (upstream `fgo-bond-planner`: AGPL-3.0) | Contract pins and formal-mode config/output sanitizer (`BondFormalConfigSanitizer`) for pinned `Gulzar2000/fgo-bond-planner@7be84bf`. Zero external runtime pub deps. | Internal adapter layer. |
| `sheba_adapter_chaldea_data` | `path: ../adapters/chaldea_data` | `0.1.0` | AGPL-3.0-only | Adapter parsing pinned Chaldea `980ee5c` dataset manifests/shards and `dart:io` HTTP transport (zero live `AtlasApi` calls). | Internal adapter layer. |
| `sheba_adapter_chaldea_laplace` | `path: ../adapters/chaldea_laplace` | `0.1.0` | AGPL-3.0-only (upstream Chaldea Laplace: AGPL-3.0) | Offline 113-file Chaldea Laplace battle simulator adapter (`LaplaceBattleEngineAdapter`) executing minimum-roll (`random = 900`) verification with zero live network calls (0 new external pub deps). | Internal adapter layer. |
| `sheba_adapter_fgocapture` | `path: ../adapters/fgocapture` | `0.1.0` | AGPL-3.0-only (upstream CLI reference: MIT, external binary not bundled) | Isolated file-bridge adapter for user-configured standalone FGOCapture executable (`FgoCaptureOutputLocator`, `ProcessFgoCaptureRunner`, `FgoCaptureSyncCoordinator`). Zero external pub dependencies beyond `sheba_contracts`. | Internal adapter layer. |
| `sheba_adapter_js_host` | `path: ../adapters/js_host` | `0.1.0` | AGPL-3.0-only (QuickJS C bridge DLL: MIT) | Embedded Windows x64 QuickJS FFI host (`hook/build.dart` Dart Native Assets bundling SHA-256-verified `quickjs_c_bridge.dll` from pinned `ElvynForge/flutter_js@94bb036a50ad79aa95b0a7fb67c1ddd560774f40` without Flutter plugin symlinks) + verified built-in JS assets (`sheba_optimizer.js`, `bond_engine.js`, `converter_engine.js`). | Low (encapsulated behind `JsHostPort` in `adapters/js_host/`). |
| `sheba_adapter_solver_js` | `path: ../adapters/solver_js` | `0.1.0` | AGPL-3.0-only (QuickJS C bridge DLL: MIT) | Wires `QuickJsSolverWorker` into the desktop workspace for background `SHEBA.solveJSON` and `SHEBA.curve` execution via `QuickJsHost` (0 new external pub deps). | Internal adapter layer. |
| `sheba_battle` | `path: ../packages/battle` | `0.1.0` | AGPL-3.0-only | Pure-Dart immutable `BattleScenario`, `MinimumRollEnforcer`, `BattleTurnVerifier`, and shared `BattleTimeline` / `BattleTimelineEditor` (0 new external pub deps). | Internal domain package. |
| `sheba_bond` | `path: ../packages/bond` | `0.1.0` | AGPL-3.0-only | Pure-Dart shared-bond resolution, verified unlocked cap enforcement (`exceedCount`, Mash `5+exceed`), canonical `bond/<groupId>/<rank>` threshold rewards, formal-mode bond planning, and isolated read-only dreamfire advisories (depends only on `sheba_contracts`). | Internal domain package. |
| `sheba_contracts` | `path: ../packages/contracts` | `0.1.0` | AGPL-3.0-only | Internal pure-Dart domain contract package (IDs, units, errors, request contexts, repository ports). | Internal contract layer. |
| `sheba_game_data` | `path: ../packages/game_data` | `0.1.0` | AGPL-3.0-only | Versioned read-only game data catalog, atomic staging/pointer-swap updater, rollback/pin retention, event stats gate, and lazy image cache. | Internal domain package. |
| `sheba_material` | `path: ../packages/material` | `0.1.0` | AGPL-3.0-only | Pure-Dart servant/class-score upgrade cost calculator, unified material demand lines (`development_prefill` + `manual`), and S02 snapshot inventory reconciliation (zero external runtime pub deps). | Internal domain package. |
| `sheba_optimizer` | `path: ../packages/optimizer` | `0.1.0` | AGPL-3.0-only | Pure-Dart optimizer compiler, schema pre-validator, 7-tuple `SolverJobCoordinator`, multi-window/reward/replay engines, run locks, segmented apple constraints, and counterfactual `ConflictExplainer` (0 new external pub deps). | Internal domain package. |
| `sheba_quartz` | `path: ../packages/quartz` | `0.1.0` | AGPL-3.0-only | Pure-Dart server-time region calendar (`CN UTC+8 04:00`, `JP UTC+9 04:00`), integer quartz/ticket/apple ledger, chronological multi-banner deduction, and cycle-free bidirectional bond linkage (depends only on `sheba_contracts`). | Internal domain package. |
| `sheba_script` | `path: ../packages/script` | `0.1.0` | AGPL-3.0-only | Pure-Dart BBChannel export-only script converter, lossless `BbScriptDocument`, patch-only advanced strategies, versioned templates, and 2x round-trip verifier (0 new external pub deps). | Internal domain package. |
| `crypto` *(dev)* | `^3.0.6` | `3.0.8` | BSD-3-Clause | MD5/SHA-256 fixture generation in P0.07 catalog shell integration tests. | Dev-only. |
| `flutter_lints` *(dev)* | `^6.0.0` | `6.0.0` | BSD-3-Clause | Static lint baseline paired with `implementation_imports` and strict analyzer modes. | Dev-only. |

## `adapters/js_host/` (`sheba_adapter_js_host`)

| Package | Constraint | Locked Version | License | Purpose | Replacement Cost |
|---|---|---|---|---|---|
| `ffi` | `^2.2.0` | `2.2.0` | BSD-3-Clause | Native UTF-8 & C heap allocation helpers for QuickJS FFI calls inside worker isolate. | Low. |
| `hooks` | `^2.2.0` | `2.2.0` | BSD-3-Clause | Official Dart 3.14 build hooks framework for bundling `quickjs_c_bridge.dll` without Windows plugin symlinks. | Low (SDK standard). |
| `code_assets` | `^2.2.0` | `2.2.0` | BSD-3-Clause | Declares bundled Windows x64 `CodeAsset` for `@Native` QuickJS bindings (`app/windows/CMakeLists.txt` copies `native_assets/windows/` beside `SHEBA.exe`). | Low (SDK standard). |
| `crypto` | `^3.0.6` | `3.0.8` | BSD-3-Clause | SHA-256 verification of `quickjs_c_bridge.dll` at build time and built-in JS bundles at load time. | Low. |
| `quickjs_c_bridge.dll` *(Native Asset, not in Git)* | pinned `ElvynForge/flutter_js@94bb036a50ad79aa95b0a7fb67c1ddd560774f40` | `677,376` B, SHA-256 `e2051274a1d7599d131d45b96c7cc53519a9009bf43a802b922f73031d3d3b4b` | MIT | Windows x64 QuickJS runtime binary (same binary used by locked Chaldea `980ee5c` via `flutter_js` v0.8.7); loaded via Dart Native Assets instead of Flutter plugin symlinks. | Low (encapsulated behind `quickjs_bindings.dart` + `QuickJsHost`). |

## `packages/account/` (`sheba_account`)

| Package | Constraint | Locked Version | License | Purpose | Replacement Cost |
|---|---|---|---|---|---|
| `sqlite3` | `^3.0.0` | `3.9.3` | MIT (SQLite C engine: Public Domain) | Standalone `StoragePort` adapter and temp-DB `PRAGMA integrity_check` verification during portable restore. | Low (behind `StoragePort`). |
| `crypto` | `^3.0.6` | `3.0.8` | BSD-3-Clause | Deterministic UUIDv5-style `AccountKey` derivation, normalized snapshot content SHA-256 deduplication, and portable archive manifest checksums. | Low. |
| `path` | `^1.9.1` | `1.9.1` | BSD-3-Clause | Safe cross-directory path construction for portable archive export/restore. | Trivial. |
| `lints` / `test` *(dev)* | `^6.0.0` / `^1.26.0` | `6.1.0` / `1.34.0` | BSD-3-Clause | Pure-Dart linting and P1.01 account storage test suite. | Dev-only. |

## `packages/contracts/` (`sheba_contracts`)

| Package | Constraint | Locked Version | License | Purpose | Replacement Cost |
|---|---|---|---|---|---|
| `lints` *(dev)* | `^6.0.0` | `6.1.0` | BSD-3-Clause | Pure-Dart lint baseline (zero Flutter SDK dependency). | Dev-only. |
| `test` *(dev)* | `^1.26.0` | `1.34.0` | BSD-3-Clause | Unit test runner for pure-Dart contracts. | Dev-only. |

## `packages/game_data/` (`sheba_game_data`) & `adapters/chaldea_data/` (`sheba_adapter_chaldea_data`)

| Package | Constraint | Locked Version | License | Purpose | Replacement Cost |
|---|---|---|---|---|---|
| `sqlite3` | `^3.0.0` | `3.9.3` | MIT (SQLite C engine: Public Domain) | Separate read-only catalog registry (`gamedata/catalog.db`) and lazy image index (`cache/image_index.db`). | Low (isolated inside `GameDataCatalogStore` / `LazyImageCache`). |
| `crypto` | `^3.0.6` | `3.0.8` | BSD-3-Clause | Local SHA-256 content-addressed blob digests and upstream MD5 transfer-integrity checks. | Low. |
| `path` | `^1.9.1` | `1.9.1` | BSD-3-Clause | Safe cross-directory portable path construction for `gamedata/` and `cache/`. | Trivial. |
| `lints` / `test` *(dev)* | `^6.0.0` / `^1.26.0` | `6.1.0` / `1.34.0` | BSD-3-Clause | Pure-Dart linting and 10-case P0.07 unit test suite. | Dev-only. |

## `adapters/fgocapture/` (`sheba_adapter_fgocapture`)

| Package | Constraint | Locked Version | License | Purpose | Replacement Cost |
|---|---|---|---|---|---|
| `sheba_contracts` | `path: ../../packages/contracts` | `0.1.0` | AGPL-3.0-only | Shared structured error and contract primitives (zero external runtime pub deps). | Internal contract layer. |
| `lints` / `test` *(dev)* | `^6.0.0` / `^1.26.0` | `6.1.0` / `1.34.0` | BSD-3-Clause | Pure-Dart linting and P1.04 FakeRunner 6-case bridge test suite. | Dev-only. |

## `packages/material/` (`sheba_material`)

| Package | Constraint | Locked Version | License | Purpose | Replacement Cost |
|---|---|---|---|---|---|
| `sheba_contracts` | `path: ../contracts` | `0.1.0` | AGPL-3.0-only | Shared IDs, `DataPresence<T>`, and structured `ShebaError` primitives (zero external runtime pub deps). | Internal contract layer. |
| `sheba_game_data` | `path: ../game_data` | `0.1.0` | AGPL-3.0-only | Read-only indexed `DataCatalog` (`CatalogServant` upgrade tables & `CatalogClassBoard` squares). | Internal domain package. |
| `lints` / `test` *(dev)* | `^6.0.0` / `^1.26.0` | `6.1.0` / `1.34.0` | BSD-3-Clause | Pure-Dart linting and P2.02 upgrade-cost / demand / reconciliation unit test suite. | Dev-only. |

## `packages/bond/` (`sheba_bond`) & `adapters/bond_js/` (`sheba_adapter_bond_js`)

| Package | Constraint | Locked Version | License | Purpose | Replacement Cost |
|---|---|---|---|---|---|
| `sheba_contracts` | `path: ../contracts` / `../../packages/contracts` | `0.1.0` | AGPL-3.0-only | Shared IDs, `DataPresence<T>`, `ProjectedBondRewardEvent`, `RequestContext`, and `ShebaError` primitives (zero external runtime pub deps). | Internal contract layer. |
| `lints` / `test` *(dev)* | `^6.0.0` / `^1.26.0` | `6.1.0` / `1.34.0` | BSD-3-Clause | Pure-Dart linting and P3.01/P3.02 unlocked bond cap, formation, candidate segment, sanitizer, and formal-mode parity test suites. | Dev-only. |

## `packages/quartz/` (`sheba_quartz`)

| Package | Constraint | Locked Version | License | Purpose | Replacement Cost |
|---|---|---|---|---|---|
| `sheba_contracts` | `path: ../contracts` | `0.1.0` | AGPL-3.0-only | Shared IDs, `ProjectedBondRewardEvent`, `BondQuartzTargetRequest`, and `ShebaError` primitives (zero external runtime pub deps; cycle-free from `packages/bond`). | Internal contract layer. |
| `lints` / `test` *(dev)* | `^6.0.0` / `^1.26.0` | `6.1.0` / `1.34.0` | BSD-3-Clause | Pure-Dart linting and P3.03 server calendar, integer quartz ledger, chronological banner deduction, and bond linkage test suite. | Dev-only. |

## `packages/optimizer/` (`sheba_optimizer`)

| Package | Constraint | Locked Version | License | Purpose | Replacement Cost |
|---|---|---|---|---|---|
| `crypto` | `^3.0.6` | `3.0.8` | BSD-3-Clause | Deterministic SHA-256 `inputHash` computation over canonical schema-v1 solver JSON. | Low. |
| `sheba_contracts` / `sheba_game_data` / `sheba_material` / `sheba_bond` | `path: ../...` | `0.1.0` | AGPL-3.0-only | Compiles verified P1–P3 domain inputs into canonical schema-v1 `sheba.js` requests with strict schema pre-validation, per-item `FixedScaleTable`, off-solver byproducts, bidirectional lookup, and `SolverJobCoordinator` 7-tuple request isolation (zero `sheba_account`, zero Flutter). | Internal domain packages. |
| `lints` / `test` *(dev)* | `^6.0.0` / `^1.26.0` | `6.1.0` / `1.34.0` | BSD-3-Clause | Pure-Dart linting and P4.01/P4.02 compiler, validator, and coordinator test suites (coexists alongside `src/sheba.js` and `test/*.test.cjs`). | Dev-only. |

## `adapters/solver_js/` (`sheba_adapter_solver_js`)

| Package | Constraint | Locked Version | License | Purpose | Replacement Cost |
|---|---|---|---|---|---|
| `sheba_adapter_js_host` | `path: ../js_host` | `0.1.0` | AGPL-3.0-only (QuickJS DLL: MIT) | Executes SHA-256-pinned `sheba_optimizer.js` inside a dedicated background `QuickJsHost` worker Isolate via safe `callJSON` (zero `eval`), with clean Isolate recycle on cancel/timeout. | Internal adapter layer. |
| `sheba_contracts` / `sheba_optimizer` | `path: ../../packages/...` | `0.1.0` | AGPL-3.0-only | Implements `SolverWorkerPort` (`QuickJsSolverWorker`) for `solve` and `curve` with strict schema pre-validation and structured `ShebaError` mapping (0 new external pub deps). | Internal adapter layer. |
| `flutter_lints` / `flutter_test` *(dev)* | `^6.0.0` / SDK | `6.0.0` / SDK | BSD-3-Clause | Flutter linting and Windows x64 QuickJS vs Node CJS parity tests. | Dev-only. |

## `packages/battle/` (`sheba_battle`)

| Package | Constraint | Locked Version | License | Purpose | Replacement Cost |
|---|---|---|---|---|---|
| `sheba_contracts` / `sheba_game_data` | `path: ../contracts` / `../game_data` | `0.1.0` | AGPL-3.0-only | Pure-Dart immutable `BattleScenario`, `BattleEnginePort`, `BattleTraceStep`, single-queue `BattleSessionCoordinator`, `MinimumRollEnforcer`, `BattleTurnVerifier`, shared `BattleTimeline`/`BattleTimelineEditor`, and P6.01 `BattleShareParser`/`LocalSharedTeamProvider`/`TeamAccountDiffEngine` (zero Flutter, zero Chaldea upstream imports, 0 new external pub deps). | Internal domain package. |
| `lints` / `test` *(dev)* | `^6.0.0` / `^1.26.0` | `6.1.0` / `1.34.0` | BSD-3-Clause | Pure-Dart linting and P5.01–P6.01 battle/timeline/shared-team unit test suites. | Dev-only. |

## `packages/script/` (`sheba_script`)

| Package | Constraint | Locked Version | License | Purpose | Replacement Cost |
|---|---|---|---|---|---|
| `sheba_contracts` / `sheba_battle` / `sheba_adapter_converter_js` | `path: ../contracts` / `../battle` / `../../adapters/converter_js` | `0.1.0` | AGPL-3.0-only | Pure-Dart BBChannel export-only script converter, region-scoped read-only `ConverterMappingContext`, P5 timeline projector, and independent per-action `ExportAuditEngine` (zero Flutter, zero external runner execution, 0 new external pub deps). | Internal domain package. |
| `lints` / `test` *(dev)* | `^6.0.0` / `^1.26.0` | `6.1.0` / `1.34.0` | BSD-3-Clause | Pure-Dart linting and P6.02 4-servant golden, wave-turn, cross-region, and audit test suite. | Dev-only. |

## Deliberately Omitted Dependencies (P0.02)

- **No third-party state management / DI / router packages**: uses Flutter SDK `ChangeNotifier`/`ValueNotifier` + `ListenableBuilder`, explicit constructor DI via `AppDependencies`, and single state-driven shell routing.
- **No `cupertino_icons`**: removed from default Flutter template (unused on Windows desktop).
- **No `sqlite3_flutter_libs`**: deprecated/EOL; replaced natively by `sqlite3` v3.x build hooks.
