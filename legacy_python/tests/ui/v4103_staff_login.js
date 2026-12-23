// v4.10.3 담당 선생님 바로 로그인 QR·처음 비밀번호 화면 시험
const { chromium } = require('playwright');
const base = process.argv[2], shot = process.argv[3], qrUrl = process.argv[4] || '';
(async () => {
  const H = { 'X-CG': '1' }, o = { errors: [], overflow: {} };
  const b = await chromium.launch();
  const post = async (c, url, data) => (await c.request.post(base + url, { headers: H, data: data || {} })).json();
  const phone = () => b.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, deviceScaleFactor: 2 });
  const watch = (p, n) => p.on('pageerror', e => o.errors.push(n + ' ' + e));
  try {
    if (!qrUrl) {      // 1부: 관리자 표
      const adm = await b.newContext({ viewport: { width: 1360, height: 900 }, deviceScaleFactor: 2 });
      await post(adm, '/api/admin/setup', { password: 'teacher123', password2: 'teacher123' });
      await post(adm, '/api/admin/login', { password: 'teacher123' });
      await post(adm, '/api/admin/easy/mode', { mode: 'expert', password: 'teacher123' });
      const p = await adm.newPage(); watch(p, 'admin');
      await p.goto(base + '/admin');
      await p.waitForFunction(() => window.XStaff && window.XAdmin && window.XAdmin.go);
      await p.evaluate(() => window.XAdmin.go('staff'));
      await p.waitForSelector('#staff-table img');
      await p.waitForFunction(() => [...document.querySelectorAll('#staff-table img')].every(i => i.complete && i.naturalWidth));
      o.rows = await p.locator('#staff-table tbody tr').count();
      o.qrs = await p.locator('#staff-table [data-qr]').count();
      o.note = await p.locator('#staff-initial').innerText();
      await p.locator('#staff-initial').scrollIntoViewIfNeeded(); await p.evaluate(() => scrollBy(0, -120));
      await p.screenshot({ path: shot + '/admin_staff.png' });
      const row = p.locator('#staff-table tbody tr').filter({ has: p.getByAltText('보드게임 담당 선생님 바로 로그인 QR') });
      await row.locator('img').screenshot({ path: shot + '/thumb.png' });
      await row.locator('[data-qr]').click();
      await p.waitForSelector('#staff-qr-big img');
      await p.waitForFunction(() => document.querySelector('#staff-qr-big img').naturalWidth);
      await p.screenshot({ path: shot + '/admin_qr.png' });
      p.on('dialog', d => d.accept());
      const before = await p.locator('#staff-qr-big img').getAttribute('src');
      await p.locator('#staff-qr-new').click();
      await p.waitForFunction(s => document.querySelector('#staff-qr-big img').getAttribute('src') !== s, before);
      await p.waitForFunction(() => document.querySelector('#staff-qr-big img').naturalWidth);
      await p.locator('#staff-qr-big img').screenshot({ path: shot + '/big.png' });
      await p.goto(base + '/admin/print/staff');
      await p.screenshot({ path: shot + '/card.png' });
    } else {           // 2부: 담당 선생님 휴대폰
      const c = await phone(), p = await c.newPage(); watch(p, 'staff');
      await p.goto(base + qrUrl);
      await p.waitForSelector('#mg-playing', { state: 'attached' });
      o.home = await p.locator('body').innerText();
      o.url = p.url();
      await p.screenshot({ path: shot + '/phone_after_qr.png' });
      await p.goto(base + '/staff');                    // 다시 열어도 로그인 유지
      await p.waitForSelector('#mg-playing', { state: 'attached' });
      const c2 = await phone(), q = await c2.newPage(); watch(q, 'pin');
      const pin = async () => { for (const k of '1224') await q.locator('#login-pad').getByRole('button', { name: k, exact: true }).click(); };
      await q.goto(base + '/staff');
      await q.waitForSelector('#login-pad');
      await pin();
      await q.waitForSelector('[data-no]');
      o.choose = await q.locator('[data-no]').allInnerTexts();
      o.small = await q.evaluate(() => [...document.querySelectorAll('button')].filter(e => e.offsetParent && e.getBoundingClientRect().height < 48).map(e => e.innerText));
      for (const w of [320, 390, 430]) { await q.setViewportSize({ width: w, height: 844 }); o.overflow[w] = await q.evaluate(() => document.documentElement.scrollWidth) - w; }
      await q.setViewportSize({ width: 390, height: 844 });
      await q.screenshot({ path: shot + '/phone_choose.png', fullPage: true });
      await q.locator('[data-no]').filter({ hasText: '포켓볼 담당' }).click();
      await q.waitForSelector('#mg-playing', { state: 'attached' });
      o.pool = await q.locator('body').innerText();
      await c2.clearCookies();
      await q.goto(base + '/staff');                    // 이 휴대폰은 담당을 기억
      await q.waitForFunction(() => document.getElementById('login-title').textContent.includes('포켓볼 담당'));
      o.other = await q.locator('#login-other').isVisible();
      await q.screenshot({ path: shot + '/phone_pin.png' });
      await q.locator('#login-other').click();
      await q.waitForFunction(() => !document.getElementById('login-title').textContent.includes('포켓볼'));
      await pin();
      await q.waitForSelector('[data-no]');
      const c3 = await phone(), r = await c3.newPage(); watch(r, 'bad');
      await r.goto(base + '/staff?n=1#k=wrongwrongwrongwrong');
      await r.waitForSelector('#login-pad');
      o.bad = await r.locator('#login-msg').innerText();
    }
  } catch (e) { o.fatal = String(e); }
  console.log(JSON.stringify(o));
  await b.close();
})();
