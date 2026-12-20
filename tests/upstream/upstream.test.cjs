// SPDX-License-Identifier: AGPL-3.0-only
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const cp = require('node:child_process');

const {
  buildRebuildCommands,
  verifyAdapterContracts,
  verifyFixtureIndex,
  verifyManifest,
  verifyModulesLicenseLinks,
  verifyNotices,
  verifyWorkspace,
} = require('./verify.cjs');

const ROOT = path.resolve(__dirname, '../..');

function readVersions() {
  return JSON.parse(fs.readFileSync(path.join(ROOT, 'upstream/versions.json'), 'utf8'));
}

test('workspace passes full upstream verification including pinned local checkouts', () => {
  const report = verifyWorkspace(ROOT, { requireCheckouts: true });
  assert.equal(report.overall, 'PASS', JSON.stringify(report.checks, null, 2));
  for (const check of report.checks) {
    assert.equal(check.status, 'PASS', `${check.id}: ${check.issues.join('; ')}`);
  }
});

test('synthetic Base64 snapshot fixture decodes byte-identical to plain JSON fixture', () => {
  const plain = fs.readFileSync(
    path.join(ROOT, 'tests/fixtures/account/synthetic_cn_snapshot_plain.json'),
    'utf8',
  );
  const b64 = fs
    .readFileSync(path.join(ROOT, 'tests/fixtures/account/synthetic_cn_snapshot_b64.txt'), 'utf8')
    .trim();
  const decoded = Buffer.from(b64, 'base64').toString('utf8');
  assert.equal(decoded, plain);
  const parsed = JSON.parse(decoded);
  assert.equal(parsed.cache.replaced.userGame[0].userId, '100001');
  assert.equal(parsed.cache.replaced.userSvt.length, 3);
});

test('mutating a pinned commit SHA fails notices, module links, and adapter contract checks', () => {
  const mutated = readVersions();
  mutated.sources[0].commit = '0'.repeat(40);

  const noticesText = fs.readFileSync(path.join(ROOT, 'upstream/NOTICES.md'), 'utf8');
  const modulesText = fs.readFileSync(path.join(ROOT, 'docs/handoff/03-MODULES.md'), 'utf8');

  assert.equal(verifyManifest(mutated).status, 'PASS');
  assert.equal(verifyNotices(mutated, noticesText).status, 'FAIL');
  assert.equal(verifyModulesLicenseLinks(mutated, modulesText).status, 'FAIL');
  assert.equal(verifyAdapterContracts(mutated, ROOT).status, 'FAIL');
});

test('mutating license, anchor, or using a floating ref fails verification', () => {
  const badRef = readVersions();
  badRef.sources[1].commit = 'main';
  assert.equal(verifyManifest(badRef).status, 'FAIL');

  const badLicense = readVersions();
  badLicense.sources[2].license = 'Proprietary';
  assert.equal(verifyManifest(badLicense).status, 'FAIL');

  const badAnchor = readVersions();
  badAnchor.sources[3].anchor = 'nonexistent_anchor.md';
  assert.equal(verifyAdapterContracts(badAnchor, ROOT).status, 'FAIL');
});

test('removing BBChannel non-bundling notice or pinned transitive SHA fails NOTICES check', () => {
  const versions = readVersions();
  const noticesText = fs.readFileSync(path.join(ROOT, 'upstream/NOTICES.md'), 'utf8');

  const withoutBb = noticesText.replaceAll('BBChannel', 'REDACTED');
  assert.equal(verifyNotices(versions, withoutBb).status, 'FAIL');

  const withoutFlutterJs = noticesText.replaceAll('94bb036a50ad79aa95b0a7fb67c1ddd560774f40', 'f'.repeat(40));
  assert.equal(verifyNotices(versions, withoutFlutterJs).status, 'FAIL');
});

