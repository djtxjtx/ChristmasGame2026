/* 보석 팡 봇: 처음에 5초 넘게 가만히 판을 보다가(힌트가 켜진 단계면 깜빡이는 힌트를 확인),
 * 이후 그 단계 보통 아이 속도(lv1·lv2 2~3.5초, lv3 1.6~3초, lv4~ 1.3~2.6초마다 한 번)로 손가락을 밀어(touch swipe) 장식을 바꾼다.
 * 가능한 이동 중 아무거나 고르고(가끔 가장 좋은 것), 몇 번은 안 맞는 곳을 밀어 본다(실수). 제한 시간이 끝날 때까지 한다.
 * checks: hint_blink_after_5s (lv1·lv2·보조) — 5초 뒤 힌트 칸 2개가 인접하고, 켜짐/꺼짐이 번갈아 나타나며 캔버스 픽셀도 바뀜
 *         no_hint (lv3~) — 6.5초 가만히 있어도 힌트가 나오지 않음
 *         cell_px (lv1·보조) — 칸 크기(px)를 info 로 보고, 화면 너비/6 의 최대값(320px → 53px)인지 확인 */
module.exports.play = async function (page, info) {
  const L = parseInt(String(info.difficulty || 'lv1').replace('lv', ''), 10) || 1;
  const hintExpected = L <= 2 || info.mode === 'assist';
  const big = L === 1 || info.mode === 'assist';
  const checks = {};
  const sleep = ms => page.waitForTimeout(ms);
  const rand = (a, b) => a + Math.floor(Math.random() * (b - a + 1));
  const cdp = await page.context().newCDPSession(page);
  const done = async () => !!(await page.$('#screen-result:not([hidden]), #screen-message:not([hidden])'));
  await page.waitForFunction(() => window.__jewel_popDebug && window.__jewel_popDebug.phase() === 'idle', null, { timeout: 15000 });

  const geo0 = await page.evaluate(() => window.__jewel_popDebug.geom());
  let firstSeen = null, adjacent = null, toggles = null;
  if (!hintExpected) {
    /* 힌트가 꺼진 단계: 6.5초 가만히 있어도 깜빡임 없음 */
    await sleep(6500);
    const h = await page.evaluate(() => window.__jewel_popDebug.hint());
    checks.no_hint = !h.enabled && !h.cells && h.idle >= 6;
  } else {
  /* 1) 손대지 않고 기다리며 힌트 깜빡임 확인 */
  const t0 = Date.now();
  await page.waitForFunction(() => { const h = window.__jewel_popDebug.hint(); return h.cells && h.idle >= 5; }, null, { timeout: 15000, polling: 100 });
  firstSeen = (Date.now() - t0) / 1000;
  const samples = await page.evaluate(async () => {
    const d = window.__jewel_popDebug, cv = document.querySelector('.g-jewel-pop canvas');
    const g = cv.getContext('2d'), geo = d.geom(), dpr = cv.width / cv.getBoundingClientRect().width;
    const out = [];
    for (let i = 0; i < 16; i++) {
      const h = d.hint();
      const k = h.cells ? h.cells[0] : 0, r = Math.floor(k / geo.n), c = k % geo.n;
      // 힌트 칸 테두리 근처 픽셀(칸 왼쪽 위 모서리 안쪽)
      const px = g.getImageData(Math.round((c * geo.cs + geo.cs * 0.08) * dpr), Math.round((r * geo.cs + geo.cs * 0.5) * dpr), 1, 1).data;
      out.push({ cells: h.cells, on: h.on, idle: h.idle, px: Array.from(px).join(',') });
      await new Promise(res => setTimeout(res, 90));
    }
    return out;
  });
  const cells = samples[0].cells;
  const n = geo0.n;
  const onPx = new Set(samples.filter(s => s.on).map(s => s.px)), offPx = new Set(samples.filter(s => !s.on).map(s => s.px));
  adjacent = !!cells && Math.abs(Math.floor(cells[0] / n) - Math.floor(cells[1] / n)) + Math.abs(cells[0] % n - cells[1] % n) === 1;
  toggles = onPx.size > 0 && offPx.size > 0 && [...onPx].some(p => !offPx.has(p));
  checks.hint_blink_after_5s = adjacent && toggles && samples[0].idle >= 5 && firstSeen >= 4.5 && firstSeen < 7.5;
  }
  const geo1 = await page.evaluate(() => window.__jewel_popDebug.geom());
  if (big) checks.cell_px_max = geo1.cs >= Math.floor((info.width || 360) / geo1.n);   // 화면 너비 가득 (320px → 53px)
  const n = geo0.n;
  const pace = L <= 2 ? [1800, 3300] : L === 3 ? [1500, 2800] : [1200, 2400];

  /* 2) 손가락으로 밀기 */
  async function swipe(a, b) {
    const geo = await page.evaluate(() => window.__jewel_popDebug ? window.__jewel_popDebug.geom() : null).catch(() => null);
    if (!geo) return;                                       // 시간이 끝나 게임이 막 닫힘
    const pt = k => ({ x: geo.left + (k % geo.n + 0.5) * geo.cs, y: geo.top + (Math.floor(k / geo.n) + 0.5) * geo.cs });
    const A = pt(a), B = pt(b), steps = 6;
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: A.x, y: A.y, id: 1 }] });
    for (let i = 1; i <= steps; i++) {
      await sleep(25);
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x: A.x + (B.x - A.x) * i / steps, y: A.y + (B.y - A.y) * i / steps, id: 1 }] });
    }
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
  }
  let mistakes = 0, swipes = 0, movesOk = 0;
  const end = Date.now() + 200000;
  while (Date.now() < end) {
    if (await done()) break;
    const st = await page.evaluate(() => { const d = window.__jewel_popDebug; return d ? { phase: d.phase(), moves: d.moves(), s: d.state() } : null; }).catch(() => null);
    if (!st || st.phase !== 'idle' || st.s.timeUp) { await sleep(150); continue; }
    if (!st.moves.length) { await sleep(200); continue; }
    await sleep(rand(pace[0], pace[1]));                    // 판 보고 고르기
    let a, b;
    if (mistakes < 3 && Math.random() < 0.12) {           // 실수: 안 맞는 이웃끼리 밀기
      mistakes++;
      const valid = new Set(st.moves.map(m => m.a + ',' + m.b));
      for (let t = 0; t < 50; t++) { a = rand(0, n * n - 1); b = (a % n < n - 1) ? a + 1 : a - 1; if (!valid.has(Math.min(a, b) + ',' + Math.max(a, b))) break; }
    } else {
      const m = Math.random() < 0.3 ? st.moves.slice().sort((x, y) => y.n - x.n)[0] : st.moves[rand(0, st.moves.length - 1)];
      if (Math.random() < 0.5) { a = m.a; b = m.b; } else { a = m.b; b = m.a; }
      movesOk++;
    }
    if (await done()) break;
    try { await swipe(a, b); swipes++; } catch (e) { if (!(await done())) throw e; }
    await sleep(400);
  }
  checks.swiped = swipes > 5;
  if (process.env.BOT_DEBUG) console.error(JSON.stringify({ L, cs0: geo0.cs, cs: geo1.cs, n: geo0.n, firstSeen, adjacent, toggles, mistakes, movesOk, swipes }));
  return { checks, info: { cellPx: geo1.cs, firstSeen, mistakes, movesOk, swipes } };
};
