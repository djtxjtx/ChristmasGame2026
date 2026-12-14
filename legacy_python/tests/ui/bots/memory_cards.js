/* 봇: 크리스마스 기억 카드 (memory_cards)
 * 보통 아이처럼 플레이: 카드를 손가락으로 톡 눌러 두 장씩 뒤집는다(locator.tap = 터치).
 * - 기억력이 완벽하지 않다: 본 카드 그림을 일정 확률로만 기억한다(처음 보여 주기 때 50%, 뒤집어 본 카드 75%).
 * - 0.85~1.35초 간격으로 누른다(높은 단계일수록 조금 빠름).
 * - 단계(lv1~lv6)가 높을수록 기억을 조금 더 잘하고 조금 더 빨리 누른다(학년이 높은 학생).
 * 그림은 열린 카드에서만 읽는다(debug=1 읽기 전용 window.__memoryCardsDebug: 닫힌 카드의 그림은 null). */
module.exports.play = async function (page, info) {
  const checks = {};
  const rnd = (a, b) => a + Math.random() * (b - a);
  const dbg = () => page.evaluate(() => window.__memoryCardsDebug ? window.__memoryCardsDebug() : null);
  await page.waitForFunction(() => window.__memoryCardsDebug && window.__memoryCardsDebug(), null, { timeout: 10000 });
  let d = await dbg();
  const mem = {}; // 카드 번호 → 기억한 그림
  const look = (st, p) => st.cards.forEach(c => { if (c.sym !== null && !c.done && Math.random() < p) mem[c.i] = c.sym; });
  const lv = parseInt(String(info.difficulty || 'lv1').replace('lv', ''), 10) || 1;
  const big = lv === 1 || info.mode === 'assist';
  const PAIRS = { 1: 4, 2: 5, 3: 6, 4: 7, 5: 8, 6: 10 }[lv];
  const pPeek = Math.min(0.75, 0.3 + lv * 0.06 + d.peek * 0.06), pSeen = Math.min(0.92, 0.66 + lv * 0.04); // 기억 확률
  look(d, pPeek); // 처음 보여 줄 때 일부만 기억
  checks.pairs_by_level = d.pairs === PAIRS && d.cards.length === PAIRS * 2;
  const boxes = await page.$$eval('.g-memory-cards .mc-card', els => els.map(e => { const r = e.getBoundingClientRect(); return [r.width, r.height]; }));
  const minSide = Math.min(...boxes.map(b => Math.min(b[0], b[1])));
  if (big) checks.big_touch_64 = d.big === true && minSide >= 64;
  else checks.touch_48 = minSide >= 48;
  if (info.mode === 'assist') checks.pair_hint_on = d.pairHint === true;
  let hintSeen = false;
  await page.waitForFunction(() => { const x = window.__memoryCardsDebug && window.__memoryCardsDebug(); return !x || x.phase !== 'peek'; }, null, { timeout: 15000 });
  const tapCard = async i => { await page.locator('.g-memory-cards .mc-card[data-i="' + i + '"]').tap({ timeout: 3000 }); };
  const until = Date.now() + 150000;
  while (Date.now() < until) {
    d = await dbg();
    if (!d || d.ended || d.phase !== 'play') break;
    const live = d.cards.filter(c => !c.done);
    // 1장째: 기억 속에 짝이 있으면 그것, 아니면 아직 모르는 카드
    let a = null, b = null;
    const known = {};
    for (const c of live) if (mem[c.i] !== undefined) (known[mem[c.i]] = known[mem[c.i]] || []).push(c.i);
    const pair = Object.values(known).find(v => v.length >= 2);
    if (pair) { a = pair[0]; b = pair[1]; }
    else {
      const unknown = live.filter(c => mem[c.i] === undefined);
      a = (unknown.length ? unknown : live)[Math.floor(Math.random() * (unknown.length || live.length))].i;
    }
    await page.waitForTimeout(rnd(850, 1350) - lv * 50);
    await tapCard(a);
    d = await dbg(); if (!d || d.phase !== 'play') break;
    const symA = d.cards[a].sym;
    if (d.pairHint && b === null) {
      // 보조 모드: 반짝이는 짝 카드를 보고 누른다(아이는 반짝임을 본다)
      const glow = await page.evaluate(() => { const e = document.querySelector('.g-memory-cards .mc-card.hint'); return e ? +e.getAttribute('data-i') : null; });
      if (glow !== null) { b = glow; hintSeen = true; }
    }
    if (b === null) {
      const match = live.find(c => c.i !== a && mem[c.i] === symA);
      if (match) b = match.i;
      else {
        const unknown = live.filter(c => c.i !== a && mem[c.i] === undefined);
        const pool = unknown.length ? unknown : live.filter(c => c.i !== a);
        b = pool[Math.floor(Math.random() * pool.length)].i;
      }
    }
    await page.waitForTimeout(rnd(850, 1350) - lv * 50);
    await tapCard(b);
    d = await dbg(); if (!d) break;
    look(d, pSeen);
    if (d.cards[a].done) { delete mem[a]; delete mem[b]; }
    await page.waitForTimeout(rnd(300, 700)); // 틀린 카드를 잠깐 본다
  }
  if (info.mode === 'assist') {
    const fin = await page.evaluate(() => window.__memoryCardsDebug ? window.__memoryCardsDebug() : null);
    checks.pair_hint_works = hintSeen || !fin || fin.hints > 0 || fin.maxStreak < 2; // 두 번 연속 틀렸다면 반짝임이 나왔어야 한다
  }
  return { checks };
};
