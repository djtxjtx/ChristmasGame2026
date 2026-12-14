/* v3.6 행사 종료(교사 버튼) · 최종 순위 · 시상 화면(/board?mode=awards) UI 검사. 결과 JSON 한 줄.
 * 사용: node tests/ui/v36_event_awards.js http://127.0.0.1:8177 [스크린샷폴더] */
const { chromium, request } = require('playwright');
const BASE = process.argv[2], SHOT = process.argv[3] || '', PW = 'teacher123';
const PEOPLE = [['김가나', '초1', 50], ['이다라', '초2', 30], ['박마바', '초3', 30], ['최사아', '초2', 10], ['한카타', '중1', 40], ['윤파하', '고2', 0]];
(async () => {
  const out = { errors: [] };
  const b = await chromium.launch();
  try {
    const adm = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    await adm.post('/api/admin/shop', { data: { enabled: true } });   // v4.1.10: 상점 기본 끔 → 이 검사는 '상점 켬'에서 그대로
    await adm.post('/api/admin/settings', { data: { mode: 'free' } });
    const studs = [];
    for (const [n, g] of PEOPLE) {
      const s = await request.newContext({ baseURL: BASE });
      const r = await (await s.post('/api/signup', { data: { name: n, grade: g, pin: '5793' } })).json();
      if (!r.ok) out.errors.push('signup ' + JSON.stringify(r));
      studs.push(s);
    }
    const ids = {};
    (await (await adm.get('/api/admin/students')).json()).students.forEach(s => { ids[s.name] = s.id; });
    for (const [n, , c] of PEOPLE) if (c) { const ar = await (await adm.post('/api/admin/awards', { data: { student_ids: [ids[n]], coins: c, stars: 1, activity: '테스트', request_key: 'key' + ids[n] + 'x' + c + 'abcdef' } })).json(); if (!ar.ok) out.errors.push('award ' + JSON.stringify(ar)); }

    // 관리자 대시보드: 진행 중, 남은 시간 표시 없음, [행사 종료] 확인 창 문구
    const ctx = await b.newContext({ viewport: { width: 1280, height: 900 } });
    const p = await ctx.newPage();
    p.on('pageerror', e => out.errors.push('admin: ' + e.message));
    await p.request.post(BASE + '/api/admin/login', { data: { password: PW } });
    await p.goto(BASE + '/admin');
    await p.waitForSelector('.event-panel', { timeout: 15000 });
    out.adminText = await p.evaluate(() => document.body.innerText);
    let dialogMsg = '';
    p.once('dialog', d => { dialogMsg = d.message(); d.accept(); });
    await p.click('.event-panel button.danger');
    await p.waitForSelector('.event-panel.ended', { timeout: 10000 });
    out.dialog = dialogMsg;
    out.endedText = await p.evaluate(() => document.querySelector('.event-panel').innerText);

    // 학생: 지도 안내 띠, 새 게임 차단
    const sp = await (await b.newContext({ viewport: { width: 360, height: 740 }, isMobile: true, hasTouch: true })).newPage();
    await sp.request.post(BASE + '/api/login', { data: { name: '김가나', pin: '5793' } });
    await sp.goto(BASE + '/map');
    await sp.waitForSelector('#event-banner:not([hidden])', { timeout: 10000 });
    out.banner = await sp.textContent('#event-banner');
    out.mapText = await sp.evaluate(() => document.body.innerText);

    // 보상 유예 0초로 → 확정
    await adm.post('/api/admin/event', { data: { action: 'grace', grace_sec: 0 } });
    await new Promise(r => setTimeout(r, 1200));
    const dash = await (await adm.get('/api/admin/dashboard')).json();
    out.final = dash.final;

    // 시상 화면: 관리자 로그인 브라우저에서 열기, 스페이스·클릭으로 공개
    const tv = await ctx.newPage();
    await tv.setViewportSize({ width: 1280, height: 720 });
    tv.on('pageerror', e => out.errors.push('awards: ' + e.message));
    await tv.goto(BASE + '/board?mode=awards');
    await tv.waitForSelector('.aw-band', { timeout: 10000 });
    out.before = await tv.textContent('#stage');
    const reveal = [];
    for (let i = 0; i < 6; i++) {
      if (i % 2) await tv.mouse.click(640, 300); else await tv.keyboard.press('Space');
      await tv.waitForTimeout(600);
      reveal.push((await tv.textContent('#stage')).trim());
    }
    out.reveal = reveal;
    out.layout = await tv.evaluate(() => {
      const bs = [...document.querySelectorAll('.aw-band')].map(e => e.getBoundingClientRect());
      return { bands: bs.length, equal: bs.every(r => Math.abs(r.width - bs[0].width) < 1 && Math.abs(r.height - bs[0].height) < 1),
        noScroll: document.documentElement.scrollWidth <= innerWidth && document.documentElement.scrollHeight <= innerHeight + 1,
        empty: [...document.querySelectorAll('.aw-band')].map(e => e.innerText), hint: document.getElementById('hint').innerText };
    });
    if (SHOT) await tv.screenshot({ path: SHOT + '/awards.png' });
    // 관리자 로그인 안 한 브라우저: 클릭해도 공개 안 됨
    const anon = await (await b.newContext({ viewport: { width: 1280, height: 720 } })).newPage();
    await anon.goto(BASE + '/board?mode=awards');
    await anon.waitForSelector('.aw-band');
    const shownBefore = (await (await adm.get('/api/board/awards')).json()).shown;
    await anon.keyboard.press('Space'); await anon.waitForTimeout(600);
    out.anonBlocked = (await (await adm.get('/api/board/awards')).json()).shown === shownBefore;
    // 대형 랭킹 화면: 종료 후 "최종 순위"
    const bd = await ctx.newPage();
    await bd.setViewportSize({ width: 1280, height: 720 });
    await bd.goto(BASE + '/board');
    await bd.waitForTimeout(2500);
    out.boardTitle = await bd.evaluate(() => (document.getElementById('title') || {}).innerText || '');
    out.boardFx = await bd.evaluate(() => !!document.querySelector('.final-fx, canvas.final-fx, #final-fx'));
    if (SHOT) await bd.screenshot({ path: SHOT + '/board_final.png' });
  } catch (e) { out.fatal = String(e && e.stack || e); }
  await b.close();
  console.log(JSON.stringify(out));
})();
