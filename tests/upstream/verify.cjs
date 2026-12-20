// SPDX-License-Identifier: AGPL-3.0-only
// Offline upstream version, license, adapter-contract, and synthetic-fixture verifier.
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const cp = require('node:child_process');

const ALLOWED_LICENSES = new Set(['AGPL-3.0', 'MIT']);
const EXPECTED_TRANSITIVE_GIT_DEPS = [
  {
    name: 'flutter_js',
    repo: 'ElvynForge/flutter_js',
    commit: '94bb036a50ad79aa95b0a7fb67c1ddd560774f40',
    license: 'MIT',
  },
  {
    name: 'intl_utils',
    repo: 'chaldea-center/intl_utils',
    commit: '2acf43f948b2058c840a08c5de9492e290215ac8',
  },
];

const ADAPTER_CONTRACT_MAP = {
  chaldea: 'adapters/chaldea_laplace/lib/src/contract.dart',
  bond: 'adapters/bond_js/lib/src/contract.dart',
  converter: 'adapters/converter_js/lib/src/contract.dart',
  capture: 'adapters/fgocapture/lib/src/contract.dart',
};

const LICENSE_HEADER_PATTERNS = {
  'AGPL-3.0': /GNU AFFERO GENERAL PUBLIC LICENSE/i,
  MIT: /MIT License/i,
};

const FORBIDDEN_FIXTURE_NAME_RE =
  /(^|\/)(\.env(?!\.example$)(?:\..+)?|auth\.json|user_?data\.json|id_(rsa|ed25519)|[^/]*toplogin[^/]*\.(json|txt))$/i;
const FORBIDDEN_PATH_SEG_RE =
  /(^|\/)(tools|\.local|artifacts|archive|captures?|userdata|accounts|secrets|backups?|\.dart_tool|node_modules|\.pub-cache|\.vs|build|obj|logs|coverage|dist|__pycache__)\//i;
const EIGHT_DIGIT_ID_RE = new RegExp('"(?:friend' + 'Code|user' + 'Id)"\\s*:\\s*"?\\d{8,}', 'i');
const MAX_FIXTURE_BYTES = 4 * 1024 * 1024;

function runGit(cwd, args) {
  const res = cp.spawnSync('git', args, {
    cwd,
    encoding: 'utf8',
    shell: false,
    env: {
      ...process.env,
      GIT_TERMINAL_PROMPT: '0',
      GIT_OPTIONAL_LOCKS: '0',
    },
  });
  return {
    status: res.status ?? -1,
    stdout: (res.stdout || '').trim(),
    stderr: (res.stderr || '').trim(),
    error: res.error || null,
  };
}

function sha256File(filePath) {
  const buf = fs.readFileSync(filePath);
  return {
    bytes: buf.length,
    sha256: crypto.createHash('sha256').update(buf).digest('hex'),
    buf,
  };
}

function verifyManifest(versions) {
  const issues = [];
  if (!versions || typeof versions !== 'object') {
    return { id: 'manifest', status: 'FAIL', issues: ['versions.json must be a JSON object'] };
  }
  if (versions.schemaVersion !== 1) {
    issues.push(`Expected schemaVersion=1, got ${versions.schemaVersion}`);
  }
  if (!Array.isArray(versions.sources) || versions.sources.length < 4) {
    issues.push('versions.sources must list all 4 pinned upstream sources');
    return { id: 'manifest', status: 'FAIL', issues };
  }
  const seenIds = new Set();
  for (const src of versions.sources) {
    if (!src.id || typeof src.id !== 'string') {
      issues.push('Source entry missing string id');
      continue;
    }
    if (seenIds.has(src.id)) {
      issues.push(`Duplicate source id: ${src.id}`);
    }
    seenIds.add(src.id);
    if (!/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/.test(src.repo || '')) {
      issues.push(`[${src.id}] Invalid repo format: ${src.repo}`);
    }
    if (!/^[a-f0-9]{40}$/.test(src.commit || '')) {
      issues.push(`[${src.id}] Commit must be an immutable 40-char lowercase hex SHA: ${src.commit}`);
    }
    if (!ALLOWED_LICENSES.has(src.license)) {
      issues.push(`[${src.id}] Disallowed or unrecognized license: ${src.license}`);
    }
    if (!src.anchor || typeof src.anchor !== 'string' || src.anchor.includes('..')) {
      issues.push(`[${src.id}] Invalid anchor path: ${src.anchor}`);
    }
  }
  for (const requiredId of Object.keys(ADAPTER_CONTRACT_MAP)) {
    if (!seenIds.has(requiredId)) {
      issues.push(`Missing required upstream id: ${requiredId}`);
    }
  }
  return {
    id: 'manifest',
    status: issues.length === 0 ? 'PASS' : 'FAIL',
    sourceCount: versions.sources.length,
    issues,
  };
}

