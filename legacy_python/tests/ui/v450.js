/* v4.5.0 리허설 띠·산타 출동 UI 검사 (Chromium 에뮬레이션: 학생 320/375/430px, 현황판 1920×1080, 쉬운 관리 모드 아주 크게 —
 * 실제 휴대폰·교실 TV·소리·진동은 미검증). 사용: node tests/ui/v450.js http://127.0.0.1:8240 [스크린샷폴더] → 결과 JSON 한 줄 */
const { chromium, request } = require('playwright');
const BASE = process.argv[2], SHOT = process.argv[3] || '', PW = 'teacher123';
const sleep = ms => new Promise(r => setTimeout(r, ms));
const BANNED = ['슬롯', '아카이브', '토큰', '멱등', 'CSV', '시드', '마이그레이션', 'API', '세션', '동기화'];

function easyAudit(banned) {   // v440 쉬운 모드 검사와 같은 기준(글자 20px·버튼 64px·대비 7:1·넘침 없음)
  const vis = e => { const r = e.getBoundingClientRect(); const s = getComputedStyle(e); return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none'; };
  const parse = c => { const m = c.match(/rgba?\(([^)]+)\)/); if (!m) return [255, 255, 255, 1]; const p = m[1].split(',').map(Number); return [p[0], p[1], p[2], p.length > 3 ? p[3] : 1]; };
  const lum = c => { const f = v => { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }; return 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2]); };
  const bgOf = e => { for (let x = e; x; x = x.parentElement) { const c = parse(getComputedStyle(x).backgroundColor); if (c[3] > 0.5) return c; } return [255, 255, 255, 1]; };
  const out = { small: [], lowContrast: [], shortBtn: [], banned: [], overflow: document.documentElement.scrollWidth > innerWidth + 1, minRatio: 99, clipped: [] };
  const scope = [...document.querySelectorAll('#bar, #msg:not([hidden]), #screen, #dlg:not([hidden])')];
  scope.forEach(root => root.querySelectorAll('*').forEach(e => {
    if (!vis(e)) return;
    const own = [...e.childNodes].some(n => n.nodeType === 3 && n.textContent.trim());
    if (own) {
      const s = getComputedStyle(e);
      if (parseFloat(s.fontSize) < 19.5) out.small.push(e.textContent.trim().slice(0, 20) + ':' + s.fontSize);
      const fg = parse(s.color), bg = bgOf(e);
      const L1 = lum(fg), L2 = lum(bg), ratio = (Math.max(L1, L2) + 0.05) / (Math.min(L1, L2) + 0.05);
      out.minRatio = Math.min(out.minRatio, ratio);
      if (ratio < 7) out.lowContrast.push(e.textContent.trim().slice(0, 20) + ':' + ratio.toFixed(2));
      if (e.scrollWidth > e.clientWidth + 1 && s.overflowX !== 'visible') out.clipped.push(e.textContent.trim().slice(0, 20));
    }
    if (e.tagName === 'BUTTON') {
      const r = e.getBoundingClientRect();
      if (r.height < 63.5 || r.width < 63.5) out.shortBtn.push(e.textContent.trim().slice(0, 20) + ':' + Math.round(r.height));
    }
  }));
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
    await adm.post('/api/admin/staff/settings', { data: { point_name: '코인' } });   // v4.6.0 포인트 이름(기본 '포인트') — 이 검사는 예전 이름 '코인'으로 본다
    const sr = await request.newContext({ baseURL: BASE });
    await sr.post('/api/signup', { data: { name: '김하늘', grade: '초3', pin: '1111' } });
    const stCookies = (await sr.storageState()).cookies;

    // ---------------- 1. 쉬운 관리 모드 [🎅 산타 출동!] (아주 크게)
    const ectx = await b.newContext({ viewport: { width: 1366, height: 768 } });
    const ep = await ectx.newPage();
    ep.on('pageerror', e => out.errors.push('easy: ' + e.message));
    await ep.goto(BASE + '/admin');
    await ep.fill('#pw', PW);
    await ep.click('#go');
    await ep.waitForURL(/\/admin\/easy/);
    await ep.waitForSelector('#santa-btn');
    await ep.evaluate(() => { try { localStorage.setItem('easy_toured', '1'); } catch (e) { } XEasy.home(); });
    await ep.click('.fs-btn[data-size="2"]');
    C.easyBtn = await ep.textContent('#santa-btn');
    out.audits.easyHome = await ep.evaluate(easyAudit, BANNED);
    await ep.click('#santa-btn');
    await ep.waitForSelector('#sm-10');
    C.easyStep1 = await ep.textContent('#steps');
    C.easyDefaultMin = await ep.getAttribute('#sm-10', 'aria-pressed');
    out.audits.easyStep1 = await ep.evaluate(easyAudit, BANNED);
    await ep.click('#sm-10');
    await ep.waitForSelector('#sx-2');
    C.easyMults = await ep.$$eval('#screen .choice .eb', xs => xs.map(x => x.textContent));
    await ep.click('#sx-2');
    await ep.waitForSelector('#santa-go');
    C.easySentence = await ep.textContent('#screen .big-say');
    out.audits.easyConfirm = await ep.evaluate(easyAudit, BANNED);
    if (SHOT) await ep.screenshot({ path: SHOT + '/v450_easy_confirm.png' });
    await ep.click('#santa-go');
    await ep.waitForSelector('#santa-left');
    await sleep(1200);
    C.easyLeft = await ep.textContent('#santa-left');
    C.easyRunBtns = [await ep.textContent('#santa-end'), await ep.textContent('#santa-extend')];
    out.audits.easyRunning = await ep.evaluate(easyAudit, BANNED);
    if (SHOT) await ep.screenshot({ path: SHOT + '/v450_easy_running.png' });

    // ---------------- 2. 학생 휴대폰: 전체 화면 알림 → 카운트다운 띠 (320·375·430px)
    C.student = {};
    for (const w of [375, 320, 430]) {
      const ctx = await b.newContext({ viewport: { width: w, height: 740 }, isMobile: true, hasTouch: true });
      await ctx.addCookies(stCookies);
      const p = await ctx.newPage();
      p.on('pageerror', e => out.errors.push('student ' + w + ': ' + e.message));
      await p.goto(BASE + '/map');
      const r = {};
      if (w === 375) {
        await p.waitForSelector('.xt-santa-full', { timeout: 12000 });
        await sleep(400);
        r.full = await p.evaluate(() => { const e = document.querySelector('.xt-santa-full'); const b = e.getBoundingClientRect(); return { text: e.textContent, w: Math.round(b.width), h: Math.round(b.height) }; });
        r.sound = await p.evaluate(() => (window.__xtSoundLog || []).length);
        if (SHOT) await p.screenshot({ path: SHOT + '/v450_student_full.png' });
        await p.click('.xt-santa-full .xt-x');
      }
      await p.waitForSelector('#xt-santa-strip', { timeout: 8000 });
      await sleep(1100);
      r.strip = await p.textContent('#xt-santa-strip');
      r.stripTop = await p.evaluate(() => Math.round(document.getElementById('xt-santa-strip').getBoundingClientRect().top));
      r.overflow = await p.evaluate(() => document.documentElement.scrollWidth > innerWidth + 1);
      r.stripFits = await p.evaluate(() => { const e = document.getElementById('xt-santa-strip'); return e.scrollWidth <= e.clientWidth + 1; });
      if (SHOT) await p.screenshot({ path: SHOT + '/v450_student_' + w + '.png' });
      C.student[w] = r;
      await ctx.close();
    }

    // ---------------- 3. 현황판 1920×1080: 큰 카운트다운 + 산타 애니메이션 + 랭킹 위 얇은 띠
    const bctx = await b.newContext({ viewport: { width: 1920, height: 1080 } });
    const bp = await bctx.newPage();
    bp.on('pageerror', e => out.errors.push('board: ' + e.message));
    await bp.goto(BASE + '/board');
    await bp.waitForSelector('#sb-big', { timeout: 8000 });
    await sleep(1100);
    C.board = await bp.evaluate(() => {
      const big = document.getElementById('sb-big'), strip = document.getElementById('sb-strip'), rows = [...document.querySelectorAll('.band-grid, .rank-table')].find(e => e.getBoundingClientRect().height > 0);
      return { big: big.textContent, strip: strip.textContent, stripAboveRanking: strip.getBoundingClientRect().bottom <= rows.getBoundingClientRect().top + 1,
        anim: getComputedStyle(document.querySelector('.sb-sleigh')).animationName, overflow: document.documentElement.scrollWidth > innerWidth + 1,
        countPx: parseFloat(getComputedStyle(document.querySelector('.sb-count')).fontSize) };
    });
    if (SHOT) await bp.screenshot({ path: SHOT + '/v450_board.png' });

    // 1분 남았을 때: 지금 끝내고 1분짜리로 다시 → 빨간 띠 + "1분 남았어요!"
    const st = await (await adm.get('/api/admin/santa')).json();
    await adm.post('/api/admin/santa/end', { data: { id: st.current.id } });
    await adm.post('/api/admin/santa/start', { data: { minutes: 1, mult: 2 } });
    {
      const ctx = await b.newContext({ viewport: { width: 375, height: 740 }, isMobile: true, hasTouch: true });
      await ctx.addCookies(stCookies);
      const p = await ctx.newPage();
      await p.goto(BASE + '/map');
      await p.waitForSelector('#xt-santa-strip.warn', { timeout: 8000 });
      C.warnStrip = await p.textContent('#xt-santa-strip');
      C.warnBg = await p.evaluate(() => getComputedStyle(document.getElementById('xt-santa-strip')).backgroundColor);
      await ctx.close();
    }
    await bp.waitForSelector('#sb-strip.warn', { timeout: 8000 });
    C.boardWarn = await bp.textContent('#sb-big');
    // 랭킹판 표시 끄기 → 띠·큰 화면 사라짐
    await adm.post('/api/admin/santa/settings', { data: { board_show: false } });
    await bp.waitForSelector('#sb-big', { state: 'detached', timeout: 8000 });
    C.boardHidden = await bp.evaluate(() => !document.getElementById('sb-strip') && !document.getElementById('sb-big'));
    await adm.post('/api/admin/santa/settings', { data: { board_show: true } });
    const st2 = await (await adm.get('/api/admin/santa')).json();
    await adm.post('/api/admin/santa/end', { data: { id: st2.current.id } });

    // ---------------- 4. 리허설 띠: 학생·현황판·키오스크·관리자 화면
    await adm.post('/api/admin/practice/start', { data: {} });
    C.banner = {};
    for (const [name, path, vp, cookies] of [['student', '/map', { width: 320, height: 640 }, stCookies], ['board', '/board', { width: 1920, height: 1080 }, null],
      ['kiosk', '/kiosk', { width: 1280, height: 800 }, null], ['teacher', '/teacher', { width: 375, height: 740 }, null], ['ranking', '/ranking', { width: 375, height: 740 }, stCookies]]) {
      const ctx = await b.newContext({ viewport: vp });
      if (cookies) await ctx.addCookies(cookies);
      const p = await ctx.newPage();
      p.on('pageerror', e => out.errors.push('banner ' + name + ': ' + e.message));
      await p.goto(BASE + path);
      await p.waitForSelector('#xr-banner', { timeout: 8000 }).catch(() => { });
      C.banner[name] = await p.evaluate(() => { const e = document.getElementById('xr-banner'); return e ? { text: e.textContent, top: Math.round(e.getBoundingClientRect().top), overflow: document.documentElement.scrollWidth > innerWidth + 1 } : null; });
      if (SHOT && name === 'student') await p.screenshot({ path: SHOT + '/v450_banner_student.png' });
      await ctx.close();
    }
    // 오래 켜 둔 화면: 리허설을 끄면 20초 안에 띠가 사라짐(현황판)
    const lctx = await b.newContext({ viewport: { width: 1920, height: 1080 } });
    const lp = await lctx.newPage();
    await lp.goto(BASE + '/board');
    await lp.waitForSelector('#xr-banner');
    await adm.post('/api/admin/practice/stop', { data: {} });
    await lp.waitForSelector('#xr-banner', { state: 'detached', timeout: 25000 }).catch(() => { });
    C.bannerGoneLive = await lp.evaluate(() => !document.getElementById('xr-banner'));
    await lctx.close();

    // ---------------- 5. 전문가 [🧪 행사 준비] 탭 + 대시보드 산타 패널
    const xctx = await b.newContext({ viewport: { width: 1366, height: 900 } });
    await xctx.request.post(BASE + '/api/admin/login', { data: { password: PW }, headers: { 'X-CG': '1' } });
    const xp = await xctx.newPage();
    xp.on('pageerror', e => out.errors.push('expert: ' + e.message));
    xp.on('dialog', d => d.accept());
    await xp.goto(BASE + '/admin');
    await xp.waitForSelector('#nav button');
    C.navHasPrep = await xp.$$eval('#nav button', xs => xs.map(x => x.textContent).includes('🧪 행사 준비'));
    await xp.waitForSelector('#santa-today', { timeout: 8000 });
    C.dashSanta = await xp.textContent('#santa-today');
    await xp.evaluate(() => XAdmin.go('prep'));
    await xp.waitForSelector('#pr-start');
    await xp.click('#pr-start');
    await xp.waitForSelector('#pr-stop');
    await xp.fill('#pr-count', '3');
    await xp.click('#pr-make');
    await xp.waitForSelector('#pr-print');
    C.printHref = await xp.getAttribute('#pr-print', 'href');
    await xp.click('#pr-event-start');
    await xp.waitForSelector('#pr-event-warn');
    C.eventWarn = await xp.textContent('#pr-event-warn');
    C.eventChoices = [await xp.textContent('#pr-ev-wipe'), await xp.textContent('#pr-ev-just'), await xp.textContent('#pr-ev-cancel')];
    await xp.click('#pr-ev-cancel');
    await xp.click('#pr-stop');
    await xp.waitForSelector('#pr-start');
    await xp.click('#pw-preview');
    await xp.waitForSelector('#pw-counts');
    C.wipePreview = await xp.textContent('#pw-counts');
    const inputs = await xp.$$('#pw-out input');
    await inputs[0].fill('연습 기록 지우기');
    await inputs[1].fill(PW);
    await xp.click('#pw-out button.danger');
    await xp.waitForSelector('#pw-done', { timeout: 10000 });
    C.wipeDone = await xp.textContent('#pw-done');
    C.wipeBackup = await xp.textContent('#pw-backup');
    if (SHOT) await xp.screenshot({ path: SHOT + '/v450_expert_wipe.png', fullPage: true });
    await xctx.close();
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  } finally {
    await b.close();
  }
  console.log(JSON.stringify(out));
})();
