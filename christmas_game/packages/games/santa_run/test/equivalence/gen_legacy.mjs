// legacy games/santa_run/game.js 를 시나리오별로 실행해 결과를 legacy_results.json 에 기록한다.
// 사용: NODE_PATH=$(npm root -g) node test/equivalence/gen_legacy.mjs   (packages/games/santa_run 에서)
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { runLegacy, legacySettings } from '../../../../../tool/legacy_equivalence/driver.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const settings = legacySettings('santa_run');
const scenarios = [];
let n = 0;
for (const key of Object.keys(settings)) {
  const [level, mode] = key.split('/');
  // style 0: 잘 뛰는 아이(타이밍 ±0.05초), 1: 보통(가끔 너무 이르거나 늦음 + 2단 점프 + 일시정지), 2: 서툰 아이(자주 실수, 슬라이딩 안 함)
  for (const style of [0, 1, 2]) {
    n++;
    scenarios.push({ id: `${key}#${style}`, level, mode, seed: 3000 + n * 11, policySeed: 90 + n, lowFx: n % 2 === 0, settings: settings[key],
      dt: 1 / 60, maxFrames: 60 * 300, style, bad: [0.0, 0.15, 0.45][style] });
  }
}

const policy = `function (api) {
  const s = api.state, sc = api.sc, d = window.__santaDebug();
  if (!s.r) { s.r = window.mulberry32(sc.policySeed); s.plan = {}; s.handled = {}; s.holding = false; }
  const rnd = (a, b) => a + s.r() * (b - a);
  const wrap = api.root.querySelector('.g-santa-run'), btn = api.root.querySelector('.sr-slide'), cv = api.root.querySelector('.sr-canvas');
  const ev = (el, type) => el.dispatchEvent(new PointerEvent(type, { pointerId: type === 'pointerdown' && el === cv ? 1 : 7, isPrimary: true, bubbles: true, cancelable: true }));
  if (sc.style === 1 && api.frame === 700) { api.record({ a: 'pause' }); api.pause(); s.holding = false; api.record({ a: 'resume' }); api.resume(); return; }
  if (d.over) return;
  const ahead = d.obstacles.map(o => ({ ...o, a: o.x - d.santaX, key: Math.round(o.x + d.dist) })).filter(o => o.a + o.w > -0.6).sort((p, q) => p.a - q.a);
  const o = ahead[0];
  const br = sc.style < 2 && ahead.find(x => x.type === 'branch' && x.a < d.speed * 0.7 && x.a + x.w > -0.7);
  if (br && !s.holding) { s.holding = true; api.record({ a: 'slideDown' }); ev(btn, 'pointerdown'); return; }
  if (!br && s.holding) { s.holding = false; api.record({ a: 'slideUp' }); ev(btn, 'pointerup'); return; }
  if (!s.holding && o && o.type === 'drift' && !s.handled[o.key]) {
    if (s.plan[o.key] === undefined) {
      const h = (o.w > 1.1 ? 0.85 : 0.7) - 0.08, dd = Math.sqrt(d.jumpV * d.jumpV - 2 * d.grav * h);
      const tc = ((d.jumpV - dd) / d.grav + (d.jumpV + dd) / d.grav) / 2 + 0.05;
      const r = s.r();
      s.plan[o.key] = tc + (r < sc.bad / 2 ? rnd(0.25, 0.35) : r < sc.bad ? -rnd(0.15, 0.25) : rnd(-0.05, 0.05));
    }
    if (o.a <= d.speed * s.plan[o.key] - o.w / 2 && d.onGround) { s.handled[o.key] = true; api.record({ a: 'jump' }); ev(cv, 'pointerdown'); return; }
  }
  // 가끔 공중에서 한 번 더 (2단 점프) / 아무 때나 톡
  if (sc.style === 1 && !d.onGround && s.r() < 0.004) { api.record({ a: 'jump' }); ev(cv, 'pointerdown'); return; }
  if (sc.style === 2 && s.r() < 0.003) { api.record({ a: 'jump' }); ev(cv, 'pointerdown'); }
}`;

const results = await runLegacy('santa_run', scenarios, policy);
let bad = 0;
for (const sc of scenarios) { const r = results[sc.id]; if (!r.result || r.errors) { bad++; console.log('문제', sc.id, JSON.stringify(r).slice(0, 300)); } }
fs.writeFileSync(path.join(here, 'legacy_results.json'), JSON.stringify({ module: 'santa_run', generated_by: 'test/equivalence/gen_legacy.mjs',
  scenarios: scenarios.map((sc) => ({ ...sc, legacy: results[sc.id] })) }));
console.log(`시나리오 ${scenarios.length}개, 결과 없음/오류 ${bad}개`);
console.log(scenarios.map((sc) => sc.id + ' ' + JSON.stringify(results[sc.id].result) + ' t=' + results[sc.id].elapsed.toFixed(2) + ' acts=' + results[sc.id].actions.length).join('\n'));
