/* v3.8 휴대폰 한 대로 NFC 태그 등록 UI 검사 (Chromium 휴대폰 에뮬레이션 — 실제 NFC Tools 쓰기·실제 태그 찍기 아님).
 * 태그 '찍기'는 도우미 휴대폰 페이지가 /t/<코드> 로 이동하는 것으로 흉내 낸다. 결과 JSON 한 줄.
 * 사용: node tests/ui/v38_tag_setup.js http://127.0.0.1:8188 [스크린샷폴더] */
const { chromium, request } = require('playwright');
const BASE = process.argv[2], SHOT = process.argv[3] || '', PW = 'teacher123';
(async () => {
  const out = { errors: [], overflow: {} };
  const b = await chromium.launch();
  const overflow = p => p.evaluate(() => {
    const W = document.documentElement.clientWidth;
    const bad = Array.from(document.querySelectorAll('body *')).filter(e => { const r = e.getBoundingClientRect(); return r.width && (r.right > W + 1 || r.left < -1); })
      .filter(e => !e.closest('.su-toast')).map(e => e.tagName + '.' + e.className).slice(0, 5);
    return { sw: document.documentElement.scrollWidth, W, bad };
  });
  const smallTouch = p => p.evaluate(() => Array.from(document.querySelectorAll('button.su-btn, .su-tag-head'))
    .filter(e => { const r = e.getBoundingClientRect(); return r.width && r.height < 47; }).map(e => e.textContent).slice(0, 5));
  try {
    const adm = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    await adm.post('/api/admin/settings', { data: { host_ip_override: '127.0.0.1' } });
    await adm.post('/api/admin/tags/GAME03', { data: { name: '미션 태그 3' } });

    // 관리자 컴퓨터: [📱 휴대폰으로 태그 등록하기] → 큰 QR + 진행률
    const actx = await b.newContext({ viewport: { width: 1280, height: 900 } });
    const a = await actx.newPage();
    a.on('pageerror', e => out.errors.push('admin: ' + e.message));
    await a.request.post(BASE + '/api/admin/login', { data: { password: PW } });
    await a.goto(BASE + '/admin');
    await a.click('nav button:has-text("NFC 태그 관리")');
    await a.waitForSelector('#ts-start', { timeout: 10000 });
    out.startBtn = await a.textContent('#ts-start');
    await a.click('#ts-start');
    await a.waitForSelector('#ts-qr-img', { timeout: 10000 });
    out.qrW = await a.evaluate(() => document.getElementById('ts-qr-img').getBoundingClientRect().width);
    out.adminProg0 = await a.textContent('#ts-progress');
    out.adminTokenBefore = await a.textContent('#ts-token');
    const st = await (await a.request.get(BASE + '/api/admin/tag_setup/status')).json();
    const setupUrl = st.token.url.replace(/^http:\/\/[^/]+/, BASE);

    // 도우미 휴대폰 375px — 클립보드가 막힌 브라우저(Clipboard API 거부 + execCommand 실패)
    const ctx = await b.newContext({ viewport: { width: 375, height: 740 }, isMobile: true, hasTouch: true });
    await ctx.addInitScript(() => {
      try { Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText: () => Promise.reject(new Error('blocked')) } }); } catch (e) { }
      document.execCommand = () => false;
    });
    const p = await ctx.newPage();
    p.on('pageerror', e => out.errors.push('phone: ' + e.message));
    await p.goto(setupUrl);
    out.afterBindUrl = p.url();
    await p.waitForSelector('#su-tags .su-tag', { timeout: 10000 });
    out.prep = await p.textContent('.su-prep');
    out.pics = await p.$$eval('.su-pic', els => els.map(e => e.textContent));
    out.firstOpen = await p.getAttribute('.su-tag.open', 'data-code');
    out.firstCodes = await p.$$eval('.su-tag', els => els.slice(0, 3).map(e => e.getAttribute('data-code')));
    out.headProg = await p.textContent('#su-prog');
    out.urlValue = await p.inputValue('.su-tag.open .su-url');
    out.urlReadonly = await p.getAttribute('.su-tag.open .su-url', 'readonly');
    out.flow = await p.textContent('.su-tag.open .su-flow');
    out.smallTouch = await smallTouch(p);
    for (const w of [320, 375, 430]) {
      await p.setViewportSize({ width: w, height: 740 });
      out.overflow['list' + w] = await overflow(p);
    }
    await p.setViewportSize({ width: 375, height: 740 });
    if (SHOT) await p.screenshot({ path: SHOT + '/v38_setup_list_375.png', fullPage: true });
    // 다른 휴대폰은 같은 QR 거절
    const ctx2 = await b.newContext({ viewport: { width: 375, height: 700 }, isMobile: true });
    const p2 = await ctx2.newPage();
    await p2.goto(setupUrl);
    out.otherPhone = await p2.textContent('h1');
    await p2.goto(BASE + '/setup');
    await p2.waitForSelector('#su-none', { timeout: 10000 });
    out.noneText = await p2.textContent('#su-none');
    await ctx2.close();

    // [URL 복사] 실패 → "주소를 길게 눌러 복사하세요"
    await p.click('.su-tag.open .su-copy');
    await p.waitForSelector('.su-tag.open .su-fallback:not([hidden])', { timeout: 5000 });
    out.fallback = await p.textContent('.su-tag.open .su-fallback');
    // 연속 모드 켜기
    await p.click('#su-cont');
    out.contOn = await p.getAttribute('#su-cont', 'aria-pressed');
    const first = out.firstOpen;
    // [기록했어요, 확인하기] → 대기 화면
    await p.click('.su-tag.open .su-go');
    await p.waitForSelector('#su-wait', { timeout: 5000 });
    out.waitTitle = await p.textContent('#su-wait h1');
    await p.setViewportSize({ width: 320, height: 640 });
    out.overflow.wait320 = await overflow(p);
    // 태그 찍기(= /t/<코드> 접속) → 확인 화면
    await p.goto(BASE + '/t/' + first);
    await p.waitForSelector('#su-scan .su-ok', { timeout: 10000 });
    out.scanUrl = p.url();
    out.scanTitle = await p.textContent('#su-scan h1');
    out.locButtons = await p.$$eval('.su-locbtn', els => els.map(e => e.textContent));
    out.overflow.scan320 = await overflow(p);
    out.smallTouchScan = await smallTouch(p);
    if (SHOT) await p.screenshot({ path: SHOT + '/v38_setup_scan_320.png', fullPage: true });
    await p.setViewportSize({ width: 375, height: 740 });
    await p.click('.su-locbtn:has-text("2층 라운지")');
    out.locValue = await p.inputValue('#su-loc');
    await p.click('#su-save');
    // 연속 모드: 다음 미확인 카드 자동으로 열림 + (복사가 막혔으니) [URL 복사] 강조
    await p.waitForSelector('#su-tags', { timeout: 5000 });
    await p.waitForFunction(f => { const o = document.querySelector('.su-tag.open'); return o && o.getAttribute('data-code') !== f; }, first, { timeout: 5000 });
    out.nextOpen = await p.getAttribute('.su-tag.open', 'data-code');
    await p.waitForSelector('.su-tag.open .su-copy.su-pulse', { timeout: 5000 });
    out.pulse = true;
    out.nextFallbackHidden = await p.$eval('.su-tag.open .su-fallback', e => e.hidden);
    out.firstChip = await p.textContent('.su-tag[data-code="' + first + '"] .su-chip');
    out.firstLoc = await p.textContent('.su-tag[data-code="' + first + '"] .su-tag-link');
    out.urlAfterSave = p.url();

    // 다른 태그를 찍음 → "지금 찍은 태그는 GAME03 입니다. 이 태그로 확인할까요?"
    const expected = out.nextOpen;
    await p.click('.su-tag.open .su-go');
    await p.waitForSelector('#su-wait', { timeout: 5000 });
    await p.goto(BASE + '/t/GAME03');
    await p.waitForSelector('#su-scan.su-mismatch', { timeout: 10000 });
    out.mismatch = await p.textContent('#su-scan h1');
    out.mismatchSub = await p.textContent('#su-scan p');
    const ver1 = await (await a.request.get(BASE + '/api/admin/tags')).json();
    out.game03BeforeConfirm = ver1.tags.filter(t => t.code === 'GAME03')[0].verified_at;
    out.overflow.mismatch320 = await (async () => { await p.setViewportSize({ width: 320, height: 640 }); const o = await overflow(p); await p.setViewportSize({ width: 375, height: 740 }); return o; })();
    await p.click('#su-confirm-other');
    await p.waitForSelector('#su-scan .su-ok', { timeout: 5000 });
    out.confirmedTitle = await p.textContent('#su-scan h1');
    await p.fill('#su-loc', '3층 복도 끝');
    await p.click('#su-save');
    await p.waitForSelector('#su-tags', { timeout: 5000 });
    out.expectedStillUnverified = await p.textContent('.su-tag[data-code="' + expected + '"] .su-chip');

    // [재기록 필요만 보기]
    await p.click('#su-filter');
    out.filterCodes = await p.$$eval('.su-tag', els => els.map(e => e.getAttribute('data-code')));
    out.filterChips = await p.$$eval('.su-tag .su-chip', els => els.map(e => e.textContent));
    for (const w of [320, 430]) {
      await p.setViewportSize({ width: w, height: 740 });
      out.overflow['filter' + w] = await overflow(p);
    }
    await p.click('#su-filter');

    // 관리자: 진행률(3초 주기) · 기록 확인됨(시각) 열 · 대시보드 재기록 경고
    await a.waitForFunction(() => /중 2개 확인됨/.test(document.getElementById('ts-progress').textContent), null, { timeout: 10000 });
    out.adminProg = await a.textContent('#ts-progress');
    out.adminTokenAfter = await a.textContent('#ts-token');
    out.adminRewrite = await a.textContent('#ts-rewrite');
    out.adminHeaders = await a.$$eval('table thead th', els => els.map(e => e.textContent));
    await a.click('nav button:has-text("NFC 태그 관리")');
    await a.waitForSelector('.ts-verified', { timeout: 10000 });
    out.adminVerifiedCells = await a.$$eval('.ts-verified', els => els.map(e => e.textContent));
    out.adminHeaders = await a.$$eval('table thead th', els => els.map(e => e.textContent));
    const dash = await (await a.request.get(BASE + '/api/admin/dashboard')).json();
    out.dashRewrite = dash.tag_setup && dash.tag_setup.rewrite;
    await a.click('nav button:has-text("대시보드")').catch(() => { });
    await a.waitForSelector('#dash-tag-rewrite', { timeout: 10000 });
    out.dashWarn = await a.textContent('#dash-tag-rewrite');
    // 순서표 인쇄
    const pr = await actx.newPage();
    await pr.goto(BASE + '/admin/print/tag_order');
    out.printTitle = await pr.textContent('h1');
    out.printRows = await pr.$$eval('tbody tr', els => els.length);
    out.stickers = await pr.$$eval('.sk', els => els.length);
    if (SHOT) await pr.screenshot({ path: SHOT + '/v38_order_sheet.png', fullPage: true });

    // [새로 만들기] → 도우미 휴대폰은 만료 안내, 태그를 찍으면 학생 폰처럼(로그인 화면)
    await a.click('nav button:has-text("NFC 태그 관리")');
    await a.waitForSelector('#ts-renew', { timeout: 10000 });
    await a.click('#ts-renew');
    await p.goto(BASE + '/setup');
    await p.waitForSelector('#su-none', { timeout: 10000 });
    out.expiredNotice = await p.textContent('#su-none .su-notice');
    await p.goto(BASE + '/t/GAME01');
    out.afterExpireScan = p.url();
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  }
  await b.close();
  console.log(JSON.stringify(out));
})();
