// SPDX-License-Identifier: AGPL-3.0-only
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const { solve, solveJSON, curve, remaining } = require('../src/sheba.js');
const winter = require('../fixtures/winter.json');
const exact = (x,o) => solve(x,{mode:'material',beam:0,...o});
const variant = (id, items, extra = {}) => ({id,items,event:'e',window:'w',quest:'Q'+id,team:'T'+id,
  setup:id,approved:true,ap:40,source:'chaldea',samples:100,...extra});
const base = () => ({version:1, selectedEvents:['e'], targets:[{id:'X',need:2}], people:[], apples:[],
  windows:[{id:'w',ap:80,maxRuns:2}], choices:[variant('A',{X:1})]});

test('snapshot uses the original baseline, never applies the same delta twice', () => {
  assert.deepEqual([80,105,105,200,60].map(x=>remaining(100,80,x)), [100,75,75,0,100]);
});
test('joint winter example: no cross-window double count, first box pays only once', () => {
  const copy=JSON.stringify(winter), r=exact(winter,{stonesFirst:true}), p=r.plan;
  assert.equal(r.status,'optimal'); assert.equal(p.runs,5); assert.equal(p.usedAp,200);
  assert.deepEqual(p.missing,{X:0,Y:0}); assert.equal(p.totalBond,600); assert.equal(p.stones,3);
  assert.deepEqual(p.returned,{gold:0,blue:1}); assert.equal(p.switches,1);
  assert.equal(p.grossAppleAp,120); assert.equal(p.netAppleAp,80);
  assert.equal(p.steps.reduce((x,s)=>x+s.runs,0),5);
  assert.equal(p.steps.at(-1).after.materials.X,4000);
  assert.equal(p.steps.filter(s=>s.tea).reduce((x,s)=>x+s.runs,0),1); assert.equal(JSON.stringify(winter),copy);
});
test('embedded JS runtime interface agrees with CommonJS', () => {
  const box = {}; vm.runInNewContext(fs.readFileSync(require.resolve('../src/sheba.js'),'utf8'),box);
  const s=JSON.stringify({input:winter,options:{mode:'bond',beam:20}});
  assert.equal(solveJSON(s),box.SHEBA.solveJSON(s)); assert.deepEqual(JSON.parse(solveJSON(s)), solve(winter,{mode:'bond',beam:20}));
});
test('exclude unselected events, missing and non-Chaldea stats; never invent teams',()=>{
  const x=base();
  x.choices.push(variant('B',{X:5},{samples:0}),variant('C',{X:5},{event:'other'}),variant('D',{X:5},{source:'manual'}));
  const r=exact(x); assert.deepEqual(r.skipped,['B','C','D']); assert.equal(r.plan.runs,2);
  x.choices[0].approved=false; assert.throws(()=>exact(x),/unapproved/);
});
test('tiered material fairness: prefer 80/80 to 100/20, configurable priority overrides',()=>{
  const x=base(); x.targets=[{id:'X',need:100},{id:'Y',need:100}]; x.windows[0].maxRuns=1;
  x.choices=[variant('A',{X:100,Y:20}),variant('B',{X:80,Y:80})];
  assert.equal(exact(x).plan.steps[0].choice,'B'); x.targets[0].priority=5;
  assert.equal(exact(x).plan.steps[0].choice,'A');
});
test('overproduction has no utility; no implicit demand or forced consumption',()=>{
  const x=base(); x.targets[0].need=1; x.apples=[{id:'G',ap:140,stock:3}];
  x.windows[0].ap=0; assert.equal(exact(x,{mode:'save'}).plan.runs,1);
  assert.equal(exact(x).plan.materialUtility,1);
});
test('apple reserve, limit, packing and integer gross budget',()=>{
  const x=base(); x.windows[0].ap=0; x.apples=[{id:'A',ap:100,stock:2,reserve:1},{id:'B',ap:40,stock:3,limit:2}];
  assert.deepEqual(exact(x).plan.apples,{A:0,B:2});
  assert.deepEqual(curve(x,[80,0,40,80],{mode:'material',beam:0}).map(b=>b.plan.runs),[0,1,2]);
  x.apples[1].limit=1; x.apples[0].reserve=2; assert.equal(exact(x).plan.runs,1);
});
test('neither a future window nor a reward from this run can finance the first run',()=>{
  const x=base(); x.windows[0].ap=0; x.windows.push({id:'later',ap:40,maxRuns:2}); x.apples=[{id:'A',ap:40,stock:0}];
  x.tracks=[{id:'t'}]; x.choices[0].tracks={t:2}; x.rewards=[{id:'gift',track:'t',first:2,apples:{A:1}}];
  assert.equal(exact(x).plan.runs,0); x.windows[0].ap=40;
  assert.equal(exact(x).plan.runs,2); assert.equal(exact(x).plan.apples.A,1);
});
test('multi-threshold finite payouts with indivisible rewards',()=>{
  const x=base(); x.targets[0].need=20; x.tracks=[{id:'t'}]; x.choices[0].tracks={t:5};
  x.rewards=[{id:'boxes',track:'t',first:1,every:2,limit:4,items:{X:2}}];
  assert.equal(exact(x).plan.materials.X,10);
});
test('bond is shared, capped and a verified threshold counts exactly once',()=>{
  const x=base(); x.people=[{id:'p',remaining:100,stones:[{at:90,amount:3}]}];
  x.choices[0].bond={p:70}; x.choices.push(variant('B',{X:1},{bond:{p:70}}));
  x.locks=[{id:'oneA',choices:['A'],min:1,max:1}];
  const p=exact(x).plan; assert.equal(p.stones,3); assert.equal(p.totalBond,100); assert.equal(p.switches,1);
  x.people[0].stones.push({at:110,amount:30}); assert.throws(()=>exact(x),/verified cap/);
});
test('valid dynamic backline changes, no unsynced dreamfire extension',()=>{
  const x=base(); x.people=[{id:'p',remaining:40}];
  x.choices[0].bond={p:50}; x.choices[0].requireRoom=['p'];
  x.choices.push(variant('B',{X:2},{minBond:{p:40}}));
  const p=exact(x).plan; assert.deepEqual(p.steps.map(s=>s.choice),['A','B']); assert.equal(p.bond.p,40);
});
test('choose effective points or stone thresholds, not identical policies',()=>{
  const x=base(); x.windows[0].maxRuns=1; x.people=[{id:'p',remaining:100},{id:'q',remaining:20,stones:[{at:10,amount:3}]}];
  x.choices[0].bond={p:90}; x.choices.push(variant('B',{X:1},{bond:{q:10}}));
  assert.equal(exact(x,{mode:'bond'}).plan.totalBond,90);
  assert.equal(exact(x,{mode:'bond',stonesFirst:true}).plan.stones,3);
});
test('expired tea excluded; carrying a valid tea into a later slot is possible',()=>{
  const x=base(); x.windows[0].tea=1; x.windows.push({id:'late',maxRuns:2,ap:80,carryCap:0});
  x.choices[0].window='late'; x.choices[0].tea=true; assert.equal(exact(x).plan.runs,0);
  x.windows[0].teaUntil='late'; assert.equal(exact(x).plan.runs,1);
});
test('a passive threshold only changes profiles on the next run',()=>{
  const x=base(); x.people=[{id:'p',remaining:80}]; x.targets[0].need=9;
  x.choices=[variant('start',{X:5},{bond:{p:40},beforeBond:{p:40}}),
    variant('after',{X:3},{bond:{p:50},minBond:{p:40}})];
  const r=exact(x);
  assert.equal(r.plan.materials.X,8);
  assert.deepEqual(r.plan.steps.map(s=>s.choice),['start','after']);
});
test('lock and hard conflicts are visible and not silently solved',()=>{
  const x=base(); x.targets[0].hard=true; x.locks=[{id:'keep',choices:['A'],max:1}];
  const r=exact(x); assert.equal(r.status,'infeasible'); assert.equal(r.plan,null); assert.equal(r.closest.missing.X,1);
  x.locks[0].min=3; x.locks[0].max=3; assert.equal(exact(x).closest.lockShortfall.keep,1);
});
test('beam and node caps never claim a proof; premature stop with hard gap is unknown',()=>{
  const x=base(); x.choices.push(variant('B',{X:1}));
  assert.equal(solve(x,{beam:1}).status,'candidate');
  x.targets[0].hard=true; assert.equal(exact(x,{maxNodes:1}).status,'unknown');
});
test('allow optional fewer switches without violating a locked target',()=>{
  const x=base(); x.targets=[{id:'X',need:200,hard:true}];
  x.people=[{id:'p',remaining:100},{id:'q',remaining:100}];
  x.choices=[variant('A',{X:100},{bond:{p:100,q:49}}),variant('B',{X:100},{bond:{q:100}})];
  assert.equal(exact(x).plan.switches,1);
  const r=exact(x,{switchLoss:0.011}); assert.equal(r.plan.switches,0); assert.equal(r.beforeSwitchReduction.totalBond,200);
  assert.equal(r.plan.totalBond,198); assert.equal(r.plan.missing.X,0);
});
test('balanced mode exposes a tradeoff and a monotone history',()=>{
  const x=base(); x.windows[0].maxRuns=1; x.targets[0].need=100; x.people=[{id:'p',remaining:100}];
  x.choices=[variant('A',{X:100}),variant('B',{X:89},{bond:{p:85}}),variant('C',{X:10},{bond:{p:100}})];
  const r=exact(x,{mode:'balanced'}); assert.equal(r.plan.steps[0].choice,'B'); assert.equal(r.frontier.length,3);
});
test('invalid inputs and negative budget are rejected',()=>{
  for (const patch of [{ap:0},{items:{X:-1}},{bond:{n:25}},{ap:0.5},{window:'unknown'}]) {
    const x=base(); Object.assign(x.choices[0],patch); assert.throws(()=>solve(x));
  }
  assert.throws(()=>solve(base(),{grossLimit:-1})); assert.throws(()=>solve(base(),{mode:'unsafe'}));
});
test('independent integer brute force vs exact solver on 120 seeded two-quest instances',()=>{
  let seed=913;
  function rnd(n) {seed=(1664525*seed+1013904223)>>>0;return seed%n;}
  for (let k=0;k<120;k++) {
    const x=base(), n=1+rnd(7), a=1+rnd(6), b=1+rnd(6), goal=1+rnd(15);
    x.targets[0].need=goal; x.windows[0]={id:'w',ap:40*n,maxRuns:n};
    x.people=[{id:'p',remaining:3+rnd(40)}];
    const s=1+rnd(6), t=1+rnd(6);
    x.choices=[variant('A',{X:a},{bond:{p:s}}),variant('B',{X:b},{bond:{p:t}})];
    let ref=-1;
    for(let i=0;i<=n;i++) for(let j=0;j<=n-i;j++) {
      const m=Math.min(goal,i*a+j*b), f=Math.min(x.people[0].remaining,i*s+j*t);
      ref=Math.max(ref,m*10000+f*100-i-j);
    }
    const r=exact(x), p=r.plan;
    assert.equal(r.status,'optimal');
    assert.equal(Math.min(goal,p.materials.X)*10000+p.totalBond*100-p.runs,ref,'case '+k);
  }
});
test('permuting equal-priority inputs never justifies an extra apple',()=>{
  const x=base(); x.windows[0]={id:'w',ap:20,maxRuns:1};
  x.targets=['X','Y','Z'].map(id=>({id,need:1000})); x.apples=[{id:'B',ap:40,stock:1}];
  x.choices=[variant('A',{X:300,Y:200,Z:100},{ap:20}),variant('B',{X:100,Y:200,Z:300})];
  for (const mode of ['save','material','bond','balanced']) {
    assert.equal(exact(x,{mode}).plan.grossAppleAp,0);
    x.targets.reverse(); assert.equal(exact(x,{mode}).plan.grossAppleAp,0);
  }
});
test('switch loss on exact decimal boundary is inclusive',()=>{
  const x=base(); x.targets[0].need=1000;
  x.choices=[variant('A',{X:50}),variant('B',{X:50}),variant('C',{X:45})];
  x.locks=['A','B'].map(id=>({id,choices:[id],max:1}));
  assert.equal(exact(x,{switchLoss:0.1}).plan.switches,0);
  assert.equal(exact(x,{switchLoss:0.099}).plan.switches,1);
});
test('first feasible payment survives a partial enumeration',()=>{
  const x=base(); x.windows[0]={id:'w',ap:0,maxRuns:1};
  x.apples=[40,50].map(ap=>({id:String(ap),stock:1,ap})); x.targets=[{id:'X',need:1,hard:true}];
  let found=false;
  for (let maxNodes=1;maxNodes<=10;maxNodes++) {
    const r=exact(x,{maxNodes}); assert.ok(r.visited<=maxNodes);
    if (found) assert.ok(r.plan);
    found=!!r.plan;
  }
  assert.ok(found);
});
test('quick search reaches a 100-run hard goal with four apple types and ten setups',()=>{
  const x=base(); x.targets=[{id:'X',need:100,hard:true}]; x.windows=[{id:'w',ap:0,maxRuns:100}];
  x.apples=[10,40,72,144].map(ap=>({id:String(ap),ap,stock:100}));
  x.choices=Array.from({length:10},(_,i)=>variant('setup'+i,{X:1}));
  const r=solve(x); assert.equal(r.status,'candidate'); assert.equal(r.plan.runs,100);
});
test('segmented per-window appleMin and appleMax constraints enforce exact window spending',()=>{
  const x=base();
  x.targets=[{id:'X',need:4,hard:true}];
  x.apples=[{id:'gold',ap:120,stock:2},{id:'blue',ap:40,stock:4}];
  x.windows=[
    {id:'w1',ap:0,maxRuns:3,appleMax:{gold:0},appleMin:{blue:2}},
    {id:'w2',ap:0,maxRuns:3,appleMin:{gold:1},appleMax:{gold:1}},
  ];
  x.choices=[variant('A',{X:1},{window:'w1'}),variant('B',{X:1},{window:'w2'})];
  const r=exact(x);
  assert.equal(r.status,'optimal');
  assert.equal(r.plan.windowApples.w1.gold,0);
  assert.ok(r.plan.windowApples.w1.blue>=2);
  assert.equal(r.plan.windowApples.w2.gold,1);
  assert.deepEqual(r.plan.windowAppleShortfall,{w1:{gold:0,blue:0},w2:{gold:0,blue:0}});
  // Impossible segmented cap (gold max=0 in both windows, blue stock=1) -> infeasible.
  x.apples[1].stock=1;
  x.windows[1].appleMin={}; x.windows[1].appleMax={gold:0};
  const bad=exact(x);
  assert.equal(bad.status,'infeasible');
  assert.equal(bad.plan,null);
});
test('global appleCountLimit caps physical pieces across kinds, separate from gross AP',()=>{
  const x=base(); x.targets=[{id:'X',need:3,hard:true}];
  x.windows=[{id:'w',ap:40,maxRuns:3}]; x.choices=[variant('A',{X:1})];
  x.apples=[{id:'silver',ap:40,stock:2}];
  assert.equal(exact(x,{appleCountLimit:1}).status,'infeasible');
  const two=exact(x,{appleCountLimit:2});
  assert.equal(two.status,'optimal');
  assert.deepEqual(two.plan.apples,{silver:2});
  assert.equal(two.plan.grossAppleAp,80);
  // With two kinds the solver must still consume at most one physical piece.
  const y=base(); y.windows=[{id:'w',ap:0,maxRuns:2}];
  y.apples=[{id:'gold',ap:80,stock:1},{id:'silver',ap:40,stock:1}];
  const one=exact(y,{appleCountLimit:1});
  assert.equal(one.status,'optimal');
  assert.equal(Object.values(one.plan.apples).reduce((a,b)=>a+b,0),1);
  assert.equal(one.plan.apples.gold,1);
  // Curve over piece counts uses the same constraint: 1 piece cannot reach 2 runs.
  const pieceCurve=[0,1,2].map(appleCountLimit=>solve(x,{mode:'material',beam:0,appleCountLimit}));
  assert.deepEqual(pieceCurve.map(r=>r.plan ? r.plan.runs : 0),[0,0,3]);
});
