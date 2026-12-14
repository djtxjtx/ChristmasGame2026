// legacy games/jewel_pop/game.js 를 시나리오별로 실행해 결과를 legacy_results.json 에 기록한다.
// 사용: NODE_PATH=$(npm root -g) node test/equivalence/gen_legacy.mjs   (packages/games/jewel_pop 에서)
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { runLegacy, legacySettings } from '../../../../../tool/legacy_equivalence/driver.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const settings = legacySettings('jewel_pop');
const scenarios = [];
let n = 0;
for (const key of Object.keys(settings)) {
  const [level, mode] = key.split('/');
  // style 0: 가장 많이 터지는 이동만 빠르게(밀기), 1: 섞어서(누르고 옆 칸 누르기·틀린 이동·오래 쉬기·일시정지), 2: 느리고 무작위
  for (const style of [0, 1, 2]) {
    n++;
    scenarios.push({ id: `${key}#${style}`, level, mode, seed: 2000 + n * 13, policySeed: 70 + n, lowFx: n % 2 === 1, settings: settings[key],
      dt: 1 / 60, maxFrames: 60 * 400, style });
  }
}

const policy = `function (api) {
  const s = api.state, sc = api.sc, d = window.__jewel_popDebug;
  if (!s.r) { s.r = window.mulberry32(sc.policySeed); s.q = []; s.next = 30; s.paused = 0; }
  const g = d.geom(); s.extra = s.extra || {}; api.state.extra = { cs: g.cs };
  const cv = api.root.querySelector('.jp-canvas');
  const fire = (type, x, y) => cv.dispatchEvent(new PointerEvent(type, { pointerId: 1, isPrimary: true, clientX: g.left + x, clientY: g.top + y, bubbles: true, cancelable: true }));
  if (s.q.length) {
    const e = s.q[0];
    if (api.frame < e.f) return;
    s.q.shift();
    if (e.a === 'down') fire('pointerdown', e.x, e.y); else if (e.a === 'move') fire('pointermove', e.x, e.y); else fire('pointerup', e.x, e.y);
    api.record({ a: e.a, x: e.x, y: e.y });
    return;
  }
  if (sc.style === 1 && api.frame === 1500 + sc.policySeed) { api.record({ a: 'pause' }); api.pause(); api.record({ a: 'resume' }); api.resume(); return; }
  if (d.phase() !== 'idle' || d.state().timeUp || api.frame < s.next) return;
  const mv = d.moves(); if (!mv.length) return;
  const r = s.r();
  const cs = g.cs, N = g.n, cen = (c) => [(c % N + 0.5) * cs, (Math.floor(c / N) + 0.5) * cs];
  let a, b;
  if (sc.style === 0) { mv.sort((p, q) => q.n - p.n); a = mv[0].a; b = mv[0].b; }
  else { const m = mv[Math.floor(s.r() * mv.length)]; a = m.a; b = m.b; }
  if (sc.style >= 1 && r < 0.12) { // 터지지 않는 이동 (되돌아감)
    const c = Math.floor(s.r() * N * N); const col = c % N; b = col + 1 < N ? c + 1 : c - 1; a = c;
  }
  if (s.r() < 0.5) { const t = a; a = b; b = t; }
  const f = api.frame, [ax, ay] = cen(a), [bx, by] = cen(b);
  if (sc.style === 1 && s.r() < 0.4) {   // 한 번 누르고 옆 칸 누르기
    s.q.push({ f: f, a: 'down', x: ax, y: ay }, { f: f + 3, a: 'up', x: ax, y: ay }, { f: f + 12, a: 'down', x: bx, y: by }, { f: f + 15, a: 'up', x: bx, y: by });
  } else {                               // 누른 채 밀기
    const mx = ax + (bx - ax) * 0.5, my = ay + (by - ay) * 0.5;
    s.q.push({ f: f, a: 'down', x: ax, y: ay }, { f: f + 2, a: 'move', x: ax + (mx - ax) * 0.3, y: ay + (my - ay) * 0.3 },
      { f: f + 4, a: 'move', x: mx, y: my }, { f: f + 6, a: 'up', x: mx, y: my });
  }
  s.next = f + [8, 20, 60][sc.style] + Math.floor(s.r() * [6, 40, 120][sc.style]) + (sc.style === 1 && s.r() < 0.1 ? 360 : 0);
}`;

const results = await runLegacy('jewel_pop', scenarios, policy);
let bad = 0;
for (const sc of scenarios) { const r = results[sc.id]; if (!r.result || r.errors) { bad++; console.log('문제', sc.id, JSON.stringify(r).slice(0, 300)); } }
fs.writeFileSync(path.join(here, 'legacy_results.json'), JSON.stringify({ module: 'jewel_pop', generated_by: 'test/equivalence/gen_legacy.mjs',
  scenarios: scenarios.map((sc) => ({ ...sc, legacy: results[sc.id] })) }));
console.log(`시나리오 ${scenarios.length}개, 결과 없음/오류 ${bad}개`);
console.log(scenarios.slice(0, 6).map((sc) => sc.id + ' ' + JSON.stringify(results[sc.id].result) + ' t=' + results[sc.id].elapsed.toFixed(2) + ' cs=' + JSON.stringify(results[sc.id].extra) + ' acts=' + results[sc.id].actions.length).join('\n'));