function verifyNotices(versions, noticesText) {
  const issues = [];
  if (!noticesText || typeof noticesText !== 'string') {
    return { id: 'notices', status: 'FAIL', issues: ['upstream/NOTICES.md is missing or empty'] };
  }
  for (const src of versions.sources || []) {
    for (const token of [src.id, src.repo, src.commit, src.license, src.anchor]) {
      if (!noticesText.includes(token)) {
        issues.push(`NOTICES.md missing ${src.id} field: ${token}`);
      }
    }
  }
  for (const dep of EXPECTED_TRANSITIVE_GIT_DEPS) {
    if (!noticesText.includes(dep.commit)) {
      issues.push(`NOTICES.md missing pinned transitive git dep ${dep.name} SHA ${dep.commit}`);
    }
    if (!noticesText.includes(dep.repo)) {
      issues.push(`NOTICES.md missing pinned transitive git dep repo ${dep.repo}`);
    }
  }
  if (!noticesText.includes('BBChannel')) {
    issues.push('NOTICES.md must explicitly state BBChannel non-bundling boundary');
  }
  if (!/Game Data|game-data/i.test(noticesText) || !/Online Services|online-service/i.test(noticesText)) {
    issues.push('NOTICES.md must separate source code, game data, and online service terms');
  }
  return {
    id: 'notices',
    status: issues.length === 0 ? 'PASS' : 'FAIL',
    issues,
  };
}

function verifyModulesLicenseLinks(versions, modulesText) {
  const issues = [];
  for (const src of versions.sources || []) {
    const expected = `/${src.repo}/blob/${src.commit}/LICENSE`;
    if (!modulesText.includes(expected)) {
      issues.push(`03-MODULES.md missing exact LICENSE link for ${src.id}: ${expected}`);
    }
  }
  return {
    id: 'modules_license_links',
    status: issues.length === 0 ? 'PASS' : 'FAIL',
    issues,
  };
}

function extractDartConst(sourceText, constName) {
  const re = new RegExp(`static\\s+const\\s+String\\s+${constName}\\s*=\\s*'([^']+)'\\s*;`);
  const m = sourceText.match(re);
  return m ? m[1] : null;
}

function verifyAdapterContracts(versions, rootDir) {
  const issues = [];
  const checked = [];
  for (const src of versions.sources || []) {
    const relPath = ADAPTER_CONTRACT_MAP[src.id];
    if (!relPath) {
      issues.push(`No adapter contract mapped for source id: ${src.id}`);
      continue;
    }
    const fullPath = path.join(rootDir, relPath);
    if (!fs.existsSync(fullPath)) {
      issues.push(`Missing adapter contract file: ${relPath}`);
      continue;
    }
    const body = fs.readFileSync(fullPath, 'utf8');
    const actual = {
      sourceId: extractDartConst(body, 'sourceId'),
      repo: extractDartConst(body, 'repo'),
      commit: extractDartConst(body, 'commit'),
      license: extractDartConst(body, 'license'),
      anchor: extractDartConst(body, 'anchor'),
    };
    if (actual.sourceId !== src.id) {
      issues.push(`${relPath}: sourceId mismatch (expected ${src.id}, got ${actual.sourceId})`);
    }
    if (actual.repo !== src.repo) {
      issues.push(`${relPath}: repo mismatch (expected ${src.repo}, got ${actual.repo})`);
    }
    if (actual.commit !== src.commit) {
      issues.push(`${relPath}: commit mismatch (expected ${src.commit}, got ${actual.commit})`);
    }
    if (actual.license !== src.license) {
      issues.push(`${relPath}: license mismatch (expected ${src.license}, got ${actual.license})`);
    }
    if (actual.anchor !== src.anchor) {
      issues.push(`${relPath}: anchor mismatch (expected ${src.anchor}, got ${actual.anchor})`);
    }
    checked.push({ id: src.id, contract: relPath });
  }
  if (fs.existsSync(path.join(rootDir, 'adapters/capture'))) {
    issues.push('Forbidden directory adapters/capture/ exists (use adapters/fgocapture/)');
  }
  return {
    id: 'adapter_contracts',
    status: issues.length === 0 ? 'PASS' : 'FAIL',
    checked,
    issues,
  };
}

