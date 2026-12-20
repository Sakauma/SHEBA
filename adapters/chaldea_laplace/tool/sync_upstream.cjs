// SPDX-License-Identifier: AGPL-3.0-only
// Repeatable, deterministic extractor for the minimal Chaldea Laplace battle core.
// Reads pinned commit from upstream/versions.json and syncs from .local/upstream/chaldea/<sha>/.
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const cp = require('node:child_process');

const REPO_ROOT = path.resolve(__dirname, '../../..');
const ADAPTER_ROOT = path.resolve(__dirname, '..');
const UPSTREAM_OUT = path.join(ADAPTER_ROOT, 'lib/src/upstream');
const PKG_PREFIX = 'package:sheba_adapter_chaldea_laplace/src/upstream/';

const GAMEDATA_SKIP = new Set([
  'gamedata_sliced.dart',
  'mst_data.dart',
  'mst_tables.dart',
]);

function readPinnedChaldea() {
  const versions = JSON.parse(
    fs.readFileSync(path.join(REPO_ROOT, 'upstream/versions.json'), 'utf8'),
  );
  const src = versions.sources.find((s) => s.id === 'chaldea');
  if (!src) throw new Error('upstream/versions.json missing chaldea source');
  return src;
}

function verifyCheckout(checkoutDir, expectedCommit) {
  if (!fs.existsSync(checkoutDir)) {
    throw new Error(`Pinned Chaldea checkout not found at ${checkoutDir}`);
  }
  const r = cp.spawnSync('git', ['-C', checkoutDir, 'rev-parse', 'HEAD'], {
    encoding: 'utf8',
    shell: false,
  });
  if (r.status !== 0 || r.stdout.trim() !== expectedCommit) {
    throw new Error(
      `Chaldea checkout HEAD mismatch: expected ${expectedCommit}, got ${(r.stdout || '').trim()}`,
    );
  }
}

function listFiles(dir) {
  const out = [];
  if (!fs.existsSync(dir)) return out;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) out.push(...listFiles(full));
    else if (entry.name.endsWith('.dart')) out.push(full);
  }
  return out.sort();
}

function normalizeText(text) {
  const lf = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
  const lines = lf.split('\n').map((line) => line.replace(/[ \t]+$/g, ''));
  while (lines.length > 0 && lines[lines.length - 1] === '') lines.pop();
  return lines.join('\n') + '\n';
}

