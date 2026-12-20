// SPDX-License-Identifier: AGPL-3.0-only
// Repeatable, read-only Windows x64 toolchain & repository preflight for SHEBA (P0.01).
// Never modifies global system settings, registry, PATH, or Git state.
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const cp = require('node:child_process');
const https = require('node:https');

const EXPECTED_ORIGIN = 'https://github.com/Sakauma/SHEBA.git';
const EXPECTED_BRANCH = 'main';
const REQUIRED_NODE_MAJOR = 22;
const REQUIRED_PWSH_MIN = [7, 2, 0];
const LOCAL_ONLY_DIRS = ['tools', '.local', 'artifacts', 'archive'];

function parseSemver(raw) {
  const m = String(raw || '').trim().match(/v?(\d+)\.(\d+)(?:\.(\d+))?/);
  if (!m) return null;
  return [Number(m[1]), Number(m[2]), Number(m[3] || 0)];
}

function compareSemver(a, b) {
  for (let i = 0; i < 3; i += 1) {
    const diff = (a[i] || 0) - (b[i] || 0);
    if (diff !== 0) return diff;
  }
  return 0;
}

function normalizePath(p) {
  return path.resolve(p).replace(/\\/g, '/').toLowerCase();
}

function sha256File(filePath) {
  const hash = crypto.createHash('sha256');
  const fd = fs.openSync(filePath, 'r');
  const buf = Buffer.allocUnsafe(4 * 1024 * 1024);
  try {
    let bytesRead = 0;
    while ((bytesRead = fs.readSync(fd, buf, 0, buf.length, null)) > 0) {
      hash.update(buf.subarray(0, bytesRead));
    }
  } finally {
    fs.closeSync(fd);
  }
  return hash.digest('hex').toLowerCase();
}

function spawnChecked(exe, args, options = {}) {
  const r = cp.spawnSync(exe, args, {
    cwd: options.cwd,
    encoding: 'utf8',
    shell: false,
    windowsHide: true,
    timeout: options.timeout || 60000,
    env: options.env || process.env,
  });
  return {
    ok: !r.error && r.status === 0,
    status: r.status,
    stdout: (r.stdout || '').trim(),
    stderr: (r.stderr || '').trim(),
    error: r.error ? r.error.message : null,
  };
}

function evaluateHostRuntime({ platform, arch, nodeVersion, pwshVersion }) {
  const issues = [];
  if (platform !== 'win32') issues.push(`unsupported platform: ${platform} (expected win32)`);
  if (arch !== 'x64') issues.push(`unsupported arch: ${arch} (expected x64)`);
  const parsedNode = parseSemver(nodeVersion);
  if (!parsedNode || parsedNode[0] < REQUIRED_NODE_MAJOR) {
    issues.push(`Node.js >= ${REQUIRED_NODE_MAJOR}.0.0 required, got ${nodeVersion || 'missing'}`);
  }
  const parsedPwsh = parseSemver(pwshVersion);
  if (!parsedPwsh || compareSemver(parsedPwsh, REQUIRED_PWSH_MIN) < 0) {
    issues.push(`PowerShell >= 7.2.0 required, got ${pwshVersion || 'missing'}`);
  }
  return {
    id: 'host_runtime',
    status: issues.length === 0 ? 'PASS' : 'FAIL',
    details: { platform, arch, nodeVersion, pwshVersion },
    issues,
  };
}

