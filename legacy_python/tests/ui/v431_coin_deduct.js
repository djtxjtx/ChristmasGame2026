/* v4.3.1~v4.3.2 관리자 코인 차감 창 UI 검사 (Chromium, 관리자 PC 1280px·태블릿 768px·휴대폰 375px 에뮬레이션 — 실기 아님).
 * 사용: node tests/ui/v431_coin_deduct.js http://127.0.0.1:8220 [스크린샷폴더] → 결과 JSON 한 줄 */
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
    const kids = [['김하늘', 60], ['이바다', 10], ['박구름', 30]];
    const stu = {};
    for (const [n, c] of kids) {
      const sr = await request.newContext({ baseURL: BASE });
      const r = await (await sr.post('/api/signup', { data: { name: n, grade: '초3', pin: '1111' } })).json();
      if (!r.ok) throw new Error('signup ' + JSON.stringify(r));
      await sr.dispose();
    }
    for (const s of (await (await adm.get('/api/admin/students')).json()).students) stu[s.name] = s.id;
    for (const [n, c] of kids) await adm.post('/api/admin/awards', { data: { student_ids: [stu[n]], coins: c, stars: 0, activity: '준비', request_key: 'uiprep' + stu[n] + 'xx' } });

    const ctx = await b.newContext({ viewport: { width: 1280, height: 800 } });
    const p = await ctx.newPage();
    p.on('pageerror', e => out.errors.push(e.message));
    p.on('dialog', d => d.accept());
    await p.request.post(BASE + '/api/admin/login', { data: { password: PW } });
    await p.addInitScript(() => { try { localStorage.setItem('xmas_admin_tab', 'students'); } catch (e) { } });
    await p.goto(BASE + '/admin');
    await p.waitForSelector('tr[data-sid] .dd-open');
    await p.click(`tr[data-sid="${stu['김하늘']}"] .dd-open`);
    await p.waitForSelector('#dd-amount');
    await sleep(100);
    out.head = await p.textContent('.dd-head');
    out.focus = await p.evaluate(() => document.activeElement && document.activeElement.id);
    out.inputmode = await p.getAttribute('#dd-amount', 'inputmode');
    await p.keyboard.type('17');
    out.prev17 = await p.textContent('#dd-preview');
    // 문자·소수점·음수·공백 차단
    await p.fill('#dd-amount', '');
    await p.keyboard.type('a.-5 2,x');
    out.typedBad = await p.inputValue('#dd-amount');
    // 붙여넣기 "1,000원" → 1000 → 잔액 초과 경고 + 버튼 비활성
    await p.fill('#dd-amount', '');
    await p.evaluate(() => {
      const el = document.getElementById('dd-amount');
      const dt = new DataTransfer(); dt.setData('text', '1,000원');
      el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }));
    });
    out.pasted = await p.inputValue('#dd-amount');
    out.warn = await p.evaluate(() => { const w = document.getElementById('dd-warn'); return w.hidden ? '' : w.textContent; });
    out.warnColor = await p.evaluate(() => getComputedStyle(document.getElementById('dd-warn')).color);
    out.goDisabledOver = await p.evaluate(() => document.getElementById('dd-go').disabled);
    // 빠른 버튼이 입력 칸을 채움
    await p.click('.dd-quick button:has-text("20")');
    out.quick = await p.inputValue('#dd-amount');
    out.goDisabled20 = await p.evaluate(() => document.getElementById('dd-go').disabled);
    // Enter: 사유 없으면 사유 칸으로
    await p.focus('#dd-amount');
    await p.keyboard.press('Enter');
    out.focusAfterEnter = await p.evaluate(() => document.activeElement && document.activeElement.id);
    await p.click('.dd-reason:has-text("규칙 위반")');
    await p.focus('#dd-amount');
    await p.keyboard.press('Enter');
    await p.waitForSelector('#dd-confirm');
    out.confirm = await p.textContent('.dd-confirm-text');
    out.overflow.modal1280 = await p.evaluate(() => { const b = document.querySelector('.dd-box'); return { sw: b.scrollWidth, cw: b.clientWidth, dsw: document.documentElement.scrollWidth, W: document.documentElement.clientWidth }; });
    if (SHOT) await p.screenshot({ path: SHOT + '/v431_confirm.png' });
    await p.click('#dd-yes');
    await p.waitForSelector('#dd-done');
    out.done = await p.textContent('#dd-done h3');
    await p.click('#dd-done .dd-undo');
    await sleep(500);
    out.undo = await p.textContent('#dd-done .dd-undo');
    await p.click('#dd-done button.primary');
    // 여러 명 차감: 체크 → 미리보기 표 → 학생별 금액 → 건너뛰기
    await sleep(600);
    for (const n of ['김하늘', '이바다', '박구름']) await p.check(`tr[data-sid="${stu[n]}"] .dd-pick`);
    await p.click('#dd-bulk');
    await p.waitForSelector('#dd-amount');
    await p.keyboard.type('20');
    out.rowDefaults = await p.$$eval('.dd-row-amt', e => e.map(x => x.value));
    out.rowWarn = await p.$$eval('.dd-row-after', e => e.map(x => x.textContent));
    await p.fill(`.dd-row-amt[data-sid="${stu['박구름']}"]`, '');
    await p.type(`.dd-row-amt[data-sid="${stu['박구름']}"]`, '5');
    out.rowWarn2 = await p.$$eval('.dd-row-after', e => e.map(x => x.textContent));
    out.shortShown = await p.evaluate(() => !document.querySelector('.dd-short').hidden);
    await p.check('input[name="dd-short"][value="skip"]');
    await p.click('.dd-reason:has-text("기타")');
    await p.keyboard.type('줄 서기 위반');
    await p.click('#dd-go');
    await p.waitForSelector('#dd-confirm');
    await p.click('#dd-yes');
    await p.waitForSelector('#dd-done');
    out.bulkDone = await p.textContent('#dd-done h3');
    out.bulkLines = await p.$$eval('#dd-done li', e => e.map(x => x.textContent));
    await p.click('#dd-done button.primary');
    // 태블릿·휴대폰: 숫자 키패드(inputmode=numeric) + 넘침 없음
    for (const [w, hgt] of [[768, 1024], [375, 740]]) {
      await p.setViewportSize({ width: w, height: hgt });
      await sleep(200);
      await p.click(`tr[data-sid="${stu['김하늘']}"] .dd-open`);
      await p.waitForSelector('#dd-amount');
      out.overflow['modal' + w] = await p.evaluate(() => { const b = document.querySelector('.dd-box'); return { sw: b.scrollWidth, cw: b.clientWidth, im: document.getElementById('dd-amount').getAttribute('inputmode') }; });
      if (SHOT) await p.screenshot({ path: SHOT + '/v431_modal_' + w + '.png' });
      await p.keyboard.press('Escape');
    }
    await p.setViewportSize({ width: 1280, height: 800 });
    // [코인 조정 기록] 탭
    await p.evaluate(() => XAdmin.go('coinlog'));
    await p.waitForSelector('#dd-today');
    out.today = await p.textContent('#dd-today');
    out.logRows = await p.$$eval('main table tbody tr', e => e.length);
    out.csvHref = await p.getAttribute('a.btn:has-text("CSV")', 'href');
    // 대시보드 KPI
    await p.evaluate(() => XAdmin.go('dash'));
    await p.waitForSelector('#kpi-deduct');
    out.kpi = await p.textContent('#kpi-deduct span');
    // 학생 [내 정보] 코인 내역에 차감 기록
    const sc = await b.newContext({ viewport: { width: 375, height: 740 }, isMobile: true, hasTouch: true });
    const sp = await sc.newPage();
    sp.on('pageerror', e => out.errors.push(e.message));
    await sp.request.post(BASE + '/api/login', { data: { name: '김하늘', pin: '1111' } });
    await sp.goto(BASE + '/me');
    await sp.waitForSelector('#me-ledger:not([hidden]) .led-row', { timeout: 5000 });
    out.meLedger = await sp.$$eval('.led-row', e => e.map(x => x.textContent));
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  }
  await b.close();
  console.log(JSON.stringify(out));
})();
