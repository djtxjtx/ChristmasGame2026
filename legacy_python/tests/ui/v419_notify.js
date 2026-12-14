/* v4.1.9 학생 알림 상자 UI 검사 (Chromium 휴대폰 에뮬레이션 — 실제 휴대폰 소리·진동·노치 아님).
 * 소리는 window.__xtSoundLog(소리 신호 기록)로만 확인한다. 결과 JSON 한 줄.
 * 사용: node tests/ui/v419_notify.js http://127.0.0.1:8189 [스크린샷폴더] */
const { chromium, request } = require('playwright');
const BASE = process.argv[2], SHOT = process.argv[3] || '', PW = 'teacher123';
const sleep = ms => new Promise(r => setTimeout(r, ms));
(async () => {
  const out = { errors: [], overflow: {} };
  const b = await chromium.launch();
  let key = 0;
  try {
    const adm = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    await adm.post('/api/admin/settings', { data: { host_ip_override: '127.0.0.1', mode: 'free' } });
    const ctx = await b.newContext({ viewport: { width: 375, height: 760 }, isMobile: true, hasTouch: true });
    const p = await ctx.newPage();
    p.on('pageerror', e => out.errors.push(e.message));
    const name = '알림학생';
    const r = await (await p.request.post(BASE + '/api/signup', { data: { name, grade: '초4', pin: '1111' } })).json();
    if (!r.ok) throw new Error('signup ' + JSON.stringify(r));
    const sid = (await (await adm.get('/api/admin/students')).json()).students.find(s => s.name === name).id;
    const award = async (coins, act) => {
      key++;
      const x = await (await adm.post('/api/admin/awards', { data: { student_ids: [sid], coins, stars: 0, activity: act, memo: '', request_key: 'uinotify' + String(key).padStart(4, '0') } })).json();
      if (!x.ok) out.errors.push('award ' + JSON.stringify(x));
    };
    const toasts = () => p.evaluate(() => [...document.querySelectorAll('.xt-toast:not(.out)')].map(e => ({ id: +e.dataset.id, text: e.querySelector('.xt-text').textContent })));
    const waitToast = async (text, ms) => {
      const end = Date.now() + (ms || 12000);
      while (Date.now() < end) { const t = await toasts(); if (t.some(x => x.text.indexOf(text) >= 0)) return Date.now(); await sleep(100); }
      throw new Error('toast ' + text);
    };
    const waitGone = async (text, ms) => {
      const end = Date.now() + (ms || 15000);
      while (Date.now() < end) { const t = await toasts(); if (!t.some(x => x.text.indexOf(text) >= 0)) return Date.now(); await sleep(100); }
      return 0;
    };
    const sounds = () => p.evaluate(() => (window.__xtSoundLog || []).length);
    const toastBox = text => p.locator('.xt-toast:not(.out)', { hasText: text }).first();

    await p.goto(BASE + '/map');
    await p.waitForSelector('#xt-bell');
    await p.tap('h1, .topbar .who');   // 첫 터치 → 소리 허용
    const topBefore = await p.evaluate(() => document.querySelector('.topbar').getBoundingClientRect().top);

    // 1) 기본 10초 뒤 사라짐 · 소리 1번 · 내용 밀지 않음
    await award(10, '첫선물');
    const t0 = await waitToast('첫선물');
    out.topDuring = await p.evaluate(() => document.querySelector('.topbar').getBoundingClientRect().top);
    out.topBefore = topBefore;
    out.stackFixed = await p.evaluate(() => getComputedStyle(document.getElementById('xt-stack')).position);
    out.safeAreaRule = await p.evaluate(() => [...document.styleSheets].some(s => { try { return [...s.cssRules].some(r => r.selectorText === '.xt-stack' && /safe-area-inset-top/.test(r.cssText)); } catch (e) { return false; } }));
    for (const w of [320, 375, 430]) {
      await p.setViewportSize({ width: w, height: 760 });
      await sleep(150);
      out.overflow['toast_' + w] = await p.evaluate(() => {
        const W = document.documentElement.clientWidth;
        const t = document.querySelector('.xt-toast').getBoundingClientRect();
        return { sw: document.documentElement.scrollWidth, W, toastRight: t.right, toastLeft: t.left };
      });
    }
    await p.setViewportSize({ width: 375, height: 760 });
    if (SHOT) await p.screenshot({ path: SHOT + '/v419_toast_375.png' });
    const t1 = await waitGone('첫선물', 16000);
    out.goneAfterMs = t1 ? t1 - t0 : -1;
    out.soundsAfterFirst = await sounds();
    out.firstSound = await p.evaluate(() => window.__xtSoundLog[0]);
    // 주기 조회가 몇 번 지나도 다시 안 울림/안 뜸
    await sleep(6000);
    out.soundsAfterPolls = await sounds();
    // 새로고침해도 다시 안 뜸
    await p.reload(); await p.waitForSelector('#xt-bell'); await sleep(2500);
    out.afterReload = (await toasts()).length;

    // 2) 표시 시간 3초로 줄이고: 누르고 있으면 멈춤
    await adm.post('/api/admin/settings', { data: { notice_toast_sec: 3 } });
    await p.tap('.topbar .who');
    await award(5, '누르기');
    await waitToast('누르기');
    await sleep(400);   // 내려오는 움직임이 끝난 뒤 위치
    const box = await toastBox('누르기').boundingBox();
    await p.mouse.move(box.x + 30, box.y + box.height / 2);
    await p.mouse.down();
    await sleep(4500);
    out.heldVisible = (await toasts()).some(x => x.text.indexOf('누르기') >= 0);
    await p.mouse.move(box.x + 30, box.y + box.height / 2 + 2);
    // 떼면(짧게 누르기 아님: 4.5초) 남은 시간 뒤 사라짐
    await p.mouse.up();
    out.releasedGone = !!(await waitGone('누르기', 6000));
    // 3) ✕ 닫기
    await award(5, '엑스');
    await waitToast('엑스');
    await toastBox('엑스').locator('.xt-x').click();
    out.xClosed = !!(await waitGone('엑스', 1000));
    // 4) 위로 밀기
    await adm.post('/api/admin/settings', { data: { notice_toast_sec: 30 } });
    await award(5, '밀기');
    await waitToast('밀기', 12000);
    await sleep(400);
    const bb = await toastBox('밀기').boundingBox();
    await p.mouse.move(bb.x + 60, bb.y + bb.height / 2);
    await p.mouse.down();
    for (let i = 1; i <= 6; i++) { await p.mouse.move(bb.x + 60, bb.y + bb.height / 2 - i * 15); await sleep(16); }
    await p.mouse.up();
    out.swipeClosed = !!(await waitGone('밀기', 1500));
    // 5) 본문 누르기 → 관련 화면(선물 = 내 정보)으로 이동
    await award(5, '이동');
    await waitToast('이동');
    await toastBox('이동').locator('.xt-text').click();
    await p.waitForURL('**/me', { timeout: 5000 }).catch(() => {});
    out.tapUrl = new URL(p.url()).pathname;
    out.meToggle = !!(await p.$('#xt-sound-toggle'));
    await sleep(1500);
    out.tapNotReshown = !(await toasts()).some(x => x.text.indexOf('이동') >= 0);

    // 6) 5개 동시 → 2개만 보이고 +3, 순서대로
    await p.goto(BASE + '/map'); await p.waitForSelector('#xt-bell'); await p.tap('.topbar .who');
    const before5 = await sounds();
    for (let i = 1; i <= 5; i++) await award(i, '묶음' + i);
    await waitToast('묶음1', 12000);
    await sleep(300);
    out.five = { visible: (await toasts()).map(x => x.text.replace(/.*'(묶음\d)'.*/, '$1')), more: await p.textContent('.xt-more'), moreHidden: await p.$eval('.xt-more', e => e.hidden) };
    out.fiveSounds = (await sounds()) - before5;
    if (SHOT) await p.screenshot({ path: SHOT + '/v419_five_375.png' });
    const order = [];
    for (let k = 0; k < 6; k++) {
      const t = await toasts();
      t.forEach(x => { const m = x.text.match(/묶음\d/); if (m && order.indexOf(m[0]) < 0) order.push(m[0]); });
      const first = p.locator('.xt-toast:not(.out) .xt-x').first();
      if (await first.count()) await first.click();
      await sleep(400);
    }
    out.fiveOrder = order;
    out.fiveSoundsAfterQueue = (await sounds()) - before5;

    // 7) 알림함 + 빨간 배지
    out.badge = await p.$eval('#xt-bell .xt-badge', e => (e.hidden ? '' : e.textContent));
    await p.click('#xt-bell');
    await p.waitForSelector('.xt-box .xt-item');
    out.boxItems = await p.$$eval('.xt-box .xt-item', e => e.map(x => x.querySelector('.xt-item-text').firstChild.textContent));
    await sleep(800);
    await p.click('.xt-box-x');
    await sleep(400);
    out.badgeAfter = await p.$eval('#xt-bell .xt-badge', e => (e.hidden ? '' : e.textContent));
    out.overflow.box_320 = await (async () => { await p.setViewportSize({ width: 320, height: 760 }); await p.click('#xt-bell'); await sleep(200);
      const v = await p.evaluate(() => ({ sw: document.documentElement.scrollWidth, W: document.documentElement.clientWidth })); await p.click('.xt-box-x'); await p.setViewportSize({ width: 375, height: 760 }); return v; })();

    // 8) 소리 끄기: 이 휴대폰(내 정보) / 관리자 전체
    await adm.post('/api/admin/settings', { data: { notice_toast_sec: 3 } });
    await p.goto(BASE + '/me'); await p.waitForSelector('#xt-sound-toggle');
    await p.uncheck('#xt-sound-toggle');
    await award(5, '조용히');
    await waitToast('조용히');
    out.localOff = await p.evaluate(() => window.__xtSoundLog[window.__xtSoundLog.length - 1]);
    await p.check('#xt-sound-toggle');
    await adm.post('/api/admin/settings', { data: { notice_sound: false } });
    await sleep(5500);
    await award(5, '전체끔');
    await waitToast('전체끔');
    out.adminOff = await p.evaluate(() => window.__xtSoundLog[window.__xtSoundLog.length - 1]);
    await adm.post('/api/admin/settings', { data: { notice_sound: true } });

    // 9) 사라지면 안 되는 것: 고정 공지 띠는 표시 시간이 지나도 그대로
    await adm.post('/api/admin/announce', { data: { text: '계속 보이는 공지', target: 'all', duration: 0 } });
    await p.goto(BASE + '/map');
    await p.waitForSelector('.xn-banner:not([hidden])', { timeout: 20000 });
    await sleep(4500);
    out.pinnedStill = await p.evaluate(() => !!document.querySelector('.xn-banner:not([hidden])'));
    out.pinnedNoToast = !(await toasts()).some(x => x.text.indexOf('계속 보이는') >= 0);
    // 시간 공지 → 알림 상자 1번
    await adm.post('/api/admin/announce', { data: { text: '간식 시간이에요', target: 'all', duration: 60 } });
    await waitToast('간식 시간', 12000);
    out.timedToast = true;
    out.noOverflowEnd = await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth);
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  }
  await b.close();
  console.log(JSON.stringify(out));
})();
