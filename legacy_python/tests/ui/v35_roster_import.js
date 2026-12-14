/* v3.5 관리자 [명단으로 한꺼번에 등록] 화면 검사 (Chromium 데스크톱):
 * CSV 업로드 → 미리보기(빨간 오류 줄) → 오류 칸 인라인 수정 → 다시 검사 → [등록] → "등록 n명 / 건너뜀 n명 / 오류 n명"
 * → 결과 파일 링크 → 학생 표 [로그인 카드 다시 발급] 버튼 → 로그인 카드 인쇄(모두 선택) → 설정 탭 스위치. 결과 JSON 출력. */
const { chromium } = require('playwright');
const BASE = process.argv[2] || 'http://127.0.0.1:8168', PW = 'teacher123';
(async () => {
  const out = { errors: [] };
  const b = await chromium.launch();
  try {
    const stu = await b.newContext();
    await stu.request.post(BASE + '/api/signup', { data: { name: '기존학생', grade: '초3', pin: '1357' } });
    const ctx = await b.newContext({ viewport: { width: 1280, height: 900 } });
    const p = await ctx.newPage();
    p.on('pageerror', e => out.errors.push(e.message));
    p.on('dialog', d => d.accept());
    await p.request.post(BASE + '/api/admin/setup', { data: { password: PW } });
    await p.request.post(BASE + '/api/admin/login', { data: { password: PW } });
    await p.goto(BASE + '/admin');
    await p.click('#nav button:has-text("학생")');
    await p.waitForSelector('#roster-open');
    await p.click('#roster-open');
    const csv = '﻿이름,학년,비밀번호(선택)\n기존학생,초5,\n새학생일,초2,\n새학생이,초9,\n새학생삼,중1,4826\n<img src=x onerror="window.__xss=1">,초1,\n';
    await p.setInputFiles('#roster-file', { name: 'roster.csv', mimeType: 'text/csv', buffer: Buffer.from(csv, 'utf-8') });
    await p.waitForSelector('#roster-summary');
    out.before = await p.evaluate(() => ({
      rows: document.querySelectorAll('tr.rr-row').length,
      err: document.querySelectorAll('tr.rr-err').length,
      skip: document.querySelectorAll('tr.rr-skip').length,
      ok: document.querySelectorAll('tr.rr-ok').length,
      errBg: (() => { const r = document.querySelector('tr.rr-err'); return r ? getComputedStyle(r).backgroundColor : ''; })(),
      badInputs: document.querySelectorAll('input.rr-bad').length,
      summary: document.getElementById('roster-summary').textContent,
      registered: null
    }));
    out.notRegisteredYet = (await (await p.request.get(BASE + '/api/admin/students')).json()).students.length === 1;
    // 빨간 줄(학년 초9) 인라인 수정 → change 이벤트로 다시 검사
    const gradeInputs = await p.$$('input.rr-grade');
    let fixed = false;
    for (const gi of gradeInputs) {
      if ((await gi.inputValue()) === '초9') { await gi.fill('초4'); await gi.press('Tab'); fixed = true; break; }
    }
    out.fixed = fixed;
    await p.waitForFunction(() => document.querySelectorAll('tr.rr-err').length === 1);
    await p.click('#roster-revalidate');
    await p.waitForTimeout(300);
    out.after = await p.evaluate(() => ({
      err: document.querySelectorAll('tr.rr-err').length, ok: document.querySelectorAll('tr.rr-ok').length,
      registerLabel: document.getElementById('roster-register').textContent
    }));
    await p.click('#roster-register');
    await p.waitForSelector('#roster-result-msg', { timeout: 30000 });
    out.resultMsg = await p.textContent('#roster-result-msg');
    out.resultLinks = await p.$$eval('#roster-result a', as => as.map(a => a.getAttribute('href')));
    const students = (await (await p.request.get(BASE + '/api/admin/students')).json()).students;
    out.registered = students.map(s => s.name + ':' + s.grade).sort();
    out.xss = await p.evaluate(() => window.__xss === undefined && !document.querySelector('#main img[src="x"]'));
    // 학생 표의 [로그인 카드 다시 발급]
    await p.waitForSelector('.roster-reissue');
    out.reissueButtons = await p.$$eval('.roster-reissue', x => x.length);
    // 로그인 카드: 모두 선택 → 인쇄 창
    await p.waitForSelector('#roster-card-list input[type=checkbox]');
    await p.check('#roster-card-all');
    const [popup] = await Promise.all([ctx.waitForEvent('page'), p.click('#roster-print-selected')]);
    await popup.waitForLoadState();
    out.cards = await popup.$$eval('.lc', x => x.length);
    out.cardPages = await popup.$$eval('section.page', x => x.length);
    out.loginQrImgs = await popup.$$eval('img.login-qr', x => x.filter(i => i.complete && i.naturalWidth > 0).length);
    // 설정 탭 스위치
    await p.click('#nav button:has-text("설정")');
    await p.waitForSelector('#roster-sw-login_qr_enabled');
    out.settingsSwitches = await p.evaluate(() => ({
      loginQr: document.getElementById('roster-sw-login_qr_enabled').checked,
      signup: document.getElementById('roster-sw-allow_signup').checked
    }));
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  }
  await b.close();
  console.log(JSON.stringify(out));
})();