function verifyFixtureIndex(indexObj, rootDir) {
  const issues = [];
  if (!indexObj || indexObj.schemaVersion !== 1 || !Array.isArray(indexObj.fixtures) || indexObj.fixtures.length === 0) {
    return { id: 'fixtures', status: 'FAIL', issues: ['tests/fixtures/index.json must have schemaVersion=1 and non-empty fixtures[]'] };
  }
  const seenIds = new Set();
  for (const item of indexObj.fixtures) {
    if (!item.id || seenIds.has(item.id)) {
      issues.push(`Missing or duplicate fixture id: ${item.id}`);
      continue;
    }
    seenIds.add(item.id);
    if (item.synthetic !== true) {
      issues.push(`[${item.id}] Fixture must explicitly set synthetic=true`);
    }
    const rel = String(item.path || '').replace(/\\/g, '/');
    if (!rel || rel.startsWith('/') || rel.includes('..')) {
      issues.push(`[${item.id}] Unsafe fixture path: ${rel}`);
      continue;
    }
    if (FORBIDDEN_PATH_SEG_RE.test(rel) || FORBIDDEN_FIXTURE_NAME_RE.test(rel)) {
      issues.push(`[${item.id}] Fixture path violates release-gate naming rules: ${rel}`);
      continue;
    }
    const abs = path.resolve(rootDir, rel);
    if (!abs.startsWith(path.resolve(rootDir) + path.sep) || !fs.existsSync(abs)) {
      issues.push(`[${item.id}] Fixture file missing: ${rel}`);
      continue;
    }
    const stat = sha256File(abs);
    if (stat.bytes > MAX_FIXTURE_BYTES) {
      issues.push(`[${item.id}] Fixture exceeds 4 MiB limit: ${stat.bytes}`);
    }
    if (stat.bytes !== item.bytes) {
      issues.push(`[${item.id}] Byte size mismatch (expected ${item.bytes}, actual ${stat.bytes})`);
    }
    if (stat.sha256 !== item.sha256) {
      issues.push(`[${item.id}] SHA-256 mismatch (expected ${item.sha256}, actual ${stat.sha256})`);
    }
    const text = stat.buf.toString('utf8');
    if (EIGHT_DIGIT_ID_RE.test(text)) {
      issues.push(`[${item.id}] Synthetic fixture contains 8+ digit userId/friendCode`);
    }
  }
  return {
    id: 'fixtures',
    status: issues.length === 0 ? 'PASS' : 'FAIL',
    fixtureCount: indexObj.fixtures.length,
    issues,
  };
}

function verifyCheckouts(versions, rootDir, options = {}) {
  const requireCheckouts = Boolean(options.requireCheckouts);
  const issues = [];
  const verified = [];

  const ign = runGit(rootDir, ['check-ignore', '-q', '--', '.local/upstream']);
  if (ign.status !== 0) {
    issues.push('.local/upstream is not ignored by .gitignore');
  }

  for (const src of versions.sources || []) {
    const checkoutDir = path.join(rootDir, '.local', 'upstream', src.id, src.commit);
    if (!fs.existsSync(checkoutDir)) {
      if (requireCheckouts) {
        issues.push(`[${src.id}] Missing pinned checkout at .local/upstream/${src.id}/${src.commit}`);
      } else {
        verified.push({ id: src.id, present: false, commit: src.commit });
      }
      continue;
    }
    const head = runGit(checkoutDir, ['rev-parse', 'HEAD']);
    if (head.status !== 0 || head.stdout !== src.commit) {
      issues.push(`[${src.id}] Checkout HEAD mismatch (expected ${src.commit}, got ${head.stdout || 'error'})`);
    }
    const anchorPath = path.join(checkoutDir, src.anchor);
    if (!fs.existsSync(anchorPath)) {
      issues.push(`[${src.id}] Anchor file missing: ${src.anchor}`);
    }
    const licensePath = path.join(checkoutDir, 'LICENSE');
    if (!fs.existsSync(licensePath)) {
      issues.push(`[${src.id}] LICENSE file missing`);
    } else {
      const licText = fs.readFileSync(licensePath, 'utf8');
      const headerRe = LICENSE_HEADER_PATTERNS[src.license];
      if (headerRe && !headerRe.test(licText.slice(0, 1024))) {
        issues.push(`[${src.id}] LICENSE content does not match declared ${src.license}`);
      }
    }
    if (fs.existsSync(path.join(checkoutDir, '.gitmodules'))) {
      issues.push(`[${src.id}] Unexpected .gitmodules present; submodule SHAs must be audited and pinned`);
    }
    verified.push({ id: src.id, present: true, commit: head.stdout });
  }

  return {
    id: 'checkouts',
    status: issues.length === 0 ? 'PASS' : 'FAIL',
    requireCheckouts,
    verified,
    issues,
  };
}

