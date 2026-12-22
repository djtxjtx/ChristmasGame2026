/* v3.6 선물 교환 일괄 승인·수령 확인 — 관리자 화면 + 학생 [내 선물] + 수령 처리(키보드/스캐너 입력) + 웹캠 스모크.
 * 사용: node tests/ui/v36_orders_flow.js http://127.0.0.1:8173   → 마지막 줄에 결과 JSON.
 * ※ 에뮬레이션. 실제 USB 스캐너·실제 웹캠·실제 프린터·실제 스마트폰은 검증하지 않음. */
const { chromium } = require('playwright');
const BASE = process.argv[2] || 'http://127.0.0.1:8173', PW = 'teacher123';
const out = { errors: [], steps: {} };
const step = (k, v) => { out.steps[k] = v; };

async function student(b, name, grade, width) {
  const ctx = await b.newContext({ viewport: { width: width || 360, height: 740 }, hasTouch: true, isMobile: true });
  const p = await ctx.newPage();
  p.on('pageerror', e => out.errors.push(name + ': ' + e.message));
  const r = await (await p.request.post(BASE + '/api/signup', { data: { name, grade, pin: '1234' } })).json();
  if (!r.ok) throw new Error('signup ' + JSON.stringify(r));
  return { ctx, p, name };
}
async function gifts(s) { return (await (await s.p.request.get(BASE + '/api/shop/mygifts')).json()).gifts; }
async function layout(p) {
  return p.evaluate(() => {
    const cards = [...document.querySelectorAll('.mg-card.mg-approved')];
    return {
      approved: cards.length,
      codes: cards.map(c => c.querySelector('.mg-code').textContent),
      qr: cards.map(c => { const i = c.querySelector('.mg-qr'); const r = i.getBoundingClientRect(); return { w: Math.round(r.width), loaded: i.complete && i.naturalWidth > 0 }; }),
      show: cards.every(c => c.textContent.includes('선생님께 이 화면을 보여주세요')),
      noHScroll: document.documentElement.scrollWidth <= innerWidth,
      cardsFit: cards.every(c => c.getBoundingClientRect().right <= innerWidth + 0.5),
    };
  });
}

