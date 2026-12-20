// SPDX-License-Identifier: AGPL-3.0-only
// Reference Node runner for P0.05 cross-language differential verification
// against embedded Windows x64 QuickJS.
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { pathToFileURL } = require('node:url');

const REPO_ROOT = path.resolve(__dirname, '../../..');

function readPinnedPath(sourceId, relPath) {
  const versions = JSON.parse(
    fs.readFileSync(path.join(REPO_ROOT, 'upstream/versions.json'), 'utf8'),
  );
  const src = versions.sources.find((s) => s.id === sourceId);
  if (!src) throw new Error(`Missing ${sourceId} in upstream/versions.json`);
  return path.join(REPO_ROOT, '.local/upstream', sourceId, src.commit, relPath);
}

async function runReference(probe, payload) {
  if (probe === 'optimizer') {
    const sheba = require(path.join(REPO_ROOT, 'packages/optimizer/src/sheba.js'));
    return JSON.parse(sheba.solveJSON(JSON.stringify(payload)));
  }
  if (probe === 'bond') {
    const createBondEngine = require(readPinnedPath('bond', 'engine.js'));
    const engine = createBondEngine();
    return engine.plan(payload.catalog, payload.account, payload.config);
  }
  if (probe === 'converter') {
    const modPath = readPinnedPath('converter', 'app/resources/js/convert.js');
    const api = await import(pathToFileURL(modPath).href);
    const ctx = api.createContext(payload.mappingData);
    return api.convertTeam(payload.team, ctx, payload.options || {});
  }
  throw new Error(`Unknown probe: ${probe}`);
}

async function main() {
  const probe = process.argv[2];
  if (!probe) {
    throw new Error('Usage: node node_reference.cjs <optimizer|bond|converter> [payloadFile]');
  }
  const raw = process.argv[3]
    ? fs.readFileSync(process.argv[3], 'utf8')
    : fs.readFileSync(0, 'utf8');
  const payload = JSON.parse(raw);
  const result = await runReference(probe, payload);
  process.stdout.write(JSON.stringify(result) + '\n');
}

main().catch((err) => {
  process.stderr.write(String(err && err.stack ? err.stack : err) + '\n');
  process.exit(1);
});
