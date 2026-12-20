# SHEBA Windows x64 Portable Packaging Guide

This guide documents the reproducible Windows x64 Release build, VC++ runtime
bundling, clean-path launch verification, and portable `userdata/` migration
workflow implemented for `P7.04`.

## 1. Building the Portable ZIP

Run the packager from the repository root using PowerShell 7.2+:

```powershell
pwsh -NoProfile -File scripts/build_windows_portable.ps1
```

Pass `-SkipTests` only when `flutter analyze` and `flutter test` have already
been executed on the exact working tree.

The script performs the following steps automatically:

1. Runs `docs/handoff/ops/Invoke-Flutter.ps1` in `app/` for `analyze --no-pub`,
   `test --no-pub`, and `build windows --release`.
2. Copies `app/build/windows/x64/runner/Release/` into a clean temporary
   `SHEBA-<version>-windows-x64/` staging folder, stripping any `*.pdb` symbols
   and runtime directories.
3. Locates Microsoft VC++ x64 redistributable CRT DLLs (`msvcp140.dll`,
   `vcruntime140.dll`, `vcruntime140_1.dll`) from
   `tools/vs_buildtools/VC/Redist/MSVC/*/x64/Microsoft.VC14*.CRT/` (or Visual
   Studio via `vswhere.exe`) and copies them beside `SHEBA.exe`.
4. Bundles `LICENSE`, `THIRD-PARTY-NOTICES.md` (copied from
   `upstream/NOTICES.md`), and `README-PORTABLE.txt`.
5. Audits the staged folder to confirm:
   - Required binaries exist: `SHEBA.exe`, `flutter_windows.dll`,
     `sqlite3.dll`, `quickjs_c_bridge.dll` (exact SHA-256
     `e2051274a1d7599d131d45b96c7cc53519a9009bf43a802b922f73031d3d3b4b`),
     VC++ CRT DLLs, and all 4 QuickJS bundle assets under
     `data/flutter_assets/packages/sheba_adapter_js_host/assets/bundles/`.
   - Zero forbidden artifacts exist: no `userdata/`, `gamedata/`, `cache/`,
     `BBChannel`, `FGOCapture`, `*.pdb`, `*.log`, or raw account/credential
     files.
6. Writes the deterministic ZIP archive to
   `artifacts/P7.04/SHEBA-0.1.0-windows-x64.zip` (gitignored) and the ordered
   file/SHA-256 manifest to `artifacts/P7.04/build-info.txt`.

## 2. Clean-Directory & Stripped-PATH Verification

To verify portability without developer tools on `PATH`:

1. Extract `SHEBA-0.1.0-windows-x64.zip` into two separate temporary folders
   outside the repository containing Chinese characters, spaces, and nested
   subdirectories.
2. Launch `SHEBA.exe` from each folder with `PATH` restricted to
   `C:\Windows\System32;C:\Windows`.
3. Confirm first boot creates isolated `userdata/sheba.db`,
   `gamedata/catalog.db`, and `cache/image_index.db` beside each `SHEBA.exe`,
   renders window title `示巴 · SHEBA`, and exits cleanly (`ExitCode = 0`).
4. Relaunch offline in the first folder to confirm cached restart succeeds and
   the second folder remains completely isolated.

## 3. Portable `userdata/` Backup & Upgrade Migration

- Before upgrading to a new portable ZIP, open **账号档案 → 导出示巴备份** to
  create a consistent `VACUUM INTO` archive with `manifest.json` (SHA-256).
- Extract the new portable ZIP into a fresh writable directory, launch
  `SHEBA.exe`, and use **账号档案 → 校验并恢复示巴备份** to preview account
  conflicts, run temporary-DB integrity + schema migration checks, and apply
  the restore atomically.
- Never place the portable folder inside a read-only directory (such as
  `C:\Program Files`); `PortableDirectoryGuard` rejects read-only targets with
  an actionable error instead of silently mixing profiles.