(async () => {
  const b = await chromium.launch({ args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream'] });
  try {
    const actx = await b.newContext({ viewport: { width: 1280, height: 900 } });
    const a = await actx.newPage();
    a.on('pageerror', e => out.errors.push('admin: ' + e.message));
    await a.request.post(BASE + '/api/admin/setup', { data: { password: PW } });
    await a.request.post(BASE + '/api/admin/login', { data: { password: PW } });
    const H = { headers: { 'X-CG': '1' } };
    await a.request.post(BASE + '/api/admin/shop', { ...H, data: { enabled: true } });   // v4.1.10: 상점 기본 끔 → 이 검사는 '상점 켬'에서 그대로
    await a.request.post(BASE + '/api/admin/products', { ...H, multipart: { name: '곰인형', price: '10', stock: '3', per_student_limit: '0' } });
    await a.request.post(BASE + '/api/admin/products', { ...H, multipart: { name: '사탕', price: '5', stock: '10', per_student_limit: '0' } });
    const prods = Object.fromEntries((await (await a.request.get(BASE + '/api/admin/products')).json()).products.map(p => [p.name, p.id]));
    const s1 = await student(b, '가나다', '초1', 320), s2 = await student(b, '라마바', '초5', 430), s3 = await student(b, '사아자', '중2', 360);
    const st = (await (await a.request.get(BASE + '/api/admin/students')).json()).students;
    const ids = st.map(s => s.id);
    const aw = await (await a.request.post(BASE + '/api/admin/awards', { ...H, data: { student_ids: ids, coins: 30, stars: 0, activity: '준비', request_key: 'uiv36key0001' } })).json();
    step('award', aw.ok);
    for (const [s, pid] of [[s1, prods['곰인형']], [s2, prods['곰인형']], [s3, prods['곰인형']], [s1, prods['사탕']], [s2, prods['사탕']]]) {
      const r = await (await s.p.request.post(BASE + '/api/shop/order', { data: { product_id: pid, qty: 1 } })).json();
      if (!r.ok) throw new Error('order ' + JSON.stringify(r));
      await new Promise(r => setTimeout(r, 30));
    }
    await a.request.post(BASE + '/api/admin/products/' + prods['곰인형'], { ...H, data: { stock: 2 } });   // 재고 2개로 줄임 → 마지막 곰인형은 실패해야 함

    // ---------- 일괄 승인: 확인 창 → 처리
    await a.goto(BASE + '/admin');
    await a.click('nav button:has-text("교환 승인")');
    await a.waitForSelector('#ord-select-all:not([disabled])');
    await a.waitForSelector('.ord-tbl tbody tr[data-id]');
    await a.click('#ord-select-all');
    step('selN', await a.textContent('#ord-sel-n'));
    await a.click('#ord-approve-sel');
    await a.waitForSelector('#ord-preview');
    step('preview', { count: await a.textContent('#pv-count'), coins: await a.textContent('#pv-coins'),
      rows: await a.$$eval('#ord-preview tbody tr', trs => trs.map(t => [...t.children].map(td => td.textContent))) });
    const coinsBefore = (await (await s3.p.request.get(BASE + '/api/me/status')).json()).me.coins_balance;
    step('noDeductOnPreview', coinsBefore === 30);
    await a.dblclick('#ord-confirm-approve');   // 더블 클릭해도 한 번만
    await a.waitForSelector('#ord-result-text');
    step('approveResult', await a.textContent('#ord-result-text'));
    step('balances', await Promise.all([s1, s2, s3].map(async s => (await (await s.p.request.get(BASE + '/api/me/status')).json()).me.coins_balance)));

    // ---------- 일괄 거절: 사유 프리셋
    await a.waitForSelector('#ord-select-all:not([disabled])');
    await a.click('#ord-select-all');
    await a.click('#ord-reject-sel');
    await a.click('.ord-presets button:has-text("품절")');
    await a.click('#ord-confirm-reject');
    await a.waitForFunction(() => (document.getElementById('ord-result-text') || {}).textContent === '거절 1건');
    step('rejectResult', await a.textContent('#ord-result-text'));
    const g3 = await gifts(s3);
    step('rejectReasonStudent', g3.filter(g => g.status === 'rejected').map(g => g.reason));
    const n3 = (await (await s3.p.request.get(BASE + '/api/me/status')).json()).notifications;
    step('rejectReasonNotice', n3.filter(n => n.status === 'rejected').map(n => n.reason));

    // ---------- 학생 [내 선물] (320 · 430px)
    await s1.p.goto(BASE + '/shop'); await s2.p.goto(BASE + '/shop'); await s3.p.goto(BASE + '/shop');
    await s1.p.waitForSelector('.mg-card.mg-approved .mg-qr');
    await s2.p.waitForSelector('.mg-card.mg-approved .mg-qr');
    await s1.p.waitForFunction(() => [...document.querySelectorAll('.mg-qr')].every(i => i.complete && i.naturalWidth > 0));
    await s2.p.waitForFunction(() => [...document.querySelectorAll('.mg-qr')].every(i => i.complete && i.naturalWidth > 0));
    step('student320', await layout(s1.p));
    step('student430', await layout(s2.p));
    await s3.p.waitForSelector('.mg-card.mg-rejected');
    step('student3Reason', await s3.p.textContent('.mg-card.mg-rejected .mg-reason'));
    if (process.env.UI_SHOT_DIR) {
      await s1.p.screenshot({ path: process.env.UI_SHOT_DIR + '/v36_mygifts_320.png', fullPage: true });
      await a.screenshot({ path: process.env.UI_SHOT_DIR + '/v36_admin_orders.png', fullPage: true });
    }
    const c1 = (await gifts(s1)).filter(g => g.status === 'approved').map(g => g.code);
    const c2 = (await gifts(s2)).filter(g => g.status === 'approved').map(g => g.code);
    step('codes', { c1, c2, unique: new Set([...c1, ...c2]).size === 4 && [...c1, ...c2].every(c => /^\d{5}$/.test(c)) });

    // ---------- 수령 처리: 키보드(스캐너처럼) 입력 + Enter
    await a.click('[data-sub="pickup"]');
    await a.waitForSelector('#pk-input');
    await a.waitForTimeout(100);
    step('focused', await a.evaluate(() => document.activeElement && document.activeElement.id));
    await a.keyboard.type(c1[0]); await a.keyboard.press('Enter');
    await a.waitForSelector('#pk-card:not([hidden])');
    step('lookupCard', await a.textContent('#pk-card .pk-who') + ' / ' + await a.textContent('#pk-card .pk-what'));
    await a.keyboard.press('Enter');                              // 조회된 상태에서 Enter → 수령 완료
    await a.waitForFunction(() => document.getElementById('pk-msg').textContent.includes('✅ 수령 완료'));
    step('afterEnter', { msg: await a.textContent('#pk-msg'), value: await a.inputValue('#pk-input'), focused: await a.evaluate(() => document.activeElement.id) });
    await a.keyboard.type(c1[1]); await a.keyboard.press('Enter');  // 같은 번호 두 번 스캔 → 완료
    await a.keyboard.type(c1[1]); await a.keyboard.press('Enter');
    await a.waitForFunction(() => document.querySelectorAll('#pk-log li.ok').length === 2);
    await a.keyboard.type(c1[0]); await a.keyboard.press('Enter');  // 이미 받은 선물
    await a.waitForFunction(() => document.getElementById('pk-msg').textContent.includes('이미 받은'));
    step('already', await a.textContent('#pk-msg'));
    await a.keyboard.type('00000'); await a.keyboard.press('Enter');
    await a.waitForFunction(() => document.getElementById('pk-msg').textContent.includes('찾을 수 없습니다'));
    step('notFound', await a.textContent('#pk-msg'));
    // 빠른 연속 스캔: 두 번호를 기다림 없이 연달아 입력
    await a.check('#pk-fast');
    step('focusAfterCheckbox', await a.evaluate(() => document.activeElement.id));
    await a.keyboard.type(c2[0] + '\n' + c2[1] + '\n', { delay: 5 });
    await a.waitForFunction(() => document.querySelectorAll('#pk-log li.ok').length === 4, null, { timeout: 10000 });
    step('rapidLog', await a.$$eval('#pk-log li', l => l.map(x => x.textContent.replace(/^\S+\s+\S*\s*/, ''))));
    await a.uncheck('#pk-fast');
    step('unpickedAfter', (await (await a.request.get(BASE + '/api/admin/pickup/unpicked')).json()).rows.length);
    step('balancesAfterPickup', await Promise.all([s1, s2].map(async s => (await (await s.p.request.get(BASE + '/api/me/status')).json()).me.coins_balance)));

    // 학생 화면: 폴링으로 "받았어요 ✅"
    await s1.p.waitForFunction(() => document.querySelectorAll('.mg-card.mg-delivered').length === 2, null, { timeout: 15000 });
    step('studentDelivered', await s1.p.$$eval('.mg-card.mg-delivered .mg-done', l => l.map(x => x.textContent)));

    // ---------- 미수령 목록 · 대시보드
    await a.click('[data-sub="unpicked"]');
    await a.waitForSelector('#ord-unpicked');
    step('unpickedRows', await a.$$eval('#ord-unpicked tr', l => l.length));
    await a.click('nav button:has-text("대시보드")');
    await a.waitForSelector('#kpi-unpicked');
    step('kpiUnpicked', await a.textContent('#kpi-unpicked'));

    // ---------- 교환 신청 마감: 학생 배너·버튼, 서버 거부
    await a.request.post(BASE + '/api/admin/event', { ...H, data: { action: 'close_shop' } });
    await s3.p.reload();
    await s3.p.waitForSelector('#shop-closed:not([hidden])');
    step('closedBanner', await s3.p.textContent('#shop-closed'));
    await s3.p.waitForSelector('.product button');
    step('closedBtns', await s3.p.$$eval('.product button', l => l.map(x => [x.textContent, x.disabled])));
    step('closedApi', (await (await s3.p.request.post(BASE + '/api/shop/order', { data: { product_id: prods['사탕'], qty: 1 } })).json()).error);
    step('closedNoHScroll', await s3.p.evaluate(() => document.documentElement.scrollWidth <= innerWidth));

    // ---------- 단독 수령 화면 (선생님 휴대폰 크기) + 웹캠 스모크(가짜 카메라)
    const tctx = await b.newContext({ viewport: { width: 390, height: 800 } });
    await tctx.addCookies(await actx.cookies());
    const t = await tctx.newPage();
    t.on('pageerror', e => out.errors.push('pickup page: ' + e.message));
    await t.goto(BASE + '/admin/pickup');
    await t.waitForSelector('#pk-input');
    await t.waitForTimeout(100);
    step('standaloneFocus', await t.evaluate(() => document.activeElement.id));
    step('standaloneNoHScroll', await t.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await t.click('#pk-cam-btn');
    await t.waitForFunction(() => document.getElementById('pk-cam-btn').textContent.includes('끄기') || document.getElementById('pk-msg').className.includes('err'), null, { timeout: 10000 });
    step('webcamFake', { btn: await t.textContent('#pk-cam-btn'), jsQR: await t.evaluate(() => typeof window.jsQR), msg: await t.textContent('#pk-msg') });
    await t.click('#pk-cam-btn');
    // 카메라 권한 거부 흉내
    const dctx = await b.newContext({ viewport: { width: 390, height: 800 } });
    await dctx.addCookies(await actx.cookies());
    await dctx.addInitScript(() => { navigator.mediaDevices.getUserMedia = () => Promise.reject(Object.assign(new Error('denied'), { name: 'NotAllowedError' })); });
    const d = await dctx.newPage();
    await d.goto(BASE + '/admin/pickup');
    await d.click('#pk-cam-btn');
    await d.waitForFunction(() => document.getElementById('pk-msg').className.includes('err'));
    step('webcamDenied', { msg: await d.textContent('#pk-msg'), focused: await d.evaluate(() => document.activeElement.id) });
    // 인쇄 페이지
    const pr = await a.request.get(BASE + '/admin/print/unpicked');
    step('printStatus', pr.status());
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  }
  await b.close();
  console.log(JSON.stringify(out));
})();
