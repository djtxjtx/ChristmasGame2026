// legacy games/code_breaker/game.js 를 시나리오별로 실행해 결과를 legacy_results.json 에 기록한다.
// 사용: NODE_PATH=$(npm root -g) node test/equivalence/gen_legacy.mjs   (packages/games/code_breaker 에서)
// → test/equivalence_test.dart 가 같은 시드·같은 입력으로 Dart 판을 돌려 문제·결과 JSON 을 비교한다.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { runLegacy, legacySettings } from '../../../../../tool/legacy_equivalence/driver.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const settings = legacySettings('code_breaker');
const scenarios = [];
let n = 0;
for (const key of Object.keys(settings)) {
  const [level, mode] = key.split('/');
  // 0: 빠르고 정확, 1: 가끔 틀림 + 잠금 중 누르기 + 일시정지 중 누르기 + 한글 조합 중 확인, 2: 많이 틀림, 3: 아주 느림(시간 초과)
  for (const style of [0, 1, 2, 3]) {
    n++;
    scenarios.push({ id: `${key}#${style}`, level, mode, seed: 3000 + n * 13, policySeed: 70 + n, settings: settings[key], dt: 1 / 60,
      maxFrames: 60 * 700, style, wrong: [0, 0.2, 0.6, 0.1][style], think: [[40, 120], [60, 400], [30, 200], [1500, 2600]][style],
      pauseAt: style === 1 ? 700 : -1 });
  }
}
// 문제 은행 없이(불러오기 실패) 도 한 번
scenarios.push({ id: 'lv4/normal#nobank', level: 'lv4', mode: 'normal', seed: 4242, policySeed: 9, settings: settings['lv4/normal'], dt: 1 / 60,
  maxFrames: 60 * 700, style: 0, wrong: 0.2, think: [40, 200], pauseAt: -1, noBank: true });

const policy = `function (api) {
  const s = api.state, sc = api.sc, root = api.root;
  const d = window.__code_breakerDebug;
  if (!s.r) {
    s.r = window.mulberry32(sc.policySeed); s.seen = -1; s.wait = -1; s.keys = null; s.comp = -1;
    s.extra = { questions: d.count(), types: d.types(), calcs: d.calcs(), level: d.level(), wordChoice: d.wordChoice(), qs: [] };
  }
  const R = (a, b) => a + Math.floor(s.r() * (b - a + 1));
  const click = (sel) => { const b = root.querySelector(sel); if (b) b.click(); return !!b; };
  if (api.frame === sc.pauseAt) {
    api.record({ a: 'pause' }); api.pause();
    const c = d.current();
    if (c && c.type === 'choice') { api.record({ a: 'choice', i: 0 }); click('.cb-choice[data-i="0"]'); }
    else if (c && c.type === 'number') { api.record({ a: 'key', k: '1' }); click('.cb-key[data-k="1"]'); }
    api.record({ a: 'resume' }); api.resume(); return;
  }
  // 한글 조합 중 확인 → compositionend 때 판정
  if (s.comp >= 0) {
    if (api.frame < s.comp) return;
    s.comp = -1; const inp = root.querySelector('.cb-input');
    inp.value = s.compValue;
    api.record({ a: 'text', v: s.compValue });
    inp.dispatchEvent(new CompositionEvent('compositionend', { data: '' }));
    return;
  }
  const c = d.current();
  if (!c) return;
  if (c.locked) {
    if (sc.style === 1 && c.type === 'choice' && s.r() < 0.02) { api.record({ a: 'choice', i: 1 }); click('.cb-choice[data-i="1"]'); }
    return;
  }
  if (c.index !== s.seen) {
    s.seen = c.index; s.wait = api.frame + R(sc.think[0], sc.think[1]); s.keys = null;
    s.extra.qs.push({ index: c.index, type: c.type, answer: c.answer, calc: c.calc,
      lines: Array.from(root.querySelectorAll('.cb-line')).map((e) => e.textContent), text: root.querySelector('.cb-text').textContent,
      title: root.querySelector('.cb-title').textContent, choices: Array.from(root.querySelectorAll('button.cb-choice')).map((e) => e.textContent),
      placeholder: (root.querySelector('.cb-input') || {}).placeholder || null });
  }
  if (api.frame < s.wait) return;
  const wrong = s.r() < sc.wrong;
  if (c.type === 'choice') {
    const pick = wrong ? (c.answer + R(1, 3)) % 4 : c.answer;
    api.record({ a: 'choice', i: pick }); click('.cb-choice[data-i="' + pick + '"]'); s.wait = 1e9; return;
  }
  if (c.type === 'number') {
    if (!s.keys) {
      let ans = String(c.answer);
      if (wrong) ans = String((parseInt(ans, 10) + 1) % 1000);
      s.keys = Array.from(ans);
      if (sc.style === 1 && s.r() < 0.5) s.keys.splice(1, 0, '9', '⌫');   // 잘못 누르고 지우기
      if (sc.style === 2 && s.r() < 0.3) s.keys.unshift('확인');           // 빈 칸 확인(무시)
      s.keys.push('확인');
    }
    const k = s.keys.shift();
    api.record({ a: 'key', k }); click('.cb-key[data-k="' + k + '"]');
    s.wait = s.keys.length ? api.frame + R(15, 40) : 1e9;
    return;
  }
  // 글자 입력
  const inp = root.querySelector('.cb-input');
  if (sc.style === 2 && !s.emptyTried) { s.emptyTried = true; inp.value = '  '; api.record({ a: 'text', v: '  ' }); click('.cb-text-ok'); s.wait = api.frame + 30; return; }
  const v = wrong ? '모르겠어' : (s.r() < 0.5 ? ' ' + c.answer[0] + ' ' : c.answer[0]);
  if (sc.style === 1 || s.r() < 0.3) {
    // 조합 중: 마지막 글자가 아직 조합 중인 상태에서 확인 → pendingJudge → 몇 프레임 뒤 compositionend
    inp.value = v.slice(0, -1);
    inp.dispatchEvent(new CompositionEvent('compositionstart', { data: '' }));
    click('.cb-text-ok');
    s.comp = api.frame + R(2, 10); s.compValue = v; s.wait = 1e9; return;
  }
  inp.value = v; api.record({ a: 'text', v });
  if (s.r() < 0.5) click('.cb-text-ok'); else inp.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true }));
  s.wait = 1e9;
}`;

// noBank 시나리오는 드라이버가 fetch 를 실패시킨다 (sc.noBank)
const results = await runLegacy('code_breaker', scenarios, policy);
let bad = 0;
for (const sc of scenarios) { const r = results[sc.id]; if (!r.result || r.errors) { bad++; console.log('문제', sc.id, JSON.stringify(r).slice(0, 300)); } }
fs.writeFileSync(path.join(here, 'legacy_results.json'), JSON.stringify({ module: 'code_breaker', generated_by: 'test/equivalence/gen_legacy.mjs',
  scenarios: scenarios.map((sc) => ({ ...sc, legacy: results[sc.id] })) }, null, 0));
console.log(`시나리오 ${scenarios.length}개, 결과 없음/오류 ${bad}개`);
for (const sc of scenarios.slice(0, 6).concat(scenarios.slice(-2))) console.log(sc.id, JSON.stringify(results[sc.id].result), 'f=' + results[sc.id].doneFrame, results[sc.id].extra.types.join(','));
