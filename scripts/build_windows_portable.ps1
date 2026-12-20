# SPDX-License-Identifier: AGPL-3.0-only
# Reproducible Windows x64 portable Release packager for SHEBA (P7.04).

[CmdletBinding()]
param(
  [string]$Version = '0.1.0',
  [string]$OutputDir = '',
  [switch]$SkipTests
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$appDir = Join-Path $repoRoot 'app'
$invokeFlutter = Join-Path $repoRoot 'docs/handoff/ops/Invoke-Flutter.ps1'

if (-not (Test-Path $invokeFlutter)) {
  throw "Missing Invoke-Flutter.ps1 at $invokeFlutter"
}

if ([string]::IsNullOrWhiteSpace($OutputDir)) {
  $OutputDir = Join-Path $repoRoot 'artifacts/P7.04'
}

$expectedQuickJsSha256 = 'e2051274a1d7599d131d45b96c7cc53519a9009bf43a802b922f73031d3d3b4b'
$requiredCrtDlls = @('msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll')

function Resolve-VcRedistCrtDir {
  param([string]$Root)
  $localRedistRoot = Join-Path $Root 'tools/vs_buildtools/VC/Redist/MSVC'
  if (Test-Path $localRedistRoot) {
    $candidates = Get-ChildItem -Path $localRedistRoot -Directory |
      Sort-Object Name -Descending |
      ForEach-Object {
        Get-ChildItem -Path (Join-Path $_.FullName 'x64') -Directory -Filter 'Microsoft.VC14*.CRT' -ErrorAction SilentlyContinue
      }
    if ($candidates) {
      return ($candidates | Select-Object -First 1).FullName
    }
  }

  $vswherePaths = @(
    "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe",
    "$env:ProgramFiles\Microsoft Visual Studio\Installer\vswhere.exe"
  )
  foreach ($vswhere in $vswherePaths) {
    if (Test-Path $vswhere) {
      $instPath = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1)
      if ($instPath) {
        $redistRoot = Join-Path $instPath 'VC/Redist/MSVC'
        if (Test-Path $redistRoot) {
          $candidates = Get-ChildItem -Path $redistRoot -Directory |
            Sort-Object Name -Descending |
            ForEach-Object {
              Get-ChildItem -Path (Join-Path $_.FullName 'x64') -Directory -Filter 'Microsoft.VC14*.CRT' -ErrorAction SilentlyContinue
            }
          if ($candidates) {
            return ($candidates | Select-Object -First 1).FullName
          }
        }
      }
    }
  }

  throw 'Unable to locate Microsoft VC++ x64 redistributable CRT directory (msvcp140.dll / vcruntime140.dll / vcruntime140_1.dll).'
}

function Invoke-AppFlutter {
  param([string[]]$FlutterArgs)
  Push-Location $appDir
  try {
    & $invokeFlutter -Arguments $FlutterArgs
    if ($LASTEXITCODE -ne 0) {
      throw "Flutter command failed (exit $LASTEXITCODE): $($FlutterArgs -join ' ')"
    }
  } finally {
    Pop-Location
  }
}

Write-Host "=== [P7.04] Building SHEBA $Version Windows x64 Portable Package ==="
Invoke-AppFlutter -FlutterArgs @('analyze', '--no-pub')
if (-not $SkipTests) {
  Invoke-AppFlutter -FlutterArgs @('test', '--no-pub')
}

$buildSw = [System.Diagnostics.Stopwatch]::StartNew()
Invoke-AppFlutter -FlutterArgs @('build', 'windows', '--release')
$buildSw.Stop()
$releaseBuildSec = [Math]::Round($buildSw.Elapsed.TotalSeconds, 1)
Write-Host "Release build finished in ${releaseBuildSec}s."

$releaseDir = Join-Path $appDir 'build/windows/x64/runner/Release'
if (-not (Test-Path $releaseDir)) {
  throw "Missing Flutter Windows Release output directory: $releaseDir"
}

$crtDir = Resolve-VcRedistCrtDir -Root $repoRoot
Write-Host "Using VC++ CRT redist dir: $crtDir"

$stageParent = Join-Path ([System.IO.Path]::GetTempPath()) ("sheba_portable_stage_" + [Guid]::NewGuid().ToString('N'))
$packageFolderName = "SHEBA-$Version-windows-x64"
$stageDir = Join-Path $stageParent $packageFolderName

