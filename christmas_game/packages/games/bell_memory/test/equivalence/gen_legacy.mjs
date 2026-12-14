// legacy games/bell_memory/game.js 를 시나리오별로 실행해 결과를 legacy_results.json 에 기록한다.
// 사용: NODE_PATH=$(npm root -g) node test/equivalence/gen_legacy.mjs   (packages/games/bell_memory 에서)
// → test/equivalence_test.dart 가 같은 시드·같은 입력으로 Dart 판을 돌려 결과 JSON 을 비교한다.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { runLegacy, legacySettings } from '../../../../../tool/legacy_equivalence/driver.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const settings = legacySettings('bell_memory');
const scenarios = [];
let n = 0;
for (const key of Object.keys(settings)) {
  const [level, mode] = key.split('/');
  // 0: 실수 없음, 1: 가끔 실수 + 보여 주는 중 누르기 + 일시정지, 2: 실수 많음(목숨 다 씀), 3: 아주 느림(시간 초과 가능)
  for (const style of [0, 1, 2, 3]) {
    n++;
    scenarios.push({ id: `${key}#${style}`, level, mode, seed: 1000 + n * 7, policySeed: 50 + n, lowFx: n % 2 === 0, settings: settings[key], dt: 1 / 60,
      maxFrames: 60 * 500, style, mistake: [0, 0.08, 0.35, 0.03][style], slow: style === 3 ? 6 : 1, pauseAt: style === 1 ? 900 : -1 });
  }
}

const policy = `function (api) {
  const s = api.state, sc = api.sc;
  if (!s.r) { s.r = window.mulberry32(sc.policySeed); s.wait = -1; s.ghost = 0; }
  const d = window.__bellDebug;
  const press = (i) => { api.record({ a: 'press', i }); api.root.querySelector('.bm-bell[data-bell="' + i + '"]').dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, cancelable: true })); };
  if (api.frame === sc.pauseAt) { api.record({ a: 'pause' }); api.pause(); api.record({ a: 'resume' }); api.resume(); return; }
  if (d.phase === 'show' && sc.style === 1 && s.ghost < 3 && s.r() < 0.01) { s.ghost++; press(Math.floor(s.r() * d.bells)); return; }
  if (d.phase !== 'input') { s.wait = -1; return; }
  if (s.wait < 0) s.wait = api.frame + Math.round((15 + s.r() * 30) * sc.slow);
  if (api.frame < s.wait) return;
  s.wait = -1;
  const idx = s.idx || 0;
  const exp = d.expected;
  // 다음에 누를 종: 지금까지 맞게 누른 수는 legacy 가 inputIdx 로 들고 있음 → expected 와 누른 기록으로 추적
  s.k = (s.lastShow === d.showCount) ? (s.k || 0) : 0; s.lastShow = d.showCount;
  let b = exp[s.k];
  if (s.r() < sc.mistake) b = (b + 1 + Math.floor(s.r() * (d.bells - 1))) % d.bells;
  press(b);
  if (b === exp[s.k]) s.k++;
}`;

const results = await runLegacy('bell_memory', scenarios, policy);
let bad = 0;
for (const sc of scenarios) { const r = results[sc.id]; if (!r.result || r.errors) { bad++; console.log('문제', sc.id, JSON.stringify(r).slice(0, 300)); } }
fs.writeFileSync(path.join(here, 'legacy_results.json'), JSON.stringify({ module: 'bell_memory', generated_by: 'test/equivalence/gen_legacy.mjs',
  scenarios: scenarios.map((sc) => ({ ...sc, legacy: results[sc.id] })) }, null, 0));
console.log(`시나리오 ${scenarios.length}개, 결과 없음/오류 ${bad}개`);
const sample = scenarios.slice(0, 4).map((sc) => sc.id + ' ' + JSON.stringify(results[sc.id].result) + ' t=' + results[sc.id].elapsed.toFixed(2));
console.log(sample.join('\n'));
