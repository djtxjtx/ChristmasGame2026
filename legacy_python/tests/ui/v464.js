/* v4.6.4 NFC 등록 담당 휴대폰 화면(/staff) UI 검사 — Chromium 에뮬레이션(320/375/430px, 글자 130%).
 * 실제 NFC 태그·실제 Android Chrome·iPhone Safari·소리·진동은 미검증(태그 찍기는 같은 주소로 이동해 흉내).
 * 사용: node tests/ui/v464.js http://127.0.0.1:8300 → 결과 JSON 한 줄 */
const { chromium, request } = require('playwright');
const BASE = process.argv[2], PW = 'teacher123';
const sleep = ms => new Promise(r => setTimeout(r, ms));
const BANNED = ['스와이프', '길게 누르', '두 번 누르', '세션', 'API', '동기화', '키보드'];
/* 담당 화면 기준: 글자 22px·버튼 72px(아래 큰 버튼 88px·이름 카드 88px·숫자판 80px)·버튼 글자 26px·대비 7:1·가로 넘침 없음 */
function staffAudit(banned) {
  const vis = e => { const r = e.getBoundingClientRect(); const s = getComputedStyle(e); return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none'; };
  const parse = c => { const m = c.match(/rgba?\(([^)]+)\)/); if (!m) return [255, 255, 255, 1]; const p = m[1].split(',').map(Number); return [p[0], p[1], p[2], p.length > 3 ? p[3] : 1]; };
  const lum = c => { const f = v => { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }; return 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2]); };
  const bgOf = e => { for (let x = e; x; x = x.parentElement) { const c = parse(getComputedStyle(x).backgroundColor); if (c[3] > 0.5) return c; } return [255, 255, 255, 1]; };
  const root = parseFloat(getComputedStyle(document.documentElement).fontSize) / 16;   // 글자 크기 설정 배율
  const out = { small: [], lowContrast: [], shortBtn: [], btnText: [], banned: [], overflow: document.documentElement.scrollWidth > innerWidth + 1, minRatio: 99, clipped: [] };
  const scope = [...document.querySelectorAll('.top, #net:not([hidden]), #app, #bottom:not([hidden]), #layer:not([hidden])')];
  scope.forEach(r => r.querySelectorAll('*').forEach(e => {
    if (!vis(e)) return;
    const own = [...e.childNodes].some(n => n.nodeType === 3 && n.textContent.trim());
    const s = getComputedStyle(e);
    if (own) {
      if (parseFloat(s.fontSize) < 21.5 * Math.min(root, 1)) out.small.push(e.textContent.trim().slice(0, 20) + ':' + s.fontSize);
      const fg = parse(s.color), bg = bgOf(e);
      const L1 = lum(fg), L2 = lum(bg), ratio = (Math.max(L1, L2) + 0.05) / (Math.min(L1, L2) + 0.05);
      out.minRatio = Math.min(out.minRatio, ratio);
      if (ratio < 7) out.lowContrast.push(e.textContent.trim().slice(0, 20) + ':' + ratio.toFixed(2));
      if (e.scrollWidth > e.clientWidth + 1 && s.overflowX !== 'visible' && e.tagName !== 'INPUT') out.clipped.push(e.textContent.trim().slice(0, 20));
    }
    if (e.tagName === 'BUTTON') {
      const rc = e.getBoundingClientRect();
      const need = e.closest('#bottom') ? 87.5 : e.classList.contains('name-card') ? 87.5 : e.closest('.pad') ? 79.5 : 71.5;
      if (rc.height < need || rc.width < 71.5) out.shortBtn.push(e.textContent.trim().slice(0, 20) + ':' + Math.round(rc.height));
      if (e.classList.contains('btn') || e.classList.contains('chip') || e.classList.contains('back')) {
        if (parseFloat(s.fontSize) < 25.5 || parseInt(s.fontWeight, 10) < 700) out.btnText.push(e.textContent.trim().slice(0, 20) + ':' + s.fontSize);
      }
      if (rc.right > innerWidth + 1 || rc.left < -1) out.clipped.push('btn-out:' + e.textContent.trim().slice(0, 20));
    }
  }));
  document.querySelectorAll('.name-card .n').forEach(n => { if (vis(n) && parseFloat(getComputedStyle(n).fontSize) < 27.5) out.small.push('name:' + n.textContent); });
  const text = scope.map(x => x.innerText).join('\n');
  banned.forEach(w => { if (text.includes(w)) out.banned.push(w); });
  return out;
}

