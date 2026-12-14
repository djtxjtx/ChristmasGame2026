/* 봇: 눈꽃 미로 탈출 (snow_maze)
 * 보통 아이처럼 플레이: 화면 아래 방향 버튼을 톡톡 눌러(locator.tap = 터치) 한 칸씩 움직이고, 가끔 미로를 손가락으로 쓱 민다.
 * - 0.35~0.7초 간격, 약 12% 확률로 엉뚱한 방향을 누른다(벽에 부딪히거나 한 칸 돌아감).
 * - 다음 목표: 가까운 선물(4칸 이내 덤으로) → 남은 열쇠 → 출구.
 * - 단계(lv1~lv6)가 높을수록 조금 더 빠르고 실수가 적으며, 스와이프(갈림길까지 쭉)를 더 자주 쓴다(학년이 높은 학생).
 * 미로 정보는 debug=1 읽기 전용 window.__snowMazeDebug 로 "본다"(아이가 화면을 보는 것 대신). */
module.exports.play = async function (page, info) {
  const checks = {};
  const rnd = (a, b) => a + Math.random() * (b - a);
  const dbg = () => page.evaluate(() => window.__snowMazeDebug ? window.__snowMazeDebug() : null);
  await page.waitForFunction(() => window.__snowMazeDebug && window.__snowMazeDebug(), null, { timeout: 10000 });
  let d = await dbg();
  const DIRS = { up: [0, -1, 1], right: [1, 0, 2], down: [0, 1, 4], left: [-1, 0, 8] };
  const lv = parseInt(String(info.difficulty || 'lv1').replace('lv', ''), 10) || 1;
  const big = lv === 1 || info.mode === 'assist';
  const SPEC = { 1: [5, 6, 1, 1], 2: [6, 7, 1, 2], 3: [7, 9, 1, 2], 4: [8, 10, 2, 2], 5: [9, 12, 2, 3], 6: [11, 14, 3, 3] }[lv];
  const boxes = await page.$$eval('.g-snow-maze .sm-btn', els => els.map(e => { const r = e.getBoundingClientRect(); return [r.width, r.height]; }));
  if (big) checks.big_touch_64 = d.big === true && boxes.length === 4 && boxes.every(b => b[0] >= 64 && b[1] >= 64);
  else checks.touch_48 = boxes.length === 4 && boxes.every(b => b[0] >= 48 && b[1] >= 48);
  checks.maze_size = d.C === SPEC[0] && d.R === SPEC[1];
  checks.keys_count = d.keysNeeded === SPEC[2] && Object.values(d.items).filter(v => v === 'key').length === SPEC[2];
  checks.gifts_count = Object.values(d.items).filter(v => v === 'gift').length === SPEC[3];
  checks.hint_switch = d.hintOn === (lv === 1 || info.mode === 'assist');
  const pWrong = Math.max(0.05, 0.13 - lv * 0.012), pSwipe = 0.12 + lv * 0.07;
  const keysTotal = d.keysNeeded;
  function bfs(st, from) {
    const N = st.C * st.R, prev = new Array(N).fill(-2), q = [from]; prev[from] = -1;
    for (let h = 0; h < q.length; h++) {
      const c = q[h];
      for (const k in DIRS) { const v = DIRS[k]; if (st.open[c] & v[2]) { const n = c + v[0] + v[1] * st.C; if (prev[n] === -2) { prev[n] = c; q.push(n); } } }
    }
    return prev;
  }
  function pathTo(prev, goal) { const p = []; for (let c = goal; c !== -1; c = prev[c]) p.push(c); return p.reverse(); }
  function dirBetween(st, a, b) { const dx = b % st.C - a % st.C, dy = Math.floor(b / st.C) - Math.floor(a / st.C); for (const k in DIRS) if (DIRS[k][0] === dx && DIRS[k][1] === dy) return k; return null; }
  const until = Date.now() + 170000;
  let swipes = 0, taps = 0, sawKeys = 0, escaped = false;
  while (Date.now() < until) {
    d = await dbg();
    if (d) { sawKeys = Math.max(sawKeys, d.keysFound); escaped = escaped || d.escaped; }
    if (!d || d.ended || d.escaped) break;
    if (d.moving) { await page.waitForTimeout(60); continue; }
    const cur = d.py * d.C + d.px, prev = bfs(d, cur);
    let goal = -1;
    const cells = Object.keys(d.items).map(Number);
    const near = cells.filter(c => d.items[c] === 'gift').map(c => [c, pathTo(prev, c).length]).filter(x => x[1] <= 5).sort((a, b) => a[1] - b[1]);
    if (near.length) goal = near[0][0];
    else if (d.keysFound < d.keysNeeded) goal = cells.filter(c => d.items[c] === 'key').map(c => [c, pathTo(prev, c).length]).sort((a, b) => a[1] - b[1])[0][0];
    else goal = d.exitCell;
    const path = pathTo(prev, goal);
    if (path.length < 2) { await page.waitForTimeout(100); continue; }
    let dir = dirBetween(d, path[0], path[1]);
    if (Math.random() < pWrong) dir = Object.keys(DIRS)[Math.floor(Math.random() * 4)]; // 실수
    await page.waitForTimeout(rnd(350, 700) - lv * 25);
    if (Math.random() < pSwipe) {
      // 가끔은 미로를 손가락으로 쓱 밀기(스와이프)
      const sx = d.left + d.ox + (d.px + 0.5) * d.cell, sy = d.top + d.oy + (d.py + 0.5) * d.cell, v = DIRS[dir];
      await page.mouse.move(sx, sy); await page.mouse.down();
      await page.mouse.move(sx + v[0] * 60, sy + v[1] * 60, { steps: 5 }); await page.mouse.up();
      swipes++;
    } else {
      await page.locator('.g-snow-maze .sm-btn[data-dir="' + dir + '"]').tap({ timeout: 3000 });
      taps++;
    }
  }
  checks.moved_by_touch = taps > 0;
  // 탈출했다면 그 전에 열쇠를 모두 모았어야 한다(열쇠 없이 출구가 열리지 않음)
  checks.keys_before_exit = !escaped || sawKeys === keysTotal;
  return { checks };
};
