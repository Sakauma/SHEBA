// Run from repo root: node packages/optimizer/demo.cjs
const fs = require('node:fs');
const {solve} = require('./src/sheba.js');
const input = process.argv[2] ? JSON.parse(fs.readFileSync(process.argv[2],'utf8')) : require('./fixtures/winter.json');
const answer = solve(input, {mode:'material',stonesFirst:true,beam:0,maxNodes:200000});
console.log(JSON.stringify(answer,null,2));
