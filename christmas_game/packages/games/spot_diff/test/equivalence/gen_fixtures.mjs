// legacy games/spot_diff/game.js 를 Node 에서 18조합 × 시드 3개로 끝까지 돌려 test/fixtures/legacy_runs.json 에 저장.
//   node test/equivalence/gen_fixtures.mjs        (packages/games/spot_diff 에서)
// legacy 는 장면 시드를 (Date.now() ^ Math.random()) 로 만든다 → shim 이 Date.now 를 고정하고 Math.random 을 규칙 난수로 준다.
// 기록에 남는 시드(extra.seed)를 Dart 에 넣으면 같은 장면이 나와야 한다.
// 봇: 시드 1 = 잘 찾는 아이(가끔 틀림, 힌트 가끔), 시드 2 = 마구 누르는 아이(틀린 터치 많음·잠금 중 터치·힌트 모두 사용),
//     시드 3 = 거의 못 찾는 아이(시간 초과).
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { runLegacy, generateFixtures, mulberry32, ptr } from '../../../../../tool/legacy_equiv/shim.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const r2 = (v) => Math.round(v * 100) / 100;

function runOne({ module, level, mode, seed, dtSeed, W, H, settings, lowFx, variant }) {
  const pr = mulberry32(seed + 99);
  let next = 0, initial = null;
  return runLegacy({
    module, settings, level, mode, seed, dtSeed, W, H, lowFx,
    logicFns: ['onHint'],
    policy(api, win) {
      const D = win.__spotDiffDebug;
      const wrap = api.root.children[0], cv = wrap.children[0], hintBtn = wrap.children[1].children[2];
      if (!initial) initial = { seed: D.seed, diffCopy: D.diffCopy, diffs: D.diffs(), pics: D.pics(), objects: D.objectCount() };
      if (api.frame < next) return;
      next = api.frame + (variant === 1 ? 70 + Math.floor(pr() * 90) : variant === 2 ? 15 + Math.floor(pr() * 40) : 200 + Math.floor(pr() * 200));
      const tap = (x, y) => { x = r2(x); y = r2(y); api.emit(['tap', x, y], () => cv.dispatch('pointerdown', ptr(cv, x, y))); };
      const hintP = variant === 2 ? 0.3 : variant === 1 ? 0.12 : 0.05;
      if (!hintBtn.hidden && !hintBtn.disabled && pr() < hintP) { api.emit(['hint'], () => hintBtn.dispatch('pointerdown', ptr(hintBtn, 0, 0))); return; }
      const diffs = D.diffs(), pics = D.pics();
      const left = diffs.map((d, i) => [d, i]).filter(([d]) => !d.found);
      const pic = pr() < 0.5 ? 0 : 1, p = pics[pic];
      const wrongP = variant === 1 ? 0.15 : variant === 2 ? 0.55 : 0.85;
      if (!left.length || pr() < wrongP) { tap(p.x + pr() * p.w, p.y + pr() * p.h); return; }
      const [, i] = left[Math.floor(pr() * left.length)];
      const c = D.clientPoint(i, pic), rr = D.hitRadius(i, pic) * 0.7;
      tap(c.x + (pr() - 0.5) * rr, c.y + (pr() - 0.5) * rr);
    },
    extra() { return initial; },
    trace(api, win) {
      const D = win.__spotDiffDebug, h = D.hint();
      return [D.score(), D.diffs().map((d) => (d.found ? 1 : 0)).join(''), h.ready, h.glowing, h.idx, h.used];
    },
  });
}

generateFixtures({ module: 'spot_diff', outFile: path.join(here, '../fixtures/legacy_runs.json'), runOne, seeds: [1, 2, 3] });
