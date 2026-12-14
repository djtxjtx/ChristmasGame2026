/* 타자 마법 봇 (그 단계의 보통 아이처럼)
 * - 글자 블록 모드(lv1): 한 번 누르는 데 1.0~1.8초. 첫 낱말에서 일부러 한 번 틀린다.
 * - 키보드 모드(lv2~): [마법 시작] → 낱말 읽기 1.2~2초 → 입력칸에 한 글자(음절)씩 입력(간격: lv2 1.5초 … lv6 0.65초).
 *   두 번째 낱말은 일부러 한 글자 틀린다.
 *   ※ 봇은 완성된 음절을 그대로 넣는다(insertText). 실제 휴대폰 한글 키보드(IME 조합)는 확인하지 못한다.
 * - TYPING_BLOCKS=1 이고 '글자 블록으로 하기' 버튼이 있으면(lv2): 첫 낱말을 키보드로 쓴 뒤 버튼을 눌러 나머지는 글자 블록으로.
 * checks(블록): blocks_mode, word_picture_shown(그림 설정), no_text_input_focused, shake_on_wrong, blocks_64px(큰 터치)/blocks_48px
 * checks(키보드): keyboard_mode, switch_button(버튼이 있는 설정: 보이고 48px 이상), switched_to_blocks·blocks_score_scale(바꿨을 때)
 */
const sleep = (page, ms) => page.waitForTimeout(ms);
const rnd = (a, b) => a + Math.random() * (b - a);

async function done(page) { return !!(await page.$('#screen-result:not([hidden]), #screen-message:not([hidden])')); }
const dbg = page => page.evaluate(() => typeof window.__typingDebug === 'function' ? window.__typingDebug() : null);

async function tapEl(page, el) {
  const b = await el.boundingBox();
  if (!b) return false;
  await page.touchscreen.tap(b.x + b.width / 2, b.y + b.height / 2);
  return true;
}

async function playBlocks(page, checks, opt) {
  const big = (await dbg(page)).big;
  const tk = big ? 'blocks_64px' : 'blocks_48px', minT = big ? 64 : 48;
  checks.no_text_input_focused = true; checks.shake_on_wrong = false; checks[tk] = true;
  await page.waitForSelector('.g-typing-magic .tm-block', { timeout: 10000 });
  checks.blocks_mode = await page.evaluate(() => {
    const r = document.querySelector('.g-typing-magic');
    const inp = r && r.querySelector('input');
    const inputGone = !inp || inp.disabled || inp.offsetParent === null;
    return !!(r && r.classList.contains('blocks') && inputGone && window.__typingDebug && window.__typingDebug().mode === 'blocks');
  });
  const d0 = await dbg(page);
  if (d0.picture) checks.word_picture_shown = false;
  let wrongDone = false, picSeen = 0, words = 0, lastIdx = -1;
  const end = Date.now() + 200000;
  while (Date.now() < end && !(await done(page))) {
    const st = await page.evaluate(() => {
      const r = document.querySelector('.g-typing-magic');
      if (!r) return null;
      const ae = document.activeElement;
      const focused = !!(ae && (ae.tagName === 'INPUT' || ae.tagName === 'TEXTAREA' || ae.isContentEditable));
      const word = (r.querySelector('.tm-word').textContent || '').replace(/\s/g, '');
      const pic = r.querySelector('.tm-pic');
      const pr = pic && !pic.hidden ? pic.getBoundingClientRect() : null;
      const filled = r.querySelectorAll('.tm-slot.on').length;
      const blocks = Array.from(r.querySelectorAll('.tm-block')).map((b, i) => {
        const bb = b.getBoundingClientRect();
        return { i, t: b.textContent, dis: b.disabled, w: bb.width, h: bb.height };
      });
      const d = window.__typingDebug ? window.__typingDebug() : {};
      const synced = !!d.word && d.word.replace(/\s/g, '') === word;   // 다음 낱말로 넘어가는 0.7초 동안은 화면이 이전 낱말
      return { focused, word: Array.from(word), filled, blocks, idx: d.idx, synced, picOk: !!(pr && pr.height > 30 && pic.textContent && pic.textContent === d.pic) };
    });
    if (!st) break;
    if (st.synced && st.idx !== lastIdx) { lastIdx = st.idx; words++; if (st.picOk) picSeen++; }
    if (st.focused) checks.no_text_input_focused = false;
    st.blocks.forEach(b => { if (b.w < minT || b.h < minT) checks[tk] = false; });
    if (st.filled >= st.word.length) { await sleep(page, 300); continue; }
    const want = st.word[st.filled];
    let target;
    if (!wrongDone && opt.wrong && st.filled === 1) target = st.blocks.find(b => !b.dis && b.t !== want);   // 일부러 한 번 틀림
    if (!target) target = st.blocks.find(b => !b.dis && b.t === want);
    if (!target) { await sleep(page, 200); continue; }
    await sleep(page, rnd(1000, 1800));
    const els = await page.$$('.g-typing-magic .tm-block');
    const el = els[target.i];
    if (!el) continue;
    await tapEl(page, el);
    if (!wrongDone && target.t !== want) {
      wrongDone = true;
      await sleep(page, 60);
      checks.shake_on_wrong = await el.evaluate(b => b.classList.contains('shake') && getComputedStyle(b).animationName !== 'none' &&
        typeof window.__typingDebug === 'function' && window.__typingDebug().mistakes === 1);
    }
  }
  if (!opt.wrong) delete checks.shake_on_wrong;
  if (d0.picture) checks.word_picture_shown = words > 0 && picSeen === words;
}