function evaluateGitRepo({
  repoRoot,
  topLevel,
  branch,
  expectedBranch = EXPECTED_BRANCH,
  allowAnyBranch = false,
  fetchUrls,
  pushUrls,
  expectedOrigin = EXPECTED_ORIGIN,
  trackedLocalFiles,
  ignoredMap,
}) {
  const issues = [];
  if (!topLevel || normalizePath(topLevel) !== normalizePath(repoRoot)) {
    issues.push(`git top-level mismatch: expected ${repoRoot}, got ${topLevel || 'none'}`);
  }
  if (!allowAnyBranch && branch !== expectedBranch) {
    issues.push(`branch mismatch: expected ${expectedBranch}, got ${branch || 'detached'}`);
  }
  const cleanFetch = (fetchUrls || []).filter(Boolean);
  const cleanPush = (pushUrls || []).filter(Boolean);
  if (cleanFetch.length !== 1 || cleanFetch[0] !== expectedOrigin) {
    issues.push(`origin fetch URL mismatch: expected [${expectedOrigin}], got [${cleanFetch.join(', ')}]`);
  }
  if (cleanPush.length !== 1 || cleanPush[0] !== expectedOrigin) {
    issues.push(`origin push URL mismatch: expected [${expectedOrigin}], got [${cleanPush.join(', ')}]`);
  }
  if ((trackedLocalFiles || []).length > 0) {
    issues.push(`local-only directories contain tracked files: ${trackedLocalFiles.slice(0, 5).join(', ')}`);
  }
  for (const dir of LOCAL_ONLY_DIRS) {
    if (!ignoredMap || ignoredMap[dir] !== true) {
      issues.push(`local-only directory is not gitignored: ${dir}/`);
    }
  }
  return {
    id: 'git_repository',
    status: issues.length === 0 ? 'PASS' : 'FAIL',
    details: {
      branch,
      originFetch: cleanFetch,
      originPush: cleanPush,
      ignoredDirs: ignoredMap || {},
    },
    issues,
  };
}

function evaluateFlutterToolchain({
  pin,
  flutterBatExists,
  nestedFlutterExists,
  flutterHead,
  dartVersion,
  zipPresent,
  zipSha256,
  zipHashSkipped = false,
  flutterVersionOutput,
}) {
  const issues = [];
  const expected = pin.windows.flutter;
  if (!flutterBatExists) issues.push('missing tools/flutter/bin/flutter.bat');
  if (nestedFlutterExists) issues.push('invalid nested SDK directory detected: tools/flutter/flutter');
  if (flutterHead !== expected.commit) {
    issues.push(`tools/flutter HEAD mismatch: expected ${expected.commit}, got ${flutterHead || 'missing'}`);
  }
  if (dartVersion !== expected.dart) {
    issues.push(`Dart SDK version mismatch: expected ${expected.dart}, got ${dartVersion || 'missing'}`);
  }
  if (zipPresent && !zipHashSkipped) {
    if (!zipSha256 || zipSha256.toLowerCase() !== expected.sha256.toLowerCase()) {
      issues.push(`flutter archive SHA-256 mismatch: expected ${expected.sha256}, got ${zipSha256 || 'missing'}`);
    }
  }
  if (flutterVersionOutput !== null && flutterVersionOutput !== undefined) {
    const shortCommit = expected.commit.slice(0, 10);
    if (!flutterVersionOutput.includes(`Flutter ${expected.version}`)) {
      issues.push(`Invoke-Flutter --version missing "Flutter ${expected.version}"`);
    }
    if (!flutterVersionOutput.includes(shortCommit)) {
      issues.push(`Invoke-Flutter --version missing commit prefix ${shortCommit}`);
    }
    if (!flutterVersionOutput.includes(`Dart ${expected.dart}`)) {
      issues.push(`Invoke-Flutter --version missing "Dart ${expected.dart}"`);
    }
  }
  return {
    id: 'flutter_toolchain',
    status: issues.length === 0 ? 'PASS' : 'FAIL',
    details: {
      expectedVersion: expected.version,
      expectedCommit: expected.commit,
      expectedDart: expected.dart,
      actualCommit: flutterHead,
      actualDart: dartVersion,
      archivePresent: zipPresent,
      archiveHashVerified: Boolean(zipPresent && !zipHashSkipped && zipSha256 && zipSha256.toLowerCase() === expected.sha256.toLowerCase()),
      archiveHashSkipped: Boolean(zipPresent && zipHashSkipped),
    },
    issues,
  };
}

