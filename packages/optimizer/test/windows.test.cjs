// SPDX-License-Identifier: AGPL-3.0-only
const assert=require('node:assert/strict');
const {solve}=require('../src/sheba.js');
let seed=81266,pass=0;
const rnd=n=>{seed=(Math.imul(1664525,seed)+1013904223)>>>0;return Math.floor((seed/4294967296)*n)};
require('node:test')('240 independent two-window count-vector checks with a return and lock',()=>{
for(let t=0;t<240;t++){
 const p0=rnd(3),p1=rnd(3),g=rnd(3),lock=rnd(3),goal=1+rnd(8);
 const vals=Array.from({length:4},()=>[rnd(4),1+rnd(5)]);
 const input={version:1,selectedEvents:['test'],people:[{id:'S',remaining:8,stones:[{at:6,amount:1}]}],
   targets:[{id:'M',need:goal}],apples:[{id:'A',ap:40,stock:g}],
   windows:[{id:'a',ap:p0*40,maxRuns:3},{id:'b',ap:p1*40,maxRuns:3}],
   tracks:[{id:'ticket'}], rewards:[{id:'r',track:'ticket',first:2,apples:{A:1}}],
   choices:vals.map(([m,s],i)=>({id:'v'+i,quest:'q'+i,setup:'s'+i,team:'t'+i,items:{M:m},bond:{S:s},ap:40,
     tracks:{ticket:i===0?1:0},source:'chaldea',samples:10,approved:true,event:'test',window:i<2?'a':'b'})),
   locks:[{id:'l',choices:['v3'],min:lock}]};
 let best=-Infinity;
 // Independently enumerate count vectors. Put refund-producing runs first (identical costs).
 const score=(m,u,b,r)=>(Math.min(goal,m)*1e6-u*1e4+Math.min(8,b)*100-r);
 for(let a=0;a<=3;a++)for(let b=0;b<=3-a;b++)for(let c=0;c<=3;c++)for(let d=lock;d<=3-c;d++){
  if (a>=2 && p0+g<2) continue;
  const r=a+b+c+d, supplied=g+Number(a>=2);
  const u=Math.max(0,a+b-p0,r-p0-p1);
  if (u>supplied)continue;
  const gain=j=>[a,b,c,d].reduce((x,n,i)=>x+n*vals[i][j],0);
  best=Math.max(best,score(gain(0),u,gain(1),r));
 }
 const out=solve(input,{mode:'material',beam:0,maxNodes:1000000});
 assert.equal(out.exhaustive,true);
 const p=out.plan;
 assert.equal(p?score(p.materials.M,p.apples.A,p.totalBond,p.runs):-Infinity,best,'trial '+t);
 pass++;
}
assert.equal(pass,240);
});
