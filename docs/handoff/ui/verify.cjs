'use strict';
// No external dependency. Validates the UI *fixture*, not the production solver or a browser.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const html = fs.readFileSync(path.join(__dirname, 'index.html'), 'utf8');
const source = html.match(/<script>([\s\S]*?)<\/script>/)[1];
const ids = [...html.split('<script>')[0].matchAll(/\sid="([\w-]+)"/g)].map(x => x[1]);
assert.equal(new Set(ids).size, ids.length);
assert(!/<(?:link|script|img|iframe)\b[^>]*(?:href|src)\s*=/i.test(html));
new vm.Script(source);
const api = vm.runInNewContext(source.split('function plot()')[0] + '\n;({solve,base})');
const seed = api.base();
let checks = 0;
for(let mask=0; mask<32; mask++){
  const snap = {...seed, events:[1,2].map(x=>!!(x&mask)), teams:[4,8,16].map(x=>!!(x&mask))};
  const curves = api.solve(snap);
  assert.equal(curves.length,4);
  for (const c of curves) {
    assert.equal(c.length,31);
    for (let i=0;i<c.length;i++) {
      const p=c[i], [a,b,d]=p.runs;
      assert(p.runs.every((x,j)=>Number.isInteger(x)&&x>=0&&(!x||(snap.events[j===2?1:0]&&snap.teams[j]))));
      assert.equal(p.count,a+b+d);
      assert.equal(p.ap,p.count*40);
      assert.equal(p.apples,Math.max(0,p.ap-800)/10);
      assert(p.apples<=i*4);
      assert.equal(p.bond,a*3200+b*4900+d*6200);
      const gain=[(10*a+10*b+2*d)/10,(2*a+2*b+10*d)/10,70*a+40*b];
      assert.deepEqual([...p.gains],gain);
      assert(Math.abs(p.mean-(gain.reduce((s,v,k)=>s+Math.min(1,v/snap.targets[k]),0)/3))<1e-9);
      checks++;
    }
  }
}
const first = api.solve(seed)[2][18];
assert.deepEqual([...first.runs],[17,10,11]);
assert.equal(first.ap,1520);
assert.equal(first.bond,171600);
assert.equal((first.mean*100).toFixed(1),'87.5');
console.log('PASS: offline UI sample, '+checks+' fixture outcomes; default 17/10/11, 1520 AP, 171600 bond, 87.5%');