function evaluateBuildToolsBootstrapper({
  pin,
  present,
  sha256,
  authenticodeStatus,
  signerSubject,
  productVersion,
}) {
  const expected = pin.windows.buildToolsBootstrapper;
  const issues = [];
  if (!present) {
    return {
      id: 'build_tools_bootstrapper',
      status: 'WARN',
      details: { present: false, installedWorkload: false },
      issues: ['tools/vs_BuildTools.exe is not staged locally (acceptable only if MSVC toolchain or approved remote runner is configured)'],
    };
  }
  if (!sha256 || sha256.toLowerCase() !== expected.sha256.toLowerCase()) {
    issues.push(`vs_BuildTools.exe SHA-256 mismatch: expected ${expected.sha256}, got ${sha256 || 'missing'}`);
  }
  if (authenticodeStatus !== 'Valid') {
    issues.push(`vs_BuildTools.exe Authenticode signature invalid: ${authenticodeStatus || 'missing'}`);
  }
  if (!signerSubject || !signerSubject.includes('Microsoft Corporation')) {
    issues.push(`vs_BuildTools.exe signer mismatch: ${signerSubject || 'missing'}`);
  }
  if (productVersion !== expected.version) {
    issues.push(`vs_BuildTools.exe ProductVersion mismatch: expected ${expected.version}, got ${productVersion || 'missing'}`);
  }
  return {
    id: 'build_tools_bootstrapper',
    status: issues.length === 0 ? 'PASS' : 'FAIL',
    details: {
      present: true,
      expectedVersion: expected.version,
      actualVersion: productVersion,
      sha256Matched: Boolean(sha256 && sha256.toLowerCase() === expected.sha256.toLowerCase()),
      authenticodeStatus,
      installedWorkload: false,
    },
    issues,
  };
}

function parseFlutterDoctor(output) {
  const sections = [];
  const lines = String(output || '').split(/\r?\n/);
  let current = null;
  for (const line of lines) {
    const m = line.match(/^\[([√✓!X✗])\]\s+(.+?)(?:\s+\[\d[\d,]*ms\])?$/);
    if (m) {
      const symbol = m[1];
      const state = (symbol === '√' || symbol === '✓') ? 'OK' : (symbol === '!' ? 'WARN' : 'ERROR');
      current = { state, title: m[2].trim(), lines: [] };
      sections.push(current);
    } else if (current && line.trim()) {
      const trimmed = line.trim();
      if (/^(!\s+Doctor found|•\s+No issues found)/.test(trimmed)) {
        current = null;
      } else {
        current.lines.push(trimmed);
      }
    }
  }
  const find = prefix => sections.find(s => s.title.startsWith(prefix)) || null;
  const flutter = find('Flutter');
  const windowsVersion = find('Windows Version');
  const visualStudio = find('Visual Studio');
  const connectedDevice = find('Connected device');
  const networkResources = find('Network resources');
  const android = find('Android toolchain');
  const hasWindowsDesktopDevice = Boolean(
    connectedDevice && connectedDevice.lines.some(l => l.includes('Windows (desktop)') && l.includes('windows-x64'))
  );
  return {
    flutter,
    windowsVersion,
    visualStudio,
    connectedDevice,
    hasWindowsDesktopDevice,
    networkResources,
    androidIgnored: Boolean(android),
  };
}

function evaluateWindowsNativeToolchain({
  vswhereFound,
  vsInstances,
  clX64Found,
  windowsSdkFound,
  cmakeFound,
  doctorParsed,
}) {
  const missing = [];
  const validVsInstances = (vsInstances || []).filter(inst => Boolean(inst && inst.hasCppWorkload));
  const hasVsWorkload = validVsInstances.length > 0;
  const doctorVsOk = doctorParsed ? Boolean(doctorParsed.visualStudio && doctorParsed.visualStudio.state === 'OK') : null;

  if (!vswhereFound || !hasVsWorkload) {
    missing.push('Visual Studio C++ Desktop Development workload (MSVC x64)');
  }
  if (!clX64Found) {
    missing.push('MSVC x64 compiler (cl.exe)');
  }
  if (!windowsSdkFound) {
    missing.push('Windows 10/11 SDK (Windows Kits)');
  }
  if (!cmakeFound) {
    missing.push('CMake');
  }
  if (doctorVsOk === false) {
    missing.push('flutter doctor Visual Studio desktop check');
  }

  const ready = missing.length === 0 && (doctorVsOk === null || doctorVsOk === true);
  return {
    id: 'windows_native_toolchain',
    status: ready ? 'PASS' : 'BLOCKED',
    details: {
      vswhereFound: Boolean(vswhereFound),
      vsCppInstanceCount: validVsInstances.length,
      clX64Found: Boolean(clX64Found),
      windowsSdkFound: Boolean(windowsSdkFound),
      cmakeFound: Boolean(cmakeFound),
      flutterDoctorVisualStudio: doctorParsed && doctorParsed.visualStudio ? doctorParsed.visualStudio.state : 'SKIPPED',
      bootstrapperDoesNotCountAsInstalled: true,
    },
    missing,
    issues: ready
      ? []
      : [
          `Local Windows native build is BLOCKED (missing: ${missing.join('; ')}). ` +
            'Requires either installing Visual Studio C++ Desktop Development workload locally or using an approved Windows build host / GitHub Actions runner.',
        ],
  };
}

