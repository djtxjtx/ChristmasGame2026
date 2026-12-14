/* v3.7 전체 공지 띠 · 🙋 선생님 도와주세요 UI 검사 (Chromium 에뮬레이션 — 실제 휴대폰 진동·관리자 알림음 소리는 미검증). 결과 JSON 한 줄.
 * 사용: node tests/ui/v37_notice_help.js http://127.0.0.1:8180 [스크린샷폴더] */
const { chromium, request } = require('playwright');
const BASE = process.argv[2], SHOT = process.argv[3] || '', PW = 'teacher123';
const HTML = '<b>굵게</b><img src=x onerror="window.__xss=1">3층으로!';
const A3 = '<i>게임 중</i> 새 공지';
(async () => {
  const out = { errors: [], checks: {} };
  const C = out.checks;
  const b = await chromium.launch();
  try {
    const adm = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    await adm.post('/api/admin/shop', { data: { enabled: true } });   // v4.1.10: 상점 기본 끔 → 이 검사는 '상점 켬'에서 그대로
    await adm.post('/api/admin/settings', { data: { mode: 'free' } });
    let r = await (await adm.post('/api/admin/games/g_sample/state', { data: { active: true, confirm: true } })).json();
    if (!r.ok) out.errors.push('enable ' + JSON.stringify(r));
    r = await (await adm.post('/api/admin/tags', { data: { code: 'GAME37', name: '눈사람 카드', kind: 'GAME', game_id: 'g_sample', location: '2층 복도 끝' } })).json();
    if (!r.ok) out.errors.push('tag ' + JSON.stringify(r));
    const tags = (await (await adm.get('/api/admin/tags')).json()).tags.filter(t => t.code === 'GAME37');
    if (!tags.length || tags[0].location !== '2층 복도 끝') await adm.post('/api/admin/tags/GAME37', { data: { location: '2층 복도 끝' } });
    const send = async (data) => { const x = await (await adm.post('/api/admin/announce', { data })).json(); if (!x.ok) out.errors.push('announce ' + JSON.stringify(x)); return x; };

    // ---------------- 학생 (320px 휴대폰, 도움말 언어 러시아어)
    const sctx = await b.newContext({ viewport: { width: 320, height: 640 }, isMobile: true, hasTouch: true });
    await sctx.addInitScript(() => { try { if (!localStorage.getItem('xmas_help_lang')) localStorage.setItem('xmas_help_lang', 'ru'); } catch (e) { } });
    const sp = await sctx.newPage();
    sp.on('pageerror', e => out.errors.push('student: ' + e.message));
    sp.on('dialog', d => d.dismiss());
    let sr = await (await sp.request.post(BASE + '/api/signup', { data: { name: '김도움', grade: '초3', pin: '5793' } })).json();
    if (!sr.ok) out.errors.push('signup ' + JSON.stringify(sr));
    await sp.goto(BASE + '/t/GAME37');   // 마지막 태그 기록 → /play/g_sample
    await sp.waitForSelector('#screen-intro:not([hidden])', { timeout: 15000 });

    const a1 = await send({ text: HTML, target: 'all', duration: 0, important: true });
    await sp.goto(BASE + '/map');
    await sp.waitForSelector('.xn-banner:not([hidden])', { timeout: 15000 });
    C.mapBanner = await sp.evaluate(() => {
      const bn = document.querySelector('.xn-banner:not([hidden])');
      return { text: bn.querySelector('.xn-text').textContent, tags: bn.querySelectorAll('b,img').length, xss: !!window.__xss,
        important: bn.classList.contains('important'), vibrated: document.body.getAttribute('data-xn-vibrated'),
        noOverflow: document.documentElement.scrollWidth <= innerWidth, top: bn.getBoundingClientRect().top };
    });
    C.a1 = a1.announcement && a1.announcement.id;
    // ✕ 닫기 → 새로고침해도 닫힘 유지, 새 공지는 다시 보임
    await sp.click('.xn-banner:not([hidden]) .xn-x');
    C.closedHidden = await sp.evaluate(() => [...document.querySelectorAll('.xn-banner')].every(x => x.hidden));
    await sp.reload(); await sp.waitForTimeout(1200);
    C.closedAfterReload = await sp.evaluate(() => [...document.querySelectorAll('.xn-banner')].every(x => x.hidden));
    const long = '가'.repeat(30) + 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123';   // 60자, 띄어쓰기 없음
    await send({ text: long, target: 'all', duration: 0, important: false });   // v4.1.9: 띠는 고정('내릴 때까지') 공지만. 시간 공지는 알림 상자(ui_v419_notify)
    await sp.reload();
    await sp.waitForSelector('.xn-banner:not([hidden])', { timeout: 15000 });
    C.newShown = await sp.evaluate(() => document.querySelector('.xn-banner:not([hidden]) .xn-text').textContent);
    C.map320 = await sp.evaluate(() => {
      const bn = document.querySelector('.xn-banner:not([hidden])').getBoundingClientRect();
      return { noOverflow: document.documentElement.scrollWidth <= innerWidth, bannerRight: bn.right, w: innerWidth,
        helpBtn: !!document.querySelector('.xn-help[data-where=map] .xn-help-btn'), helpH: document.querySelector('.xn-help-btn').getBoundingClientRect().height };
    });
    if (SHOT) await sp.screenshot({ path: SHOT + '/v37_map_banner.png' });
    // 다른 화면 띠: 상점·랭킹·내 정보
    C.pages = {};
    for (const p of ['/shop', '/ranking', '/me']) {
      await sp.goto(BASE + p);
      await sp.waitForSelector('.xn-banner:not([hidden])', { timeout: 15000 }).catch(() => { });
      C.pages[p] = await sp.evaluate(() => ({ shown: !!document.querySelector('.xn-banner:not([hidden])'), noOverflow: document.documentElement.scrollWidth <= innerWidth,
        help: !!document.querySelector('.xn-help-btn') }));
    }
    // 도와주세요 시트 (지도, 320px, 러시아어 번역 줄)
    await sp.goto(BASE + '/map');
    await sp.waitForSelector('.xn-help-btn');
    await sp.click('.xn-help-btn');
    await sp.waitForSelector('.xn-sheet .xn-reason');
    await sp.waitForFunction(() => /Метка/.test(document.querySelector('.xn-sheet').textContent), null, { timeout: 5000 }).catch(() => { });
    C.sheet = await sp.evaluate(() => {
      const s = document.querySelector('.xn-sheet');
      const btns = [...s.querySelectorAll('.xn-reason')];
      return { reasons: btns.map(x => x.getAttribute('data-reason')), texts: btns.map(x => x.innerText.replace(/\s+/g, ' ')),
        minH: Math.min(...btns.map(x => x.getBoundingClientRect().height)), noOverflow: s.scrollWidth <= s.clientWidth && document.documentElement.scrollWidth <= innerWidth,
        right: Math.max(...btns.map(x => x.getBoundingClientRect().right)), w: innerWidth };
    });
    if (SHOT) await sp.screenshot({ path: SHOT + '/v37_help_sheet.png' });
    await sp.click('.xn-sheet-x');

    // ---------------- 게임: 소개 띠 → 조작 화면에는 없음 → 게임 중 새 공지는 일시정지·결과 화면에서
    await sp.goto(BASE + '/play/g_sample');
    await sp.waitForSelector('#screen-intro:not([hidden]) .xn-banner:not([hidden])', { timeout: 15000 });
    C.introBanner = await sp.textContent('#screen-intro .xn-banner .xn-text');
    C.introHelp = !!(await sp.$('#screen-intro .xn-help-btn'));
    await sp.click('#btn-start');
    await sp.waitForSelector('#screen-stage:not([hidden])', { timeout: 15000 });
    await sp.waitForTimeout(500);
    const a3 = await send({ text: A3, target: 'all', duration: 0, important: true });
    await sp.waitForTimeout(1500);
    const visibleXn = () => sp.evaluate(() => [...document.querySelectorAll('.xn-banner,.xn-help,.xn-help-btn,.xn-sheet-back')]
      .filter(e => { const r = e.getBoundingClientRect(); return !e.hidden && r.width > 0 && r.height > 0 && e.closest('[hidden]') === null; }).length);
    C.stageVisible = await visibleXn();
    C.stageInside = await sp.evaluate(() => document.querySelectorAll('#screen-stage .xn-banner, #screen-stage .xn-help').length);
    C.stageVibrated = await sp.evaluate(() => document.body.getAttribute('data-xn-vibrated'));
    // 일시정지 (나가기 → 확인 창 취소 = 멈춘 상태)
    await sp.click('#btn-quit');
    await sp.waitForSelector('#pause-overlay:not([hidden])', { timeout: 5000 });
    await sp.waitForSelector('#pause-overlay .xn-banner:not([hidden])', { timeout: 8000 }).catch(() => { });
    C.pause = await sp.evaluate(() => ({ banner: (document.querySelector('#pause-overlay .xn-banner:not([hidden]) .xn-text') || {}).textContent || '',
      help: !!document.querySelector('#pause-overlay .xn-help-btn'), noOverflow: document.documentElement.scrollWidth <= innerWidth }));
    if (SHOT) await sp.screenshot({ path: SHOT + '/v37_pause.png' });
    await sp.click('#btn-resume');
    await sp.waitForSelector('#pause-overlay', { state: 'hidden', timeout: 5000 });
    C.stageVisibleAfterResume = await visibleXn();
    await sp.waitForSelector('#screen-result:not([hidden])', { timeout: 90000 });
    await sp.waitForTimeout(300);
    C.result = await sp.evaluate(() => ({ banner: (document.querySelector('#screen-result .xn-banner:not([hidden]) .xn-text') || {}).textContent || '',
      help: !!document.querySelector('#screen-result .xn-help-btn'), noOverflow: document.documentElement.scrollWidth <= innerWidth }));
    // 결과 화면에서 도움 요청
    await sp.click('#screen-result .xn-help-btn');
    await sp.waitForSelector('.xn-sheet .xn-reason[data-reason=tag]');
    await sp.click('.xn-sheet .xn-reason[data-reason=tag]');
    await sp.waitForSelector('#screen-result .xn-help-status', { timeout: 5000 });
    C.sent = await sp.evaluate(() => ({ status: document.querySelector('#screen-result .xn-help-status').innerText, sheetGone: !document.querySelector('.xn-sheet'),
      noOverflow: document.documentElement.scrollWidth <= innerWidth }));
    if (SHOT) await sp.screenshot({ path: SHOT + '/v37_result_help.png' });

    // ---------------- 관리자 화면: 맨 위 도움 요청, 배지, 새 요청 알림음, [가는 중]·[해결], 학생 관리 바로 가기, 공지 패널
    const actx = await b.newContext({ viewport: { width: 1280, height: 900 } });
    const ap = await actx.newPage();
    ap.on('pageerror', e => out.errors.push('admin: ' + e.message));
    ap.on('dialog', d => d.accept());
    await ap.request.post(BASE + '/api/admin/login', { data: { password: PW } });
    await ap.goto(BASE + '/admin');
    await ap.evaluate(() => { try { localStorage.setItem('xmas_admin_tab', 'dash'); } catch (e) { } });
    await ap.goto(BASE + '/admin');
    await ap.waitForSelector('#xn-helpreq .xn-help-row', { timeout: 15000 });
    C.admin = await ap.evaluate(() => {
      const m = document.getElementById('main');
      const first = m.firstElementChild;
      return { firstIsHelp: first && first.id === 'xn-helpreq', row: document.querySelector('#xn-helpreq .xn-help-row').innerText,
        badge: (document.querySelector('#nav .xn-nav-badge') || {}).textContent || '', annPanel: !!document.getElementById('xn-announce'),
        annInBox: !!document.querySelector('#xn-announce input.xn-ann-text'), quick: [...document.querySelectorAll('.xn-quick-btn')].map(x => x.textContent),
        targets: [...document.querySelectorAll('.xn-ann-target option')].map(x => x.textContent) };
    });
    // 공지 입력칸이 5초 새로고침에도 유지되는지
    await ap.fill('.xn-ann-text', '입력 중인 공지');
    C.annCounter = await ap.textContent('.xn-ann-count');
    await ap.waitForTimeout(6000);
    C.annKept = await ap.inputValue('.xn-ann-text');
    // 새 요청 → 알림음(횟수) + 토스트
    await ap.mouse.click(5, 5);   // 오디오 잠금 해제용 사용자 동작
    const s2 = await request.newContext({ baseURL: BASE });
    await s2.post('/api/signup', { data: { name: '이친구', grade: '중1', pin: '5793' } });
    await s2.post('/api/help_request', { data: { reason: 'login', screen: 'map' } });
    await ap.waitForFunction(() => (window.XNoticeBeeps || 0) >= 1, null, { timeout: 12000 }).catch(() => { });
    C.beeps = await ap.evaluate(() => window.XNoticeBeeps || 0);
    C.badge2 = await ap.evaluate(() => (document.querySelector('#nav .xn-nav-badge') || {}).textContent || '');
    if (SHOT) await ap.screenshot({ path: SHOT + '/v37_admin.png', fullPage: false });
    // [가는 중] → 학생 화면
    await ap.click('#xn-helpreq .xn-help-row:first-child .xn-going');
    await ap.waitForTimeout(800);
    await sp.goto(BASE + '/map');
    await sp.waitForSelector('.xn-help-status.going', { timeout: 15000 });
    C.going = await sp.evaluate(() => ({ text: document.querySelector('.xn-help-status').innerText, noOverflow: document.documentElement.scrollWidth <= innerWidth }));
    if (SHOT) await sp.screenshot({ path: SHOT + '/v37_going.png' });
    // 소리 끄기 기억
    await ap.click('#xn-helpreq .xn-mute');
    await ap.reload();
    await ap.waitForSelector('#xn-helpreq .xn-mute');
    C.muteText = await ap.textContent('#xn-helpreq .xn-mute');
    C.muteStored = await ap.evaluate(() => localStorage.getItem('xmas_admin_help_mute'));
    // [해결] → 기록
    await ap.waitForSelector('#xn-helpreq .xn-help-row');
    const firstName = await ap.evaluate(() => document.querySelector('#xn-helpreq .xn-help-row b').textContent);
    await ap.click('#xn-helpreq .xn-help-row:first-child .xn-resolve');
    await ap.waitForFunction(n => ![...document.querySelectorAll('#xn-helpreq .xn-help-row b')].some(x => x.textContent === n), firstName, { timeout: 8000 }).catch(() => { });
    C.history = await ap.evaluate(() => document.querySelector('#xn-helpreq .xn-help-hist').textContent);
    C.firstName = firstName;
    // 학생 관리 바로 가기
    await ap.click('#xn-helpreq .xn-help-row:first-child .xn-student');
    await ap.waitForFunction(() => document.querySelectorAll('#main tbody tr').length >= 1 && document.querySelector('#main input[type=search]') && document.querySelector('#main input[type=search]').value, null, { timeout: 8000 }).catch(() => { });
    await ap.waitForTimeout(800);
    C.studentTab = await ap.evaluate(() => ({ search: document.querySelector('#main input[type=search]').value,
      rows: [...document.querySelectorAll('#main tbody tr')].map(r => r.cells[0] ? r.cells[0].textContent : ''),
      reset: [...document.querySelectorAll('#main tbody button')].some(x => x.textContent === '재설정') }));
    // 선생님 휴대폰 화면: 열린 도움 요청 띠 (선택 기능)
    const tp = await (await b.newContext({ viewport: { width: 360, height: 740 }, isMobile: true, hasTouch: true })).newPage();
    tp.on('pageerror', e => out.errors.push('teacher: ' + e.message));
    await tp.request.post(BASE + '/api/admin/login', { data: { password: PW } });
    await tp.goto(BASE + '/teacher');
    await tp.waitForSelector('#t-help:not([hidden])', { timeout: 15000 }).catch(() => { });
    await tp.click('#t-help button').catch(() => { });
    await tp.waitForTimeout(300);
    C.teacher = await tp.evaluate(() => { const x = document.getElementById('t-help'); return { shown: !!x && !x.hidden, text: x ? x.innerText : '', noOverflow: document.documentElement.scrollWidth <= innerWidth }; });
    // 관리자 화면에서 공지 보내기·내리기
    await ap.evaluate(() => { localStorage.setItem('xmas_admin_tab', 'dash'); });
    await ap.goto(BASE + '/admin');
    await ap.waitForSelector('.xn-quick-btn');
    await ap.click('.xn-quick-btn >> nth=0');
    await ap.selectOption('.xn-ann-dur', '60');
    await ap.click('.xn-ann-send');
    await ap.waitForFunction(() => /5분 뒤 시상합니다/.test(document.querySelector('.xn-ann-live').textContent), null, { timeout: 8000 }).catch(() => { });
    C.adminLive = await ap.textContent('.xn-ann-live');

    // ---------------- 교실 대형 화면 /board, 시상 화면
    const tv = await (await b.newContext({ viewport: { width: 1280, height: 720 } })).newPage();
    tv.on('pageerror', e => out.errors.push('board: ' + e.message));
    // v4.3.3: 랭킹판(/board 기본)에는 기본으로 공지를 그리지 않는다 → 시상 화면(현황판의 랭킹 외 영역)에서 확인
    await tv.goto(BASE + '/board');
    await tv.waitForTimeout(4000);
    C.rankingBoard = await tv.evaluate(() => document.querySelectorAll('#xn-board .xn-board-item').length);
    await tv.goto(BASE + '/board?mode=awards');
    await tv.waitForSelector('#xn-board .xn-board-item', { timeout: 15000 });
    C.board = await tv.evaluate(() => ({ items: [...document.querySelectorAll('#xn-board .xn-board-text')].map(x => x.textContent),
      font: parseFloat(getComputedStyle(document.querySelector('.xn-board-item')).fontSize), tags: document.querySelectorAll('#xn-board b, #xn-board img, #xn-board i').length, xss: !!window.__xss }));
    if (SHOT) await tv.screenshot({ path: SHOT + '/v37_board.png' });
    await tv.goto(BASE + '/board?mode=awards');
    await tv.waitForSelector('#xn-board .xn-board-item', { timeout: 15000 }).catch(() => { });
    C.awards = await tv.evaluate(() => ({ items: [...document.querySelectorAll('#xn-board .xn-board-text')].map(x => x.textContent),
      noScroll: document.documentElement.scrollHeight <= innerHeight + 1 }));
    // [공지 내리기] → 대형 화면에서 사라짐
    await ap.click('.xn-ann-clear');
    await tv.waitForFunction(() => { const x = document.getElementById('xn-board'); return x && x.hidden; }, null, { timeout: 8000 }).catch(() => { });
    C.boardCleared = await tv.evaluate(() => { const x = document.getElementById('xn-board'); return !!x && x.hidden; });
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  } finally {
    await b.close();
  }
  console.log(JSON.stringify(out));
})();
