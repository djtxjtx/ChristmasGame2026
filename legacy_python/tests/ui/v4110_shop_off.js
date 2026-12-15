/* v4.1.10 선물 상점 끄기 UI 검사 (Chromium 휴대폰 에뮬레이션 320/375/430px + 관리자 PC 1280px — 실제 휴대폰·실제 NFC 아님).
 * 새 데이터 폴더 = 상점 기본 '끔'. 'SHOP 태그 찍기'는 /t/<코드> 이동으로 흉내 낸다. 결과 JSON 한 줄.
 * 사용: node tests/ui/v4110_shop_off.js http://127.0.0.1:8189 [스크린샷폴더] */
const { chromium, request } = require('playwright');
const BASE = process.argv[2], SHOT = process.argv[3] || '', PW = 'teacher123';
const sleep = ms => new Promise(r => setTimeout(r, ms));
const BAD = ['상점', '교환', 'магазин', 'обмен', '商店', '兑换'];
(async () => {
  const out = { errors: [], overflow: {}, help: {} };
  const b = await chromium.launch();
  try {
    const adm = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    await adm.post('/api/admin/staff/settings', { data: { point_name: '코인' } });   // v4.6.0 포인트 이름(기본 '포인트') — 이 검사는 예전 이름 '코인'으로 본다
    await adm.post('/api/admin/settings', { data: { host_ip_override: '127.0.0.1', mode: 'free' } });
    // v4.2: 산타 마켓은 기본 켜짐 — 이 검사는 v4.1.10(상점 끔 + 마켓 없음) 화면이므로 마켓을 끈다
    await adm.post('/api/admin/market/settings', { data: { market_enabled: false } });
    out.defaultOff = (await (await adm.get('/api/admin/shop')).json()).enabled === false;
    const ctx = await b.newContext({ viewport: { width: 320, height: 700 }, isMobile: true, hasTouch: true });
    const p = await ctx.newPage();
    p.on('pageerror', e => out.errors.push(e.message));
    const name = '상점끔학생';
    const r = await (await p.request.post(BASE + '/api/signup', { data: { name, grade: '초4', pin: '1111' } })).json();
    if (!r.ok) throw new Error('signup ' + JSON.stringify(r));
    const sid = (await (await adm.get('/api/admin/students')).json()).students.find(s => s.name === name).id;
    await adm.post('/api/admin/awards', { data: { student_ids: [sid], coins: 60, stars: 0, activity: '눈싸움', request_key: 'shopoffui001' } });

    // 1) 지도: 상점 버튼 없음, 랭킹 버튼 전체 너비, 320~430px 넘침 없음
    for (const w of [320, 375, 430]) {
      await p.setViewportSize({ width: w, height: 700 });
      await p.goto(BASE + '/map');
      await p.waitForSelector('#nav-rank');
      const v = await p.evaluate(() => {
        const nav = document.querySelector('.bottom-nav').getBoundingClientRect(), rk = document.getElementById('nav-rank').getBoundingClientRect();
        const shop = document.getElementById('nav-shop');
        return { shopShown: !!(shop && shop.offsetParent), navW: Math.round(nav.width), rankW: Math.round(rk.width),
          sw: document.documentElement.scrollWidth, W: document.documentElement.clientWidth, flag: document.documentElement.dataset.shop };
      });
      out.overflow['map_' + w] = v;
      if (SHOT) await p.screenshot({ path: SHOT + '/v4110_map_' + w + '.png', fullPage: true });
    }
    await p.setViewportSize({ width: 320, height: 700 });
    await sleep(800);
    out.coinChip = await p.textContent('#coins');
    // 2) 도와주세요 시트: '선물 교환' 이유 없음
    const hb = await p.$('.xn-help-btn');
    if (hb) { await hb.click(); await p.waitForSelector('.xn-sheet'); out.reasons = await p.$$eval('.xn-reason', e => e.map(x => x.getAttribute('data-reason'))); await p.click('.xn-sheet-x'); }
    // 3) 도움말(ko·ru·zh): 상점 문구 없음, 별과 코인 = 랭킹
    for (const lg of ['ko', 'ru', 'zh']) {
      await p.evaluate(l => { try { localStorage.setItem('xmas_help_lang', l); } catch (e) { } }, lg);
      await p.goto(BASE + '/map'); await p.waitForSelector('.help-q[data-help="map"]');
      await p.click('.help-q[data-help="map"]');
      await p.waitForSelector('.help-sheet .help-item');
      await sleep(400);
      const t = await p.textContent('.help-sheet');
      out.help[lg] = { bad: BAD.filter(w => t.indexOf(w) >= 0), ranking: /랭킹|рейтинг|排行榜/.test(t) };
      const all = await p.$('.help-sheet .help-more, .help-sheet button[data-more]');
      if (all) { await all.click(); await sleep(400); const t2 = await p.textContent('.help-sheet'); out.help[lg].badAll = BAD.filter(w => t2.indexOf(w) >= 0); }
      await p.keyboard.press('Escape').catch(() => {});
    }
    await p.evaluate(() => { try { localStorage.setItem('xmas_help_lang', 'ko'); } catch (e) { } });
    // 4) 내 정보: "🪙 60 코인 · 랭킹에 반영돼요"
    await p.goto(BASE + '/me'); await sleep(800);
    out.meCoins = await p.textContent('#me-coins');
    out.meLabel = await p.evaluate(() => document.querySelector('#me-coins').previousElementSibling.textContent);
    out.overflow.me_320 = await p.evaluate(() => ({ sw: document.documentElement.scrollWidth, W: document.documentElement.clientWidth }));
    // 5) /shop 직접 열기 → 안내 + 미션 지도로(자동 이동)
    await p.goto(BASE + '/shop');
    out.shopPage = await p.textContent('h1');
    out.shopBtn = await p.getAttribute('#msg-link', 'href');
    out.overflow.shop_320 = await p.evaluate(() => ({ sw: document.documentElement.scrollWidth, W: document.documentElement.clientWidth }));
    await p.waitForURL('**/map', { timeout: 6000 }).catch(() => {});
    out.shopAutoMap = new URL(p.url()).pathname;
    // 6) SHOP 태그 찍기 흉내
    await p.goto(BASE + '/t/SHOP');
    out.tagPage = await p.textContent('h1');
    await p.waitForURL('**/map', { timeout: 6000 }).catch(() => {});
    out.tagAutoMap = new URL(p.url()).pathname;
    // 7) 학생 상점 API 403
    const api = await p.request.get(BASE + '/api/shop');
    out.api = { status: api.status(), error: (await api.json()).error };

    // 8) 관리자 화면(1280): 메뉴·대시보드·설정
    const actx = await b.newContext({ viewport: { width: 1280, height: 900 } });
    const a = await actx.newPage();
    a.on('pageerror', e => out.errors.push('admin: ' + e.message));
    a.on('dialog', d => d.accept());
    await a.request.post(BASE + '/api/admin/login', { data: { password: PW } });
    await a.goto(BASE + '/admin');
    await a.waitForSelector('nav button, #nav button');
    out.adminNav = await a.$$eval('nav button, #nav button', e => e.map(x => x.textContent));
    await sleep(1200);
    out.dashText = await a.textContent('main, #main');
    out.dashCloseBtn = await a.$$eval('button', e => e.some(x => x.textContent === '교환 신청 마감'));
    await a.click('text=네트워크·설정');
    await a.waitForSelector('#shop-settings');
    out.dataLink = await a.textContent('#shop-data-link');
    await a.click('#shop-data-link');
    await a.waitForSelector('#shop-readonly');
    out.readonly = await a.textContent('#shop-readonly');
    if (SHOT) await a.screenshot({ path: SHOT + '/v4110_admin_readonly.png' });
    // 9) 다시 켜기 → 모든 기능 복귀
    await a.click('text=네트워크·설정');
    await a.waitForSelector('#set-shop-enabled');
    await a.check('#set-shop-enabled');
    await Promise.all([a.waitForNavigation({ timeout: 8000 }).catch(() => {}), a.click('#shop-save')]);
    await a.waitForSelector('nav button, #nav button');
    out.adminNavOn = await a.$$eval('nav button, #nav button', e => e.map(x => x.textContent));
    await p.goto(BASE + '/map'); await p.waitForSelector('#nav-rank');
    out.mapOn = await p.evaluate(() => { const s = document.getElementById('nav-shop'); return !!(s && s.offsetParent) && document.documentElement.dataset.shop; });
    await p.goto(BASE + '/shop');
    await p.waitForSelector('#coins');
    out.shopOnPage = (await p.title());
    out.apiOn = (await p.request.get(BASE + '/api/shop')).status();
    await sleep(600);
    out.meOn = await (async () => { await p.goto(BASE + '/me'); await sleep(800); return p.textContent('#me-coins'); })();
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  }
  await b.close();
  console.log(JSON.stringify(out));
})();
