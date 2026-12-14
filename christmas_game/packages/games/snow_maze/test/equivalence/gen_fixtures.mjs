// legacy games/snow_maze/game.js 를 Node 에서 18조합 × 시드 3개로 끝까지 돌려 test/fixtures/legacy_runs.json 에 저장.
//   node test/equivalence/gen_fixtures.mjs        (packages/games/snow_maze 에서)
// 봇: 시드 1 = 길을 아는 아이(버튼 톡톡·가끔 꾹 누르기·가끔 스와이프), 시드 2 = 실수 많고 움직이는 중에도 스와이프·버튼을 누르는 아이,
//     시드 3 = 아무 방향이나 누르는 아이(시간 초과 → 길 안내 힌트가 켜진 단계에서는 힌트가 나온다).
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { runLegacy, generateFixtures, mulberry32, ptr } from '../../../../../tool/legacy_equiv/shim.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const DIRS = { up: [0, -1, 1], right: [1, 0, 2], down: [0, 1, 4], left: [-1, 0, 8] };
const NAMES = Object.keys(DIRS);

function bfs(st, from) {
  const N = st.C * st.R, prev = new Array(N).fill(-2), q = [from]; prev[from] = -1;
  for (let h = 0; h < q.length; h++) {
    const c = q[h];
    for (const k of NAMES) { const v = DIRS[k]; if (st.open[c] & v[2]) { const n = c + v[0] + v[1] * st.C; if (prev[n] === -2) { prev[n] = c; q.push(n); } } }
  }
  return prev;
}
const pathTo = (prev, goal) => { const p = []; for (let c = goal; c !== -1; c = prev[c]) p.push(c); return p.reverse(); };
function dirBetween(st, a, b) { const dx = b % st.C - a % st.C, dy = Math.floor(b / st.C) - Math.floor(a / st.C); for (const k of NAMES) if (DIRS[k][0] === dx && DIRS[k][1] === dy) return k; return 'down'; }

function runOne({ module, level, mode, seed, dtSeed, W, H, settings, lowFx, variant }) {
  const pr = mulberry32(seed + 99);
  let next = 0, holding = null, releaseAt = 0, initial = null;
  return runLegacy({
    module, settings, level, mode, seed, dtSeed, W, H, lowFx,
    logicFns: ['generate', 'build'],
    policy(api, win) {
      const d = win.__snowMazeDebug();
      if (!initial) initial = { open: d.open, items: d.items, C: d.C, R: d.R, keysNeeded: d.keysNeeded, cell: d.cell, ox: d.ox, oy: d.oy };
      const pad = api.root.children[0].children[1];
      const btn = (dir) => pad.children.find((b) => b.getAttribute('data-dir') === dir);
      if (holding && api.frame >= releaseAt) {
        const b = btn(holding.dir);
        api.emit(['btnup', holding.pid], () => b.dispatch('pointerup', ptr(b, 0, 0, holding.pid)));
        holding = null;
      }
      if (api.frame < next || d.escaped) return;
      if (d.moving && variant !== 2) return;
      next = api.frame + (variant === 3 ? 25 + Math.floor(pr() * 40) : 8 + Math.floor(pr() * 22));
      let dir;
      if (variant === 3) dir = NAMES[Math.floor(pr() * 4)];
      else {
        const cur = d.py * d.C + d.px, prev = bfs(d, cur);
        const cells = Object.keys(d.items).map(Number);
        const near = cells.filter((c) => d.items[c] === 'gift').map((c) => [c, pathTo(prev, c).length]).filter((x) => x[1] <= 5).sort((a, b) => a[1] - b[1]);
        let goal;
        if (near.length) goal = near[0][0];
        else if (d.keysFound < d.keysNeeded) goal = cells.filter((c) => d.items[c] === 'key').map((c) => [c, pathTo(prev, c).length]).sort((a, b) => a[1] - b[1])[0][0];
        else goal = d.exitCell;
        const p = pathTo(prev, goal);
        dir = p.length >= 2 ? dirBetween(d, p[0], p[1]) : NAMES[Math.floor(pr() * 4)];
        if (pr() < (variant === 2 ? 0.25 : 0.08)) dir = NAMES[Math.floor(pr() * 4)];
      }
      const u = pr();
      if (u < (variant === 2 ? 0.4 : 0.3)) {
        api.emit(['swipe', dir], () => api.swipes[0].cb(dir));
      } else if (!holding) {
        const pid = 1 + Math.floor(pr() * 3);
        const b = btn(dir);
        api.emit(['btn', dir, pid], () => b.dispatch('pointerdown', ptr(b, 0, 0, pid)));
        holding = { dir, pid };
        releaseAt = api.frame + (u > 0.85 ? 20 + Math.floor(pr() * 40) : 3 + Math.floor(pr() * 5)); // 가끔 꾹 누르기
      } else if (variant === 2) {
        const b = btn(dir); // 다른 손가락으로 또 누르기 (무시돼야 함)
        api.emit(['btn', dir, 9], () => b.dispatch('pointerdown', ptr(b, 0, 0, 9)));
      }
    },
    extra() { return initial; },
    trace(api, win) {
      const d = win.__snowMazeDebug();
      return [d.px, d.py, d.moving, d.keysFound, d.gifts, d.escaped, d.hintShown];
    },
  });
}

generateFixtures({ module: 'snow_maze', outFile: path.join(here, '../fixtures/legacy_runs.json'), runOne, seeds: [1, 2, 3] });
