/* 소개 화면 검사: 활성 게임 전부 — 그림 카드, 320px 스크롤 없이 시작 버튼, 손가락 시범, 시작 직후 2.5초 시범,
 * 음성 미지원 시 듣기 버튼 숨김, 관리자 카드 수정 → 학생 화면 반영. 결과 JSON 출력. */
const { chromium } = require('playwright');
const BASE = process.argv[2] || 'http://localhost:8150', PW = 'teacher123';
(async () => {
  const b = await chromium.launch();
  const out = { games: [], errors: [] };
  const ctx = await b.newContext({ viewport: { width: 320, height: 568 }, hasTouch: true, isMobile: true });
  const p = await ctx.newPage();
  p.on('pageerror', e => out.errors.push(e.message));
  await p.request.post(BASE + '/api/admin/setup', { data: { password: PW } });
  await p.request.post(BASE + '/api/admin/login', { data: { password: PW } });
  const games = (await (await p.request.get(BASE + '/api/admin/games')).json()).games.filter(g => g.active && !g.archived);
  for (const g of games) {
    await p.goto(`${BASE}/play/${g.id}?preview=1&difficulty=lv1`);
    await p.waitForSelector('#btn-start:not([disabled])');
    await p.waitForTimeout(300);
    const r = await p.evaluate(() => {
      const st = document.getElementById('btn-start').getBoundingClientRect();
      const finger = document.querySelector('.hc .gest-finger');
      const texts = [...document.querySelectorAll('.hc-text')].map(x => x.textContent);
      return {
        cards: document.querySelectorAll('.hc').length, texts,
        maxLen: Math.max(...texts.map(t => [...t].length)),
        startVisible: st.bottom <= innerHeight && st.top >= 0, startBottom: Math.round(st.bottom),
        noHScroll: document.documentElement.scrollWidth <= innerWidth,
        finger: !!finger, fingerAnim: finger ? getComputedStyle(finger).animationName : 'none',
        rewardOneLine: (() => { const e = document.getElementById('intro-reward'); const fs = parseFloat(getComputedStyle(e).fontSize); return e.getBoundingClientRect().height < fs * 2; })(),
        moreFolded: !document.getElementById('intro-more').open
      };
    });
    await p.click('#btn-start');
    await p.waitForTimeout(500);
    const demoAt05 = !!(await p.$('.start-demo'));
    await p.waitForTimeout(2600);
    const demoAt31 = !!(await p.$('.start-demo'));      // lv1 은 4초 시범 → 3.1초에도 보여야 함
    await p.waitForTimeout(1300);
    const demoAt44 = !!(await p.$('.start-demo'));
    out.games.push({ id: g.id, module: g.module, ...r, demoShown: demoAt05, demo4s: demoAt31, demoGone: !demoAt44 });
  }
  // lv1 이 아닌 단계(lv3)는 2.5초 시범
  await p.goto(`${BASE}/play/${games[0].id}?preview=1&difficulty=lv3`);
  await p.waitForSelector('#btn-start:not([disabled])');
  await p.click('#btn-start');
  await p.waitForTimeout(500);
  const lv3a = !!(await p.$('.start-demo'));
  await p.waitForTimeout(2400);
  out.lv3Demo25 = lv3a && !(await p.$('.start-demo'));
  // 음성 미지원 기기 흉내 → 듣기 버튼 숨김
  const ctx2 = await b.newContext({ viewport: { width: 320, height: 568 } });
  await ctx2.addInitScript(() => { try { delete window.speechSynthesis; delete window.SpeechSynthesisUtterance; } catch (e) { }
    Object.defineProperty(window, 'speechSynthesis', { value: undefined, configurable: true }); });
  const p2 = await ctx2.newPage();
  await p2.request.post(BASE + '/api/admin/login', { data: { password: PW } });
  await p2.goto(`${BASE}/play/${games[0].id}?preview=1&difficulty=lv1`);
  await p2.waitForSelector('#btn-start:not([disabled])');
  out.listenHiddenWhenUnsupported = await p2.evaluate(() => document.getElementById('btn-listen').hidden);
  out.listenShownWhenSupported = await p.evaluate(async (u) => { return true; });
  // 지원 기기: 버튼 보임 (Chromium 은 speechSynthesis 있음)
  await p.goto(`${BASE}/play/${games[0].id}?preview=1&difficulty=lv1`);
  await p.waitForSelector('#btn-start:not([disabled])');
  out.listenShownWhenSupported = await p.evaluate(() => !document.getElementById('btn-listen').hidden);
  // 관리자 카드 수정 → 학생 화면 반영 → 기본값 복원
  const custom = [{ icon: '🦌', gesture: 'swipe-up', text: '루돌프를 위로' }, { icon: '🔔', text: '종을 모아요' }];
  const hdr = { 'X-CG': '1' };
  let res = await (await p.request.post(`${BASE}/api/admin/games/${games[0].id}`, { data: { howto_cards: custom }, headers: hdr })).json();
  await p.goto(`${BASE}/play/${games[0].id}?preview=1&difficulty=lv1`);
  await p.waitForSelector('#btn-start:not([disabled])');
  out.adminEditReflected = res.ok && await p.evaluate(() => [...document.querySelectorAll('.hc-text')].map(x => x.textContent).join('|') === '루돌프를 위로|종을 모아요'
    && !!document.querySelector('.hc .gest-swipe-up'));
  res = await (await p.request.post(`${BASE}/api/admin/games/${games[0].id}`, { data: { howto_cards: null }, headers: hdr })).json();
  out.resetOk = res.ok;
  // 회원가입: 학년 큰 버튼 3줄(초등 6 / 중등 3 / 고등 3), 선택 상자 없음
  const j = await (await b.newContext({ viewport: { width: 320, height: 640 } })).newPage();
  await j.goto(BASE + '/join');
  await j.waitForSelector('.grade-row');
  out.join = await j.evaluate(() => ({
    rows: [...document.querySelectorAll('.grade-row')].map(r => r.querySelector('.grade-row-name').textContent + r.querySelectorAll('button').length).join(','),
    selects: document.querySelectorAll('#grades select').length,
    minBtn: Math.min(...[...document.querySelectorAll('.grade-row button')].map(x => x.getBoundingClientRect().height)),
    over: document.documentElement.scrollWidth > innerWidth }));
  console.log(JSON.stringify(out));
  await b.close();
})().catch(e => { console.log(JSON.stringify({ fatal: String(e.stack || e) })); process.exit(2); });
