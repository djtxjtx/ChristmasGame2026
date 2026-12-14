/* 봇: 장난꾸러기 요정 잡기 (elf_tap)
 * 보통 아이처럼 플레이: 요정이 나온 뒤 조금 지나서 손가락으로 톡(page.touchscreen.tap) 누른다.
 * - 반응 시간: lv1 0.55~1.05초 → 단계가 높을수록 빨라짐(학년이 높은 학생). 보이는 시간보다 늦으면 놓친다.
 * - 약 16%(lv1) ~ 6%(lv6) 는 놓치고(딴 데 봄), 누르는 위치도 ±16px 정도 빗나간다. 산타(🎅💤)는 거의 누르지 않는다.
 * 요정 위치는 debug=1 읽기 전용 window.__elfTapDebug 로 "본다". */
module.exports.play = async function (page, info) {
  const checks = {};
  const rnd = (a, b) => a + Math.random() * (b - a);
  const dbg = () => page.evaluate(() => window.__elfTapDebug ? window.__elfTapDebug() : null);
  await page.waitForFunction(() => window.__elfTapDebug && window.__elfTapDebug(), null, { timeout: 10000 });
  let d = await dbg();
  const lv = parseInt(String(info.difficulty || 'lv1').replace('lv', ''), 10) || 1;
  const big = lv === 1 || info.mode === 'assist';
  const SPEC = { 1: [2, 3, 1, 0], 2: [3, 3, 1, 0.08], 3: [3, 3, 2, 0.12], 4: [3, 4, 2, 0.16], 5: [3, 4, 2, 0.20], 6: [3, 4, 2, 0.22] }[lv];
  checks.grid_by_level = d.grid === true && d.cols === SPEC[0] && d.rows === SPEC[1] && d.holes.length === SPEC[0] * SPEC[1];
  if (lv >= 4) checks.grid_3x4 = d.cols === 3 && d.rows === 4 && d.holes.length === 12;
  checks.max_at_once_setting = d.maxAtOnce === SPEC[2];
  checks.decoy_setting = Math.abs(d.decoy - SPEC[3]) < 1e-6;
  // 누르는 칸(구멍 칸 전체가 터치 대상) 크기
  const minCell = Math.min(...d.holes.map(h => Math.min(h.cw, h.ch)));
  if (big) checks.big_touch_64 = d.big === true && minCell >= 64;
  else checks.touch_48 = minCell >= 48;
  checks.grid_holes_visible = d.holes.every(h => h.hx > 0 && h.hx < d.W && h.hy > 0 && h.hy < d.H);
  const rt0 = Math.max(0.3, 0.55 - (lv - 1) * 0.05), rt1 = Math.max(0.6, 1.05 - (lv - 1) * 0.08), pSkip = 0.18 - lv * 0.02;
  const decided = new Map(); // 요정(태어난 시각 키) → {skip, react, done}
  let last = d, santaSeen = 0, offHole = 0, taps = 0, maxShown = 0, maxElvesSeen = 0;
  const until = Date.now() + 120000;
  while (Date.now() < until) {
    await page.waitForTimeout(rnd(70, 130));
    d = await dbg();
    if (d) last = d;
    if (!d || d.ended) break;
    maxShown = Math.max(maxShown, d.targets.length);
    maxElvesSeen = Math.max(maxElvesSeen, d.targets.filter(t => t.type === 'elf').length);
    for (const t of d.targets) {
      const key = t.born.toFixed(3) + ':' + Math.round(t.x);
      if (!decided.has(key)) {
        if (t.type === 'santa') santaSeen++;
        decided.set(key, { skip: t.type === 'santa' ? Math.random() > 0.05 : Math.random() < pSkip, react: rnd(rt0, rt1), done: false });
      }
      if (t.hole === undefined || t.hole === null) offHole++;
      const k = decided.get(key);
      if (k.skip || k.done || d.el - t.born < k.react) continue;
      k.done = true;
      const x = d.left + t.x + rnd(-16, 16), y = d.top + t.y + rnd(-16, 16);
      await page.touchscreen.tap(x, y);
      taps++;
      break; // 한 번에 하나씩
    }
  }
  checks.never_over_max = maxShown <= SPEC[2];
  if (SPEC[2] >= 2) checks.two_elves_at_once = maxElvesSeen >= 2;
  if (SPEC[3] === 0) checks.no_santa_seen = santaSeen === 0;
  checks.elves_in_holes = offHole === 0;
  checks.tapped = taps > 0;
  if (process.env.ELF_DEBUG) console.error('ELF', JSON.stringify({ score: last.score, caught: last.caught, missed: last.missed, wrong: last.wrong, avgRt: last.avgRt, taps }));
  return { checks };
};
