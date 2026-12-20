# Changelog

All notable changes to **SHEBA (示巴)** are documented in this file.

## [0.1.0] — Initial Windows x64 Portable Desktop Delivery (Phases P0–P7, 38/38 Steps)

### Phase 0 — Foundation, Toolchain, Upstream Pins & Desktop Shell (`P0.01`–`P0.07`)
- Verified isolated Windows x64 Flutter `3.50.0` / Dart `3.14.0` + VS Build Tools `18.13.2` / MSVC `14.52` / Win11 SDK `26100` / CMake `4.3.1` toolchain.
- Established layered workspace architecture (`packages/`, `adapters/`, `app/`) with strict `implementation_imports` and zero external state-management or router bloat.
- Pinned 4 upstream repositories (`chaldea`, `fgo-bond-planner`, `chaldea2bb`, `fgocapture`) in `upstream/versions.json` and `upstream/NOTICES.md` with reproducible offline verification (`tests/upstream/verify.cjs`).
- Extracted 113-file offline Chaldea Laplace core (`adapters/chaldea_laplace`) matching unmodified upstream golden trace with `0` diff under strict offline `HttpOverrides`.
- Built Windows x64 embedded QuickJS FFI host (`adapters/js_host`) via Dart Native Assets bundling SHA-256-verified `quickjs_c_bridge.dll` and 3 ES2020 domain bundles (`sheba_optimizer.js`, `bond_engine.js`, `converter_engine.js`), matching Node field-for-field.
- Implemented SHEBA light/dark WCAG AA design system, multi-tab isolated workspace (`Ctrl+K`, `Ctrl+Tab`, `Ctrl+W`, `Ctrl+Shift+T`, `Ctrl+S`, `Ctrl+Z`, `F6`), and versioned offline game data catalog (`packages/game_data`) with atomic staging, rollback, and lazy image cache.

### Phase 1 — Three-Layer Storage, Account Identity & Capture Bridge (`P1.01`–`P1.04`)
- Implemented `packages/account` with deterministic opaque `AccountKey <-> (region, channel, gameUserId)`, SQLite `v1 -> v2 -> v3` migrations, immutable Layer-2 snapshots (`DataPresent(0)` vs `DataMissing` vs `DataInherited`), Layer-3 plan revisions & idempotent executions, and `VACUUM INTO` portability archives.
- Added bounded streaming capture parser/validator (`<= 32 MiB` raw, `<= 48 MiB` decoded, depth `<= 32`), net-change snapshot diff (`净变动`), account report, and isolated read-only `FGOCapture` file-bridge (`adapters/fgocapture`, no bundled binary).

### Phase 2 — Game Catalog Dex, Material Demand & Event Rewards (`P2.01`–`P2.04`)
- Built 1,000+ virtualized Roster Dex (`图鉴`), exact BigInt `RationalQuantity` math, stateless `UpgradeCostCalculator`, unified `DemandLine` with S02 non-double-counted inventory reconciliation (`packages/material`), Chaldea-verified event drop scope gating, and replayable event shop/point/lottery/cashflow state machine.

### Phase 3 — Unlocked Bond Caps, Team Templates, Quartz Ledger & Summon Sim (`P3.01`–`P3.04`)
- Implemented `packages/bond` enforcing verified unlocked bond caps (`10+exceed`, Mash `5+exceed`), formal-mode zero-unconfirmed-dreamfire guard, 6-slot `TeamTemplate` with CE multiset & COST validator, Pareto candidate segments, and isolated read-only dreamfire advisories.
- Implemented `packages/quartz` with CN (`UTC+8 04:00`) / JP (`UTC+9 04:00`) server calendars, integer multi-currency quartz/ticket/apple ledger, chronological multi-banner deduction, cycle-free bidirectional bond linkage, and deterministic Mulberry32 multi-banner summon simulator.

