/* v4.4.0 쉬운 관리 모드 UI 검사 (Chromium 에뮬레이션: 관리자 PC 1366×768·1024×768 — 실제 어르신 사용성은 미검증).
 * 사용: node tests/ui/v440_easy.js http://127.0.0.1:8233 [스크린샷폴더] → 결과 JSON 한 줄 */
const { chromium, request } = require('playwright');
const BASE = process.argv[2], SHOT = process.argv[3] || '', PW = 'teacher123';
const sleep = ms => new Promise(r => setTimeout(r, ms));
const BANNED = ['슬롯', '아카이브', '토큰', '멱등', 'CSV', '시드', '마이그레이션', 'API', '세션', '동기화'];

/* 화면 검사(페이지 안에서 실행): 글자 20px 이상, 버튼 64px 이상, 대비 7:1 이상, 그림만 있는 버튼 없음, 금지어 없음, 가로 넘침 없음 */
function audit(banned) {
  const vis = e => { const r = e.getBoundingClientRect(); const s = getComputedStyle(e); return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none'; };
  const parse = c => { const m = c.match(/rgba?\(([^)]+)\)/); if (!m) return [255, 255, 255, 1]; const p = m[1].split(',').map(Number); return [p[0], p[1], p[2], p.length > 3 ? p[3] : 1]; };
  const lum = c => { const f = v => { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }; return 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2]); };
  const bgOf = e => { for (let x = e; x; x = x.parentElement) { const c = parse(getComputedStyle(x).backgroundColor); if (c[3] > 0.5) return c; } return [255, 255, 255, 1]; };
  const out = { small: [], lowContrast: [], shortBtn: [], iconOnly: [], banned: [], overflow: document.documentElement.scrollWidth > innerWidth + 1, minRatio: 99 };
  const scope = [...document.querySelectorAll('#bar, #msg:not([hidden]), #screen, #dlg:not([hidden])')];
  scope.forEach(root => root.querySelectorAll('*').forEach(e => {
    if (!vis(e)) return;
    const own = [...e.childNodes].some(n => n.nodeType === 3 && n.textContent.trim());
    if (own) {
      const s = getComputedStyle(e);
      if (parseFloat(s.fontSize) < 19.5) out.small.push(e.tagName + ':' + e.textContent.trim().slice(0, 20) + ':' + s.fontSize);
      const fg = parse(s.color), bg = bgOf(e);
      const L1 = lum(fg), L2 = lum(bg), ratio = (Math.max(L1, L2) + 0.05) / (Math.min(L1, L2) + 0.05);
      out.minRatio = Math.min(out.minRatio, ratio);
      if (ratio < 7) out.lowContrast.push(e.textContent.trim().slice(0, 20) + ':' + ratio.toFixed(2));
    }
    if (e.tagName === 'BUTTON' || e.tagName === 'A' && e.classList.contains('eb')) {
      const r = e.getBoundingClientRect();
      if (r.height < 63.5 || r.width < 63.5) out.shortBtn.push(e.textContent.trim().slice(0, 20) + ':' + Math.round(r.height));
      if (!/[가-힣A-Za-z0-9]/.test(e.textContent)) out.iconOnly.push(e.textContent);
    }
  }));
  const text = scope.map(x => x.innerText).join('\n') + document.title;
  banned.forEach(w => { if (text.includes(w)) out.banned.push(w); });
  return out;
}