try {
  New-Item -ItemType Directory -Path $stageDir -Force | Out-Null

  # Copy Release runner contents excluding debug symbols (*.pdb) and runtime dirs.
  $releaseItems = Get-ChildItem -Path $releaseDir -Recurse -Force
  foreach ($item in $releaseItems) {
    $relPath = $item.FullName.Substring($releaseDir.Length).TrimStart('\', '/')
    if ($item.Extension -ieq '.pdb') {
      continue
    }
    $topSeg = ($relPath -split '[\\/]')[0]
    if ($topSeg -iin @('userdata', 'gamedata', 'cache')) {
      continue
    }
    $destPath = Join-Path $stageDir $relPath
    if ($item.PSIsContainer) {
      New-Item -ItemType Directory -Path $destPath -Force | Out-Null
    } else {
      $destParent = Split-Path -Path $destPath -Parent
      if (-not (Test-Path $destParent)) {
        New-Item -ItemType Directory -Path $destParent -Force | Out-Null
      }
      Copy-Item -LiteralPath $item.FullName -Destination $destPath -Force
    }
  }

  # Bundle Microsoft VC++ redistributable CRT DLLs beside SHEBA.exe.
  foreach ($dll in $requiredCrtDlls) {
    $srcDll = Join-Path $crtDir $dll
    if (-not (Test-Path $srcDll)) {
      throw "Required VC++ redist DLL missing: $srcDll"
    }
    Copy-Item -LiteralPath $srcDll -Destination (Join-Path $stageDir $dll) -Force
  }

  # Bundle license, third-party notices, and portable usage guide.
  Copy-Item -LiteralPath (Join-Path $repoRoot 'LICENSE') -Destination (Join-Path $stageDir 'LICENSE') -Force
  Copy-Item -LiteralPath (Join-Path $repoRoot 'upstream/NOTICES.md') -Destination (Join-Path $stageDir 'THIRD-PARTY-NOTICES.md') -Force

  $readmeContent = @(
    "SHEBA (示巴) $Version — Windows x64 Portable Package"
    ''
    '1. Quick Start'
    '   Extract this entire folder to any writable directory (Chinese paths and spaces supported)'
    '   and launch SHEBA.exe. Do NOT place it in a read-only Program Files directory.'
    ''
    '2. Portable Three-Layer Data Layout (Created Beside SHEBA.exe on First Launch)'
    '   - userdata/ : Local SQLite database (sheba.db) for account snapshots, plans, and timelines.'
    '   - gamedata/ : Read-only versioned offline game catalog cache.'
    '   - cache/    : Lazy external image cache (safe to clear anytime).'
    ''
    '3. Backup & Migration'
    '   Use Accounts -> Export SHEBA Backup (VACUUM INTO + SHA-256 manifest) before upgrading.'
    '   Never copy an active sheba.db while SHEBA.exe is running.'
    ''
    '4. External Tools Boundary'
    '   FGOCapture and BBChannel are NOT bundled with SHEBA. SHEBA only imports user-selected'
    '   export files and exports verified BB script JSON files to user-chosen directories.'
    ''
    '5. License'
    '   Licensed under AGPL-3.0-only (see LICENSE and THIRD-PARTY-NOTICES.md).'
  ) -join "`n"
  [System.IO.File]::WriteAllText(
    (Join-Path $stageDir 'README-PORTABLE.txt'),
    "$readmeContent`n",
    [System.Text.UTF8Encoding]::new($false)
  )

  # Verify all required runtime artifacts & exact QuickJS DLL SHA-256.
  $requiredRelPaths = @(
    'SHEBA.exe',
    'flutter_windows.dll',
    'sqlite3.dll',
    'quickjs_c_bridge.dll',
    'msvcp140.dll',
    'vcruntime140.dll',
    'vcruntime140_1.dll',
    'LICENSE',
    'THIRD-PARTY-NOTICES.md',
    'README-PORTABLE.txt',
    'data/flutter_assets/packages/sheba_adapter_js_host/assets/bundles/sheba_optimizer.js',
    'data/flutter_assets/packages/sheba_adapter_js_host/assets/bundles/bond_engine.js',
    'data/flutter_assets/packages/sheba_adapter_js_host/assets/bundles/converter_engine.js',
    'data/flutter_assets/packages/sheba_adapter_js_host/assets/bundles/bundle_manifest.json'
  )
  foreach ($rel in $requiredRelPaths) {
    $full = Join-Path $stageDir $rel
    if (-not (Test-Path $full)) {
      throw "Packaging audit failed — missing required file: $rel"
    }
  }

  $actualQuickJsSha = (Get-FileHash -Path (Join-Path $stageDir 'quickjs_c_bridge.dll') -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($actualQuickJsSha -ne $expectedQuickJsSha256) {
    throw "quickjs_c_bridge.dll SHA-256 mismatch: expected=$expectedQuickJsSha256 actual=$actualQuickJsSha"
  }

  # Strict forbidden-content audit across staged package.
  $allStaged = Get-ChildItem -Path $stageDir -Recurse -Force
  foreach ($entry in $allStaged) {
    $relUnix = $entry.FullName.Substring($stageDir.Length).TrimStart('\', '/').Replace('\', '/')
    if ($relUnix -match '(^|/)(userdata|gamedata|cache|bbchannel|fgocapture)(/|$)' -or
        $entry.Extension -ieq '.pdb' -or
        $entry.Extension -ieq '.log' -or
        $entry.Name -imatch 'toplogin|auth\.json|auth_full\.json') {
      throw "Packaging audit failed — forbidden artifact staged: $relUnix"
    }
  }

  # Create deterministic ZIP archive in OutputDir.
  if (-not (Test-Path $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
  }
  $zipPath = Join-Path $OutputDir "$packageFolderName.zip"
  if (Test-Path $zipPath) {
    Remove-Item -LiteralPath $zipPath -Force
  }

  Add-Type -AssemblyName System.IO.Compression
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $stagedFiles = Get-ChildItem -Path $stageDir -Recurse -File |
    Sort-Object { $_.FullName.Substring($stageDir.Length).Replace('\', '/') }

  $zipStream = [System.IO.File]::Open($zipPath, [System.IO.FileMode]::Create)
  try {
    $archive = [System.IO.Compression.ZipArchive]::new(
      $zipStream,
      [System.IO.Compression.ZipArchiveMode]::Create,
      $false
    )
    try {
      foreach ($file in $stagedFiles) {
        $relUnix = $file.FullName.Substring($stageDir.Length).TrimStart('\', '/').Replace('\', '/')
        $entryName = "$packageFolderName/$relUnix"
        [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
          $archive,
          $file.FullName,
          $entryName,
          [System.IO.Compression.CompressionLevel]::Optimal
        )
      }
    } finally {
      $archive.Dispose()
    }
  } finally {
    $zipStream.Dispose()
  }

  $zipInfo = Get-Item -LiteralPath $zipPath
  $zipSha256 = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()

  # Write ordered build-info.txt manifest beside the ZIP.
  $manifestLines = [System.Collections.Generic.List[string]]::new()
  $manifestLines.Add("SHEBA Windows x64 Portable Build Manifest")
  $manifestLines.Add("Version: $Version")
  $manifestLines.Add("ReleaseBuildSeconds: $releaseBuildSec")
  $manifestLines.Add("VcRedistCrtDir: $crtDir")
  $manifestLines.Add("ZipFile: $(Split-Path -Leaf $zipPath)")
  $manifestLines.Add("ZipBytes: $($zipInfo.Length)")
  $manifestLines.Add("ZipSha256: $zipSha256")
  $manifestLines.Add("FileCount: $($stagedFiles.Count)")
  $manifestLines.Add('')
  $manifestLines.Add('Files (ordered relative path | bytes | sha256):')
  foreach ($file in $stagedFiles) {
    $relUnix = $file.FullName.Substring($stageDir.Length).TrimStart('\', '/').Replace('\', '/')
    $sha = (Get-FileHash -Path $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    $manifestLines.Add("$relUnix | $($file.Length) | $sha")
  }
  $buildInfoPath = Join-Path $OutputDir 'build-info.txt'
  [System.IO.File]::WriteAllText(
    $buildInfoPath,
    ($manifestLines -join "`n") + "`n",
    [System.Text.UTF8Encoding]::new($false)
  )

  Write-Host "PACKAGED_ZIP=$zipPath"
  Write-Host "ZIP_BYTES=$($zipInfo.Length)"
  Write-Host "ZIP_SHA256=$zipSha256"
  Write-Host "BUILD_INFO=$buildInfoPath"
} finally {
  if (Test-Path $stageParent) {
    Remove-Item -LiteralPath $stageParent -Recurse -Force -ErrorAction SilentlyContinue
  }
}