function buildRebuildCommands(versions) {
  return (versions.sources || []).map((src) => {
    const relDir = `.local/upstream/${src.id}/${src.commit}`;
    const url = `https://github.com/${src.repo}.git`;
    return {
      id: src.id,
      repo: src.repo,
      commit: src.commit,
      dir: relDir,
      commands: [
        `New-Item -ItemType Directory -Force -Path '${relDir}' | Out-Null`,
        `git -C '${relDir}' init`,
        `git -C '${relDir}' remote add origin '${url}'`,
        `git -C '${relDir}' fetch --depth 1 origin ${src.commit}`,
        `git -C '${relDir}' checkout --detach ${src.commit}`,
      ],
    };
  });
}

function verifyWorkspace(rootDir, options = {}) {
  const versionsPath = path.join(rootDir, 'upstream/versions.json');
  const noticesPath = path.join(rootDir, 'upstream/NOTICES.md');
  const modulesPath = path.join(rootDir, 'docs/handoff/03-MODULES.md');
  const fixtureIndexPath = path.join(rootDir, 'tests/fixtures/index.json');

  const versions = JSON.parse(fs.readFileSync(versionsPath, 'utf8'));
  const noticesText = fs.existsSync(noticesPath) ? fs.readFileSync(noticesPath, 'utf8') : '';
  const modulesText = fs.existsSync(modulesPath) ? fs.readFileSync(modulesPath, 'utf8') : '';
  const fixtureIndex = fs.existsSync(fixtureIndexPath)
    ? JSON.parse(fs.readFileSync(fixtureIndexPath, 'utf8'))
    : null;

  const checks = [
    verifyManifest(versions),
    verifyNotices(versions, noticesText),
    verifyModulesLicenseLinks(versions, modulesText),
    verifyAdapterContracts(versions, rootDir),
    verifyFixtureIndex(fixtureIndex, rootDir),
    verifyCheckouts(versions, rootDir, options),
  ];

  const failed = checks.filter((c) => c.status !== 'PASS');
  return {
    overall: failed.length === 0 ? 'PASS' : 'FAIL',
    checkedAtUtc: new Date().toISOString(),
    checks,
  };
}

function main(argv) {
  const rootDir = path.resolve(__dirname, '../..');
  const flags = new Set(argv);
  if (flags.has('--print-rebuild')) {
    const versions = JSON.parse(fs.readFileSync(path.join(rootDir, 'upstream/versions.json'), 'utf8'));
    const plan = buildRebuildCommands(versions);
    for (const item of plan) {
      console.log(`# ${item.id} (${item.repo} @ ${item.commit})`);
      for (const cmd of item.commands) console.log(cmd);
    }
    return 0;
  }

  const report = verifyWorkspace(rootDir, {
    requireCheckouts: flags.has('--require-checkouts'),
  });
  if (flags.has('--json')) {
    console.log(JSON.stringify(report, null, 2));
  } else {
    for (const c of report.checks) {
      console.log(`[${c.status}] ${c.id}${c.issues.length ? ': ' + c.issues.join('; ') : ''}`);
    }
    console.log(`OVERALL: ${report.overall}`);
  }
  return report.overall === 'PASS' ? 0 : 1;
}

if (require.main === module) {
  process.exit(main(process.argv.slice(2)));
}

module.exports = {
  ADAPTER_CONTRACT_MAP,
  buildRebuildCommands,
  verifyAdapterContracts,
  verifyCheckouts,
  verifyFixtureIndex,
  verifyManifest,
  verifyModulesLicenseLinks,
  verifyNotices,
  verifyWorkspace,
};
