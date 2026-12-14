/* 마법의 암호 해독 봇: 그 단계의 보통 아이처럼 문제를 읽고(2~4초, 높은 단계는 조금 더) 버튼·숫자판을 손가락으로 누른다. 가끔 틀린다.
 * 정답은 debug 훅(window.__code_breakerDebug)으로 알지만, 일부러 몇 문제는 틀리게 고른다.
 * checks
 *  lv1·lv2(·보조): no_keyboard_used — <input> 이 한 번도 생기거나 포커스되지 않음
 *                  all_choice_or_pad — 모든 문제가 보기 버튼 또는 화면 숫자판으로만 답하는 문제
 *  lv1:            sums_le_10 — 계산 문제는 모두 덧셈이고 합이 10 이하
 *  lv3~lv6:        keyboard_for_words — 글자 문제가 나왔고 입력칸(휴대폰 글자판)으로 답함
 *  lv1·보조 모드:  targets_64px — 매 문제 누르는 곳(보기·숫자판·입력)이 모두 64×64px 이상 */
module.exports.play = async function (page, info) {
  const L = parseInt(String(info.difficulty || 'lv1').replace('lv', ''), 10) || 1;
  const big = L === 1 || info.mode === 'assist';
  const noKbd = L <= 2;
  const sleep = ms => page.waitForTimeout(ms);
  const rand = (a, b) => a + Math.floor(Math.random() * (b - a + 1));
  await page.evaluate(() => {
    window.__cbBot = { inputSeen: false, focused: false };
    document.addEventListener('focusin', e => { const t = e.target && e.target.tagName; if (t === 'INPUT' || t === 'TEXTAREA') window.__cbBot.focused = true; }, true);
    const mo = new MutationObserver(() => { if (document.querySelector('.g-code-breaker input, .g-code-breaker textarea')) window.__cbBot.inputSeen = true; });
    mo.observe(document.body, { childList: true, subtree: true });
  });
  const done = async () => !!(await page.$('#screen-result:not([hidden]), #screen-message:not([hidden])'));
  let allChoiceOrPad = true, seenIdx = -1, mistakes = 0, answered = 0, textAsked = 0, textTyped = 0, minTarget = 999, calcs = [];
  const maxMistakes = L === 1 ? 1 : 2;
  const end = Date.now() + 300000;
  while (Date.now() < end) {
    if (await done()) break;
    const cur = await page.evaluate(() => {
      const d = window.__code_breakerDebug; if (!d) return null;
      const c = d.current(); if (!c) return null;
      const area = document.querySelector('.g-code-breaker .cb-answer');
      const fb = document.querySelector('.g-code-breaker .cb-fb');
      let minT = 999;
      if (area) area.querySelectorAll('button, input').forEach(b => { const r = b.getBoundingClientRect(); minT = Math.min(minT, r.width, r.height); });
      return { ...c, fbVisible: fb && !fb.hidden, calcs: d.calcs(), minT,
        hasInput: !!(area && area.querySelector('input')),
        choiceBtns: area ? area.querySelectorAll('.cb-choice').length : 0,
        padKeys: area ? area.querySelectorAll('.cb-key').length : 0 };
    }).catch(() => null);
    if (!cur || cur.locked || cur.index === seenIdx) { await sleep(200); continue; }
    seenIdx = cur.index; calcs = cur.calcs;
    minTarget = Math.min(minTarget, cur.minT);
    if (cur.hasInput || !((cur.type === 'choice' && cur.choiceBtns === 4) || (cur.type === 'number' && cur.padKeys === 12))) allChoiceOrPad = false;
    await sleep(L === 1 ? rand(4000, 8000) : L <= 3 ? rand(3000, 6000) : rand(4000, 8000));   // 문제 읽기·생각하기 (저학년은 읽기가 느리고, 높은 단계는 문제가 어렵다)
    const wrong = mistakes < maxMistakes && Math.random() < 0.3;
    if (wrong) mistakes++;
    if (cur.type === 'choice') {
      let pick = cur.answer;
      if (wrong) pick = (cur.answer + rand(1, 3)) % 4;
      await page.locator(`.g-code-breaker .cb-choice[data-i="${pick}"]`).tap();
    } else if (cur.type === 'number') {
      let ans = String(cur.answer);
      if (wrong) ans = String((parseInt(ans, 10) + 1) % 1000);
      for (const ch of ans) { await page.locator(`.g-code-breaker .cb-key[data-k="${ch}"]`).tap(); await sleep(rand(350, 700)); }
      await page.locator('.g-code-breaker .cb-key[data-k="확인"]').tap();
    } else {                                                // 글자 입력 문제 (lv3 이상): 입력칸을 눌러 휴대폰 글자판으로 쓴다
      textAsked++;
      const ans = wrong ? '모르겠어' : cur.answer[0];
      await page.locator('.g-code-breaker .cb-input').tap();
      await sleep(300);
      const focused = await page.evaluate(() => document.activeElement && document.activeElement.classList.contains('cb-input'));
      await page.keyboard.insertText(ans);
      if (focused) textTyped++;
      await sleep(rand(800, 1600));
      await page.locator('.g-code-breaker .cb-text-ok').tap();
    }
    answered++;
    await sleep(300);
  }
  const k = await page.evaluate(() => window.__cbBot).catch(() => ({ inputSeen: true, focused: true }));
  const checks = { answered_some: answered > 0 };
  if (noKbd || info.mode === 'assist') {
    checks.no_keyboard_used = !k.inputSeen && !k.focused;
    checks.all_choice_or_pad = allChoiceOrPad && answered > 0;
  } else checks.keyboard_for_words = textAsked > 0 && textTyped === textAsked;
  if (L === 1) checks.sums_le_10 = calcs.every(c => !c || (/^\d+(\+\d+)*$/.test(c) && c.split('+').reduce((a, b) => a + +b, 0) <= 10));
  if (big) checks.targets_64px = minTarget >= 64;
  if (process.env.BOT_DEBUG) console.error(JSON.stringify({ L, answered, mistakes, textAsked, textTyped, minTarget, calcs }));
  return { checks, info: { minTarget, calcs, mistakes } };
};