function findPwshExecutable() {
  const candidates = [
    'pwsh',
    path.join(process.env.LOCALAPPDATA || '', 'Microsoft', 'WindowsApps', 'pwsh.exe'),
    path.join(process.env.ProgramFiles || 'C:\\Program Files', 'PowerShell', '7', 'pwsh.exe'),
  ].filter(Boolean);
  for (const candidate of candidates) {
    if (candidate !== 'pwsh' && !fs.existsSync(candidate)) continue;
    const probe = spawnChecked(candidate, ['-NoProfile', '-NonInteractive', '-Command', '$PSVersionTable.PSVersion.ToString()']);
    if (probe.ok && parseSemver(probe.stdout)) {
      return { exe: candidate, version: probe.stdout.trim() };
    }
  }
  return { exe: null, version: null };
}

function invokeControlledFlutter(pwshExe, repoRoot, args) {
  const scriptPath = path.join(repoRoot, 'docs', 'handoff', 'ops', 'Invoke-Flutter.ps1');
  if (!fs.existsSync(scriptPath)) {
    return { ok: false, status: 1, stdout: '', stderr: 'Missing Invoke-Flutter.ps1' };
  }
  for (const a of args) {
    if (!/^[a-zA-Z0-9_./:\\=,+-]+$/.test(a)) {
      throw new Error(`Refused unsafe Flutter argument: ${a}`);
    }
  }
  const argLiteral = args.map(a => `'${a}'`).join(',');
  const psCmd = `& '${scriptPath.replace(/'/g, "''")}' -Arguments @(${argLiteral})`;
  return spawnChecked(pwshExe, ['-NoProfile', '-NonInteractive', '-Command', psCmd], {
    cwd: repoRoot,
    timeout: 120000,
  });
}

