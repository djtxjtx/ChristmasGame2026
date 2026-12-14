// 마법의 암호 해독 봇 (legacy tests/ui/bots/code_breaker.js 를 하네스용으로 옮김): 문제를 읽고(1~2.5초) 보기·숫자판을 손가락으로 누르고,
// 글자 문제는 입력칸을 눌러 휴대폰 글자판(한글 IME)으로 쓴다 — CDP Input.imeSetComposition(조합 중) / Input.insertText(확정).
// 확인: lv1·lv2 글자판 안 뜸(입력칸 없음·포커스 없음) / lv1 계산은 합 10 이하 덧셈 / lv3 이상 글자 문제를 입력칸으로 답함 /
//       한글 조합: 마지막 글자가 조합 중인 채로 [확인] → 글자 빠짐·중복 없이 한 번만 판정 / 완료 키(Enter)로도 판정 /
//       lv1·보조 모드 누르는 곳 64px 이상, 그 외 48px 이상 / 문제 중간 백그라운드 일시정지.
export const runs = [
  { width: 320, height: 568, label: 'w320-lv3', query: 'level=lv3&mode=normal&seed=7', pauseAt: 6 },
  { width: 430, height: 932, label: 'w430-lv1-assist', query: 'level=lv1&mode=assist&seed=11', pauseAt: 8 },
  { width: 320, height: 568, label: 'w320-lv6-challenge', query: 'level=lv6&mode=challenge&seed=5', pauseAt: 10 },
  { width: 430, height: 932, label: 'w430-lv5', query: 'level=lv5&mode=normal&seed=3', pauseAt: 5 },
];

const dbg = (h) => h.page.evaluate(() => (window.__code_breakerDebug ? JSON.parse(window.__code_breakerDebug()) : null));
const center = (r) => [r[0] + r[2] / 2, r[1] + r[3] / 2];
const rand = (a, b) => a + Math.floor(Math.random() * (b - a + 1));

// 한글 음절 → 글자판으로 칠 때 조합 중 모습 (예: 눈 → ㄴ, 누, 눈)
const L = 'ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ';
function stages(ch) {
  const c = ch.codePointAt(0) - 0xac00;
  if (c < 0 || c > 11171) return [ch];
  const l = Math.floor(c / 588), t = c % 28;
  const lv = String.fromCodePoint(0xac00 + c - t);
  return t ? [L[l], lv, ch] : [L[l], lv];
}
const activeIsInput = (h) => h.page.evaluate(() => { const a = document.activeElement; return !!a && (a.tagName === 'INPUT' || a.tagName === 'TEXTAREA'); });

/** 글자판으로 word 를 친다. lastComposing=true 면 마지막 글자는 조합 중인 채로 둔다. */
async function imeType(h, word, lastComposing) {
  const chars = Array.from(word);
  for (let i = 0; i < chars.length; i++) {
    for (const s of stages(chars[i])) {
      await h.cdp.send('Input.imeSetComposition', { text: s, selectionStart: s.length, selectionEnd: s.length });
      await h.sleep(rand(40, 90));
    }
    if (i < chars.length - 1 || !lastComposing) { await h.cdp.send('Input.insertText', { text: chars[i] }); await h.sleep(rand(30, 60)); }
  }
}

