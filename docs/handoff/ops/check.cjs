// SPDX-License-Identifier: AGPL-3.0-only
// Local, offline contract checks. No git write, subprocess shell or network.
const fs = require('node:fs'), path = require('node:path');
const cp = require('node:child_process');
const assert = require('node:assert/strict');
const root = path.resolve(__dirname,'../../..');
const at = (...p) => path.join(root,...p);
const text = f => fs.readFileSync(f,'utf8');
const run = (...args) => {
  const r = cp.spawnSync(process.execPath,args,{cwd:root,stdio:'inherit',shell:false});
  if (r.error) throw r.error;
  assert.equal(r.status,0,'failed: '+args.join(' '));
};
const locks = JSON.parse(text(at('upstream/versions.json')));
const spec = text(at('docs/handoff/03-MODULES.md'));
for (const s of locks.sources) {
  assert.match(s.commit,/^[a-f0-9]{40}$/);
  assert.ok(spec.includes('/'+s.repo+'/blob/'+s.commit+'/LICENSE'), 'Update license link for '+s.id);
}
const folder=at('docs/handoff');
const files=[at('README.md'),at('docs/handoff/ops/README.md'),
  ...fs.readdirSync(folder).filter(f=>f.endsWith('.md')).map(f=>path.join(folder,f))];
for (const f of files) {
  for (const [,link] of text(f).matchAll(/\]\(([^)\s]+)\)/g)) {
    if (/^(?:https?:|#|mailto:)/.test(link)) continue;
    const target=path.resolve(path.dirname(f),decodeURIComponent(link.split('#')[0]));
    assert.ok(target.startsWith(root+path.sep)&& fs.existsSync(target),path.basename(f)+' missing link: '+link);
  }
}
const plan = text(at('docs/handoff/PROGRESS.md'));
const steps=[...plan.matchAll(/^\|\s*(P[0-7]\.\d{2,3})\s*\|/gm)].map(m=>m[1]);
assert.ok(steps.length>=35 && new Set(steps).size===steps.length,'progress IDs');
const refs=files.filter(f=>/0[123]-/.test(path.basename(f))).map(text).join('\n');
for (const step of steps) assert.ok(refs.includes(step),'undocumented '+step);
console.log('PASS: upstream pins, local Markdown links and '+steps.length+' step IDs');
const tests = fs.readdirSync(at('packages/optimizer/test')).filter(f=>f.endsWith('.test.cjs')).sort();
assert.ok(tests.includes('optimizer.test.cjs'));
run('--test',...tests.map(f=>'packages/optimizer/test/'+f));
run('docs/handoff/ui/verify.cjs');
console.log('PASS: SHEBA handoff. No real account, native Flutter or BBChannel validation implied.');
