/* v3.7 숨은 보물 태그 UI 검사 (Chromium 에뮬레이션 — 실제 NFC 태그·실제 스마트폰 아님). 결과 JSON 한 줄.
 * 사용: node tests/ui/v37_treasure_flow.js http://127.0.0.1:8184 [스크린샷폴더] */
const { chromium, request } = require('playwright');
const BASE = process.argv[2], SHOT = process.argv[3] || '', PW = 'teacher123';
const LONG_NAME = '반짝반짝빛나는루돌프의빨간코방울과황금종소리'.slice(0, 30);
const LONG_MSG = '산타할아버지가숨겨둔아주아주특별한보물을드디어찾아냈어요정말대단해요축하합니다'.slice(0, 40);
(async () => {
  const out = { errors: [] };
  const b = await chromium.launch();
  const overflow = p => p.evaluate(() => {
    const W = document.documentElement.clientWidth;
    const bad = Array.from(document.querySelectorAll('body *')).filter(e => { const r = e.getBoundingClientRect(); return r.width && (r.right > W + 1 || r.left < -1); })
      .filter(e => !e.closest('.tr-confetti')).map(e => e.tagName + '.' + e.className).slice(0, 5);
    return { sw: document.documentElement.scrollWidth, W, bad };
  });
  try {
    const adm = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    await adm.post('/api/admin/staff/settings', { data: { point_name: '코인' } });   // v4.6.0 포인트 이름(기본 '포인트') — 이 검사는 예전 이름 '코인'으로 본다
    const mk = async d => { const r = await (await adm.post('/api/admin/treasures', { data: d })).json(); if (!r.ok) out.errors.push('make ' + JSON.stringify(r)); };
    await mk({ code: 'GIFT01', name: LONG_NAME, emoji: '🔔', bonus_coins: 20, found_msg: LONG_MSG, hint: '커다란 트리 아래 선물 상자 뒤를 살펴보세요 반짝이는 것이 있을지도', show_hint: true });
    await mk({ code: 'GIFT02', name: '별 사탕', emoji: '⭐', bonus_coins: 0 });
    const st = await request.newContext({ baseURL: BASE });
    const sr = await (await st.post('/api/signup', { data: { name: '김보물', grade: '초2', pin: '4826' } })).json();
    if (!sr.ok) out.errors.push('signup ' + JSON.stringify(sr));

    // 320px 휴대폰, 로그인 안 된 상태로 태그 접속 → 로그인 → 같은 보물 흐름으로 복귀
    const ctx = await b.newContext({ viewport: { width: 320, height: 640 }, isMobile: true, hasTouch: true });
    const p = await ctx.newPage();
    p.on('pageerror', e => out.errors.push('student: ' + e.message));
    await p.goto(BASE + '/t/GIFT01');
    out.loginUrl = p.url();
    await p.fill('#name', '김보물');
    await p.fill('#pin', '4826');
    await Promise.all([p.waitForURL(/\/treasure\/GIFT01/, { timeout: 15000 }), p.click('#go')]);
    out.afterLoginUrl = p.url();
    await p.waitForSelector('#tr-title');
    out.title = await p.textContent('#tr-title');
    out.sub = await p.textContent('#tr-sub');
    out.progress = await p.textContent('#tr-progress');
    out.celebrateOverflow = await overflow(p);
    if (SHOT) await p.screenshot({ path: SHOT + '/v37_treasure_320.png', fullPage: true });

    // 다시 찍기 → 이미 찾음
    await p.goto(BASE + '/t/GIFT01');
    await p.waitForSelector('#tr-title');
    out.againTitle = await p.textContent('#tr-title');
    out.againOverflow = await overflow(p);
    // 코인 0 보물
    await p.goto(BASE + '/t/GIFT02');
    await p.waitForSelector('#tr-title');
    out.zeroTitle = await p.textContent('#tr-title');

    // 지도: 찾은 보물 2/2 + 힌트
    await p.goto(BASE + '/map');
    await p.waitForSelector('#treasure-count', { timeout: 10000 });
    out.mapCount = await p.textContent('#treasure-count');
    out.mapBox = await p.textContent('#treasure-box');
    out.mapDone = await p.textContent('#done');
    out.mapOverflow = await overflow(p);
    if (SHOT) await p.screenshot({ path: SHOT + '/v37_map_320.png', fullPage: true });
    const me = await (await p.request.get(BASE + '/api/me/status')).json();
    out.coins = me.me.coins_earned;

    // 관리자 화면: 대시보드 현황 + NFC 태그 관리의 보물 패널
    const actx = await b.newContext({ viewport: { width: 1280, height: 900 } });
    const a = await actx.newPage();
    a.on('pageerror', e => out.errors.push('admin: ' + e.message));
    await a.request.post(BASE + '/api/admin/login', { data: { password: PW } });
    await a.goto(BASE + '/admin');
    await a.waitForSelector('#treasure-dash', { timeout: 15000 });
    out.dash = await a.textContent('#treasure-dash');
    await a.click('nav button:has-text("NFC 태그 관리")');
    await a.waitForSelector('#treasure-table', { timeout: 10000 });
    out.adminPanel = await a.textContent('#treasure-panel');
    out.rankChecked = await a.isChecked('#tr-in-ranking');
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  }
  await b.close();
  console.log(JSON.stringify(out));
})();
