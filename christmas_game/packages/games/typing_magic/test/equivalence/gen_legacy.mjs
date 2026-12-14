// legacy games/typing_magic/game.js 를 시나리오별로 실행해 결과를 legacy_results.json 에 기록한다.
// 사용: NODE_PATH=$(npm root -g) node test/equivalence/gen_legacy.mjs   (packages/games/typing_magic 에서)
// → test/equivalence_test.dart 가 같은 시드·같은 입력으로 Dart 판을 돌려 낱말·블록·결과 JSON 을 비교한다.
// 입력 경로: 글자마다 input 이벤트(autoCheck) / 조합 중 [확인] / 조합 중 Enter → compositionend 뒤 판정 / 빈 칸 확인 /
//           키보드 → 글자 블록 바꾸기(시작 전·낱말 중간) / 블록 실수(3번 넘으면 도움) / 일시정지 / 아주 느림(시간 초과).
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { runLegacy, legacySettings } from '../../../../../tool/legacy_equivalence/driver.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const settings = legacySettings('typing_magic');
const scenarios = [];
let n = 0;
for (const key of Object.keys(settings)) {
  const [level, mode] = key.split('/');
  for (const style of [0, 1, 2, 3]) {
    n++;
    scenarios.push({ id: `${key}#${style}`, level, mode, seed: 5000 + n * 17, policySeed: 90 + n, lowFx: n % 3 === 0, settings: settings[key], dt: 1 / 60,
      maxFrames: 60 * 260, style, wrong: [0, 0.3, 0.5, 0.1][style], charGap: [[6, 14], [10, 30], [8, 20], [150, 260]][style],
      think: [[20, 50], [30, 90], [20, 60], [100, 200]][style], pauseAt: style === 1 ? 500 : -1 });
  }
}

