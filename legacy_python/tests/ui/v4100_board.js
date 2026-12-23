// v4.10.0 관리자 화면(/manage) 화면 시험: 짝 맞추기 표시 → 승리·패배 고르기 → 저장 → 최근 기록 고치기 → 혼자 하는 게임
const { chromium } = require('playwright');
const base = process.argv[2], shot = process.argv[3] || '';
(async () => {
  const H = { 'X-CG': '1' }, o = { errors: [], overflow: {}, small: [] };
  const b = await chromium.launch();
  const post = async (c, url, data) => (await c.request.post(base + url, { headers: H, data: data || {} })).json();
  try {
    const adm = await b.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true });
    await post(adm, '/api/admin/setup', { password: 'teacher123', password2: 'teacher123' });
    await post(adm, '/api/admin/login', { password: 'teacher123' });
    const S = [];
    for (const name of ['학생가', '학생나', '학생다']) {
      const c = await b.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true });
      await post(c, '/api/signup', { name, grade: '초4', pin: '1111' });
      const p = await c.newPage(); p.on('pageerror', e => o.errors.push('student ' + e)); S.push(p);
    }
    const scan = (i, tag) => S[i].goto(base + '/t/' + tag);
    await scan(0, 'BOARD03');
    await S[0].waitForFunction(() => document.getElementById('act').innerText.includes('짝을 기다리고 있어요'));
    await scan(1, 'BOARD04'); await scan(2, 'BOARD05');   // 다른 태그를 찍어도 같은 게임
    const p = await adm.newPage(); p.on('pageerror', e => o.errors.push('manage ' + e));
    await p.goto(base + '/manage/st_board');
    await p.waitForSelector('#mg-playing [data-match]');
    o.playing = await p.locator('#mg-playing').innerText();
    o.page = await p.locator('body').innerText();
    o.disabledBefore = await p.locator('#mg-playing [data-save]').isDisabled();
    await p.getByRole('button', { name: '학생가 🏆 승리' }).click();
    o.opposite = await p.getByRole('button', { name: '학생나 패배' }).getAttribute('aria-pressed');
    await p.waitForTimeout(3600);                         // 새로 고침(3초)이 지나도 고른 것이 남아야 한다
    o.kept = await p.locator('#mg-playing [aria-pressed=true]').count();
    if (shot) await p.screenshot({ path: shot + '/manage_board.png', fullPage: true });
    await p.locator('#mg-playing [data-save]').click();
    await p.waitForSelector('[data-recent]');
    o.saved = await p.locator('[data-recent]').first().innerText();
    await p.locator('[data-recent] button').first().click();
    await p.getByRole('button', { name: '학생나 🏆 승리' }).click();
    await p.getByRole('button', { name: '이대로 고치기' }).click();
    await p.waitForFunction(() => /학생나\s*🏆 승리/.test(document.querySelector('[data-recent]').innerText));
    o.fixed = await p.locator('[data-recent]').first().innerText();
    for (const w of [320, 390, 430, 1180]) {
      await p.setViewportSize({ width: w, height: 800 });
      o.overflow[w] = await p.evaluate(() => document.documentElement.scrollWidth) - w;
    }
    o.small = await p.evaluate(() => [...document.querySelectorAll('button,a')].filter(e => e.offsetParent && e.getBoundingClientRect().height < 48).map(e => e.innerText));
    await post(S[0].context(), '/api/stations/me/seen', { result_match: 1 });
    await scan(0, 'BOARD01');
    await p.goto(base + '/manage/st_darts');
    await p.waitForSelector('#mg-playing [data-match]');
    await p.getByRole('button', { name: '학생가 실패' }).click();
    await p.locator('#mg-playing [data-save]').click();
    await p.waitForSelector('[data-recent]');
    o.solo = await p.locator('[data-recent]').first().innerText();
    // 시간을 재는 2명 게임
    await post(S[0].context(), '/api/stations/me/seen', { result_match: 1 });
    await post(adm, '/api/manage/st_board/cancel', { match_id: (await (await adm.request.get(base + '/api/manage/st_board')).json()).waiting[0].match_id });
    await scan(1, 'BOARD08'); await scan(2, 'BOARD08');
    await p.setViewportSize({ width: 390, height: 844 });
    await p.goto(base + '/manage/st_swing');
    await p.waitForSelector('#mg-playing [data-match]');
    o.timerNone = await p.locator('#mg-playing').innerText();
    await S[2].getByRole('button', { name: '게임 시작하기' }).click();
    await p.waitForFunction(() => document.getElementById('mg-playing').innerText.includes('시간을 재고 있어요'));
    await p.getByRole('button', { name: '학생다 🏆 승리' }).click();
    if (shot) await p.screenshot({ path: shot + '/manage_swing.png', fullPage: true });
    await p.locator('#mg-playing [data-save]').click();
    await p.waitForSelector('[data-recent]');
    o.swing = await p.locator('[data-recent]').first().innerText();
  } catch (e) { o.fatal = String(e.stack || e); }
  console.log(JSON.stringify(o)); await b.close();
})();
