// 한글 IME 조합 입력 검사 (Chromium + CDP Input.imeSetComposition / Input.insertText). 결과 JSON 한 줄.
// 실제 휴대폰 키보드(삼성 키보드·Gboard·iOS)는 미검증 — 데스크톱 Chromium 의 IME 에뮬레이션이다.
// 사용: node ime.js <BASE>
'use strict';
const L = require('./lib');
const BASE = process.argv[2];

// 한 글자씩 자모 조합 단계를 흉내 낸다: ㄱ → 기 → 김 (확정) …
const STEPS = [
  ['ㄱ', '기', '김'],
  ['ㅅ', '사', '산'],
  ['ㅌ', '타'],
];

(async () => {
  const out = { errors: [], checks: {} };
  const b = await L.playwright.chromium.launch();
  try {
    const ctx = await L.newPhone(b, 360);
    const p = await ctx.newPage();
    p.on('pageerror', e => out.errors.push(e.message));
    await L.go(p, BASE, '/join');
    await L.waitFor(p, '가입하고 시작하기');
    await L.focusInput(p, 0);
    const cdp = await ctx.newCDPSession(p);
    const value = () => p.evaluate(sel => { const e = document.querySelector('flt-text-editing-host input, flt-text-editing-host textarea') || document.activeElement; return e ? e.value : null; }, L.INPUTS);
    const mid = [];
    for (const syl of STEPS) {
      for (const t of syl) {
        await cdp.send('Input.imeSetComposition', { text: t, selectionStart: t.length, selectionEnd: t.length });
        await p.waitForTimeout(60);
      }
      mid.push(await value());
      await cdp.send('Input.insertText', { text: syl[syl.length - 1] });   // 조합 확정
      await p.waitForTimeout(80);
    }
    out.checks.midComposition = mid;
    out.checks.afterCommit = await value();
    // 확정 뒤 다른 입력칸으로 이동했다 돌아와도 값 유지
    await L.focusInput(p, 1);
    await p.keyboard.type('4826');
    out.checks.nameAfterBlur = await p.evaluate(() => {
      const ins = [...document.querySelectorAll('[id^="flt-semantic-node-"] input')];
      return ins.length ? ins[0].value : null;
    });
    // 조합 중 띄어쓰기 제거 규칙이 조합을 깨지 않는지: 공백 포함 붙여넣기 → 공백 제거
    await L.clearInput(p, 0);
    await L.focusInput(p, 0);
    await cdp.send('Input.insertText', { text: '김 산 타' });
    await p.waitForTimeout(200);
    await L.focusInput(p, 1);
    out.checks.spacesStripped = await p.evaluate(() => {
      const ins = [...document.querySelectorAll('[id^="flt-semantic-node-"] input')];
      return ins.length ? ins[0].value : null;
    });
    await p.screenshot({ path: process.argv[3] || '/dev/null' }).catch(() => { });
    out.ok = out.checks.afterCommit === '김산타' && out.checks.spacesStripped === '김산타';
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  }
  await b.close();
  console.log(JSON.stringify(out));
})();
