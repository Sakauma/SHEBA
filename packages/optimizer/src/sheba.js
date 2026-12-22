// SPDX-License-Identifier: AGPL-3.0-only
// SHEBA 1: deterministic finite-horizon planner. No I/O, RNG, clock or native bindings.
// The Flutter adapter can load this file as a script and call SHEBA.solveJSON(text).
(function (root) {
  'use strict';
  function check(ok, message) { if (!ok) throw new Error('SHEBA: ' + message); }
  function int(v, name, min = 0) {
    // Keep the hot path free of message string building; the readable error
    // is only assembled when the invariant actually fails.
    if (!Number.isSafeInteger(v) || v < min) {
      check(false, name + ' must be an integer >= ' + min);
    }
    return v;
  }
  function add(a, b) { return int(a + b, 'sum'); }
  function id(v) { check(typeof v === 'string' && v.trim().length, 'non-empty string ID required'); return v; }
  function unique(xs, label) {
    check(Array.isArray(xs), label + ' must be an array');
    const index = new Map();
    xs.forEach((x, i) => { check(!index.has(id(x.id)), 'duplicate ' + label + ': ' + x.id); index.set(x.id, i); });
    return index;
  }
  function vec(map, index, label) {
    const v = Array(index.size).fill(0);
    check(map == null || (typeof map === 'object' && !Array.isArray(map)), label + ' must be a map');
    for (const [k, n] of Object.entries(map || {})) {
      check(index.has(k), label + ' unknown ID ' + k);
      v[index.get(k)] = int(n, label);
    }
    return v;
  }
  function bool(x, name) { check(x === undefined || typeof x === 'boolean', name + ' must be boolean'); return !!x; }
  const zeros = n => Array(n).fill(0);
  const dot = (a, b) => {
    let s = 0;
    for (let i = 0; i < a.length; i++) {
      const term = a[i] * b[i];
      if (!Number.isSafeInteger(term)) add(term, 0);
      s += term;
      if (!Number.isSafeInteger(s)) add(s, 0);
      if (s < 0) add(s, 0);
    }
    return s;
  };
  const named = (xs, ns) => Object.fromEntries(xs.map((x, i) => [x.id, ns[i]]));
  const sumVec = (a, b, k = 1) => {
    const out = new Array(a.length);
    for (let i = 0; i < a.length; i++) {
      const term = b[i] * k;
      if (!Number.isSafeInteger(term)) add(term, 0);
      const value = a[i] + term;
      if (!Number.isSafeInteger(value)) add(value, 0);
      if (value < 0) add(value, 0);
      out[i] = value;
    }
    return out;
  };
  // Fixed 12-decimal score grid: e.g. a permutation of 10%,20%,30% cannot buy an extra apple.
  const grid = x => Math.round(x * 1e12) / 1e12;
  const cmp = (a, b) => {
    for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return a[i] > b[i] ? 1 : -1;
    return 0;
  };

  function remaining(quantity, baseline, current) {
    int(quantity, 'quantity'); int(baseline, 'baseline'); int(current, 'current');
    return Math.max(0, quantity - Math.max(0, current - baseline));
  }

  function solve(input, opt = {}) {
    const { targets, people, apples, windows, choices, selectedEvents, locks = [], tracks = [], rewards = [] } = input;
    check(input.version === 1, 'unsupported version');
    const mi = unique(targets, 'targets'), pi = unique(people, 'people'), ai = unique(apples, 'apples');
    const wi = unique(windows, 'windows'), ci = unique(choices, 'choices'), ti = unique(tracks, 'tracks');
    unique(locks, 'locks'); unique(rewards, 'rewards');
    check(windows.length && Array.isArray(selectedEvents), 'windows and selectedEvents required');
    const events = new Set(selectedEvents.map(id));
    const beam = int(opt.beam ?? 64, 'beam'); // 0 = keep all distinct states
    const maxNodes = int(opt.maxNodes ?? 100000, 'maxNodes', 1);
    const grossLimit = int(opt.grossLimit ?? Number.MAX_SAFE_INTEGER, 'grossLimit');
    const appleCountLimit = opt.appleCountLimit == null
      ? Number.MAX_SAFE_INTEGER : int(opt.appleCountLimit, 'appleCountLimit');
    const mode = opt.mode ?? 'balanced', stone = bool(opt.stonesFirst, 'stonesFirst');
    check(['save', 'material', 'bond', 'balanced'].includes(mode), 'unknown mode');
    const loss = opt.switchLoss ?? 0;
    check(Number.isFinite(loss) && loss >= 0 && loss < 1, 'invalid switchLoss');
    const weights = opt.weights ?? [0.55, 0.35, 0.10];
    check(Array.isArray(weights) && weights.length === 3 && weights.every(x => Number.isFinite(x) && x >= 0 && x <= 1)
      && weights.some(x => x > 0), 'weights: [materials, bond, saving]');
    const need = targets.map(t => int(t.need, 'need', 1));
    const priorities = targets.map(t => int(t.priority ?? 0, 'priority'));
    const levels = [...new Set(priorities)].sort((a,b) => b - a);
    const hard = targets.map(t => bool(t.hard, 'hard'));
    const caps = people.map(p => int(p.remaining, 'verified remaining bond'));
    const prefs = people.map(p => int(p.weight ?? 1, 'weight', 1));
    const milestones = people.map((p, i) => {
      check(Array.isArray(p.stones ?? []), 'stones array');
      let prev = 0;
      return (p.stones ?? []).map(m => {
        check(int(m.at, 'at', 1) > prev && m.at <= caps[i], 'stone threshold must increase and fit verified cap');
        prev = m.at;
        return [m.at, int(m.amount, 'amount', 1)];
      });
    });
    const apValue = apples.map(a => int(a.ap, 'apple AP', 1));
    const appleOrder = apValue.map((_,i) => i).sort((i,j) => apValue[j]-apValue[i]);
    const supply = apples.map(a => int(int(a.stock, 'stock') - int(a.reserve ?? 0, 'reserve'), 'spendable'));
    const limits = apples.map(a => int(a.limit ?? Number.MAX_SAFE_INTEGER, 'apple limit'));
    const hasSegApple = windows.some(w => (w.appleMin && Object.keys(w.appleMin).length) || (w.appleMax && Object.keys(w.appleMax).length));
    const periods = windows.map((w, i) => {
      const expiry = wi.get(w.teaUntil ?? w.id);
      check(expiry !== undefined && expiry >= i, 'invalid tea expiry');
      const appleMin = vec(w.appleMin, ai, 'window appleMin');
      const appleMax = Array(ai.size).fill(Number.MAX_SAFE_INTEGER);
      if (w.appleMax != null) {
        check(typeof w.appleMax === 'object' && !Array.isArray(w.appleMax), 'window appleMax must be a map');
        for (const [k, n] of Object.entries(w.appleMax)) {
          check(ai.has(k), 'window appleMax unknown ID ' + k);
          appleMax[ai.get(k)] = int(n, 'window appleMax');
        }
      }
      for (let a = 0; a < ai.size; a++) check(appleMin[a] <= appleMax[a], 'empty window apple range');
      return { ap: int(w.ap, 'new AP'), count: int(w.maxRuns, 'maxRuns'), tea: int(w.tea ?? 0, 'tea'),
        carry: int(w.carryCap ?? Number.MAX_SAFE_INTEGER, 'carryCap'), expiry, appleMin, appleMax };
    });
    // No inferred event, no speculative rate, no filling in front-line slots.
    const skipped = [];
    const variants = choices.map((c, i) => {
      const w = wi.get(id(c.window));
      check(w !== undefined, 'unknown window');
      if (!events.has(id(c.event)) || c.source !== 'chaldea' || !Number.isSafeInteger(c.samples) || c.samples < 1) {
        skipped.push(c.id); return null;
      }
      check(c.approved === true, 'unapproved team ' + c.id);
      const setup = id(c.setup);
      const bond = vec(c.bond, pi, 'bond');
      const minBond = vec(c.minBond, pi, 'minBond');
      const before = Object.entries(c.beforeBond ?? {}).map(([k,n]) => {
        check(pi.has(k), 'unknown threshold group');
        return [pi.get(k),int(n,'beforeBond',1)];
      });
      const room = (c.requireRoom ?? []).map(k => {
        check(pi.has(k), 'unknown unlocked seat'); return pi.get(k);
      });
      return { i, id:c.id, w, setup, quest:id(c.quest), team:id(c.team),
        cost:int(c.ap, 'quest AP', 1), tea:bool(c.tea, 'tea'), bond, room, minBond, before,
        items:vec(c.items,mi,'items'), tracks:vec(c.tracks,ti,'tracks') };
    }).filter(Boolean);
    const rules = locks.map(l => {
      check(Array.isArray(l.choices) && l.choices.length && l.choices.every(k => ci.has(k)), 'lock references unknown choice');
      const min = int(l.min ?? 0, 'min'), max = int(l.max ?? Number.MAX_SAFE_INTEGER, 'max');
      check(min <= max, 'empty lock range');
      return {min,max, ids:new Set(l.choices), lastW:-1};
    });
    for (const v of variants) {
      v.counts = rules.map(l => {
        const hit = +l.ids.has(v.id);
        if (hit && v.w > l.lastW) l.lastW = v.w;
        return hit;
      });
    }
    const payouts = rewards.map(r => {
      check(ti.has(r.track), 'unknown track');
      const first = int(r.first, 'first', 1), every = int(r.every ?? 1, 'every', 1);
      const limit = int(r.limit ?? 1, 'limit', 1);
      const trIdx = ti.get(r.track);
      let lastW = -1;
      for (const v of variants) if (v.tracks[trIdx] > 0 && v.w > lastW) lastW = v.w;
      return {i:trIdx, lastW, limit, count:x => x < first ? 0 : Math.min(limit, 1 + Math.floor((x - first) / every)),
        items:vec(r.items,mi,'reward items'), apples:vec(r.apples,ai,'reward apples')};
    });
    const hardIndices = [];
    for (let i = 0; i < targets.length; i++) if (hard[i]) hardIndices.push(i);
    const maxFutureHard = hardIndices.length ? Array.from({length:wi.size}, (_, dest) => {
      return hardIndices.map(tIdx => {
        let cap = 0;
        for (let w = dest; w < wi.size; w++) {
          let bestDrop = 0;
          for (const v of variants) if (v.w === w && v.items[tIdx] > bestDrop) bestDrop = v.items[tIdx];
          if (bestDrop > 0 && periods[w].count > 0) cap = Math.min(Number.MAX_SAFE_INTEGER, cap + bestDrop * periods[w].count);
        }
        for (const r of payouts) {
          if (r.lastW >= dest && r.items[tIdx] > 0) cap = Math.min(Number.MAX_SAFE_INTEGER, cap + r.items[tIdx] * r.limit);
        }
        return cap;
      });
    }) : null;

    const start = { w:-1, turn:0, ap:0, tea:zeros(wi.size), items:zeros(mi.size), bond:zeros(pi.size),
      stock:supply, used:zeros(ai.size), refunded:zeros(ai.size), flags:zeros(rules.length), tracks:zeros(ti.size),
      winUsed:hasSegApple ? zeros(wi.size * ai.size) : null,
      gross:0, spentAP:0, swaps:0, last:null, runs:0, prev:null, action:null };
    function enter(s, dest) {
      if (dest === s.w) return s;
      for (let i = 0; i < rules.length; i++) {
        if (rules[i].min > 0 && dest > rules[i].lastW && s.flags[i] < rules[i].min) return null;
      }
      if (maxFutureHard) {
        const bounds = maxFutureHard[dest];
        for (let k = 0; k < hardIndices.length; k++) {
          const tIdx = hardIndices[k];
          if (s.items[tIdx] + bounds[k] < need[tIdx]) return null;
        }
      }
      if (hasSegApple) {
        for (let j = Math.max(0, s.w); j < dest; j++) {
          const baseIdx = j * ai.size;
          for (let a = 0; a < ai.size; a++) {
            if (s.winUsed[baseIdx + a] < periods[j].appleMin[a]) return null;
          }
        }
      }
      let ap = s.ap;
      const tea = s.tea.slice();
      for (let j = s.w + 1; j <= dest; j++) {
        const p = periods[j];
        ap = add(Math.min(ap, p.carry), p.ap);
        if (j) tea[j-1] = 0;
        tea[p.expiry] = add(tea[p.expiry], p.tea);
      }
      return {...s, w:dest, turn:0, ap, tea};
    }
    let visited = 0, truncated = false, pruned = false;
    // Enumerate minimal refill sequences (not just the smallest or biggest apple).
    // Never borrow a refund from the very run it would fund.
    function* pay(s, cost) {
      const winBase = hasSegApple ? s.w * ai.size : 0;
      const winMax = hasSegApple ? periods[s.w].appleMax : null;
      const winMin = hasSegApple ? periods[s.w].appleMin : null;
      const stack = [{ap:s.ap,stock:s.stock,used:s.used,winUsed:s.winUsed,gross:s.gross,from:0,
        count:s.used.reduce((a,b)=>a+b,0)}];
      while (stack.length) {
        if (visited >= maxNodes) { truncated = true; return; }
        const x = stack.pop();
        visited++;
        const enough = x.ap >= cost;
        if (enough) { yield x; if (!hasSegApple) continue; }
        // Non-increasing denomination; postponing an unnecessary fruit never reduces future AP.
        for (let j = x.from; j < appleOrder.length; j++) {
          const i = appleOrder[j];
          if (enough && x.winUsed[winBase + i] >= winMin[i]) continue;
          if (!x.stock[i] || x.used[i] >= limits[i] || apValue[i] > grossLimit - x.gross) continue;
          if (x.count >= appleCountLimit) continue;
          if (hasSegApple && x.winUsed[winBase + i] >= winMax[i]) continue;
          const stock = x.stock.slice(), used = x.used.slice();
          const winUsed = hasSegApple ? x.winUsed.slice() : null;
          stock[i]--; used[i]++;
          if (hasSegApple) winUsed[winBase + i]++;
          stack.push({ap:add(x.ap,apValue[i]), gross:add(x.gross,apValue[i]), stock, used, winUsed, from:j,
            count:x.count+1});
        }
      }
    }
    function apply(prev, s, v, p, tea, flags) {
      const track = sumVec(s.tracks, v.tracks);
      let items = sumVec(s.items, v.items), stock = p.stock, refunded = s.refunded;
      for (const r of payouts) {
        const times = r.count(track[r.i]) - r.count(s.tracks[r.i]);
        if (times) {
          items = sumVec(items,r.items,times); stock = sumVec(stock,r.apples,times);
          refunded = sumVec(refunded,r.apples,times);
        }
      }
      const bond = new Array(caps.length);
      for (let i = 0; i < caps.length; i++) {
        const value = s.bond[i] + v.bond[i];
        if (!Number.isSafeInteger(value)) add(value, 0);
        if (value < 0) add(value, 0);
        bond[i] = value < caps[i] ? value : caps[i];
      }
      return {w:v.w, turn:s.turn+1, ap:p.ap-v.cost, tea, items, bond, stock, used:p.used, refunded, flags, tracks:track,
        winUsed:p.winUsed, gross:p.gross, spentAP:add(s.spentAP,v.cost), swaps:s.swaps + +(s.last !== null && s.last !== v.setup),
        last:v.setup, runs:s.runs+1, prev, action:v};
    }
    function score(s) {
      const rates = need.map((n,i) => s.items[i] >= n ? 1 : Math.min(1 - 1e-12, grid(s.items[i] / n)));
      const material = [];
      for (const level of levels) {
        const group = rates.filter((_,i) => priorities[i] === level);
        group.sort((a,b) => a-b);
        material.push(group[0], grid(group.reduce((v,x) => v+x,0) / group.length));
      }
      const utility = material.length ? material.reduce((v,x,i) => v + x / (2 ** Math.floor(i/2)), 0)
        / (4 * (1 - 0.5 ** levels.length)) : 1;
      const constraints = rates.filter((_,i) => hard[i]);
      rules.forEach((l,i) => { if (l.min) constraints.push(Math.min(1,s.flags[i] / l.min)); });
      let segOk = true;
      if (hasSegApple) {
        for (let w = 0; w < wi.size; w++) {
          const baseIdx = w * ai.size;
          for (let a = 0; a < ai.size; a++) {
            const reqMin = periods[w].appleMin[a];
            if (reqMin > 0) {
              constraints.push(Math.min(1, s.winUsed[baseIdx + a] / reqMin));
              if (s.winUsed[baseIdx + a] < reqMin) segOk = false;
            }
          }
        }
      }
      const feasible = segOk && need.every((n,i) => !hard[i] || s.items[i] >= n) &&
        rules.every((l,i) => s.flags[i] >= l.min);
      let stones = 0;
      milestones.forEach((ms,i) => ms.forEach(([at,n]) => { if (s.bond[i] >= at) stones = add(stones,n); }));
      const effective = dot(s.bond, prefs);
      const gain = stone ? [stones, effective] : [effective, stones];
      const progress = constraints.reduce((v,x) => v+x,0);
      return {s, feasible, progress, material, utility:grid(utility), gain, stones, effective};
    }
    function rank(a) {
      const s = a.s;
      if (mode === 'bond') return [...a.gain, ...a.material, -s.gross, -s.runs, -s.swaps];
      if (mode === 'save') return [...a.material, -s.gross, -s.spentAP, -s.runs, ...a.gain, -s.swaps];
      return [...a.material, -s.gross, ...a.gain, -s.runs, -s.swaps];
    }
    const order = (a,b) => cmp(rank(a),rank(b));
    function dominates(a,b) {
      const sameOrBetter = a.material.every((x,i) => x >= b.material[i]) &&
        cmp(a.gain,b.gain) >= 0 && a.s.gross <= b.s.gross;
      return sameOrBetter && (order(a,b) > 0 || (order(a,b) === 0 && a.s.swaps <= b.s.swaps));
    }
    let front = [], partial = null;
    function record(a) {
      if (!a.feasible) {
        if (!partial || a.progress > partial.progress || (a.progress === partial.progress && order(a, partial) > 0)) partial = a;
        return;
      }
      if (front.some(b => dominates(b,a))) return;
      front = front.filter(b => !dominates(a,b));
      front.push(a);
    }
    function key(s) {
      // Same continuation and economic state; history is needed only for switch count and replay.
      // Manual numeric-vector join avoids JSON.stringify walking deeply nested
      // arrays for every candidate state. All vectors are integer arrays; the
      // only string (setup id) is JSON-quoted so delimiters cannot collide.
      let k = s.w + '|' + s.turn + '|' + s.ap + '|' + s.tea.join(',') + '|' +
        s.items.join(',') + '|' + s.bond.join(',') + '|' + s.stock.join(',') +
        '|' + s.used.join(',') + '|' + s.refunded.join(',') + '|' +
        s.flags.join(',') + '|' + s.tracks.join(',') + '|' +
        (s.last === null ? 'n' : 's' + JSON.stringify(s.last)) + '|' + s.spentAP;
      if (hasSegApple) k += '|' + s.winUsed.join(',');
      return k;
    }
    let layer = [score(start)];
    // Destination windows a variant can actually be run in. Used below for
    // the safe terminal-state check before scanning every variant.
    const variantWindows = [...new Set(variants.map(v => v.w))].sort((a,b) => a-b);
    const horizon = periods.reduce((n,p) => add(n,p.count),0);
    const minVariantCost = variants.reduce(
      (m, v) => Math.min(m, v.cost), Number.MAX_SAFE_INTEGER);
    // Safe optimistic AP upper bound for *this state and this budget point*.
    // It counts current AP, all future natural AP, and the maximum AP from
    // apples currently held plus every still-possible reward/refund payout,
    // respecting apple count/AP limits and per-apple limits. It intentionally
    // ignores locks, segment rules and track-completion requirements so it can
    // only over-estimate future spendable AP; it can never prune a payable
    // continuation. In particular, owning an apple with budget 0 contributes
    // 0 AP here instead of making every window scan another layer.
    function optimisticFutureAp(s) {
      let futureWindowAp = 0;
      for (let w = s.w + 1; w < periods.length; w++) {
        futureWindowAp = add(futureWindowAp, periods[w].ap);
      }
      const usedCount = s.used.reduce((a, b) => a + b, 0);
      let usesLeft = appleCountLimit === Number.MAX_SAFE_INTEGER
        ? Number.MAX_SAFE_INTEGER : Math.max(0, appleCountLimit - usedCount);
      let grossRemaining = grossLimit === Number.MAX_SAFE_INTEGER
        ? Number.MAX_SAFE_INTEGER : Math.max(0, grossLimit - s.gross);
      let appleAp = 0;
      if (usesLeft > 0 && grossRemaining > 0) {
        const available = s.stock.slice();
        for (const r of payouts) {
          for (let a = 0; a < available.length; a++) {
            if (r.apples[a]) {
              available[a] = add(available[a], r.apples[a] * r.limit);
            }
          }
        }
        if (usesLeft === Number.MAX_SAFE_INTEGER) {
          for (let a = 0; a < available.length; a++) {
            let count = available[a];
            if (limits[a] !== Number.MAX_SAFE_INTEGER) {
              count = Math.min(count, Math.max(0, limits[a] - s.used[a]));
            }
            if (count > 0) appleAp = add(appleAp, count * apValue[a]);
          }
        } else {
          const kinds = [];
          for (let a = 0; a < available.length; a++) {
            let count = available[a];
            if (limits[a] !== Number.MAX_SAFE_INTEGER) {
              count = Math.min(count, Math.max(0, limits[a] - s.used[a]));
            }
            if (count > 0) kinds.push([apValue[a], count]);
          }
          kinds.sort((x, y) => y[0] - x[0]);
          for (const [ap, count] of kinds) {
            if (usesLeft <= 0) break;
            const take = Math.min(count, usesLeft);
            appleAp = add(appleAp, take * ap);
            usesLeft -= take;
          }
        }
        if (grossRemaining !== Number.MAX_SAFE_INTEGER) {
          appleAp = Math.min(appleAp, grossRemaining);
        }
      }
      return add(add(s.ap, futureWindowAp), appleAp);
    }
    let width = beam;
    const alternatives = [];
    record(layer[0]);
    while (layer.length && !truncated) {
      const next = new Map();
      const startVisited = visited;
      search: for (const {s} of layer) {
        const timeline = new Map(), payments = new Map();
        // DESIGN 2.2: if the current window has no turns left and no later
        // window can be entered with a remaining turn (nor a reachable free
        // refill that changes that), this state is terminal for expansion.
        // Checking window boundaries here is O(#windows), not O(#variants).
        let expandable = false;
        for (const w of variantWindows) {
          if (w < s.w) continue;
          if (w === s.w) {
            timeline.set(w, s);
            if (s.turn < periods[w].count) { expandable = true; break; }
          } else {
            const entered = enter(s, w);
            timeline.set(w, entered);
            if (entered && entered.turn < periods[w].count) { expandable = true; break; }
          }
        }
        if (!expandable) continue;
        if (minVariantCost !== Number.MAX_SAFE_INTEGER &&
            optimisticFutureAp(s) < minVariantCost) continue;
        for (const v of variants) {
          if (v.w < s.w || v.room.some(i => s.bond[i] >= caps[i]) || v.before.some(([i,n])=>s.bond[i]>=n) ||
              v.minBond.some((x,i) => s.bond[i] < x)) continue;
          if (!timeline.has(v.w)) timeline.set(v.w,enter(s,v.w));
          const now = timeline.get(v.w);
          if (!now || now.turn >= periods[v.w].count) continue;
          const flags = sumVec(s.flags,v.counts);
          if (flags.some((n,i) => n > rules[i].max)) continue;
          const tea = now.tea.slice();
          if (v.tea) {
            const bucket = tea.findIndex(x => x > 0);
            if (bucket < 0) continue;
            tea[bucket]--;
          }
          const payKey = v.w + ':' + v.cost;
          const reuse = payments.get(payKey);
          if (!reuse) payments.set(payKey,[]);
          for (const p of reuse || pay(now,v.cost)) {
            if (visited >= maxNodes) { truncated=true; break search; }
            visited++;
            if (!reuse) payments.get(payKey).push(p);
            const n = apply(s,now,v,p,tea,flags), k = key(n), other = next.get(k);
            if (!other || n.swaps < other.s.swaps) next.set(k,score(n));
          }
          if (truncated) break search;
        }
      }
      // Reserve enough work for deeper layers even when many interchangeable teams are available.
      const cost = Math.max(1,(visited-startVisited)/layer.length);
      const depth = layer[0].s.runs + 1;
      if (beam && depth < horizon) {
        width = Math.min(beam, Math.max(1, Math.floor((maxNodes-visited)/((horizon-depth)*cost))));
      }
      layer = Array.from(next.values());
      for (const a of layer) {
        record(a);
        if (loss > 0 && a.feasible) alternatives.push(a);
      }
      if (width && layer.length > width) {
        pruned = true;
        // Keep both bond-heavy and material-heavy branches in bounded mode.
        const keep = new Set();
        for (const by of [a => rank(a), a => [...a.gain,a.utility,-a.s.gross], a => [a.utility,-a.s.gross,...a.gain]]) {
          layer.sort((a,b) => b.progress - a.progress || cmp(by(b),by(a)));
          for (const a of layer.slice(0,Math.max(1,Math.floor(width/3)))) if (keep.size < width) keep.add(a);
        }
        for (const a of layer) if (keep.size < width) keep.add(a);
        layer = Array.from(keep);
      }
    }
    function summarize(a) {
      const s = a.s;
      const out = { runs:s.runs, usedAp:s.spentAP, grossAppleAp:s.gross, netAppleAp:s.gross-dot(s.refunded,apValue),
        apples:named(apples,s.used), returned:named(apples,s.refunded), leftAp:s.ap,
        materials:named(targets,s.items), missing:named(targets,need.map((n,i) => Math.max(0,n-s.items[i]))),
        materialUtility:a.utility, bond:named(people,s.bond), totalBond:s.bond.reduce(add,0),
        weightedBond:a.effective, stones:a.stones, switches:s.swaps,
        lockShortfall:named(locks,rules.map((r,i) => Math.max(0,r.min-s.flags[i]))) };
      if (hasSegApple) {
        const winApples = {}, winShortfall = {};
        for (let w = 0; w < wi.size; w++) {
          const baseIdx = w * ai.size;
          const slice = s.winUsed.slice(baseIdx, baseIdx + ai.size);
          winApples[windows[w].id] = named(apples, slice);
          winShortfall[windows[w].id] = named(apples, periods[w].appleMin.map((m, i) => Math.max(0, m - slice[i])));
        }
        out.windowApples = winApples;
        out.windowAppleShortfall = winShortfall;
      }
      return out;
    }
    function detail(a) {
      const steps = [];
      for (let s = a.s; s.prev; s = s.prev) {
        const v = s.action, tail = steps[steps.length-1];
        if (tail && tail.choice === v.id) tail.runs++;
        else steps.push({window:windows[v.w].id, choice:v.id, quest:v.quest, team:v.team,
          setup:v.setup, tea:v.tea, runs:1, after:summarize(score(s))});
      }
      return {...summarize(a),steps:steps.reverse()};
    }
    const exhaustive = !truncated && !pruned;
    const result = {version:1, status:front.length ? (exhaustive ? 'optimal' : 'candidate')
        : (exhaustive ? 'infeasible' : 'unknown'), exhaustive, visited, truncated, pruned, skipped};
    if (!front.length) return {...result, plan:null, closest:detail(partial), frontier:[]};
    // Normalized minimax regret: closest to the ideal material/bond/spending point.
    const maxima = [0,0,0,0];
    for (const a of front) {
      [a.utility,...a.gain,a.s.gross].forEach((x,i) => {maxima[i] = Math.max(maxima[i],x);});
    }
    const column = maxima[1] ? 0 : 1;
    function regret(a) {
      const d = [maxima[0] ? 1-a.utility/maxima[0] : 0,
        maxima[1+column] ? 1-a.gain[column]/maxima[1+column] : 0,
        maxima[3] ? a.s.gross/maxima[3] : 0].map((x,i) => x * weights[i]);
      return [grid(Math.max(...d)), grid(d[0]+d[1]+d[2])];
    }
    const compare = (a,b) => (mode === 'balanced' ? cmp(regret(b),regret(a)) : 0) || order(a,b);
    let best = front.reduce((a,b) => compare(a,b) >= 0 ? a : b);
    const original = best;
    if (loss) {
      for (const a of alternatives) {
        if (a.s.gross > original.s.gross || a.s.swaps > best.s.swaps ||
            a.material.some((v,i) => v < grid(original.material[i]*(1-loss))) ||
            a.gain.some((v,i) => original.gain[i] > 0 && grid(v/original.gain[i]) < grid(1-loss))) continue;
        if (a.s.swaps < best.s.swaps || (a.s.swaps === best.s.swaps && compare(a,best) > 0)) best=a;
      }
    }
    front.sort((a,b) => a.s.gross-b.s.gross || order(b,a));
    return {...result, plan:detail(best), beforeSwitchReduction: original === best ? null : summarize(original),
      frontier:front.map(summarize)};
  }
  function curve(input, budgets, opt = {}) {
    return [...new Set(budgets.map(n => int(n,'budget')))].sort((a,b) => a-b).map(grossLimit => {
      const r = solve(input,{...opt,grossLimit});
      return {grossLimit,status:r.status,plan:r.plan};
    });
  }
  function solveJSON(text) {
    const req = JSON.parse(text);
    return JSON.stringify(solve(req.input,req.options));
  }
  const api = Object.freeze({solve,solveJSON,curve,remaining});
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.SHEBA = api;
})(globalThis);
