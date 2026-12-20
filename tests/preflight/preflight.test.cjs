// SPDX-License-Identifier: AGPL-3.0-only
// Deterministic unit & negative tests for P0.01 preflight evaluators.
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const preflight = require('./check.cjs');

const pin = JSON.parse(
  fs.readFileSync(path.resolve(__dirname, '../../upstream/versions.json'), 'utf8')
);

const SAMPLE_DOCTOR_BLOCKED = [
  '[√] Flutter (Channel stable, 3.50.0, on Microsoft Windows [版本 10.0.26300.10251], locale zh-CN) [429ms]',
  '    • Flutter version 3.50.0 on channel stable',
  '[√] Windows Version (Windows 11 or higher, 26H2, 2009) [1,584ms]',
  '[X] Android toolchain - develop for Android devices [59ms]',
  '    X Unable to locate Android SDK.',
  '[X] Visual Studio - develop Windows apps [28ms]',
  '    X Visual Studio not installed; this is necessary to develop Windows apps.',
  '[√] Connected device (3 available) [285ms]',
  '    • Windows (desktop) • windows • windows-x64 • Microsoft Windows',
  '[!] Network resources [791ms]',
  '    X A cryptographic error occurred while checking "https://github.com/"',
].join('\n');

const SAMPLE_DOCTOR_READY = [
  '[√] Flutter (Channel stable, 3.50.0, on Microsoft Windows, locale zh-CN) [400ms]',
  '[√] Windows Version (Windows 11 or higher, 26H2, 2009) [900ms]',
  '[√] Visual Studio - develop Windows apps (Visual Studio Build Tools 2022 17.14.0) [200ms]',
  '[√] Connected device (1 available) [100ms]',
  '    • Windows (desktop) • windows • windows-x64 • Microsoft Windows',
].join('\n');

test('host runtime accepts Windows x64 + Node 22 + pwsh 7.2+ and rejects older/wrong OS', () => {
  const ok = preflight.evaluateHostRuntime({
    platform: 'win32',
    arch: 'x64',
    nodeVersion: 'v22.14.0',
    pwshVersion: '7.7.1',
  });
  assert.equal(ok.status, 'PASS');

  const badOs = preflight.evaluateHostRuntime({
    platform: 'linux',
    arch: 'x64',
    nodeVersion: 'v22.14.0',
    pwshVersion: '7.4.0',
  });
  assert.equal(badOs.status, 'FAIL');
  assert.match(badOs.issues.join('\n'), /unsupported platform/);

  const oldPwsh = preflight.evaluateHostRuntime({
    platform: 'win32',
    arch: 'x64',
    nodeVersion: 'v20.11.0',
    pwshVersion: '5.1.26100',
  });
  assert.equal(oldPwsh.status, 'FAIL');
  assert.equal(oldPwsh.issues.length, 2);
});

test('git repository gate rejects mismatched push URL, unignored local dirs, or tracked local files', () => {
  const ok = preflight.evaluateGitRepo({
    repoRoot: 'D:\\workspace\\FGO',
    topLevel: 'D:/workspace/FGO',
    branch: 'main',
    fetchUrls: [preflight.EXPECTED_ORIGIN],
    pushUrls: [preflight.EXPECTED_ORIGIN],
    trackedLocalFiles: [],
    ignoredMap: { tools: true, '.local': true, artifacts: true, archive: true },
  });
  assert.equal(ok.status, 'PASS');

  const bad = preflight.evaluateGitRepo({
    repoRoot: 'D:\\workspace\\FGO',
    topLevel: 'D:/workspace/FGO',
    branch: 'dev',
    fetchUrls: [preflight.EXPECTED_ORIGIN],
    pushUrls: ['https://github.com/other/SHEBA.git'],
    trackedLocalFiles: ['tools/flutter/bin/flutter.bat'],
    ignoredMap: { tools: false, '.local': true, artifacts: true, archive: true },
  });
  assert.equal(bad.status, 'FAIL');
  assert.ok(bad.issues.some(i => i.includes('branch mismatch')));
  assert.ok(bad.issues.some(i => i.includes('origin push URL mismatch')));
  assert.ok(bad.issues.some(i => i.includes('tracked files')));
  assert.ok(bad.issues.some(i => i.includes('not gitignored: tools/')));
});

