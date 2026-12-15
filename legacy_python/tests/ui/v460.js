/* v4.6.0~v4.6.3 담당 선생님 휴대폰 화면(/staff) UI 검사 — Chromium 에뮬레이션(320/375/430px, 글자 130%·160%, 아주 크게, 가로 화면).
 * 실제 Android Chrome·iPhone Safari·실제 키보드·소리·진동·화면 켜짐 유지는 미검증.
 * 사용: node tests/ui/v460.js http://127.0.0.1:8270 [스크린샷폴더] → 결과 JSON 한 줄 */
const { chromium, request } = require('playwright');
const BASE = process.argv[2], SHOT = process.argv[3] || '', PW = 'teacher123';
const sleep = ms => new Promise(r => setTimeout(r, ms));
const BANNED = ['스와이프', '길게 누르', '두 번 누르', '세션', '토큰', 'API', '동기화', '키보드'];

/* 담당 화면 기준: 글자 22px·버튼 72px(아래 큰 버튼 88px·이름 카드 88px·숫자판 80px)·버튼 글자 26px·대비 7:1·가로 넘침 없음 */
function staffAudit(banned) {
  const vis = e => { const r = e.getBoundingClientRect(); const s = getComputedStyle(e); return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none'; };
  const parse = c => { const m = c.match(/rgba?\(([^)]+)\)/); if (!m) return [255, 255, 255, 1]; const p = m[1].split(',').map(Number); return [p[0], p[1], p[2], p.length > 3 ? p[3] : 1]; };
  const lum = c => { const f = v => { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }; return 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2]); };
  const bgOf = e => { for (let x = e; x; x = x.parentElement) { const c = parse(getComputedStyle(x).backgroundColor); if (c[3] > 0.5) return c; } return [255, 255, 255, 1]; };
  const root = parseFloat(getComputedStyle(document.documentElement).fontSize) / 16;   // 글자 크기 설정 배율
  const out = { small: [], lowContrast: [], shortBtn: [], btnText: [], banned: [], overflow: document.documentElement.scrollWidth > innerWidth + 1, minRatio: 99, clipped: [] };
  const scope = [...document.querySelectorAll('.top, #net:not([hidden]), #app, #bottom:not([hidden]), #layer:not([hidden])')];
  scope.forEach(r => r.querySelectorAll('*').forEach(e => {
    if (!vis(e)) return;
    const own = [...e.childNodes].some(n => n.nodeType === 3 && n.textContent.trim());
    const s = getComputedStyle(e);
    if (own) {
      if (parseFloat(s.fontSize) < 21.5 * Math.min(root, 1)) out.small.push(e.textContent.trim().slice(0, 20) + ':' + s.fontSize);
      const fg = parse(s.color), bg = bgOf(e);
      const L1 = lum(fg), L2 = lum(bg), ratio = (Math.max(L1, L2) + 0.05) / (Math.min(L1, L2) + 0.05);
      out.minRatio = Math.min(out.minRatio, ratio);
      if (ratio < 7) out.lowContrast.push(e.textContent.trim().slice(0, 20) + ':' + ratio.toFixed(2));
      if (e.scrollWidth > e.clientWidth + 1 && s.overflowX !== 'visible' && e.tagName !== 'INPUT') out.clipped.push(e.textContent.trim().slice(0, 20));
    }
    if (e.tagName === 'BUTTON') {
      const rc = e.getBoundingClientRect();
      const need = e.closest('#bottom') ? 87.5 : e.classList.contains('name-card') ? 87.5 : e.closest('.pad') ? 79.5 : 71.5;
      if (rc.height < need || rc.width < 71.5) out.shortBtn.push(e.textContent.trim().slice(0, 20) + ':' + Math.round(rc.height));
      if (e.classList.contains('btn') || e.classList.contains('chip') || e.classList.contains('back')) {
        if (parseFloat(s.fontSize) < 25.5 || parseInt(s.fontWeight, 10) < 700) out.btnText.push(e.textContent.trim().slice(0, 20) + ':' + s.fontSize);
      }
      if (rc.right > innerWidth + 1 || rc.left < -1) out.clipped.push('btn-out:' + e.textContent.trim().slice(0, 20));
    }
  }));
  document.querySelectorAll('.name-card .n').forEach(n => { if (vis(n) && parseFloat(getComputedStyle(n).fontSize) < 27.5) out.small.push('name:' + n.textContent); });
  const text = scope.map(x => x.innerText).join('\n');
  banned.forEach(w => { if (text.includes(w)) out.banned.push(w); });
  return out;
}