(async () => {
  const out = { errors: [], audits: {}, checks: {} };
  const C = out.checks;
  const b = await chromium.launch();
  try {
    const adm = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    const stu = {};
    for (const [n, c] of [['김하늘', 60], ['이바다', 10], ['박구름', 30], ['최별', 0], ['정달', 0]]) {
      const sr = await request.newContext({ baseURL: BASE });
      await sr.post('/api/signup', { data: { name: n, grade: '초3', pin: '1111' } });
      if (n === '최별' || n === '정달') {   // 보드게임 경기 하나 시작(결과 넣기 확인용)
        await sr.get('/t/BOARD01', { maxRedirects: 0 }).catch(() => { });   // 테이블 태그 찍기 흉내
        await sr.post('/api/stations/st_darts/join', { data: {}, headers: { 'X-CG': '1' } });
        if (n === '정달') await sr.post('/api/stations/st_darts/start', { data: {}, headers: { 'X-CG': '1' } });
      }
      await sr.dispose();
    }
    for (const s of (await (await adm.get('/api/admin/students')).json()).students) stu[s.name] = s.id;
    for (const n of ['김하늘', '이바다', '박구름']) {
      const c = { 김하늘: 60, 이바다: 10, 박구름: 30 }[n];
      await adm.post('/api/admin/awards', { data: { student_ids: [stu[n]], coins: c, stars: 0, activity: '준비', request_key: 'uiprep' + stu[n] + 'xx' } });
    }
    const bal = async n => { const s = (await (await adm.get('/api/admin/students')).json()).students.find(x => x.name === n); return s.coins_balance; };

    const ctx = await b.newContext({ viewport: { width: 1366, height: 768 } });
    const p = await ctx.newPage();
    p.on('pageerror', e => out.errors.push(e.message));

    // ---------------- 큰 글씨 로그인
    await p.goto(BASE + '/admin');
    C.loginFont = await p.evaluate(() => parseFloat(getComputedStyle(document.querySelector('#m-login p')).fontSize));
    C.loginBtnH = await p.evaluate(() => Math.round(document.getElementById('go').getBoundingClientRect().height));
    await p.fill('#pw', 'wrongpw');
    await p.click('#show');
    C.showType = await p.getAttribute('#pw', 'type');
    C.showText = await p.textContent('#show');
    await p.click('#go');
    await p.waitForFunction(() => document.getElementById('err').textContent.length > 0);
    C.loginErr = await p.textContent('#err');
    await p.fill('#pw', PW);
    await p.click('#go');
    await p.waitForURL(/\/admin\/easy/);
    await p.waitForSelector('#tile-students');
    C.afterLoginUrl = new URL(p.url()).pathname;

    // ---------------- 처음 화면: 타일 6개, 지금 확인할 일, 1분 둘러보기
    C.tiles = await p.$$eval('.tile', xs => xs.map(x => x.textContent));
    C.todoText = await p.textContent('#todo');
    C.firstBanner = await p.isVisible('#tour-start');
    out.audits.home0 = await p.evaluate(audit, BANNED);
    if (SHOT) await p.screenshot({ path: SHOT + '/v440_home.png' });
    await p.click('#tour-start');
    C.tourSteps = [];
    for (let i = 0; i < 5; i++) {
      await p.waitForSelector('#tour-skip');
      C.tourSteps.push({ title: await p.textContent('#dlg h2'), skip: await p.isVisible('#tour-skip'), marked: await p.$$eval('.tour-mark', x => x.length) });
      await p.click('#tour-next');
    }
    C.tourClosed = await p.isHidden('#dlg');
    await p.reload(); await p.waitForSelector('#tile-students');
    C.bannerAfterTour = await p.isVisible('#tour-start');

    // ---------------- 글자 크기 3단계(기억)
    await p.click('.fs-btn[data-size="2"]');
    C.rootFont = await p.evaluate(() => getComputedStyle(document.documentElement).fontSize);
    await p.reload(); await p.waitForSelector('#tile-students');
    C.sizeAfterReload = await p.getAttribute('html', 'data-size');
    out.audits.home2 = await p.evaluate(audit, BANNED);
    await p.click('.fs-btn[data-size="0"]');

    // ---------------- 학생 찾기(초성) → 코인 주기 → 완료 → 되돌리기
    await p.click('#tile-students');
    await p.waitForSelector('#st-q');
    C.homeBtnOnSub = await p.isVisible('#home-btn') && await p.isVisible('#back-btn');
    await p.fill('#st-q', 'ㄱㅎㄴ');
    await p.waitForFunction(() => document.querySelectorAll('#st-list .card').length === 1);
    C.searchCard = await p.textContent('#st-list .card');
    C.cardButtons = await p.$$eval('#st-list .card button', xs => xs.map(x => x.textContent));
    out.audits.students = await p.evaluate(audit, BANNED);
    await p.click('#st-list .card button:has-text("코인 주기")');
    await p.waitForSelector('#c-amt');
    C.giveSteps = await p.textContent('#steps');
    C.amtMode = await p.getAttribute('#c-amt', 'inputmode');
    await p.waitForFunction(() => /숫자를 써/.test(document.getElementById('c-pv').textContent));
    await p.keyboard.type('1a0');
    await p.waitForFunction(() => /→/.test(document.getElementById('c-pv').textContent));
    C.amtValue = await p.inputValue('#c-amt');
    C.givePreview = await p.textContent('#c-pv');
    await p.keyboard.press('Enter');
    await p.waitForSelector('#c-next');
    out.audits.reason = await p.evaluate(audit, BANNED);
    C.giveReasons = await p.$$eval('#screen .row button', xs => xs.map(x => x.textContent));
    await p.click('#screen .row button >> nth=0');
    await p.click('#c-next');
    await p.waitForSelector('#c-sentence');
    C.giveSentence = await p.textContent('#c-sentence');
    out.audits.confirm = await p.evaluate(audit, BANNED);
    await p.click('#c-yes');
    await p.waitForSelector('.done-big');
    C.giveDone = await p.textContent('.done-big');
    C.giveBal = await bal('김하늘');
    C.undoText = await p.textContent('#undo-btn');
    await p.click('#undo-btn');
    C.undoAsk = await p.textContent('#dlg .say');
    await p.click('#dlg-yes');
    await p.waitForSelector('#msg:not([hidden])');
    C.undoMsg = await p.textContent('#msg-text');
    await sleep(3500);
    C.msgStays = await p.isVisible('#msg');   // 저절로 사라지지 않음
    await p.click('#msg-ok');
    C.msgClosed = await p.isHidden('#msg');
    C.balAfterUndo = await bal('김하늘');

    // ---------------- 코인 빼기(처음 화면 타일부터 5단계) + 뒤로·초안
    await p.evaluate(() => XEasy.home());   // 되돌리기 뒤에는 이미 처음 화면
    await p.click('#tile-coins');
    await p.waitForSelector('#st-q');
    C.coinStep1 = await p.textContent('#steps li.now');
    await p.fill('#st-q', '김하');
    await p.waitForFunction(() => document.querySelectorAll('#st-list .card').length === 1);
    await p.click('#st-list .card button');
    await p.click('#c-take');
    C.kindDefault = await p.getAttribute('#c-kind-deduct', 'aria-pressed');
    C.kindTexts = [await p.textContent('#c-kind-deduct'), await p.textContent('#c-kind-recover')];
    await p.click('#c-next');
    await p.waitForSelector('#c-amt');
    await p.waitForFunction(() => /숫자를 써/.test(document.getElementById('c-pv').textContent));
    await p.fill('#c-amt', '100');
    await p.waitForFunction(() => /까지예요/.test(document.getElementById('c-pv').textContent));
    C.overWarn = await p.textContent('#c-pv');
    C.overDisabled = await p.isDisabled('#c-next');
    await p.fill('#c-amt', '15');
    // 뒤로 → 2단계, 다시 다음 → 숫자 유지(초안)
    await p.click('#back-btn');
    C.backStep = await p.textContent('#steps li.now');
    await p.click('#home-btn');
    await p.click('#tile-coins');
    await p.waitForSelector('#c-next');
    await p.click('#c-next');
    await p.waitForSelector('#c-amt');
    C.draftAmount = await p.inputValue('#c-amt');
    await p.waitForFunction(() => /→/.test(document.getElementById('c-pv').textContent));
    await p.click('#c-next');
    await p.waitForSelector('#c-next');
    await p.click('#screen .row button:has-text("규칙 위반")');
    await p.click('#c-next');
    await p.waitForSelector('#c-sentence');
    C.takeSentence = await p.textContent('#c-sentence');
    await p.click('#c-yes');
    await p.waitForSelector('.done-big');
    C.takeBal = await bal('김하늘');

    // 30분 지난 되돌리기는 사라짐
    await p.click('#home-btn');
    C.homeUndo = await p.$$eval('#undo-btn', x => x.length);
    await p.evaluate(() => { const l = JSON.parse(localStorage.getItem('easy_undo')); l.forEach(u => { u.at -= 1801; }); localStorage.setItem('easy_undo', JSON.stringify(l)); });
    await p.reload(); await p.waitForSelector('#tile-students');
    C.homeUndoExpired = await p.$$eval('#undo-btn', x => x.length);

    // ---------------- 비밀번호 다시 만들기·기록 보기
    await p.click('#tile-students');
    await p.fill('#st-q', '이바다');
    await p.waitForFunction(() => document.querySelectorAll('#st-list .card').length === 1);
    await p.click('#st-list .card button:has-text("비밀번호 다시 만들기")');
    C.pinAsk = await p.textContent('#dlg .say');
    await p.click('#dlg-yes');
    await p.waitForSelector('#pin-new');
    C.newPin = await p.textContent('#pin-new');
    await p.click('#pin-close');
    const sr = await request.newContext({ baseURL: BASE });
    C.pinLogin = (await (await sr.post('/api/login', { data: { name: '이바다', pin: C.newPin } })).json()).ok;
    await p.click('#st-list .card button:has-text("기록 보기")');
    await p.waitForSelector('.list-row');
    C.ledgerRows = await p.$$eval('.list-row', xs => xs.map(x => x.textContent));

    // ---------------- 공지: 1 쓰기 → 2 미리 보기 → 3 올리기, 초안, 내리기
    await p.click('#home-btn');
    await p.click('#tile-notice');
    await p.waitForSelector('#n-text');
    await p.click('#screen .row button >> nth=0');
    C.quickFill = await p.inputValue('#n-text');
    await p.fill('#n-text', '모두 3층으로 모여 주세요');
    C.noticeCount = await p.textContent('#n-count');
    await p.click('#home-btn');
    await p.click('#tile-notice');
    await p.waitForSelector('#n-text');
    C.noticeDraft = await p.inputValue('#n-text');
    await p.click('#n-next');
    C.noticePreview = await p.textContent('#n-preview');
    out.audits.notice = await p.evaluate(audit, BANNED);
    await p.click('#n-send');
    await p.waitForSelector('.done-big');
    C.noticeLive = (await (await adm.get('/api/admin/announce')).json()).live.map(x => x.text);
    await p.waitForSelector('#n-live .list-row');
    C.liveRow = await p.textContent('#n-live .list-row');
    await p.click('#n-live .list-row button');
    await p.click('#dlg-yes');
    await p.waitForSelector('#msg:not([hidden])');
    C.noticeCleared = (await (await adm.get('/api/admin/announce')).json()).live.length;
    await p.click('#msg-ok');

    // ---------------- 보드게임: 카드·결과 넣기(XS.result 크게)
    await p.click('#home-btn');
    await p.click('#tile-stations');
    await p.waitForSelector('#g-cards .card');
    C.stationCards = await p.$$eval('#g-cards .card', xs => xs.length);
    C.stationStates = await p.$$eval('#g-cards .state', xs => xs.map(x => x.textContent.trim()));
    C.resultBtn = await p.$$eval('#g-cards button', xs => xs.map(x => x.textContent));
    out.audits.stations = await p.evaluate(audit, BANNED);
    await p.click('#g-cards button:has-text("결과 넣기")');
    await p.waitForSelector('#res-box .xs-result button', { timeout: 10000 });
    C.resultOpen = await p.$$eval('#res-box .xs-result button', xs => xs.length);
    await p.click('#res-close');

    // ---------------- 산타 마켓·오늘 현황
    await p.click('#home-btn');
    await p.click('#tile-market');
    await p.waitForSelector('#m-items .m-item, #m-items p');
    C.marketText = await p.textContent('#screen');
    await p.click('#home-btn');
    await p.click('#tile-status');
    await p.waitForSelector('#s-cards .stat');
    C.statCards = await p.$$eval('#s-cards .stat', xs => xs.map(x => x.textContent));

    // ---------------- 도와주세요 + 읽어 주기(목소리 없음 → 글만 / 가짜 목소리 → 읽기)
    await p.click('#help-btn');
    C.helpPics = await p.$$eval('#dlg .pic', x => x.length);
    out.audits.help = await p.evaluate(audit, BANNED);
    await p.evaluate(() => { try { Object.defineProperty(speechSynthesis, 'getVoices', { value: () => [], configurable: true }); } catch (e) { } });
    await p.click('#help-speak');
    C.noVoice = await p.textContent('#help-voice-note');
    await p.evaluate(() => {
      Object.defineProperty(speechSynthesis, 'getVoices', { value: () => [{ lang: 'ko-KR', name: '가짜' }], configurable: true });
      Object.defineProperty(speechSynthesis, 'speak', { value: u => { window.__spoken = u.text; }, configurable: true });
    });
    await p.click('#help-speak');
    C.spoken = await p.evaluate(() => window.__spoken || '');
    await p.click('#help-close');

    // ---------------- 아주 크게: 1366×768·1024×768 에서 모든 화면 가로 넘침 없음
    C.overflow = {};
    await p.click('.fs-btn[data-size="2"]');
    for (const vw of [1366, 1024]) {
      await p.setViewportSize({ width: vw, height: 768 });
      for (const t of ['home', 'students', 'coins', 'notice', 'stations', 'market', 'status']) {
        await p.evaluate(() => XEasy.home());
        if (t !== 'home') await p.click('#tile-' + t);
        await sleep(400);
        const a = await p.evaluate(audit, BANNED);
        C.overflow[vw + ':' + t] = a.overflow;
        out.audits['xl' + vw + t] = a;
      }
    }
    if (SHOT) await p.screenshot({ path: SHOT + '/v440_xl_1024.png' });
    await p.click('.fs-btn[data-size="0"]');
    await p.setViewportSize({ width: 1366, height: 768 });

    // ---------------- 전문가 모드: 확인 문장 + 비밀번호 다시
    await p.click('#home-btn');
    await p.goto(BASE + '/admin');   // 쉬운 모드 세션 → 비밀번호 확인 창으로 돌아옴
    await p.waitForSelector('#ex-pw');
    C.expertRedirect = new URL(p.url()).pathname;
    C.expertAsk = await p.textContent('#dlg .say');
    await p.fill('#ex-pw', 'nope');
    await p.click('#ex-go');
    await p.waitForFunction(() => document.getElementById('ex-err').textContent.length > 0);
    C.expertErr = await p.textContent('#ex-err');
    await p.fill('#ex-pw', PW);
    await p.click('#ex-go');
    await p.waitForURL(/\/admin$/);
    await p.waitForSelector('#nav button');
    C.expertTab = await p.$$eval('#nav button', xs => xs.map(x => x.textContent).filter(t => t.includes('쉬운 관리 모드')));
    C.toEasy = await p.isVisible('#to-easy');
    await p.click('#nav button:has-text("쉬운 관리 모드")');
    await p.waitForSelector('#easy-tiles li');
    await p.click('#easy-tiles li[data-key="status"] .up');
    await p.click('#easy-tiles li[data-key="market"] input');
    await p.click('#easy-save');
    await p.waitForFunction(() => /저장/.test(document.getElementById('easy-msg').textContent));
    const cfg = await (await adm.get('/api/admin/easy/config')).json();
    C.tileOrder = cfg.tiles.map(t => t.key + (t.visible ? '' : '-'));

    // ---------------- 인쇄: A4 한 장
    const pp = await ctx.newPage();
    await pp.goto(BASE + '/admin/easy/print');
    const pdf = await pp.pdf({ format: 'A4', printBackground: true });
    C.pdfPages = (pdf.toString('latin1').match(/\/Type\s*\/Page[^s]/g) || []).length;
    C.printBoxes = await pp.$$eval('.box ol', xs => xs.map(x => x.children.length));
    C.printText = await pp.textContent('#sheet');
    if (SHOT) await pp.screenshot({ path: SHOT + '/v440_print.png', fullPage: true });
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  } finally {
    await b.close();
  }
  console.log(JSON.stringify(out));
})();