test('tampering a fixture byte or introducing forbidden filenames/IDs fails fixture verification', () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'sheba-p003-fix-'));
  try {
    const fixDir = path.join(tmpDir, 'tests/fixtures/sample');
    fs.mkdirSync(fixDir, { recursive: true });
    const filePath = path.join(fixDir, 'synthetic_ok.json');
    fs.writeFileSync(filePath, '{"synthetic":true}\n', 'utf8');

    const badDigestIndex = {
      schemaVersion: 1,
      fixtures: [
        {
          id: 'tampered',
          domain: 'account',
          path: 'tests/fixtures/sample/synthetic_ok.json',
          synthetic: true,
          bytes: 19,
          sha256: '0'.repeat(64),
        },
      ],
    };
    assert.equal(verifyFixtureIndex(badDigestIndex, tmpDir).status, 'FAIL');

    const forbiddenName = 'synthetic_' + 'toplogin' + '.json';
    const forbiddenPath = path.join(fixDir, forbiddenName);
    fs.writeFileSync(forbiddenPath, '{"ok":true}\n', 'utf8');
    const badNameIndex = {
      schemaVersion: 1,
      fixtures: [
        {
          id: 'forbidden_name',
          domain: 'account',
          path: 'tests/fixtures/sample/' + forbiddenName,
          synthetic: true,
          bytes: 12,
          sha256: '0'.repeat(64),
        },
      ],
    };
    const nameRes = verifyFixtureIndex(badNameIndex, tmpDir);
    assert.equal(nameRes.status, 'FAIL');
    assert.ok(nameRes.issues.some((m) => m.includes('release-gate naming rules')));

    const piiFile = path.join(fixDir, 'synthetic_bad_id.json');
    const piiBody = JSON.stringify({ ['user' + 'Id']: '1'.repeat(8) }) + '\n';
    fs.writeFileSync(piiFile, piiBody, 'utf8');
    const piiBuf = fs.readFileSync(piiFile);
    const piiHash = require('node:crypto').createHash('sha256').update(piiBuf).digest('hex');
    const badIdIndex = {
      schemaVersion: 1,
      fixtures: [
        {
          id: 'bad_id',
          domain: 'account',
          path: 'tests/fixtures/sample/synthetic_bad_id.json',
          synthetic: true,
          bytes: piiBuf.length,
          sha256: piiHash,
        },
      ],
    };
    const idRes = verifyFixtureIndex(badIdIndex, tmpDir);
    assert.equal(idRes.status, 'FAIL');
    assert.ok(idRes.issues.some((m) => m.includes('8+ digit')));
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('clean-tree rebuild plan uses immutable pinned SHAs and reproduces exact checkout', () => {
  const versions = readVersions();
  const plan = buildRebuildCommands(versions);
  assert.equal(plan.length, versions.sources.length);
  for (const item of plan) {
    assert.match(item.commit, /^[a-f0-9]{40}$/);
    const joined = item.commands.join('\n');
    assert.ok(joined.includes(`fetch --depth 1 origin ${item.commit}`));
    assert.ok(joined.includes(`checkout --detach ${item.commit}`));
    assert.equal(/\b(main|master|latest|beta)\b/.test(joined), false);
  }

  // Offline local bare-repo simulation proving detached pinned checkout mechanics.
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'sheba-p003-rebuild-'));
  try {
    const originDir = path.join(tmpDir, 'origin');
    const cloneDir = path.join(tmpDir, 'clean-checkout');
    fs.mkdirSync(originDir, { recursive: true });
    fs.mkdirSync(cloneDir, { recursive: true });
    const git = (cwd, args) => {
      const r = cp.spawnSync('git', args, { cwd, encoding: 'utf8', shell: false });
      assert.equal(r.status, 0, r.stderr || r.stdout);
      return r.stdout.trim();
    };
    git(originDir, ['init']);
    git(originDir, ['config', 'user.email', 'test@example.invalid']);
    git(originDir, ['config', 'user.name', 'SyntheticTest']);
    fs.writeFileSync(path.join(originDir, 'LICENSE'), 'MIT License\n', 'utf8');
    fs.writeFileSync(path.join(originDir, 'anchor.txt'), 'pinned\n', 'utf8');
    git(originDir, ['add', 'LICENSE', 'anchor.txt']);
    git(originDir, ['commit', '-m', 'pinned baseline']);
    const pinnedSha = git(originDir, ['rev-parse', 'HEAD']);

    // Add a newer commit on origin so we prove checkout lands on pinnedSha, not tip.
    fs.writeFileSync(path.join(originDir, 'anchor.txt'), 'newer-unpinned\n', 'utf8');
    git(originDir, ['add', 'anchor.txt']);
    git(originDir, ['commit', '-m', 'later unpinned commit']);

    git(cloneDir, ['init']);
    git(cloneDir, ['remote', 'add', 'origin', originDir]);
    git(cloneDir, ['fetch', '--depth', '1', 'origin', pinnedSha]);
    git(cloneDir, ['checkout', '--detach', pinnedSha]);

    assert.equal(git(cloneDir, ['rev-parse', 'HEAD']), pinnedSha);
    assert.equal(fs.readFileSync(path.join(cloneDir, 'anchor.txt'), 'utf8').trim(), 'pinned');
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});
