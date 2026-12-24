/* v4.10.8 선생님이 확인하는 미션 UI 검사(Chromium 흉내). 사용: node tests/ui/v4108_missions.js <주소> [스크린샷폴더] → 결과 JSON 한 줄 */
const { chromium, request } = require('playwright');
const BASE = process.argv[2], SHOT = process.argv[3] || '', PW = 'teacher123';
(async () => {
  const out = { errors: [] };
  const b = await chromium.launch();
  try {
    const adm = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    const watch = p => p.on('pageerror', e => out.errors.push(String(e)));
    const shot = (p, n, full) => SHOT ? p.screenshot({ path: `${SHOT}/${n}.png`, fullPage: !!full }) : null;
    const wide = p => p.evaluate(() => document.documentElement.scrollWidth > innerWidth + 1);
    const sc = await b.newContext({ viewport: { width: 375, height: 740 }, deviceScaleFactor: 2, hasTouch: true });
    await sc.request.post(BASE + '/api/signup', { data: { name: '김하늘', grade: '초3', pin: '1111' } });
    for (const n of ['이바다', '박구름']) { const r = await request.newContext({ baseURL: BASE }); await r.post('/api/signup', { data: { name: n, grade: '초5', pin: '1111' } }); }
    const s = await sc.newPage(); watch(s);
    const TILE = '#grid [data-teacher-mission]';
    await s.goto(BASE + '/map'); await s.waitForSelector(TILE);
    out.tile = await s.textContent(TILE);
    await s.click(TILE);
    out.detail = await s.textContent('#detail'); out.goHidden = await s.isHidden('#d-go');
    await s.waitForTimeout(500);
    out.mapWide = await wide(s);
    await shot(s, '학생지도_받기전', true);

    const ac = await b.newContext({ viewport: { width: 1180, height: 820 }, deviceScaleFactor: 2 });
    await ac.request.post(BASE + '/api/admin/login', { data: { password: PW }, headers: { 'X-CG': '1' } });
    const a = await ac.newPage(); watch(a); a.on('dialog', d => d.accept());
    await a.goto(BASE + '/admin/easy'); await a.click('#tile-missions');
    await a.waitForSelector('.mp-row');
    out.easyWide = await wide(a);
    await a.fill('.mp-q', 'ㄱㅎㄴ'); out.found = await a.$$eval('.mp-row b', x => x.map(y => y.textContent));
    await a.click('.mp-give'); await a.waitForSelector('.mp-row.done');
    out.msg = await a.textContent('.mp-msg');
    await a.fill('.mp-q', ''); await shot(a, '관리자_주기화면');
    await a.setViewportSize({ width: 375, height: 740 }); out.easyPhoneWide = await wide(a);

    await s.goto(BASE + '/map'); await s.waitForSelector(TILE + '.done');
    out.doneTile = await s.textContent(TILE); await s.waitForTimeout(700); await shot(s, '학생지도_받은뒤', true);
    await a.click('.mp-undo'); await a.waitForFunction(() => !document.querySelector('.mp-row.done'));
    out.after = (await (await adm.get('/api/admin/students')).json()).students.map(x => x.coins_earned);

    const e = await ac.newPage(); watch(e);
    await ac.request.post(BASE + '/api/admin/reauth', { data: { password: PW }, headers: { 'X-CG': '1' } });
    await e.goto(BASE + '/admin'); await e.click('#nav button:has-text("미션 포인트 주기")'); await e.waitForSelector('.mp-row');
    out.expertRows = await e.$$eval('.mp-row', x => x.length);
    await e.click('.mp-edit summary'); await shot(e, '전문가모드');

    // 게임 위치를 모두 직접 정한 지도: 겹치지 않게 아래 칸에
    await s.route('**/api/map', async r => { const x = await r.fetch(); const d = await x.json(); d.games.forEach((g, i) => { g.map_x = 20 + (i % 3) * 30; g.map_y = 10 + i * 8; }); await r.fulfill({ json: d }); });
    await s.goto(BASE + '/map'); await s.waitForSelector('#grid-extra [data-teacher-mission]');
    out.freePos = await s.isVisible('#grid-extra [data-teacher-mission]');
  } catch (e) { out.fatal = String(e && e.stack || e); }
  await b.close();
  console.log(JSON.stringify(out));
})();
