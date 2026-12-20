# SHEBA End-to-End Acceptance Scenarios (S01–S12)

This directory documents the repeatable cross-module acceptance matrix defined
in `docs/handoff/01-ROADMAP.md` § P7.01.

## Running the Automated Suite

All 12 scenarios (`S01`–`S12`) execute against fresh, isolated temporary SQLite
databases and portable directories (`userdata/`, `gamedata/`, `cache/`) using
synthetic anonymous fixtures (zero real user accounts, zero credentials, zero
network calls).

```powershell
Set-Location app
pwsh -NoProfile -Command "& '..\docs\handoff\ops\Invoke-Flutter.ps1' -Arguments @('test','-r','expanded','test/scenarios/s01_s12_acceptance_test.dart')"
```

The matching integration entry point lives at
`app/integration_test/s01_s12_integration_test.dart`.

## Scenario Coverage Matrix

| ID | Scope | Verified Modules |
|---|---|---|
| S01 | Same-name CN/JP accounts, duplicate import dedup, distinct tabs | `account`, `app` (`WorkspaceController`) |
| S02 | S02 inventory reconciliation (`80 -> 105 -> 105`, `Q=100`, `rem=75/75`) | `material`, `optimizer` (`ExecutionReplanEngine`) |
| S03 | 3 events (unchecked / missing Chaldea stats / valid) | `game_data`, `material`, `optimizer` |
| S04 | Locked frontline & CE + 2 candidate teams + adjustable backline | `bond`, `optimizer`, `solver_js` (QuickJS) |
| S05 | Box return, expiring tea, 2 windows (0-AP vs funded start) | `optimizer`, `solver_js` (QuickJS), `IndependentPlanVerifier` |
| S06 | Locked bond cap + dreamfire advisory vs confirmed unlock | `bond`, `quartz` |
| S07 | 2 banners + bond reward + fixed-seed summon sim isolation | `quartz`, `bond` |
| S08 | Lock `500`, completed `200`, shortfall `300`, explicit unlock & re-sync | `optimizer`, `solver_js` (QuickJS), `ConflictExplainer` |
| S09 | Shared team import, diff, editable copy, min-roll (`900`) replay | `battle`, `chaldea_laplace` |
| S10 | `2+1+1` BB script, unknown fields, atomic export & re-import | `script` (`BbScriptDocument`, `BbScriptExporter`) |
| S11 | Corrupt catalog rollback, aborted sync, rapid account switch | `game_data`, `fgocapture`, `optimizer`, `app` |
| S12 | Fresh portable first-boot, offline restart, backup & restore | `account` (`PortableDatabaseManager`), `game_data`, `app` |

## Automated vs User-External Boundary

Automated synthetic fixtures verify internal correctness and offline behavior
only. User-operated external binaries (`FGOCapture.exe` live capture and
third-party `BBChannel` import/execution) are tracked separately as
`NOT_RUN_USER_EXTERNAL` until verified on a real user environment.