test('flutter toolchain gate rejects commit mismatch, Dart mismatch, nested SDK, and bad archive SHA-256', () => {
  const expected = pin.windows.flutter;
  const ok = preflight.evaluateFlutterToolchain({
    pin,
    flutterBatExists: true,
    nestedFlutterExists: false,
    flutterHead: expected.commit,
    dartVersion: expected.dart,
    zipPresent: true,
    zipSha256: expected.sha256,
    flutterVersionOutput: `Flutter ${expected.version} • revision ${expected.commit.slice(0, 10)} • Dart ${expected.dart}`,
  });
  assert.equal(ok.status, 'PASS');
  assert.equal(ok.details.archiveHashVerified, true);

  const bad = preflight.evaluateFlutterToolchain({
    pin,
    flutterBatExists: true,
    nestedFlutterExists: true,
    flutterHead: '0000000000000000000000000000000000000000',
    dartVersion: '3.13.0',
    zipPresent: true,
    zipSha256: 'deadbeef',
    flutterVersionOutput: 'Flutter 3.49.0 • Dart 3.13.0',
  });
  assert.equal(bad.status, 'FAIL');
  assert.ok(bad.issues.some(i => i.includes('nested SDK')));
  assert.ok(bad.issues.some(i => i.includes('HEAD mismatch')));
  assert.ok(bad.issues.some(i => i.includes('Dart SDK version mismatch')));
  assert.ok(bad.issues.some(i => i.includes('SHA-256 mismatch')));
});

test('build tools bootstrapper rejects tampered SHA-256 or invalid Authenticode and never claims installed', () => {
  const expected = pin.windows.buildToolsBootstrapper;
  const ok = preflight.evaluateBuildToolsBootstrapper({
    pin,
    present: true,
    sha256: expected.sha256,
    authenticodeStatus: 'Valid',
    signerSubject: 'CN=Microsoft Corporation, O=Microsoft Corporation',
    productVersion: expected.version,
  });
  assert.equal(ok.status, 'PASS');
  assert.equal(ok.details.installedWorkload, false);

  const bad = preflight.evaluateBuildToolsBootstrapper({
    pin,
    present: true,
    sha256: '0000',
    authenticodeStatus: 'HashMismatch',
    signerSubject: 'CN=Unknown',
    productVersion: '17.0.0',
  });
  assert.equal(bad.status, 'FAIL');
  assert.equal(bad.issues.length, 4);
});

test('windows native toolchain reports BLOCKED when MSVC/SDK/CMake missing and never treats doctor warnings as PASS', () => {
  const parsedBlocked = preflight.parseFlutterDoctor(SAMPLE_DOCTOR_BLOCKED);
  assert.equal(parsedBlocked.flutter.state, 'OK');
  assert.equal(parsedBlocked.visualStudio.state, 'ERROR');
  assert.equal(parsedBlocked.hasWindowsDesktopDevice, true);
  assert.equal(parsedBlocked.networkResources.state, 'WARN');
  assert.equal(parsedBlocked.androidIgnored, true);

  const blocked = preflight.evaluateWindowsNativeToolchain({
    vswhereFound: false,
    vsInstances: [],
    clX64Found: false,
    windowsSdkFound: false,
    cmakeFound: false,
    doctorParsed: parsedBlocked,
  });
  assert.equal(blocked.status, 'BLOCKED');
  assert.ok(blocked.missing.length >= 4);

  const parsedReady = preflight.parseFlutterDoctor(SAMPLE_DOCTOR_READY);
  const ready = preflight.evaluateWindowsNativeToolchain({
    vswhereFound: true,
    vsInstances: [{ installationPath: 'C:\\VS', hasCppWorkload: true }],
    clX64Found: true,
    windowsSdkFound: true,
    cmakeFound: true,
    doctorParsed: parsedReady,
  });
  assert.equal(ready.status, 'PASS');
  assert.deepEqual(ready.missing, []);
});

test('windows native toolchain stays BLOCKED if doctor rejects Visual Studio even when cl/cmake exist on PATH', () => {
  const parsedBlocked = preflight.parseFlutterDoctor(SAMPLE_DOCTOR_BLOCKED);
  const mismatch = preflight.evaluateWindowsNativeToolchain({
    vswhereFound: true,
    vsInstances: [{ installationPath: 'C:\\VS', hasCppWorkload: true }],
    clX64Found: true,
    windowsSdkFound: true,
    cmakeFound: true,
    doctorParsed: parsedBlocked,
  });
  assert.equal(mismatch.status, 'BLOCKED');
  assert.ok(mismatch.missing.includes('flutter doctor Visual Studio desktop check'));
});
