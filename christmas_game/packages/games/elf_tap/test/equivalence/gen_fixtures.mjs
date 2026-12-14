// legacy games/elf_tap/game.js 를 Node 에서 18조합 × 시드 3개로 끝까지 돌려 test/fixtures/legacy_runs.json 에 저장.
//   node test/equivalence/gen_fixtures.mjs        (packages/games/elf_tap 에서)
// 봇: 시드 1 = 요정을 잘 잡는 아이(요정 중심 또는 칸 안 아무 곳), 시드 2 = 산타·빈 곳도 누르는 아이,
//     시드 3 = 늦게 반응하는 아이(놓치는 요정이 많음). 두 번째 손가락(pointerId 2)으로도 누른다(legacy 는 모두 받음).
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { runLegacy, generateFixtures, mulberry32, ptr } from '../../../../../tool/legacy_equiv/shim.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const r2 = (v) => Math.round(v * 100) / 100;

function runOne({ module, level, mode, seed, dtSeed, W, H, settings, lowFx, variant }) {
  const pr = mulberry32(seed + 99);
  let holes = null, next = 0;
  const seen = new Map(); // born → 반응 시간(초)
  return runLegacy({
    module, settings, level, mode, seed, dtSeed, W, H, lowFx,
    logicFns: ['nextType', 'spawn'],
    policy(api, win) {
      const d = win.__elfTapDebug();
      const cv = api.root.children[0].children[0];
      if (!holes) holes = d.holes;
      const tap = (x, y, id = 1) => { x = r2(x); y = r2(y); api.emit(['tap', x, y], () => cv.dispatch('pointerdown', ptr(cv, x, y, id))); };
      if (api.frame < next) return;
      next = api.frame + 3 + Math.floor(pr() * 5);
      for (const t of d.targets) {
        const key = t.born + ':' + t.hole;
        if (!seen.has(key)) seen.set(key, variant === 3 ? 0.5 + pr() * 1.4 : 0.22 + pr() * 0.45);
        if (d.el - t.born < seen.get(key)) continue;
        if (t.type === 'santa' && !(variant === 2 && pr() < 0.35)) continue;
        const hb = d.holes[t.hole];
        if (pr() < 0.4) tap(hb.cx + 2 + pr() * (hb.cw - 4), hb.cy + 2 + pr() * (hb.ch - 4), pr() < 0.2 ? 2 : 1); // 칸 안 아무 곳
        else tap(t.x + (pr() - 0.5) * 20, t.y + (pr() - 0.5) * 20);
        return;
      }
      if (variant === 2 && pr() < 0.08) tap(pr() * d.W, pr() * d.H); // 빈 곳
    },
    extra() { return { holes }; },
    trace(api, win) {
      const d = win.__elfTapDebug();
      return [d.score, d.caught, d.missed, d.wrong, d.targets.length, d.maxElves, d.avgRt];
    },
  });
}

generateFixtures({ module: 'elf_tap', outFile: path.join(here, '../fixtures/legacy_runs.json'), runOne, seeds: [1, 2, 3] });
