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
| `sheba_contracts` | `path: ../packages/contracts` | `0.1.0` | AGPL-3.0-only | Internal pure-Dart domain contract package (IDs, units, errors, request contexts, repository ports). | Internal contract layer. |
| `flutter_lints` *(dev)* | `^6.0.0` | `6.0.0` | BSD-3-Clause | Static lint baseline paired with `implementation_imports` and strict analyzer modes. | Dev-only. |

## `packages/contracts/` (`sheba_contracts`)

| Package | Constraint | Locked Version | License | Purpose | Replacement Cost |
|---|---|---|---|---|---|
| `lints` *(dev)* | `^6.0.0` | `6.1.0` | BSD-3-Clause | Pure-Dart lint baseline (zero Flutter SDK dependency). | Dev-only. |
| `test` *(dev)* | `^1.26.0` | `1.34.0` | BSD-3-Clause | Unit test runner for pure-Dart contracts. | Dev-only. |

## Deliberately Omitted Dependencies (P0.02)

- **No third-party state management / DI / router packages**: uses Flutter SDK `ChangeNotifier`/`ValueNotifier` + `ListenableBuilder`, explicit constructor DI via `AppDependencies`, and single state-driven shell routing.
- **No `cupertino_icons`**: removed from default Flutter template (unused on Windows desktop).
- **No `sqlite3_flutter_libs`**: deprecated/EOL; replaced natively by `sqlite3` v3.x build hooks.
