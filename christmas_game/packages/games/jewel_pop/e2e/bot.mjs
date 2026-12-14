// 크리스마스 보석 팡 봇 (legacy tests/ui/bots/jewel_pop.js 와 같은 방식): 가능한 이동 중 많이 터지는 것을 골라
// 손가락으로 '누른 채 옆으로 밀기'(CDP 터치), 가끔은 '한 번 누르고 옆 칸 누르기'.
// 확인: 시작 판에 맞춰진 줄 없음·이동 가능 / 판이 화면 안 / 밀기·누르기 두 방식 모두 이동이 됨 / lv1·보조: 5초 쉬면 힌트 깜빡임.
export const runs = [
  { width: 320, height: 568, label: 'w320-lv3', query: 'level=lv3&mode=normal&seed=7', pauseAt: 12 },
  { width: 430, height: 932, label: 'w430-lv1-assist', query: 'level=lv1&mode=assist&seed=11', pauseAt: 20 },
  { width: 320, height: 568, label: 'w320-lv6-challenge', query: 'level=lv6&mode=challenge&seed=5', pauseAt: 8 },
];
const dbg = (h) => h.page.evaluate(() => (window.__jewel_popDebug ? JSON.parse(window.__jewel_popDebug()) : null));

export async function play(h) {
  const big = /level=lv1|mode=assist/.test(h.opts.query);
  let d = await dbg(h);
  h.check(d.initial.matches === false && d.initial.movesAvail > 0, `시작 판: 맞춰진 줄 없음·이동 ${d.initial.movesAvail}개`);
  const g = d.geom;
  h.check(g.left >= 0 && g.left + g.cs * g.n <= h.width + 0.5, `판이 화면 안 (칸 ${g.cs}px × ${g.n})`);
  if (big) {
    // 5초 동안 가만히 → 힌트
    const t0 = Date.now();
    do { await h.sleep(250); d = await dbg(h); } while (!(d.hint.cells) && Date.now() - t0 < 15000);
    h.check(d.hint.idle >= 5, `힌트는 5초(게임 시간) 뒤 (${d.hint.idle.toFixed(2)}초)`);
    h.check(d.hint.enabled && Array.isArray(d.hint.cells) && d.hint.cells.length === 2, `5초 쉬면 바꿀 두 장식 깜빡임 (${JSON.stringify(d.hint.cells)})`);
  }
  let swipes = 0, taps = 0, lastMoves = 0, swipeWorked = false, tapWorked = false, i = 0;
  while (await h.playing()) {
    await h.tick();
    d = await dbg(h);
    if (!d || d.phase !== 'idle' || d.state.timeUp) { await h.sleep(40); continue; }
    if (d.state.moves > lastMoves) { lastMoves = d.state.moves; }
    const mv = d.moves.sort((p, q) => q.n - p.n);
    if (!mv.length) { await h.sleep(60); continue; }
    const m = mv[Math.min(mv.length - 1, Math.floor(Math.random() * 2))];
    const cen = (c) => [d.geom.left + (c % g.n + 0.5) * d.geom.cs, d.geom.top + (Math.floor(c / g.n) + 0.5) * d.geom.cs];
    const [ax, ay] = cen(m.a), [bx, by] = cen(m.b);
    const before = d.state.moves;
    const useTap = i++ % 4 === 3;
    if (useTap) {
      await h.tap(ax, ay); await h.sleep(60); await h.tap(bx, by); taps++;
    } else {
      await h.touchStart(ax, ay);
      await h.touchMove(ax + (bx - ax) * 0.25, ay + (by - ay) * 0.25);
      await h.touchMove(ax + (bx - ax) * 0.6, ay + (by - ay) * 0.6);
      await h.touchEnd(); swipes++;
    }
    await h.sleep(350);
    const d2 = await dbg(h);
    if (d2 && d2.state.moves > before) { if (useTap) tapWorked = true; else swipeWorked = true; }
  }
  h.check(swipeWorked, `누른 채 밀기로 바꾸기 (${swipes}번)`);
  h.check(tapWorked, `누르고 옆 칸 누르기로 바꾸기 (${taps}번)`);
  return {};
}

export function expect(h, result) {
  h.check(result.moves > 5 && result.score > 0, `이동 ${result.moves}번, 점수 ${result.score}`);
}