function inspectAuthenticode(pwshExe, filePath) {
  if (!pwshExe || !fs.existsSync(filePath)) return null;
  const escaped = filePath.replace(/'/g, "''");
  const script =
    `$sig = Get-AuthenticodeSignature -LiteralPath '${escaped}'; ` +
    `$vi = (Get-Item -LiteralPath '${escaped}').VersionInfo; ` +
    `[ordered]@{ status = $sig.Status.ToString(); subject = if ($sig.SignerCertificate) { $sig.SignerCertificate.Subject } else { '' }; ` +
    `productVersion = $vi.ProductVersion; fileVersion = $vi.FileVersion } | ConvertTo-Json -Compress`;
  const r = spawnChecked(pwshExe, ['-NoProfile', '-NonInteractive', '-Command', script]);
  if (!r.ok || !r.stdout) return null;
  try {
    return JSON.parse(r.stdout);
  } catch {
    return null;
  }
}

function probeLocalWindowsCppToolchain() {
  const pf86 = process.env['ProgramFiles(x86)'] || 'C:\\Program Files (x86)';
  const pf = process.env.ProgramFiles || 'C:\\Program Files';
  const vswherePath = path.join(pf86, 'Microsoft Visual Studio', 'Installer', 'vswhere.exe');
  const vswhereFound = fs.existsSync(vswherePath);
  let vsInstances = [];

  if (vswhereFound) {
    const r = spawnChecked(vswherePath, [
      '-all',
      '-products', '*',
      '-requires', 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64',
      '-format', 'json',
    ]);
    if (r.ok && r.stdout) {
      try {
        const parsed = JSON.parse(r.stdout);
        if (Array.isArray(parsed)) {
          vsInstances = parsed.map(inst => ({
            installationPath: inst.installationPath || '',
            installationVersion: inst.installationVersion || '',
            hasCppWorkload: Boolean(inst.installationPath),
          }));
        }
      } catch {
        vsInstances = [];
      }
    }
  }

  let clX64Found = spawnChecked('where.exe', ['cl.exe']).ok;
  let cmakeFound = spawnChecked('where.exe', ['cmake.exe']).ok;
  if (!clX64Found || !cmakeFound) {
    for (const inst of vsInstances) {
      if (!inst.installationPath) continue;
      const vcToolsDir = path.join(inst.installationPath, 'VC', 'Tools', 'MSVC');
      if (!clX64Found && fs.existsSync(vcToolsDir)) {
        for (const ver of fs.readdirSync(vcToolsDir)) {
          const clPath = path.join(vcToolsDir, ver, 'bin', 'Hostx64', 'x64', 'cl.exe');
          if (fs.existsSync(clPath)) {
            clX64Found = true;
            break;
          }
        }
      }
      const vsCmake = path.join(inst.installationPath, 'Common7', 'IDE', 'CommonExtensions', 'Microsoft', 'CMake', 'CMake', 'bin', 'cmake.exe');
      if (!cmakeFound && fs.existsSync(vsCmake)) {
        cmakeFound = true;
      }
    }
  }
  if (!cmakeFound) {
    for (const candidate of [
      path.join(pf, 'CMake', 'bin', 'cmake.exe'),
      path.join(pf86, 'CMake', 'bin', 'cmake.exe'),
    ]) {
      if (fs.existsSync(candidate)) {
        cmakeFound = true;
        break;
      }
    }
  }

  let windowsSdkFound = false;
  for (const kitsRoot of [
    path.join(pf86, 'Windows Kits', '10', 'Include'),
    path.join(pf, 'Windows Kits', '10', 'Include'),
  ]) {
    if (fs.existsSync(kitsRoot)) {
      const entries = fs.readdirSync(kitsRoot).filter(name => /^10\.0\.\d+\.\d+$/.test(name));
      if (entries.length > 0) {
        windowsSdkFound = true;
        break;
      }
    }
  }

  return { vswhereFound, vsInstances, clX64Found, windowsSdkFound, cmakeFound };
}

function checkHttpsHead(urlString, timeoutMs = 15000) {
  return new Promise(resolve => {
    const req = https.request(urlString, { method: 'HEAD', timeout: timeoutMs }, res => {
      res.resume();
      resolve({ ok: res.statusCode >= 200 && res.statusCode < 400, statusCode: res.statusCode });
    });
    req.on('timeout', () => {
      req.destroy(new Error('request timed out'));
    });
    req.on('error', err => {
      resolve({ ok: false, error: err.message });
    });
    req.end();
  });
}

async function runPreflight(options = {}) {
  const repoRoot = options.repoRoot || path.resolve(__dirname, '../..');
  const pinPath = path.join(repoRoot, 'upstream', 'versions.json');
  const pin = JSON.parse(fs.readFileSync(pinPath, 'utf8'));

  const pwsh = findPwshExecutable();
  const checks = [];

  checks.push(evaluateHostRuntime({
    platform: process.platform,
    arch: process.arch,
    nodeVersion: process.version,
    pwshVersion: pwsh.version,
  }));

  const topLevel = spawnChecked('git', ['rev-parse', '--show-toplevel'], { cwd: repoRoot });
  const branch = spawnChecked('git', ['symbolic-ref', '--short', 'HEAD'], { cwd: repoRoot });
  const headSha = spawnChecked('git', ['rev-parse', 'HEAD'], { cwd: repoRoot });
  const fetchUrls = spawnChecked('git', ['remote', 'get-url', '--all', 'origin'], { cwd: repoRoot });
  const pushUrls = spawnChecked('git', ['remote', 'get-url', '--push', '--all', 'origin'], { cwd: repoRoot });
  const trackedLocal = spawnChecked('git', ['ls-files', '--', ...LOCAL_ONLY_DIRS], { cwd: repoRoot });
  const ignoredMap = {};
  for (const dir of LOCAL_ONLY_DIRS) {
    ignoredMap[dir] = spawnChecked('git', ['check-ignore', '-q', '--', `${dir}/`], { cwd: repoRoot }).ok;
  }

  checks.push(evaluateGitRepo({
    repoRoot,
    topLevel: topLevel.ok ? topLevel.stdout : '',
    branch: branch.ok ? branch.stdout : '',
    allowAnyBranch: Boolean(options.allowAnyBranch),
    fetchUrls: fetchUrls.ok ? fetchUrls.stdout.split(/\r?\n/).filter(Boolean) : [],
    pushUrls: pushUrls.ok ? pushUrls.stdout.split(/\r?\n/).filter(Boolean) : [],
    trackedLocalFiles: trackedLocal.ok ? trackedLocal.stdout.split(/\r?\n/).filter(Boolean) : [],
    ignoredMap,
  }));

  const flutterRoot = path.join(repoRoot, 'tools', 'flutter');
  const flutterBat = path.join(flutterRoot, 'bin', 'flutter.bat');
  const nestedFlutter = path.join(flutterRoot, 'flutter');
  const dartVersionPath = path.join(flutterRoot, 'bin', 'cache', 'dart-sdk', 'version');
  const flutterZipPath = path.join(repoRoot, 'tools', 'flutter-3.50.0-verified.zip');
  const flutterHead = fs.existsSync(flutterRoot)
    ? spawnChecked('git', ['-C', flutterRoot, 'rev-parse', 'HEAD'])
    : { ok: false, stdout: '' };
  const dartVersion = fs.existsSync(dartVersionPath) ? fs.readFileSync(dartVersionPath, 'utf8').trim() : '';
  const zipPresent = fs.existsSync(flutterZipPath);
  const zipSha256 = zipPresent && !options.skipZipHash ? sha256File(flutterZipPath) : null;

  let flutterVersionOutput = null;
  let doctorParsed = null;
  if (pwsh.exe && fs.existsSync(flutterBat)) {
    const vRes = invokeControlledFlutter(pwsh.exe, repoRoot, ['--version']);
    flutterVersionOutput = vRes.ok ? vRes.stdout : '';
    if (!options.skipDoctor) {
      const dRes = invokeControlledFlutter(pwsh.exe, repoRoot, ['doctor', '-v']);
      doctorParsed = parseFlutterDoctor(`${dRes.stdout}\n${dRes.stderr}`);
    }
  }

  checks.push(evaluateFlutterToolchain({
    pin,
    flutterBatExists: fs.existsSync(flutterBat),
    nestedFlutterExists: fs.existsSync(nestedFlutter),
    flutterHead: flutterHead.ok ? flutterHead.stdout : '',
    dartVersion,
    zipPresent,
    zipSha256,
    zipHashSkipped: Boolean(options.skipZipHash),
    flutterVersionOutput,
  }));

  const bootstrapperPath = path.join(repoRoot, 'tools', 'vs_BuildTools.exe');
  const bootstrapperPresent = fs.existsSync(bootstrapperPath);
  const bootstrapperSha = bootstrapperPresent ? sha256File(bootstrapperPath) : null;
  const sigInfo = bootstrapperPresent ? inspectAuthenticode(pwsh.exe, bootstrapperPath) : null;
  checks.push(evaluateBuildToolsBootstrapper({
    pin,
    present: bootstrapperPresent,
    sha256: bootstrapperSha,
    authenticodeStatus: sigInfo ? sigInfo.status : null,
    signerSubject: sigInfo ? sigInfo.subject : null,
    productVersion: sigInfo ? sigInfo.productVersion : null,
  }));

  const cppProbe = probeLocalWindowsCppToolchain();
  const winToolchain = evaluateWindowsNativeToolchain({
    ...cppProbe,
    doctorParsed,
  });
  checks.push(winToolchain);

  if (doctorParsed) {
    const networkIssues = doctorParsed.networkResources && doctorParsed.networkResources.state !== 'OK'
      ? doctorParsed.networkResources.lines
      : [];
    checks.push({
      id: 'flutter_doctor_windows_summary',
      status: doctorParsed.flutter && doctorParsed.flutter.state === 'OK' &&
        doctorParsed.windowsVersion && doctorParsed.windowsVersion.state === 'OK' &&
        doctorParsed.hasWindowsDesktopDevice
        ? 'PASS'
        : 'FAIL',
      details: {
        flutter: doctorParsed.flutter ? doctorParsed.flutter.state : 'MISSING',
        windowsVersion: doctorParsed.windowsVersion ? doctorParsed.windowsVersion.state : 'MISSING',
        visualStudio: doctorParsed.visualStudio ? doctorParsed.visualStudio.state : 'MISSING',
        windowsDesktopDevice: doctorParsed.hasWindowsDesktopDevice,
        networkResources: doctorParsed.networkResources ? doctorParsed.networkResources.state : 'MISSING',
        networkWarnings: networkIssues,
        androidIgnored: doctorParsed.androidIgnored,
      },
      issues: [],
    });
  }

  if (options.online) {
    const remote = spawnChecked('git', ['ls-remote', 'origin', 'refs/heads/main'], { cwd: repoRoot });
    const remoteSha = remote.ok && remote.stdout ? remote.stdout.split(/\s+/)[0] : '';
    const pubProbe = await checkHttpsHead('https://pub.dev/api/packages/meta');
    const onlineIssues = [];
    if (!remote.ok || !remoteSha) onlineIssues.push('git ls-remote origin refs/heads/main failed');
    else if (headSha.ok && remoteSha !== headSha.stdout) {
      onlineIssues.push(`local HEAD (${headSha.stdout}) != origin/main (${remoteSha})`);
    }
    if (!pubProbe.ok) onlineIssues.push(`pub.dev unreachable directly via Node HTTPS (${pubProbe.error || pubProbe.statusCode})`);
    checks.push({
      id: 'online_connectivity',
      status: onlineIssues.length === 0 ? 'PASS' : 'WARN',
      details: {
        localHead: headSha.ok ? headSha.stdout : '',
        originMain: remoteSha,
        pubDevReachableDirect: pubProbe.ok,
      },
      issues: onlineIssues,
    });
  }

  const hasFail = checks.some(c => c.status === 'FAIL');
  const hasBlocker = checks.some(c => c.status === 'BLOCKED');
  let overall = 'PASS';
  let exitCode = 0;
  if (hasFail) {
    overall = 'FAIL';
    exitCode = 1;
  } else if (hasBlocker) {
    overall = 'VERIFIED_WITH_WINDOWS_BUILD_BLOCKED';
    exitCode = options.requireWindowsToolchain ? 2 : 0;
  }

  return {
    schemaVersion: 1,
    step: 'P0.01',
    overall,
    exitCode,
    gitHead: headSha.ok ? headSha.stdout : '',
    checks,
  };
}

function parseCliArgs(argv) {
  const args = new Set(argv);
  return {
    json: args.has('--json'),
    skipZipHash: args.has('--skip-zip-hash'),
    skipDoctor: args.has('--skip-doctor'),
    requireWindowsToolchain: args.has('--require-windows-toolchain'),
    allowAnyBranch: args.has('--allow-branch'),
    online: args.has('--online'),
  };
}

async function main() {
  const opts = parseCliArgs(process.argv.slice(2));
  const report = await runPreflight(opts);
  if (opts.json) {
    console.log(JSON.stringify(report, null, 2));
  } else {
    for (const c of report.checks) {
      console.log(`[${c.status}] ${c.id}`);
      for (const issue of c.issues || []) {
        console.log(`  - ${issue}`);
      }
    }
    console.log(`OVERALL: ${report.overall} (exit=${report.exitCode})`);
  }
  process.exitCode = report.exitCode;
}

if (require.main === module) {
  main().catch(err => {
    console.error(`PREFLIGHT ERROR: ${err.message}`);
    process.exitCode = 1;
  });
}

module.exports = {
  EXPECTED_ORIGIN,
  EXPECTED_BRANCH,
  parseSemver,
  compareSemver,
  evaluateHostRuntime,
  evaluateGitRepo,
  evaluateFlutterToolchain,
  evaluateBuildToolsBootstrapper,
  parseFlutterDoctor,
  evaluateWindowsNativeToolchain,
  runPreflight,
};