### Phase 4 — Joint Optimizer, QuickJS Worker, Acceleration & Replanning (`P4.01`–`P4.07`)
- Built pure-Dart `packages/optimizer` (`OptimizerInputBuilder`, `SolverSchemaValidator`, 7-tuple `SolverJobCoordinator`, `WindowCompiler`, `RewardCompiler`, `CashflowReplayVerifier`, `PlanConstraintCompiler`, `ConflictExplainer`, `IndependentPlanVerifier`, `AnytimeSolverAccelerator`, `ExecutionReplanEngine`) and `adapters/solver_js` (`QuickJsSolverWorker`).
- Wired all 4 solver modes (`save`, `material`, `bond`, `balanced`), discrete budget curves, switch-loss delta, side-by-side comparison, execution progress ledger, and snapshot replanning into the desktop workspace.

### Phase 5 — Offline Laplace Battle Boundary, Minimum-Roll & Shared Timeline (`P5.01`–`P5.03`)
- Created pure-Dart `packages/battle` (`BattleScenario`, `BattleSessionCoordinator`, `MinimumRollEnforcer`, `BattleTurnVerifier`, `BattleTimeline`, `BattleTimelineEditor`) wired to offline 113-file `LaplaceBattleEngineAdapter`.
- Delivered desktop `战斗` (`ShellRoute.battle`) workspace with 0-based internal / 1-based display shared timeline editor, Order Change live-slot re-targeting, undo/redo, dual-draft tabs, `templateRevision` staleness alerts, and live minimum-roll (`random = 900`) verification.

### Phase 6 — Shared Teams & Export-Only BB Script Interop (`P6.01`–`P6.04`)
- Added `BattleShareParser` (JSON / `?data=` URL / `G` / `H4s` with `2 MiB` streaming gunzip cap), offline `LocalSharedTeamProvider`, and read-only `TeamAccountDiffEngine` (`原配 / 我的账号`) with immutable original fingerprints.
- Created pure-Dart `packages/script` (`ConverterMappingContext`, `BbScriptConverter`, `ExportAuditEngine`, lossless `BbScriptDocument` rejecting duplicate keys, patch-only `BbStrategyPatcher`, `BbTemplateEngine`, `BbRoundTripVerifier`, atomic `BbScriptExporter`, and 4-track `BbCompatibilityLedger`) integrated into desktop `战斗`.

### Phase 7 — E2E Matrix, Portability Drills, Visual/Perf Review & Release Packaging (`P7.01`–`P7.05`)
- Added repeatable offline `S01`–`S12` acceptance suite (`app/test/scenarios/s01_s12_acceptance_test.dart`).
- Extended `PortableDatabaseManager` with versioned `entries`/`accountSummaries`, `inspectRestoreArchive` (`RestoreConflictPreview`), explicit-confirmation `applyRestore` (`v1 -> v3` migration + rollback), `PortableDirectoryGuard`, and desktop backup/restore UI.
- Verified 8-route × 5 responsive/DPI/theme matrix (`40` cells, fixing 1.5x `RosterDexView` `itemExtent` overflow), copy-hygiene sweep, and real cold/warm performance benchmarks.
- Delivered reproducible Windows x64 Release packager (`scripts/build_windows_portable.ps1`), packaging guide (`docs/development/packaging.md`), user guide (`docs/user/guide.md`), and stripped-PATH CJK/space/long-path dual-directory launch verification.

### Known Verification Boundaries
- Automated tests, offline Laplace/QuickJS parity, and stripped-PATH portable launch checks are verified on Windows 11 Build `26300` (x64).
- Separate physical clean-machine testing is recorded as `NOT_RUN_SEPARATE_CLEAN_MACHINE`.
- Live third-party `FGOCapture.exe` capture and external `BBChannel` import/execution are user-operated outside SHEBA (`NOT_RUN_USER_EXTERNAL`).

### Licensing & Notices
- SHEBA source code: `AGPL-3.0-only` ([LICENSE](LICENSE)).
- Third-party upstream pins and native runtime notices: [upstream/NOTICES.md](upstream/NOTICES.md) and [docs/development/dependencies.md](docs/development/dependencies.md).