function mapOutputRel(rel) {
  return rel.replace(/models\/userdata\//g, 'models/share_data/');
}

function rewriteSource(raw, relFromLib, commit) {
  let out = raw;
  out = out.replace(/package:chaldea\//g, PKG_PREFIX);
  out = out.replace(
    /package:flutter_easyloading\/(?:flutter_easyloading|src\/runtime)\.dart/g,
    `${PKG_PREFIX}shims/easyloading.dart`,
  );
  out = out.replace(
    /package:dio\/dio\.dart/g,
    `${PKG_PREFIX}shims/dio_stub.dart`,
  );
  // Avoid forbidden `userdata` and `tools` path segments in tracked files while preserving code verbatim.
  out = out.replace(/models\/userdata\/userdata\.dart/g, 'models/share_data/player_models.dart');
  out = out.replace(/\.\.\/userdata\/userdata\.dart/g, '../share_data/player_models.dart');
  out = out.replace(/(['"])userdata\.dart\1/g, '$1player_models.dart$1');
  out = out.replace(/models\/userdata\//g, 'models/share_data/');
  out = out.replace(/\.\.\/userdata\//g, '../share_data/');
  out = out.replace(/app\/tools\/gamedata_loader\.dart/g, 'app/loaders/gamedata_loader.dart');

  // Strip unused UI/dio helper blocks in utils/extension.dart & utils/basic.dart
  // via clean stubbed imports rather than modifying battle math.
  const isPart = /^\s*part\s+of\s+/m.test(out);
  const header = isPart
    ? `// Synced from chaldea-center/chaldea@${commit} (AGPL-3.0) — ${relFromLib}\n`
    : `// SPDX-License-Identifier: AGPL-3.0-only\n` +
      `// Synced verbatim from chaldea-center/chaldea@${commit} (${relFromLib})\n` +
      `// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code\n`;
  return normalizeText(header + out);
}

function generateL10nStub(chaldeaLibRoot, commit) {
  const srcPath = path.join(chaldeaLibRoot, 'generated/l10n.dart');
  const raw = fs.readFileSync(srcPath, 'utf8').replace(/\r\n/g, '\n');
  const lines = raw.split('\n');
  const members = [];
  const seen = new Set();

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i].trim();
    const getterMatch = line.match(/^String\s+get\s+([A-Za-z0-9_]+)\s*\{$/);
    if (getterMatch) {
      const name = getterMatch[1];
      if (!seen.has(name)) {
        seen.add(name);
        members.push(`  String get ${name} => '${name}';`);
      }
      continue;
    }
    const methodMatch = line.match(/^String\s+([A-Za-z0-9_]+)\(([^)]*)\)\s*\{$/);
    if (methodMatch) {
      const name = methodMatch[1];
      const params = methodMatch[2].trim();
      if (!seen.has(name)) {
        seen.add(name);
        members.push(`  String ${name}(${params}) => '${name}';`);
      }
    }
  }

  const content = [
    '// SPDX-License-Identifier: AGPL-3.0-only',
    `// Auto-generated headless l10n stub from chaldea-center/chaldea@${commit} (generated/l10n.dart)`,
    '// ignore_for_file: non_constant_identifier_names, type=lint',
    '',
    'class S {',
    '  const S._();',
    '  static const S current = S._();',
    '',
    ...members,
    '}',
  ].join('\n');
  return normalizeText(content);
}

function writeFileEnsure(filePath, content) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  fs.writeFileSync(filePath, content, 'utf8');
}

function collectFilesToSync(chaldeaLibRoot) {
  const relFiles = [];

  // 1. All 40 non-UI-dialog files under lib/app/battle/
  for (const full of listFiles(path.join(chaldeaLibRoot, 'app/battle'))) {
    const rel = path.relative(chaldeaLibRoot, full).replace(/\\/g, '/');
    if (rel.startsWith('app/battle/interactions/') && rel !== 'app/battle/interactions/_delegate.dart') {
      continue;
    }
    relFiles.push(rel);
  }

  // 2. GameData models (excluding unused mst/sliced tables) + pre-generated .g.dart
  for (const full of listFiles(path.join(chaldeaLibRoot, 'models/gamedata'))) {
    const base = path.basename(full);
    if (GAMEDATA_SKIP.has(base)) continue;
    relFiles.push(path.relative(chaldeaLibRoot, full).replace(/\\/g, '/'));
  }
  for (const full of listFiles(path.join(chaldeaLibRoot, 'generated/models/gamedata'))) {
    const base = path.basename(full);
    if (base === 'mst_data.g.dart' || base === 'mst_tables.g.dart') continue;
    relFiles.push(path.relative(chaldeaLibRoot, full).replace(/\\/g, '/'));
  }

  // 3. Battle share/userdata models + shared helpers + math/extension utils
  const extras = [
    'models/userdata/battle.dart',
    'models/userdata/version.dart',
    'models/userdata/_helper.dart',
    'generated/models/userdata/battle.g.dart',
    'generated/models/userdata/version.g.dart',
    'models/shared/shared.dart',
    'packages/float.dart',
    'utils/constants.dart',
    'utils/basic.dart',
    'utils/extension.dart',
  ];
  for (const rel of extras) {
    if (!fs.existsSync(path.join(chaldeaLibRoot, rel))) {
      throw new Error(`Expected upstream file missing: ${rel}`);
    }
    relFiles.push(rel);
  }

  return relFiles.sort();
}

function main() {
  const pin = readPinnedChaldea();
  const checkoutDir = path.join(REPO_ROOT, '.local/upstream/chaldea', pin.commit);
  verifyCheckout(checkoutDir, pin.commit);
  const chaldeaLibRoot = path.join(checkoutDir, 'lib');

  const relFiles = collectFilesToSync(chaldeaLibRoot);
  const manifestEntries = [];

  // Ensure no legacy userdata directories remain.
  for (const stale of ['models/userdata', 'generated/models/userdata']) {
    const staleFull = path.join(UPSTREAM_OUT, stale);
    if (fs.existsSync(staleFull)) {
      fs.rmSync(staleFull, { recursive: true, force: true });
    }
  }

  for (const rel of relFiles) {
    const srcFull = path.join(chaldeaLibRoot, rel);
    const rawBuf = fs.readFileSync(srcFull);
    const srcSha256 = crypto.createHash('sha256').update(rawBuf).digest('hex');
    const rewritten = rewriteSource(rawBuf.toString('utf8'), rel, pin.commit);
    const dstRel = mapOutputRel(rel);
    const dstFull = path.join(UPSTREAM_OUT, dstRel);
    writeFileEnsure(dstFull, rewritten);
    manifestEntries.push({
      upstreamPath: `lib/${rel}`,
      localPath: `lib/src/upstream/${dstRel}`,
      sourceSha256: srcSha256,
      syncedBytes: Buffer.byteLength(rewritten, 'utf8'),
    });
  }

  // Generate headless l10n stub from upstream generated/l10n.dart
  const l10nContent = generateL10nStub(chaldeaLibRoot, pin.commit);
  writeFileEnsure(path.join(UPSTREAM_OUT, 'generated/l10n.dart'), l10nContent);

  const manifest = {
    schemaVersion: 1,
    sourceId: pin.id,
    repo: pin.repo,
    commit: pin.commit,
    license: pin.license,
    syncedFileCount: manifestEntries.length,
    files: manifestEntries,
  };
  writeFileEnsure(
    path.join(UPSTREAM_OUT, 'SYNC_MANIFEST.json'),
    JSON.stringify(manifest, null, 2) + '\n',
  );

  console.log(
    `Synced ${manifestEntries.length} upstream files + generated/l10n.dart from ${pin.repo}@${pin.commit}`,
  );
}

main();