async function playKeyboard(page, info, checks) {
  const perChar = { lv2: 1500, lv3: 1100, lv4: 850, lv5: 750, lv6: 650 }[info.difficulty] || 900;
  const wantSwitch = process.env.TYPING_BLOCKS === '1';
  checks.keyboard_mode = false;
  await page.waitForSelector('.g-typing-magic .tm-start .tm-go:not([disabled])', { timeout: 10000 });
  const d0 = await dbg(page);
  if (d0.allowBlocks) {
    const sw = await page.evaluate(() => Array.from(document.querySelectorAll('.g-typing-magic .tm-switch')).map(b => {
      const r = b.getBoundingClientRect(); return { w: r.width, h: r.height, vis: !b.hidden && r.height > 0, txt: b.textContent };
    }));
    checks.switch_button = sw.length > 0 && sw.some(b => b.vis) && sw.filter(b => b.vis).every(b => b.w >= 48 && b.h >= 48 && /글자 블록으로 하기/.test(b.txt));
  }
  await sleep(page, 1500);
  await tapEl(page, await page.$('.g-typing-magic .tm-start .tm-go'));
  checks.keyboard_mode = await page.evaluate(() => !!document.querySelector('.g-typing-magic input.tm-input'));
  if (d0.allowBlocks) {
    const ok = await page.evaluate(() => { const b = document.querySelector('.g-typing-magic > .tm-switch'); if (!b) return false; const r = b.getBoundingClientRect(); return !b.hidden && r.width >= 48 && r.height >= 48; });
    checks.switch_button = checks.switch_button && ok;
  }
  let n = 0;
  const end = Date.now() + 220000;
  while (Date.now() < end && !(await done(page))) {
    const word = (await dbg(page) || {}).word;
    if (!word) { await sleep(page, 300); continue; }
    if (wantSwitch && d0.allowBlocks && n === 1) {
      // 키보드가 어려운 아이: 글자 블록으로 바꾼다
      const before = await dbg(page);
      await sleep(page, rnd(800, 1400));
      await tapEl(page, await page.$('.g-typing-magic > .tm-switch'));
      await sleep(page, 200);
      const after = await dbg(page);
      checks.switched_to_blocks = after.mode === 'blocks' && after.switched && after.word === before.word;
      // 블록 한 낱말 점수가 키보드와 같은 크기(낱말 하나 최대 1000/K, 최소 0.4×100/150×1000/K)인지 확인하며 계속
      const s0 = after.score;
      const watch = (async () => {
        for (let k = 0; k < 400; k++) {
          const d = await dbg(page);
          if (!d || d.answered > before.answered) {
            if (d) { const inc = d.score - s0, per = 1000 / d.K; checks.blocks_score_scale = inc <= per + 1 && inc >= per * 0.4 * 100 / 150 - 1; }
            return;
          }
          await sleep(page, 150);
        }
      })();
      await playBlocks(page, checks, { wrong: false });
      await watch;
      return;
    }
    await sleep(page, rnd(1200, 2000));                       // 낱말을 읽는 시간
    let txt = word;
    if (n === 1) { const a = Array.from(word); a[a.length - 1] = a[a.length - 1] === '눈' ? '꽃' : '눈'; txt = a.join(''); }  // 한 글자 틀림
    await page.focus('.g-typing-magic input.tm-input');
    await page.keyboard.type(txt, { delay: perChar * rnd(0.85, 1.15) });
    await sleep(page, 200);
    const still = await page.evaluate(w => {
      if (typeof window.__typingDebug !== 'function') return false;
      const d = window.__typingDebug(), inp = document.querySelector('.g-typing-magic input.tm-input');
      return d.word === w && !!inp && inp.value !== '';
    }, word);
    if (still) { const ok = await page.$('.g-typing-magic .tm-ok'); if (ok) await tapEl(page, ok); }
    n++;
    await sleep(page, 300);
  }
  if (wantSwitch && d0.allowBlocks) checks.switched_to_blocks = false;
}

module.exports.play = async function (page, info) {
  await page.waitForFunction(() => window.__typingDebug && window.__typingDebug().word !== undefined, null, { timeout: 10000 }).catch(() => {});
  const mode = await page.evaluate(() => window.__typingDebug ? window.__typingDebug().mode : 'none');
  const checks = {};
  if (mode === 'blocks') await playBlocks(page, checks, { wrong: true });
  else await playKeyboard(page, info, checks);
  return { checks };
};
