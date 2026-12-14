// legacy games/memory_cards/game.js 를 Node 에서 18조합 × 시드 2개로 끝까지 돌려 test/fixtures/legacy_runs.json 에 저장.
//   node test/equivalence/gen_fixtures.mjs        (packages/games/memory_cards 에서)
// 시드 3 은 느리게 아무 카드나 누르는 봇(시간 초과로 끝남).
// 봇: 기억이 불완전한 아이 (본 카드를 확률적으로만 기억). 시드 2 는 실수가 많은 봇(엉뚱한 카드·같은 카드 두 번·틀린 카드가 보일 때 누르기).
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { runLegacy, generateFixtures, mulberry32, ptr } from '../../../../../tool/legacy_equiv/shim.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));

function runOne({ module, level, mode, seed, dtSeed, W, H, settings, lowFx, variant }) {
  const pr = mulberry32(seed + 99);
  const mem = {};
  let next = 0, looked = false;
  const sloppy = variant === 2;
  const pRemember = sloppy ? 0.35 : 0.8;
  return runLegacy({
    module, settings, level, mode, seed, dtSeed, W, H, lowFx,
    logicFns: ['shuffle'],
    policy(api, win) {
      const d = win.__memoryCardsDebug();
      const grid = api.root.children[0].children[0];
      const look = (p) => d.cards.forEach((c) => { if (c.sym !== null && !c.done && pr() < p) mem[c.i] = c.sym; });
      if (!looked) { look(sloppy ? 0.2 : 0.5); looked = true; }
      if (d.phase !== 'play') return;
      look(pRemember);
      if (api.frame < next) return;
      next = api.frame + (variant === 3 ? 150 + Math.floor(pr() * 120) : 30 + Math.floor(pr() * 30));
      if (variant === 3) { // 느리게 아무 카드나 누르는 아이 → 시간이 끝나 종료되는 경우
        const t = Math.floor(pr() * d.cards.length);
        api.emit(['tap', t], () => grid.dispatch('pointerdown', ptr(grid.children[t], 0, 0)));
        return;
      }
      const live = d.cards.filter((c) => !c.done);
      const open = live.filter((c) => c.open);
      let target;
      if (sloppy && pr() < 0.15) target = d.cards[Math.floor(pr() * d.cards.length)].i; // 엉뚱한 카드(맞춘 카드·열린 카드 포함)
      else if (open.length === 1) {
        const a = open[0];
        const known = live.find((c) => c.i !== a.i && mem[c.i] === a.sym);
        target = known ? known.i : (live.find((c) => !c.open && mem[c.i] === undefined) || live.find((c) => !c.open) || a).i;
      } else {
        const byS = {};
        for (const c of live) if (mem[c.i] !== undefined) (byS[mem[c.i]] = byS[mem[c.i]] || []).push(c.i);
        const pair = Object.values(byS).find((v) => v.length >= 2);
        target = pair ? pair[0] : (live.find((c) => mem[c.i] === undefined) || live[0]).i;
      }
      const el = grid.children[target];
      api.emit(['tap', target], () => grid.dispatch('pointerdown', ptr(el, 0, 0)));
    },
    // 카드 배치(legacy layout() 이 정한 CSS px): 격자 위치 + 카드별 left/top/width/height
    extra(api) {
      const grid = api.root.children[0].children[0];
      const px = (v) => parseFloat(v);
      return { grid: [px(grid.style.left), px(grid.style.top)], cards: grid.children.map((c) => [px(c.style.left), px(c.style.top), px(c.style.width), px(c.style.height)]) };
    },
    trace(api, win) {
      const d = win.__memoryCardsDebug();
      return [d.phase, d.matched, d.misses, d.hints, d.maxStreak, d.cards.map((c) => (c.done ? 'd' : c.open ? 'o' : 'c')).join('')];
    },
  });
}

generateFixtures({ module: 'memory_cards', outFile: path.join(here, '../fixtures/legacy_runs.json'), runOne, seeds: [1, 2, 3] });