export async function play(h) {
  const lv = parseInt(/level=lv(\d)/.exec(h.opts.query)[1], 10);
  const big = lv === 1 || /mode=assist/.test(h.opts.query);
  const noKbd = h.settings.word_choice === 1;
  let seen = -1, mistakes = 0, answered = 0, textAsked = 0, textOk = 0, composedOk = 0, enterUsed = 0, minT = 999, focusedEver = false, inputEver = false;
  const maxMistakes = lv === 1 ? 1 : 2;
  let d = await dbg(h);
  const calcs = d.calcs, types = d.types;
  const end = Date.now() + 300000;
  while (Date.now() < end && (await h.playing())) {
    await h.tick();
    d = await dbg(h);
    if (!d || !d.current) { await h.sleep(150); continue; }
    if (d.input) inputEver = true;
    if (d.focused) focusedEver = true;
    const c = d.current;
    if (c.locked || c.index === seen || d.feedback) { await h.sleep(120); continue; }
    seen = c.index;
    if (d.minTarget) minT = Math.min(minT, d.minTarget);
    await h.sleep(rand(1000, 2500));      // 문제 읽기
    if (!(await h.playing())) break;
    d = await dbg(h);
    if ((await h.phase()) === 'paused') { seen = -1; continue; }
    const wrong = mistakes < maxMistakes && Math.random() < 0.25;
    if (wrong) mistakes++;
    if (c.type === 'choice') {
      const pick = wrong ? (c.answer + rand(1, 3)) % 4 : c.answer;
      await h.tap(...center(d.choices[pick]));
    } else if (c.type === 'number') {
      let ans = String(c.answer);
      if (wrong) ans = String((parseInt(ans, 10) + 1) % 1000);
      for (const ch of ans) { await h.tap(...center(d.keys[ch])); await h.sleep(rand(200, 400)); }
      const pv = (await dbg(h)).padValue;
      h.check(pv === ans, `숫자판 입력 ${pv} = ${ans}`);
      await h.tap(...center(d.keys['확인']));
    } else {
      textAsked++;
      const ans = wrong ? '모르겠어' : c.answer[0];
      await h.tap(...center(d.input));
      await h.sleep(400);
      h.check(await activeIsInput(h), '입력칸을 누르면 글자판이 뜸 (입력 요소 포커스)');
      const useEnter = textAsked === 2;          // 두 번째 글자 문제는 글자판의 완료 키로
      await imeType(h, ans, !useEnter);
      await h.sleep(200);
      const d2 = await dbg(h);
      h.check(d2.text === ans, `한글 조합 입력 "${d2.text}" = "${ans}" (빠짐·중복 없음)`);
      if (!useEnter) h.check(d2.composing === true, '마지막 글자 조합 중');
      if (useEnter) { await h.page.keyboard.press('Enter'); enterUsed++; } else await h.tap(...center(d2.ok));
      await h.sleep(250);
      const d3 = await dbg(h);
      const judgedOnce = d3.feedback && d3.current.index === c.index;
      h.check(!!judgedOnce, `[${useEnter ? '완료 키' : '확인'}] 한 번 판정`);
      if (judgedOnce && d3.feedback.ok === !wrong) { textOk++; if (!useEnter) composedOk++; }
      await h.sleep(700);
      const d4 = await dbg(h);
      h.check(d4.score === d3.score, '400ms 대비 타이머가 두 번 판정하지 않음');
    }
    answered++;
    await h.sleep(200);
  }
  h.check(answered > 0, `답한 문제 ${answered}개`);
  if (noKbd) {
    h.check(!inputEver && !focusedEver && !types.includes('text'), 'lv1·lv2: 글자판 없음 (입력칸 없음·포커스 없음)');
  } else {
    h.check(textAsked > 0 && textOk === textAsked, `글자 문제를 입력칸으로 답함 (${textOk}/${textAsked})`);
    h.check(composedOk >= 1, `조합 중 [확인] 판정 ${composedOk}번`);
  }
  if (lv === 1) h.check(calcs.every((x) => !x || (/^\d+(\+\d+)*$/.test(x) && x.split('+').reduce((a, b) => a + +b, 0) <= 10)), `lv1 계산은 합 10 이하 덧셈 ${JSON.stringify(calcs)}`);
  h.check(minT >= (big ? 64 : 48), `누르는 곳 최소 ${minT.toFixed(1)}px ≥ ${big ? 64 : 48}px`);
  return { mistakes, answered, enterUsed };
}

export function expect(h, result, out) {
  h.check(result.answered === h.settings.question_count, `모든 문제에 답함 (${JSON.stringify(result)})`);
  h.check(result.correct === result.answered - out.mistakes, `일부러 틀린 ${out.mistakes}개만 오답`);
}
