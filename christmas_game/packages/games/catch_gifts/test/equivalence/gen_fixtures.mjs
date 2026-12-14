// legacy games/catch_gifts/game.js 를 Node 에서 18조합(lv1~6 × normal/assist/challenge) × 시드 2개로 끝까지 돌려
// 입력·진행 기록·결과를 test/fixtures/legacy_runs.json 에 저장한다. (Dart 쪽 equivalence_test.dart 가 재생·비교)
//   node test/equivalence/gen_fixtures.mjs        (packages/games/catch_gifts 에서)
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { runLegacy, generateFixtures, mulberry32, ptr } from '../../../../../tool/legacy_equiv/shim.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));

function runOne({ module, level, mode, seed, dtSeed, W, H, settings, lowFx, variant }) {
  const pr = mulberry32(seed + 99); // 봇 판단용 (게임 난수와 별개)
  let holding = false, next = 0;
  const sloppy = variant === 2; // 2번째 시드: 실수 많은 봇 (석탄에 맞기·놓치기)
  return runLegacy({
    module, settings, level, mode, seed, dtSeed, W, H, lowFx,
    logicFns: ['spawn'],
    policy(api, win) {
      const d = win.__catchGiftsDebug();
      const cv = api.root.children[0].children[0];
      if (api.frame < next) return;
      next = api.frame + 12 + Math.floor(pr() * 14);
      if (holding && pr() < 0.08) { api.emit(['up'], () => cv.dispatch('pointerup', ptr(cv, 0, 0))); holding = false; return; }
      const line = d.catchTop;
      const goods = d.items.filter((it) => (it.type === 'gift' || it.type === 'gold') && it.y < line && it.y > d.H * 0.1).sort((a, b) => b.y - a.y);
      const bads = d.items.filter((it) => it.type === 'coal' && it.y < line + 10 && it.y > line - d.H * 0.35);
      let tx = goods.length ? goods[0].x : d.santaX + (pr() - 0.5) * 80;
      for (const b of bads) if (Math.abs(b.x - tx) < d.santaSize * 0.6) tx = b.x + (tx >= b.x ? 1 : -1) * d.santaSize * 0.75;
      if (sloppy) { tx += (pr() - 0.5) * d.sledHalf * 2.4; if (bads.length && pr() < 0.3) tx = bads[0].x; }
      else tx += (pr() - 0.5) * d.sledHalf * 0.8;
      tx = Math.round(Math.max(2, Math.min(d.W - 2, tx)) * 100) / 100;
      const y = Math.round(d.H * 0.55);
      if (!holding) { api.emit(['down', tx], () => cv.dispatch('pointerdown', ptr(cv, tx, y))); holding = true; }
      else api.emit(['move', tx], () => cv.dispatch('pointermove', ptr(cv, tx, y)));
    },
    trace(api, win) { const d = win.__catchGiftsDebug(); return [d.score, d.lives, d.items.length, d.santaX]; },
  });
}

generateFixtures({ module: 'catch_gifts', outFile: path.join(here, '../fixtures/legacy_runs.json'), runOne });
