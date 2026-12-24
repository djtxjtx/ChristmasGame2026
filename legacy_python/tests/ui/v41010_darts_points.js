// v4.10.10 다트 관리자 화면: 승리 포인트 직접 넣기 → 한도 안내 → 저장 → 최근 기록 고치기
const { chromium } = require('playwright');
const base = process.argv[2], shot = process.argv[3] || '';
(async () => {
  const H = { 'X-CG': '1' }, o = { errors: [], overflow: {} };
  const b = await chromium.launch();
  const post = async (c, url, data) => (await c.request.post(base + url, { headers: H, data: data || {} })).json();
  const phone = { viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, deviceScaleFactor: 2 };
  try {
    const adm = await b.newContext(phone);
    await post(adm, '/api/admin/setup', { password: 'teacher123', password2: 'teacher123' });
    await post(adm, '/api/admin/login', { password: 'teacher123' });
    const st = await b.newContext(phone);
    await post(st, '/api/signup', { name: '학생가', grade: '초4', pin: '1111' });
    const s = await st.newPage(); s.on('pageerror', e => o.errors.push('student ' + e));
    await s.goto(base + '/t/BOARD01');
    const p = await adm.newPage(); p.on('pageerror', e => o.errors.push('manage ' + e));
    await p.goto(base + '/manage/st_darts');
    const box = p.locator('#mg-playing'), inp = box.locator('.mg-points'), save = box.locator('[data-save]');
    await box.getByRole('button', { name: '학생가 🏆 승리' }).click();
    o.first = await inp.inputValue();
    await inp.fill('501');
    o.tooMuch = [await box.innerText(), await save.isDisabled()];
    await inp.fill('450');
    const other = await b.newContext(phone);           // 넣는 중에 다른 학생이 줄을 서서 화면이 새로 그려져도 그대로
    await post(other, '/api/signup', { name: '학생나', grade: '초4', pin: '1111' });
    await (await other.newPage()).goto(base + '/t/BOARD01');
    await p.waitForFunction(() => document.body.innerText.includes('줄 1명'));
    o.kept = [await inp.inputValue(), await inp.evaluate(e => e === document.activeElement)];
    if (shot) await p.screenshot({ path: shot + '/darts_points.png' });
    for (const w of [320, 390, 1180]) {
      await p.setViewportSize({ width: w, height: 844 });
      o.overflow[w] = await p.evaluate(() => document.documentElement.scrollWidth) - w;
    }
    await p.setViewportSize(phone.viewport);
    await save.click();
    const rec = p.locator('[data-recent]').first();
    await rec.waitFor();
    o.saved = await rec.innerText();
    await rec.getByRole('button', { name: '고치기' }).click();
    o.editValue = await rec.locator('.mg-points').inputValue();
    await rec.locator('.mg-points').fill('250');
    await rec.getByRole('button', { name: '이대로 고치기' }).click();
    await p.waitForFunction(() => /\+250/.test(document.querySelector('[data-recent]').innerText));
    o.fixed = true;
  } catch (e) { o.fatal = String(e); }
  await b.close();
  console.log(JSON.stringify(o));
})();
