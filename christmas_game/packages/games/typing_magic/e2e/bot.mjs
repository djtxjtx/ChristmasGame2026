// 타자 마법 봇 (legacy tests/ui/bots/typing_magic.js 를 하네스용으로 옮김).
//  * 글자 블록 모드(lv1): 블록을 손가락으로 누른다. 첫 낱말에서 일부러 한 번 틀린다 → 흔들림·실수 1.
//  * 키보드 모드(lv2~): [✨ 마법 시작!] → 입력칸에 휴대폰 한글 글자판(IME)처럼 친다 — CDP Input.imeSetComposition 으로
//    자모를 조합(ㄴ→누→눈)하고 Input.insertText 로 확정. 낱말마다 끝내는 방법을 바꾼다:
//      (a) 마지막 글자까지 확정 → 자동 판정  (b) 마지막 글자 조합 중 [확인] → 바로 판정
//      (c) 마지막 글자 조합 중 완료 키(Enter) → 조합 확정 뒤 판정
//    매번 글자 빠짐·중복이 없는지(입력칸 글자 = 낱말), 한 번만 판정되는지, 판정 뒤 입력칸이 비고 IME 가 글자를 되살리지 않는지 확인.
//  * lv2: 첫 낱말 뒤 [🧩 글자 블록으로 하기] → 나머지는 블록.
export const runs = [
  { width: 430, height: 932, label: 'w430-lv1', query: 'level=lv1&mode=normal&seed=7', pauseAt: 8 },
  { width: 320, height: 568, label: 'w320-lv2-switch', query: 'level=lv2&mode=normal&seed=11', pauseAt: 6 },
  { width: 320, height: 568, label: 'w320-lv4', query: 'level=lv4&mode=normal&seed=5', pauseAt: 10 },
  { width: 430, height: 932, label: 'w430-lv6-challenge', query: 'level=lv6&mode=challenge&seed=3', pauseAt: 12 },
  { width: 320, height: 568, label: 'w320-lv3-assist', query: 'level=lv3&mode=assist&seed=9', pauseAt: 7 },
];

// 게임이 끝나 결과 화면으로 가면 __typingDebug 가 사라진다 → 마지막 상태를 쓴다
let lastDbg = null;
const dbg = async (h) => {
  const d = await h.page.evaluate(() => (window.__typingDebug ? JSON.parse(window.__typingDebug()) : null));
  if (d) lastDbg = d;
  return d || lastDbg;
};
const gone = async (h) => !(await h.page.evaluate(() => !!window.__typingDebug));
const center = (r) => [r[0] + r[2] / 2, r[1] + r[3] / 2];
const rand = (a, b) => a + Math.floor(Math.random() * (b - a + 1));
const L = 'ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ';
function stages(ch) {
  const c = ch.codePointAt(0) - 0xac00;
  if (c < 0 || c > 11171) return [ch];
  const l = Math.floor(c / 588), t = c % 28;
  const lv = String.fromCodePoint(0xac00 + c - t);
  return t ? [L[l], lv, ch] : [L[l], lv];
}
const activeIsInput = (h) => h.page.evaluate(() => { const a = document.activeElement; return !!a && (a.tagName === 'INPUT' || a.tagName === 'TEXTAREA'); });
const compact = (s) => s.replace(/\s/g, '');

/** 글자판으로 친다. 띄어쓰기는 확정 글자로. lastComposing 이면 마지막 글자는 조합 중으로 남긴다. */
async function imeType(h, text, lastComposing, gap) {
  const chars = Array.from(text);
  for (let i = 0; i < chars.length; i++) {
    const ch = chars[i];
    if (ch === ' ') { await h.cdp.send('Input.insertText', { text: ' ' }); await h.sleep(gap); continue; }
    for (const s of stages(ch)) {
      await h.cdp.send('Input.imeSetComposition', { text: s, selectionStart: s.length, selectionEnd: s.length });
      await h.sleep(rand(30, 70));
    }
    if (i < chars.length - 1 || !lastComposing) await h.cdp.send('Input.insertText', { text: ch });
    await h.sleep(gap);
  }
}

