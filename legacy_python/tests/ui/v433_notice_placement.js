/* v4.3.3 공지 표시 위치 UI 검사 (Chromium 에뮬레이션: 큰 화면 1920×1080·1366×768, 휴대폰 320/375/430). 결과 JSON 한 줄. */
const { chromium, request } = require('playwright');
const BASE = process.argv[2], SHOT = process.argv[3] || '', PW = 'teacher123';
const sleep = ms => new Promise(r => setTimeout(r, ms));
(async () => {
  const out = { errors: [], overflow: {} };
  const b = await chromium.launch();
  try {
    const adm = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    await adm.post('/api/admin/settings', { data: { host_ip_override: '127.0.0.1', mode: 'free' } });
    await adm.post('/api/admin/announce', { data: { text: '간식 시간이에요', target: 'all', duration: 0 } });
    // 휴대폰
    const sc = await b.newContext({ viewport: { width: 375, height: 740 }, isMobile: true, hasTouch: true });
    const sp = await sc.newPage();
    sp.on('pageerror', e => out.errors.push(e.message));
    const r = await (await sp.request.post(BASE + '/api/signup', { data: { name: '김하늘', grade: '초3', pin: '1111' } })).json();
    if (!r.ok) throw new Error('signup');
    await sp.goto(BASE + '/map');
    await sp.waitForSelector('.xn-banner:not([hidden])', { timeout: 20000 });
    out.mapBanner = await sp.textContent('.xn-banner:not([hidden]) .xn-text');
    // 시간 공지(팝업 대상) → 랭킹 화면에서는 팝업 없음, 알림함에는 있음
    await adm.post('/api/admin/announce', { data: { text: '5분 뒤 모여요', target: 'all', duration: 300 } });
    await sp.goto(BASE + '/ranking');
    await sleep(6500);
    out.rankBanner = await sp.evaluate(() => [...document.querySelectorAll('.xn-banner')].filter(x => !x.hidden).length);
    out.rankToast = await sp.evaluate(() => [...document.querySelectorAll('.xt-toast')].map(x => x.getAttribute('data-kind')));
    out.rankTitleTop = await sp.evaluate(() => { const t = document.getElementById('title').getBoundingClientRect(); return Math.round(t.top); });
    for (const w of [320, 375, 430]) {
      await sp.setViewportSize({ width: w, height: 740 });
      await sleep(200);
      out.overflow['ranking_' + w] = await sp.evaluate(() => ({ sw: document.documentElement.scrollWidth, W: document.documentElement.clientWidth }));
      if (SHOT) await sp.screenshot({ path: SHOT + '/v433_ranking_' + w + '.png' });
    }
    await sp.goto(BASE + '/map');
    await sp.waitForSelector('.xt-toast[data-kind="announce"]', { timeout: 12000 }).catch(() => {});
    out.mapToast = await sp.evaluate(() => [...document.querySelectorAll('.xt-toast')].map(x => x.textContent).join('|'));
    // 큰 화면 랭킹판(/board): 기본 공지 띠 없음
    const bc = await b.newContext({ viewport: { width: 1920, height: 1080 } });
    const bp = await bc.newPage();
    bp.on('pageerror', e => out.errors.push(e.message));
    const seen = [];
    bp.on('response', async resp => { if (resp.url().indexOf('/api/ranking/bands') >= 0) { try { const j = await resp.json(); seen.push((j.xnotice && j.xnotice.board || []).length); } catch (e) { } } });
    await bp.goto(BASE + '/board');
    await sleep(6000);
    out.boardTop = await bp.evaluate(() => { const x = document.getElementById('xn-board'); return x && !x.hidden ? x.textContent : ''; });
    out.boardOther = await bp.evaluate(() => { const x = document.getElementById('xn-board-other'); return x && !x.hidden ? x.textContent : ''; });
    out.boardFeedCounts = seen.slice();
    for (const [w, hh] of [[1920, 1080], [1366, 768]]) {
      await bp.setViewportSize({ width: w, height: hh });
      await sleep(300);
      out.overflow['board_' + w] = await bp.evaluate(() => ({ sw: document.documentElement.scrollWidth, W: document.documentElement.clientWidth }));
      if (SHOT) await bp.screenshot({ path: SHOT + '/v433_board_' + w + '.png' });
    }
    // 설정에서 랭킹판 켜기 → 다시 보임
    await adm.post('/api/admin/announce/places', { data: { places: { board_ranking: true } } });
    await sleep(6000);
    out.boardTopOn = await bp.evaluate(() => { const x = document.getElementById('xn-board'); return x && !x.hidden ? x.textContent : ''; });
    await adm.post('/api/admin/announce/places', { data: { places: { board_ranking: false } } });
    await adm.post('/api/admin/announce/clear', { data: {} });
    await adm.post('/api/admin/announce', { data: { text: '대피하세요', target: 'all', duration: 0, force_all: true } });
    await sleep(6000);
    out.boardForced = await bp.evaluate(() => { const x = document.getElementById('xn-board'); return x && !x.hidden ? x.textContent : ''; });
    // 관리자: 공지를 보여줄 화면 체크 목록 + 강제 표시 체크
    const ac = await b.newContext({ viewport: { width: 1280, height: 800 } });
    const ap = await ac.newPage();
    ap.on('pageerror', e => out.errors.push(e.message));
    await ap.request.post(BASE + '/api/admin/login', { data: { password: PW } });
    await ap.addInitScript(() => { try { localStorage.setItem('xmas_admin_tab', 'dash'); } catch (e) { } });
    await ap.goto(BASE + '/admin');
    await ap.waitForSelector('#xn-places input[data-place]');
    out.adminPlaces = await ap.$$eval('#xn-places label', e => e.map(x => x.textContent.trim()));
    out.adminForce = await ap.$eval('#xn-ann-force', e => e.checked === false);
  } catch (e) { out.fatal = String(e && e.stack || e); }
  await b.close();
  console.log(JSON.stringify(out));
})();