const policy = `function (api) {
  const s = api.state, sc = api.sc, root = api.root;
  const d = window.__typingDebug();
  if (!s.r) { s.r = window.mulberry32(sc.policySeed); s.wait = -1; s.word = -1; s.plan = null; s.pendingEnd = -1; s.blockWait = -1; s.extra = { words: [], blocks: [] }; }
  const R = (a, b) => a + Math.floor(s.r() * (b - a + 1));
  const compact = (x) => String(x || '').normalize('NFC').replace(/\\s+/g, '');
  const inp = root.querySelector('.tm-input');
  // 일시정지 (조합 중 Enter 대기와 겹치지 않게 — legacy pause() 는 pendingSubmit 을 취소한다)
  if (sc.pauseAt >= 0 && !s.paused && api.frame >= sc.pauseAt && s.pendingEnd < 0) { s.paused = true; api.record({ a: 'pause' }); api.pause(); api.record({ a: 'resume' }); api.resume(); return; }
  if (s.pendingEnd >= 0) {            // 조합 중 Enter → 몇 프레임 뒤 compositionend → setTimeout(0) 판정
    if (api.frame < s.pendingEnd) return;
    s.pendingEnd = -1;
    api.record({ a: 'submit', v: inp.value });
    inp.dispatchEvent(new CompositionEvent('compositionend', { data: '' }));
    api.flush = true; return;
  }
  if (d.mode === 'blocks') {
    if (d.idx < 0 || d.idx >= d.K) return;
    const blocks = Array.from(root.querySelectorAll('.tm-block'));
    const key = d.idx + ':' + blocks.map((b) => b.textContent).join('');
    if (key !== s.blockKey) { s.blockKey = key; s.blockWait = api.frame + R(sc.think[0], sc.think[1]); s.extra.blocks.push({ idx: d.idx, word: d.word, blocks: blocks.map((b) => b.textContent) }); s.wrongInWord = 0; }
    if (api.frame < s.blockWait) return;
    const want = Array.from(compact(d.word))[d.pos];
    const free = blocks.map((b, i) => ({ b, i })).filter((x) => !x.b.disabled);
    let pick = free.find((x) => x.b.textContent === want);
    const maxWrong = sc.style === 2 ? 4 : 1;
    if (s.wrongInWord < maxWrong && s.r() < sc.wrong) { const w = free.filter((x) => x.b.textContent !== want); if (w.length) { pick = w[R(0, w.length - 1)]; s.wrongInWord++; } }
    if (!pick) return;
    api.record({ a: 'block', i: pick.i });
    pick.b.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, cancelable: true }));
    s.blockWait = api.frame + R(sc.charGap[0], sc.charGap[1]);
    return;
  }
  // 키보드 모드
  if (d.idx < 0) {
    if (s.wait < 0) s.wait = api.frame + R(20, 80);
    if (api.frame < s.wait) return;
    s.wait = -1;
    if (sc.style === 2 && d.allowBlocks) { api.record({ a: 'switch' }); root.querySelector('.tm-start .tm-switch').click(); return; }
    api.record({ a: 'begin' }); root.querySelector('.tm-go').click(); return;
  }
  if (d.idx >= d.K) return;
  if (d.idx !== s.word) {
    s.word = d.idx; s.extra.words.push(d.word);
    const target = d.word, chars = Array.from(target);
    let typed = target, how = 'auto';
    const wrong = s.r() < sc.wrong;
    if (wrong) { const k = R(0, chars.length - 1); const c2 = chars.slice(); c2[k] = c2[k] === '가' ? '나' : '가'; typed = c2.join(''); how = 'ok'; }
    const roll = s.r();
    if (sc.style === 1 && roll < 0.3) how = 'compOk'; else if (sc.style === 1 && roll < 0.6) how = 'compEnter'; else if (sc.style === 1 && roll < 0.7) how = 'compEnd';
    if (sc.style === 1 && d.allowBlocks && d.idx === 1) how = 'switch';
    if (sc.style === 2 && s.r() < 0.3) how = 'empty';
    s.plan = { typed: Array.from(typed), k: 0, how };
    s.wait = api.frame + R(sc.think[0], sc.think[1]);
  }
  if (!s.plan) {                      // 계획을 다 했는데 판정이 안 됨(조합 끝 + 틀린 글자 등) → 잠시 뒤 [확인]
    if (s.stuckWord !== d.idx) { s.stuckWord = d.idx; s.stuckAt = api.frame + 30; }
    if (api.frame === s.stuckAt) { api.record({ a: 'submit', v: inp.value }); root.querySelector('.tm-ok').click(); }
    return;
  }
  if (api.frame < s.wait) return;
  const p = s.plan;
  if (p.how === 'switch' && p.k === 1) { api.record({ a: 'switch' }); root.querySelector('.g-typing-magic > .tm-switch').click(); s.plan = null; return; }
  if (p.how === 'empty') { api.record({ a: 'submit', v: '' }); inp.value = ''; root.querySelector('.tm-ok').click(); p.how = 'auto'; s.wait = api.frame + 20; return; }
  const comp = p.how.startsWith('comp');
  if (p.k < p.typed.length - (comp ? 1 : 0)) {
    p.k++;
    inp.value = p.typed.slice(0, p.k).join('');
    api.record({ a: 'input', v: inp.value });
    inp.dispatchEvent(new InputEvent('input', { bubbles: true }));
    s.wait = api.frame + R(sc.charGap[0], sc.charGap[1]);
    return;
  }
  if (comp) {
    inp.dispatchEvent(new CompositionEvent('compositionstart', { data: '' }));
    inp.value = p.typed.join('');
    inp.dispatchEvent(new InputEvent('input', { bubbles: true, isComposing: true }));
    if (p.how === 'compOk') { api.record({ a: 'submit', v: inp.value }); root.querySelector('.tm-ok').click(); }
    else if (p.how === 'compEnter') { inp.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true })); s.pendingEnd = api.frame + R(2, 8); }
    else { api.record({ a: 'input', v: inp.value }); inp.dispatchEvent(new CompositionEvent('compositionend', { data: '' })); }
    s.plan = null; return;
  }
  // 다 썼는데 아직 판정 안 됨(틀린 글자) → [확인]
  if (d.idx === s.word) { api.record({ a: 'submit', v: inp.value }); root.querySelector('.tm-ok').click(); }
  s.plan = null;
}`;

const results = await runLegacy('typing_magic', scenarios, policy);
let bad = 0;
for (const sc of scenarios) { const r = results[sc.id]; if (!r.result || r.errors) { bad++; console.log('문제', sc.id, JSON.stringify(r).slice(0, 400)); } }
fs.writeFileSync(path.join(here, 'legacy_results.json'), JSON.stringify({ module: 'typing_magic', generated_by: 'test/equivalence/gen_legacy.mjs',
  scenarios: scenarios.map((sc) => ({ ...sc, legacy: results[sc.id] })) }, null, 0));
console.log(`시나리오 ${scenarios.length}개, 결과 없음/오류 ${bad}개`);
for (const sc of scenarios) console.log(sc.id, JSON.stringify(results[sc.id].result), 'f=' + results[sc.id].doneFrame, 'acts=' + results[sc.id].actions.length);