async function playBlocks(h, st) {
  let wrongDone = false, lastKey = '', words = 0, picSeen = 0, picWords = 0;
  const end = Date.now() + 200000;
  while (Date.now() < end && (await h.playing())) {
    if (await h.tick()) continue;
    const d = await dbg(h);
    if (d.focused) st.focusedInBlocks = true;
    if (d.idx < 0 || d.idx >= d.K || !d.blocks) { await h.sleep(150); continue; }
    if (compact(d.shownWord) !== compact(d.word || '')) { await h.sleep(120); continue; }   // 다음 낱말로 넘어가는 0.7초
    const key = d.idx + ':' + d.blocks.map((b) => b.t).join('');
    if (key !== lastKey) {
      lastKey = key; words++;
      if (d.picture && d.pic) { picWords++; if (d.picRect && d.picRect[3] > 30) picSeen++; }
      for (const b of d.blocks) if (b.r) st.minBlock = Math.min(st.minBlock, b.r[2], b.r[3]);
    }
    const want = Array.from(compact(d.word))[d.pos];
    const free = d.blocks.filter((b) => !b.used && b.r);
    let tgt = null;
    if (!wrongDone && st.wantWrong && d.pos === 1) { tgt = free.find((b) => b.t !== want); }
    if (!tgt) tgt = free.find((b) => b.t === want);
    if (!tgt) { await h.sleep(120); continue; }
    await h.sleep(rand(300, 700));
    await h.tap(...center(tgt.r));
    if (!wrongDone && tgt.t !== want) {
      wrongDone = true; st.mistakeWords++;
      await h.sleep(80);
      const d2 = await dbg(h);
      h.check(d2.mistakes === 1 && /다시 보고|반짝/.test(d2.fb), `틀린 블록 → 실수 1·안내 (${d2.fb})`);
    }
  }
  st.blockWords = words; st.picSeen = picSeen; st.picWords = picWords;
}