(async () => {
  const out = { errors: [], checks: {}, audits: {} };
  const C = out.checks;
  const b = await chromium.launch();
  try {
    const adm = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    const list = (await (await adm.get('/api/admin/staff')).json()).staff;
    const nfcRow = list.filter(r => r.nfc)[0];
    C.seedRole = nfcRow && nfcRow.role;
    C.reg = (await (await adm.post('/api/admin/staff/' + nfcRow.id, { data: { name: '최태그', pin: '8642' } })).json()).ok;

    const ctx = await b.newContext({ viewport: { width: 375, height: 740 }, hasTouch: true, isMobile: true, locale: 'ko-KR' });
    const p = await ctx.newPage();
    p.on('pageerror', e => out.errors.push('nfc: ' + e.message));
    await p.goto(BASE + '/staff?n=' + nfcRow.no);
    await p.waitForSelector('#login-pad');
    await p.waitForFunction(() => /선생님, 비밀번호/.test(document.getElementById('login-title').textContent));
    for (const d of '8642') await p.locator('#login-pad button', { hasText: new RegExp('^' + d + '$') }).click();
    const later = p.locator('text=다음에 할게요');
    try { await later.waitFor({ timeout: 4000 }); await later.click(); } catch (e) { /* 안내 없음 */ }
    await p.waitForSelector('#nfc-progress', { timeout: 8000 });
    C.progress = await p.textContent('#nfc-progress');
    C.states = await p.$$eval('#nfc-list .nfc-card', xs => xs.map(x => x.getAttribute('data-state')));
    C.next = await p.textContent('#btn-now');
    const audit = async name => {
      for (const w of [320, 375, 430]) {
        await p.setViewportSize({ width: w, height: 760 });
        await sleep(150);
        out.audits[name + w] = await p.evaluate(staffAudit, BANNED);
      }
      await p.setViewportSize({ width: 375, height: 740 });
      await p.evaluate(() => { document.documentElement.style.fontSize = '130%'; });
      await sleep(150);
      out.audits[name + '_font130'] = await p.evaluate(staffAudit, BANNED);
      await p.setViewportSize({ width: 320, height: 760 });
      await sleep(150);
      out.audits[name + '_font130_320'] = await p.evaluate(staffAudit, BANNED);
      await p.evaluate(() => { document.documentElement.style.fontSize = ''; });
      await p.setViewportSize({ width: 375, height: 740 });
    };
    await audit('list');

    // 1. 다음 태그 → 주소 복사
    await p.click('#btn-now');
    await p.waitForSelector('#nfc-url');
    C.title = await p.textContent('#nfc-tag-title');
    const url = await p.textContent('#nfc-url');
    C.urlHasT = /\/t\//.test(url);
    await p.click('#nfc-copy');
    await p.waitForFunction(() => document.getElementById('nfc-copy-msg').textContent.length > 0);
    C.copied = await p.evaluate(() => window.__nfcCopied || '');
    C.copyMsg = await p.textContent('#nfc-copy-msg');
    C.pics = await p.$$eval('#nfc-pics .cap', xs => xs.length);
    await audit('copy');
    // 2. 다 썼어요 → 찍기 안내
    await p.click('#btn-now');
    await p.waitForSelector('#nfc-scan-now');
    C.scanText = await p.textContent('#nfc-scan-now');
    await audit('scan');
    // 3. 태그 찍기 흉내: 같은 주소로 이동 → /staff?scan= → 확인 완료 + 장소
    const path = url.replace(/^https?:\/\/[^/]+/, '');
    await p.goto(BASE + path);
    await p.waitForSelector('#nfc-ok', { timeout: 8000 });
    C.ok = await p.textContent('#nfc-ok');
    C.afterUrl = await p.evaluate(() => location.pathname + location.search);
    C.places = await p.$$eval('#nfc-places .chip', xs => xs.length);
    await audit('place');
    if (C.places) {
      await p.click('#nfc-places .chip >> nth=0');
      await p.waitForFunction(() => document.getElementById('nfc-loc-now').textContent.length > 0);
      C.locNow = await p.textContent('#nfc-loc-now');
    }
    const t1 = C.title;
    await p.click('#btn-now');   // 완료 · 다음 태그 → 바로 다음 태그 주소 화면
    await p.waitForFunction(t => document.getElementById('nfc-url') && document.getElementById('nfc-tag-title').textContent !== t, t1, { timeout: 8000 });
    C.nextTitle = await p.textContent('#nfc-tag-title');
    C.progress2 = (await (await adm.get('/api/admin/dashboard')).json()).nfc_tags;

    // 4. 틀린 태그 찍기: 다음 태그를 기다리는 중에 다른 태그
    const expUrl = await p.textContent('#nfc-url');
    await p.click('#btn-now');
    await p.waitForSelector('#nfc-scan-now');
    const tags = (await (await adm.get('/api/admin/tags')).json()).tags;
    const other = tags.filter(t => t.active && expUrl.indexOf('/t/' + t.code) < 0 && /^GAME/.test(t.code))[0];
    await p.goto(BASE + new URL(other.url).pathname + new URL(other.url).search);
    await p.waitForSelector('#nfc-wrong', { timeout: 8000 });
    C.wrong = await p.textContent('#nfc-wrong');
    await audit('wrong');

    // 5. 문제 태그: 고장 표시 → 문제 카드 → 동작 버튼 → 잠시 끄기 확인 창
    await p.click('#btn-now');   // 다시 하기
    await p.goto(BASE + '/staff');
    await p.waitForSelector('#nfc-progress', { timeout: 8000 });
    await p.click('#nfc-list .nfc-card[data-state="done"] >> nth=0');
    await p.waitForSelector('#nfc-act-broken');
    await p.click('#nfc-act-broken');
    await p.click('#nfc-broken-ok');
    await p.waitForSelector('#nfc-problems', { timeout: 8000 });
    C.problems = await p.textContent('#nfc-problems');
    C.brokenCard = await p.$$eval('#nfc-list .nfc-card', xs => xs.map(x => x.getAttribute('data-state')).indexOf('broken'));
    // 6. 행사 중 화면 → 문제 태그 → 동작 버튼 → 잠시 끄기 확인 창
    await p.click('#btn-other');
    await p.click('#nfc-mode');
    await p.waitForFunction(() => /문제 태그:/.test(document.getElementById('bottom').innerText), null, { timeout: 8000 });
    C.eventTop = await p.textContent('#nfc-problems');
    C.bottomProblem = await p.textContent('#btn-now');
    await audit('event');
    await p.click('#btn-now');
    await p.waitForSelector('#nfc-act-scan');
    C.actions = await p.$$eval('#app button', xs => xs.map(x => x.textContent.trim()));
    await audit('actions');
    await p.click('#nfc-act-off');
    await p.waitForSelector('#nfc-off-ok');
    C.offQ = await p.textContent('#nfc-off-q');
    out.audits.offSheet = await p.evaluate(staffAudit, BANNED);
    await p.click('#nfc-off-ok');
    await p.waitForSelector('#nfc-act-off:has-text("다시 켜기")', { timeout: 8000 });
    C.offDone = true;
    await ctx.close();
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  } finally {
    await b.close();
  }
  console.log(JSON.stringify(out));
})();