(async () => {
  const out = { errors: [], checks: {}, audits: {} };
  const C = out.checks;
  const b = await chromium.launch();
  try {
    const adm = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    await adm.post('/api/admin/settings', { data: { mode: 'free' } });
    const list = (await (await adm.get('/api/admin/staff')).json()).staff;
    const idOf = no => list.filter(r => r.no === no)[0].id;
    const reg = async (no, name, pin) => (await (await adm.post('/api/admin/staff/' + idOf(no), { data: { name: name, pin: pin } })).json());
    C.reg = [(await reg(1, '김마켓', '3030')).ok, (await reg(4, '박다트', '4821')).ok, (await reg(7, '최테이블', '2468')).ok];

    const students = {};
    async function student(name) {
      const r = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
      const j = await (await r.post('/api/signup', { data: { name: name, grade: '초3', pin: '1111' } })).json();
      if (!j.ok) out.errors.push('signup ' + name + ': ' + JSON.stringify(j));
      students[name] = r;
      return r;
    }
    const st = (r, sid, action, data) => r.post('/api/stations/' + sid + '/' + action, { data: data || {} }).then(x => x.json());
    for (const n of ['김하늘', '이도윤', '김하준', '박서준', '최유나', '정민호']) await student(n);

    async function staffPage(no, pin, vp, opts) {
      const ctx = await b.newContext(Object.assign({ viewport: vp || { width: 375, height: 740 }, hasTouch: true, isMobile: true, locale: 'ko-KR' }, opts || {}));
      const p = await ctx.newPage();
      p.on('pageerror', e => out.errors.push('staff' + no + ': ' + e.message));
      await p.goto(BASE + '/staff?n=' + no);
      await p.waitForSelector('#login-pad');
      await p.waitForFunction(() => /선생님, 비밀번호/.test(document.getElementById('login-title').textContent));
      const title = await p.textContent('#login-title');
      for (const d of pin) await p.locator('#login-pad button', { hasText: new RegExp('^' + d + '$') }).click();
      return { ctx, p, title };
    }
    const bottomText = p => p.evaluate(() => { const b = document.getElementById('bottom'); return b.hidden ? '' : b.innerText.replace(/\s+/g, ' ').trim(); });
    const waitBottom = (p, re, ms) => p.waitForFunction(r => new RegExp(r).test(document.getElementById('bottom').innerText), re.source, { timeout: ms || 8000 });

    // ================================================================ 1. 한 게임 담당(다트) 로그인·7가지 상태·결과 두 단계
    const A = await staffPage(4, '4821');
    const p = A.p;
    C.loginTitle = A.title;
    C.padBtnH = await p.$$eval('#login-pad button', xs => Math.min.apply(null, xs.map(x => x.getBoundingClientRect().height)));
    out.audits.login375 = await p.evaluate(staffAudit, BANNED);
    await p.waitForSelector('text=첫 화면에 추가해 두세요');
    C.firstGuide = await p.$$eval('#layer .cap', xs => xs.map(x => x.textContent));
    out.audits.firstGuide = await p.evaluate(staffAudit, BANNED);
    await p.click('text=다음에 할게요');
    await p.waitForSelector('#game-title');
    C.gameTitle = await p.textContent('#game-title');
    C.who = await p.textContent('#who');
    C.backBtn = await p.textContent('#btn-home');
    C.cookie = (await A.ctx.cookies()).filter(c => c.name === 'xmas_staff').map(c => ({ httpOnly: c.httpOnly, persistent: c.expires > 0 }))[0];
    C.wake = await p.evaluate(() => ({ api: 'wakeLock' in navigator, held: !!window.__staffState.wake, noWake: window.__staffState.noWake }));
    const S1 = C.states = {};
    S1.free = await bottomText(p);
    out.audits.free = await p.evaluate(staffAudit, BANNED);
    await st(students['김하늘'], 'st_darts', 'join');
    await waitBottom(p, /학생이 (왔어요|오고 있어요)/);
    await st(students['이도윤'], 'st_darts', 'join');
    await waitBottom(p, /김하늘, 이도윤 학생이 왔어요/);
    S1.coming = await bottomText(p);
    C.comingBtnH = await p.$eval('#btn-now', e => e.getBoundingClientRect().height);
    C.comingBtnW = await p.$eval('#btn-now', e => e.getBoundingClientRect().width / innerWidth);
    out.audits.coming = await p.evaluate(staffAudit, BANNED);
    // 누르는 즉시 눌린 모양 + "하는 중…" (중복 누름 막기)
    await p.click('#btn-now');
    await waitBottom(p, /경기 끝/);
    S1.playing = await bottomText(p);
    out.audits.playing = await p.evaluate(staffAudit, BANNED);
    await st(students['김하늘'], 'st_darts', 'call', { kind: 'finish' });
    await p.waitForSelector('#btn-call-ok', { timeout: 8000 });   // 학생 호출 → 전체 화면 알림
    C.callText = await p.textContent('#call-text');
    C.callCue = await p.evaluate(() => window.__staffCue.filter(x => x.cue === 'call').length);
    out.audits.callAlert = await p.evaluate(staffAudit, BANNED);
    await p.click('#btn-call-ok');
    await waitBottom(p, /결과 입력하기/);
    S1.result_wait = await bottomText(p);
    C.blink = await p.$eval('#btn-now', e => e.classList.contains('blink'));
    out.audits.resultWait = await p.evaluate(staffAudit, BANNED);
    // 결과 1단계
    await p.click('#btn-now');
    await p.waitForSelector('#pick-list .name-card');
    C.resultQ = await p.textContent('#result-q');
    C.nextDisabled0 = await p.$eval('#btn-next', e => e.disabled);
    C.nameCardH = await p.$$eval('#pick-list .name-card', xs => Math.min.apply(null, xs.map(x => x.getBoundingClientRect().height)));
    await p.click('#pick-list .name-card >> text=김하늘');
    C.pickClasses = await p.$$eval('#pick-list .name-card', xs => xs.map(x => x.className + '|' + x.querySelector('.tagline').textContent));
    C.nextDisabled1 = await p.$eval('#btn-next', e => e.disabled);
    out.audits.result1 = await p.evaluate(staffAudit, BANNED);
    // 고르는 중 뒤로 가기 → 확인
    await p.goBack();
    await p.waitForSelector('text=고르던 결과가 지워져요. 나갈까요?');
    C.backConfirm = true;
    await p.click('text=계속 고르기');
    C.stillPicked = await p.$$eval('#pick-list .name-card.win', xs => xs.length);
    // [기타 → 참가 안 한 학생 빼기] 있는지
    await p.click('#btn-other');
    C.otherItems = await p.$$eval('#layer button', xs => xs.map(x => x.textContent));
    out.audits.other = await p.evaluate(staffAudit, BANNED);
    await p.click('#layer >> text=닫기');
    await p.click('#btn-next');
    await p.waitForSelector('#result-sum');
    C.sum = await p.$$eval('#result-sum p', xs => xs.map(x => x.textContent));
    C.step2Btns = await p.$$eval('#app .row button', xs => xs.map(x => [x.textContent, Math.round(x.getBoundingClientRect().top)]));
    out.audits.result2 = await p.evaluate(staffAudit, BANNED);
    // 저장 실패(연결 끊김) → 고른 것 그대로 + [다시 저장] · 노란 띠
    await A.ctx.setOffline(true);
    await p.click('#btn-save');
    await p.waitForSelector('#save-err');
    C.saveErr = await p.textContent('#save-err');
    C.saveRetry = await p.textContent('#btn-save');
    C.netStrip = await p.evaluate(() => { const n = document.getElementById('net'); return n.hidden ? '' : n.textContent; });
    out.audits.offline = await p.evaluate(staffAudit, BANNED);
    await A.ctx.setOffline(false);
    await p.click('#btn-save');
    await p.waitForSelector('#saved');
    C.saved = await p.textContent('#saved');
    C.savedCue = await p.evaluate(() => window.__staffCue.filter(x => x.cue === 'ok').length);
    await p.waitForSelector('#game-title', { timeout: 5000 });   // 2초 뒤 게임 화면
    C.netAfter = await p.evaluate(() => document.getElementById('net').hidden);
    await p.waitForSelector('#btn-undo');
    C.undoBtn = await p.textContent('#btn-undo');
    S1.after = await bottomText(p);   // 다트: 정리 0분 → 비어 있음
    // 잠시 멈춤 → 다시 열기
    await p.click('#btn-other');
    await p.click('#layer >> text=⏸ 잠시 멈춤');
    await waitBottom(p, /다시 열기/);
    S1.paused = await bottomText(p);
    await p.click('#btn-now');
    await waitBottom(p, /^(?!.*다시 열기)/);
    // 글자 크기 [아주 크게] + 휴대폰 글자 130%·160% + 폭 320/430 + 가로 화면
    await p.click('#btn-other');
    await p.click('#fs-xlarge');
    C.fsAttr = await p.evaluate(() => document.documentElement.getAttribute('data-fs'));
    await p.click('#layer >> text=닫기');
    out.audits.xlarge375 = await p.evaluate(staffAudit, BANNED);
    await p.evaluate(() => { localStorage.setItem('staff_fs', 'normal'); document.documentElement.setAttribute('data-fs', 'normal'); });
    for (const w of [320, 430]) {
      await p.setViewportSize({ width: w, height: 760 });
      await sleep(200);
      out.audits['game' + w] = await p.evaluate(staffAudit, BANNED);
    }
    await p.setViewportSize({ width: 375, height: 740 });
    for (const sc of [130, 160]) {   // 휴대폰 글꼴 크기(시스템 설정) 흉내: 기본 글자 크기를 키움
      await p.evaluate(v => { document.documentElement.style.fontSize = v + '%'; }, sc);
      await sleep(200);
      out.audits['font' + sc] = await p.evaluate(staffAudit, BANNED);
      C['bottomVisible' + sc] = await p.evaluate(() => { const r = document.getElementById('bottom').getBoundingClientRect(); return r.bottom <= innerHeight + 1 && r.height < innerHeight * 0.7; });
    }
    await p.evaluate(() => { document.documentElement.style.fontSize = ''; });
    await p.setViewportSize({ width: 740, height: 375 });
    await sleep(200);
    out.audits.landscape = await p.evaluate(staffAudit, BANNED);
    await p.setViewportSize({ width: 375, height: 740 });
    // 도움말: 그림 3장 + [🔊 읽어 주기]
    await p.click('#btn-other');
    await p.click('#layer >> text=도움말');
    C.helpPics = await p.$$eval('#layer .pic', xs => xs.length);
    C.helpRead = !!(await p.$('#btn-read'));
    await p.click('#layer >> text=닫기');
    if (SHOT) await p.screenshot({ path: SHOT + '/v460_staff_game.png' });
    // 호출 30초마다 최대 3번 — 시계를 앞당겨 확인
    await p.clock.install();
    await st(students['이도윤'], 'st_darts', 'join');
    await st(students['김하준'], 'st_darts', 'join');
    await p.clock.fastForward(4000);
    await waitBottom(p, /경기 시작|경기 끝/);
    let t = await bottomText(p);
    if (/경기 시작/.test(t)) { await p.click('#btn-now'); await p.clock.fastForward(4000); }
    await st(students['이도윤'], 'st_darts', 'call', { kind: 'help' });
    await p.clock.fastForward(3500);
    await p.waitForSelector('#btn-call-ok', { timeout: 8000 });
    const c0 = await p.evaluate(() => window.__staffCue.filter(x => x.cue === 'call').length);
    await p.clock.fastForward(30500);
    const c1 = await p.evaluate(() => window.__staffCue.filter(x => x.cue === 'call').length);
    await p.clock.fastForward(30500);
    const c2 = await p.evaluate(() => window.__staffCue.filter(x => x.cue === 'call').length);
    await p.clock.fastForward(30500);
    const c3 = await p.evaluate(() => window.__staffCue.filter(x => x.cue === 'call').length);
    C.callRepeats = [c1 - c0 + 1, c2 - c0 + 1, c3 - c0 + 1];   // 첫 울림 포함 누적 횟수
    await p.click('#btn-call-ok');
    await p.clock.fastForward(4000);
    C.callGone = !(await p.$('#btn-call-ok'));
    // 세션 유지: 새 페이지(브라우저 다시 열기 흉내)에서 바로 화면
    const p2 = await A.ctx.newPage();
    await p2.goto(BASE + '/staff?n=4');
    await p2.waitForSelector('#game-title', { timeout: 8000 });
    C.relogin = !(await p2.$('#login-pad'));
    await p2.close();
    await A.ctx.close();

    // ================================================================ 2. 여러 게임 담당(테이블) — 카드 급한 순서 · 누르는 동안 순서 고정
    const B = await staffPage(7, '2468');
    const q = B.p;
    await q.waitForSelector('text=다음에 할게요');
    await q.click('text=다음에 할게요');
    await q.waitForSelector('section.card');
    await st(students['박서준'], 'st_turtle', 'join');   // 거북이 = 학생 오는 중
    await q.waitForFunction(() => document.querySelector('#app section.card[data-card="st_turtle"]') && document.querySelector('#app section.card[data-card]:not([data-card="market"])').getAttribute('data-card') === 'st_turtle', null, { timeout: 8000 });
    C.order1 = await q.$$eval('#app section.card', xs => xs.map(x => x.getAttribute('data-card')));
    out.audits.cards = await q.evaluate(staffAudit, BANNED);
    // 누르는 중: 젠가를 결과 기다림으로 바꿔도 순서 그대로
    await q.evaluate(() => document.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true })));
    await st(students['최유나'], 'st_jenga', 'join');
    await st(students['정민호'], 'st_jenga', 'join');
    await st(students['최유나'], 'st_jenga', 'start');
    await st(students['최유나'], 'st_jenga', 'call', { kind: 'finish' });
    await sleep(4000);
    C.orderHeld = await q.$$eval('#app section.card', xs => xs.map(x => x.getAttribute('data-card')));
    const alertUp = await q.$('#btn-call-ok');
    if (alertUp) { await q.click('#btn-call-ok'); await q.waitForSelector('#game-title'); await q.click('#btn-home'); await q.waitForSelector('section.card'); }
    await q.evaluate(() => document.dispatchEvent(new PointerEvent('pointerup', { bubbles: true })));
    await sleep(4500);
    C.order2 = await q.$$eval('#app section.card', xs => xs.map(x => x.getAttribute('data-card')));
    C.waitCard = await q.$eval('#app section.card[data-card="st_jenga"]', e => ({ red: e.classList.contains('wait'), text: e.innerText }));
    // 카드 안 버튼 → 결과 입력 → 젠가는 "진 사람"
    await q.click('#app section.card[data-card="st_jenga"] button.go');
    await q.waitForSelector('#pick-list');
    C.jengaQ = await q.textContent('#result-q');
    await q.click('#pick-list .name-card >> text=정민호');
    C.jengaPick = await q.$$eval('#pick-list .name-card', xs => xs.map(x => x.querySelector('.n').textContent + ':' + x.querySelector('.tagline').textContent));
    await q.click('#btn-next');
    await q.waitForSelector('#result-sum');
    C.jengaSum = await q.$$eval('#result-sum p', xs => xs.map(x => x.textContent));
    await q.click('#btn-save');
    await q.waitForSelector('#saved');
    await q.waitForSelector('section.card', { timeout: 5000 });
    await q.click('#app section.card[data-card="st_jenga"] >> text=이 게임 화면 열기');
    await waitBottom(q, /정리 다 했어요/);
    C.cleanup = await bottomText(q);
    out.audits.cleanup = await q.evaluate(staffAudit, BANNED);
    await B.ctx.close();

    // ================================================================ 3. 산타 마켓 담당 — 검색(v4.6.2) · 주기·빼기(v4.6.3)
    const M = await staffPage(1, '3030');
    const m = M.p;
    await m.waitForSelector('text=다음에 할게요');
    await m.click('text=다음에 할게요');
    await m.waitForSelector('#m-search');
    await sleep(300);
    C.mFocus = await m.evaluate(() => document.activeElement && document.activeElement.id);
    C.mPlaceholder = await m.getAttribute('#m-search', 'placeholder');
    C.mInput = await m.$eval('#m-search', e => ({ h: e.getBoundingClientRect().height, fs: parseFloat(getComputedStyle(e).fontSize) }));
    C.mNoBands = await m.evaluate(() => !document.querySelector('[data-band], .band, .chosung'));
    C.mEmptyCards = await m.$$eval('#m-results .name-card', xs => xs.length);
    // 한글 조합 중: 입력값 "김ㅎ" + compositionupdate 만으로도 찾기
    await m.evaluate(() => { const i = document.getElementById('m-search'); i.value = '김ㅎ'; i.dispatchEvent(new CompositionEvent('compositionupdate', { data: 'ㅎ' })); });
    await m.waitForFunction(() => document.querySelectorAll('#m-results .name-card').length === 2, null, { timeout: 5000 });
    C.mComp = await m.$$eval('#m-results .name-card .n', xs => xs.map(x => x.textContent).sort());
    C.mCardH = await m.$$eval('#m-results .name-card', xs => Math.min.apply(null, xs.map(x => x.getBoundingClientRect().height)));
    C.mCardText = await m.$$eval('#m-results .name-card .g', xs => xs.map(x => x.textContent));
    C.mListMax = await m.$eval('#m-results', e => e.style.maxHeight);
    out.audits.search = await m.evaluate(staffAudit, BANNED);
    await m.fill('#m-search', '없는이름');
    await m.waitForSelector('#m-none');
    C.mNone = await m.textContent('#m-none');
    await m.fill('#m-search', 'ㅂㅅㅈ');   // 초성(박서준 — 아직 포인트 0)
    await m.waitForFunction(() => document.querySelectorAll('#m-results .name-card').length === 1, null, { timeout: 5000 });
    await m.press('#m-search', 'Enter');   // 1명이면 Enter 로 바로
    await m.waitForSelector('#m-give');
    C.mName = await m.textContent('#m-name');
    C.mNow = await m.textContent('#m-now');
    C.mBtns = await m.$$eval('#m-give, #m-take', xs => xs.map(x => [x.textContent, Math.round(x.getBoundingClientRect().height)]));
    out.audits.student = await m.evaluate(staffAudit, BANNED);
    await m.click('#m-give');
    await m.waitForSelector('#num-pad');
    C.mQuick = await m.evaluate(() => [...document.querySelectorAll('#app button')].some(b => /^\+\d|^\d+$/.test(b.textContent) && !b.closest('.pad')));
    const key = async d => m.locator('#num-pad button', { hasText: new RegExp('^' + d + '$') }).click();
    await key('6'); await key('0');
    C.mOver = [await m.textContent('#m-msg'), await m.$eval('#m-next', e => e.disabled)];
    await m.click('#num-del'); await m.click('#num-del');
    await key('3'); await key('0');
    C.mArrow = await m.textContent('#m-arrow');
    C.mReasons = await m.$$eval('.chip', xs => xs.map(x => x.textContent));
    await m.click('.chip >> text=보드게임');
    out.audits.amount = await m.evaluate(staffAudit, BANNED);
    for (const sc of [130, 160]) {
      await m.evaluate(v => { document.documentElement.style.fontSize = v + '%'; }, sc);
      await sleep(150);
      out.audits['amountFont' + sc] = await m.evaluate(staffAudit, BANNED);
    }
    await m.evaluate(() => { document.documentElement.style.fontSize = ''; });
    await m.click('#m-next');
    await m.waitForSelector('#m-confirm-text');
    C.mConfirm = [await m.textContent('#m-confirm-text'), await m.textContent('#m-confirm-arrow')];
    out.audits.confirm = await m.evaluate(staffAudit, BANNED);
    await m.click('#m-ok');
    await m.waitForSelector('#m-done');
    C.mDone = await m.textContent('#m-done');
    await m.waitForSelector('#m-search', { timeout: 6000 });   // 3초 뒤 검색으로
    await sleep(300);
    C.mBack = await m.evaluate(() => ({ v: document.getElementById('m-search').value, focus: document.activeElement && document.activeElement.id }));
    C.mRecent = await m.$$eval('#m-results .name-card .n', xs => xs.map(x => x.textContent));
    // 빼기: 부족 → 막힘, 25 → 30 → 5
    await m.click('#m-results .name-card');
    await m.waitForSelector('#m-take');
    await m.click('#m-take');
    await m.waitForSelector('#num-pad');
    await key('4'); await key('0');
    C.mShort = [await m.textContent('#m-msg'), await m.$eval('#m-next', e => e.disabled), !!(await m.$('#m-nudge'))];
    await m.click('#num-del'); await m.click('#num-del');
    await key('2'); await key('5');
    await m.click('#m-next');
    await m.waitForSelector('#m-confirm-text');
    C.mConfirmTake = [await m.textContent('#m-confirm-text'), await m.textContent('#m-confirm-arrow')];
    await m.click('#m-ok');
    await m.waitForSelector('#m-done');
    C.mDoneTake = await m.textContent('#m-done');
    // [← 처음으로]: 검색 비우고 다시 포커스
    await m.waitForSelector('#m-search', { timeout: 6000 });
    await m.fill('#m-search', '김');
    await m.click('#m-results .name-card >> nth=0');
    await m.waitForSelector('#m-give');
    await m.click('#btn-home');
    await m.waitForSelector('#m-search');
    await sleep(300);
    C.mHome = await m.evaluate(() => ({ v: document.getElementById('m-search').value, focus: document.activeElement && document.activeElement.id }));
    // 최근 기록 + 되돌리기
    await m.click('#btn-other');
    await m.click('#layer >> text=최근 기록 보기');
    await m.waitForSelector('#m-recent .list-line');
    C.mRecords = await m.$$eval('#m-recent .list-line', xs => xs.map(x => x.innerText.replace(/\s+/g, ' ')));
    for (const w of [320, 430]) {
      await m.setViewportSize({ width: w, height: 760 });
      await sleep(150);
      out.audits['recent' + w] = await m.evaluate(staffAudit, BANNED);
    }
    if (SHOT) await m.screenshot({ path: SHOT + '/v460_staff_market.png' });
    await M.ctx.close();

    // ================================================================ 4. 학생 화면: '코인' 글자 → 포인트 이름(기본 "포인트")
    const sctx = await b.newContext({ viewport: { width: 375, height: 740 }, storageState: await students['박서준'].storageState() });
    const sp = await sctx.newPage();
    sp.on('pageerror', e => out.errors.push('me: ' + e.message));
    await sp.goto(BASE + '/me');
    await sp.waitForSelector('#me-ledger:not([hidden])', { timeout: 8000 });
    await sleep(500);
    C.meText = await sp.evaluate(() => ({ hasPoint: document.body.innerText.includes('포인트 내역'), hasCoin: document.body.innerText.includes('코인'),
      attr: document.documentElement.getAttribute('data-point-name') }));
    await sctx.close();
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  } finally {
    await b.close();
  }
  console.log(JSON.stringify(out));
})();