export async function play(h) {
  lastDbg = null;
  const big = /level=lv1|mode=assist/.test(h.opts.query);
  const st = { minBlock: 999, focusedInBlocks: false, mistakeWords: 0, wantWrong: true, wrongWords: 0, ime: { auto: 0, ok: 0, enter: 0 } };
  let d = await dbg(h);
  if (d.mode === 'blocks') {
    h.check(!d.hasInput && !d.input, '글자 블록 모드: 입력칸 없음 (휴대폰 글자판 안 뜸)');
    await playBlocks(h, st);
  } else {
    // [✨ 마법 시작!]
    h.check(d.start && d.start[3] >= (big ? 72 : 64) - 0.5, `[마법 시작] 버튼 ${d.start && d.start[3]}px`);
    if (d.allowBlocks) h.check(d.switch && d.switch[3] >= (big ? 64 : 48) - 0.5, `[글자 블록으로 하기] 버튼 보임 ${d.switch && d.switch[3]}px`);
    await h.sleep(800);
    await h.tap(...center(d.start));
    await h.sleep(500);
    h.check(await activeIsInput(h), '[마법 시작] → 입력칸 포커스 (휴대폰 글자판)');
    const gapMs = { 2: 500, 3: 400, 4: 300, 5: 250, 6: 220 }[h.settings.word_level] || 300;
    let n = 0, lastIdx = -1;
    const end = Date.now() + 240000;
    while (Date.now() < end && (await h.playing())) {
      if (await h.tick()) { await h.sleep(300); if (!(await activeIsInput(h))) { d = await dbg(h); await h.tap(...center(d.input)); await h.sleep(400); } continue; }
      d = await dbg(h);
      if (d.mode === 'blocks') { await playBlocks(h, st); break; }
      if (d.idx < 0 || d.idx >= d.K || d.idx === lastIdx) { await h.sleep(150); continue; }
      lastIdx = d.idx;
      if (d.allowBlocks && d.idx === 1) {             // lv2: 첫 낱말 뒤 글자 블록으로
        await h.tap(...center(d.switch));
        await h.sleep(300);
        const d2 = await dbg(h);
        h.check(d2.mode === 'blocks' && d2.switched && !d2.focused, '[글자 블록으로 하기] → 블록 모드, 입력칸 포커스 없음');
        h.check(!(await activeIsInput(h)), '블록으로 바꾸면 글자판 닫힘');
        st.wantWrong = false;
        await playBlocks(h, st);
        break;
      }
      if (!d.focused || !(await activeIsInput(h))) { await h.tap(...center(d.input)); await h.sleep(400); }
      await h.sleep(rand(600, 1200));                  // 낱말 읽기
      const word = d.word;
      const wrong = n === 1;                            // 두 번째 낱말은 일부러 한 글자 틀림
      let typed = word;
      if (wrong) { const a = Array.from(word); const k = a.findIndex((c) => c !== ' '); a[k] = a[k] === '가' ? '나' : '가'; typed = a.join(''); st.wrongWords++; }
      const how = wrong ? 'ok' : ['auto', 'ok', 'enter'][n % 3];
      const a0 = d.answered, c0 = d.correct;
      await imeType(h, typed, how !== 'auto', gapMs);
      await h.sleep(150);
      if (await gone(h)) { st.ime[how]++; break; }          // 마지막 낱말 → 결과 화면 (결과는 expect 에서 확인)
      let d1 = await dbg(h);
      if (how === 'auto' && !wrong) {
        // 마지막 글자 확정 순간 자동 판정 → 이미 다음 낱말
        h.check(d1.answered === a0 + 1 && d1.correct === c0 + 1, `(a) 확정 → 자동 판정 한 번 "${word}" (answered ${d1.answered})`);
        st.ime.auto++;
      } else {
        h.check(d1.text === typed, `IME 조합 입력 "${d1.text}" = "${typed}" (빠짐·중복 없음)`);
        h.check(d1.composing === true && d1.answered === a0, '마지막 글자 조합 중 → 아직 판정 안 함');
        if (how === 'ok') { await h.tap(...center(d1.ok)); st.ime.ok++; }
        else {
          // 완료 키: 글자판이 조합을 확정하면(Chrome 은 Enter 로 확정) 그대로, 아직 조합 중이면 확정을 보낸다
          await h.page.keyboard.press('Enter'); await h.sleep(200);
          if (!(await gone(h)) && (await dbg(h)).composing) await h.cdp.send('Input.insertText', { text: Array.from(typed).pop() });
          st.ime.enter++;
        }
        await h.sleep(250);
        if (await gone(h)) break;                            // 마지막 낱말 → 결과 화면
        d1 = await dbg(h);
        h.check(d1.answered === a0 + 1 && d1.correct === c0 + (wrong ? 0 : 1), `(${how === 'ok' ? 'b) 조합 중 [확인]' : 'c) 조합 중 완료 키'}) 한 번 판정 "${typed}" (answered ${d1.answered}, correct ${d1.correct})`);
      }
      if (d1.idx < d1.K) {
        await h.sleep(500);
        const d2 = await dbg(h);
        h.check(d2.text === '' && d2.answered === a0 + 1, `판정 뒤 입력칸 비어 있음·IME 가 글자를 되살리지 않음 ("${d2.text}")`);
        if (!(await activeIsInput(h))) { await h.tap(...center(d2.input)); await h.sleep(300); }
      }
      n++;
    }
  }
  d = await dbg(h);
  if (st.blockWords) {
    h.check(!st.focusedInBlocks && !(await activeIsInput(h)), '블록 모드 동안 입력칸 포커스 없음');
    h.check(st.minBlock >= (big ? 64 : 48), `블록 크기 ${st.minBlock.toFixed(1)}px ≥ ${big ? 64 : 48}px`);
    if (d.picture) h.check(st.picSeen === st.picWords, `그림이 있는 낱말마다 그림 보임 (${st.picSeen}/${st.picWords}, 블록 낱말 ${st.blockWords})`);
  }
  if (!d.switched && st.ime.auto + st.ime.ok + st.ime.enter > 0) h.check(st.ime.ok >= 1 || st.ime.enter >= 1 || d.K < 3, `IME 경로 ${JSON.stringify(st.ime)}`);
  return { mistakeWords: st.mistakeWords, wrongWords: st.wrongWords, ime: st.ime, switched: d.switched };
}

export function expect(h, result, out) {
  const K = h.settings.word_count;
  h.check(result.answered === K, `모든 낱말 (${JSON.stringify(result)})`);
  h.check(result.correct === K - out.mistakeWords - out.wrongWords, `일부러 틀린 것만 감점 (블록 ${out.mistakeWords}, 키보드 ${out.wrongWords})`);
  h.check(result.score >= h.settings.star1, `별 1개 이상 (${result.score} ≥ ${h.settings.star1})`);
}
