/* v4.1 ~ v4.1.8 현장 보드게임 UI 검사 (Chromium 휴대폰 에뮬레이션 — 실제 휴대폰·실제 NFC·실제 스피커 아님).
 * 태그 '찍기'는 /t/<코드> 로 이동하는 것으로 흉내 낸다. 소리는 재생 시점 기록(window.__xsCueLog)으로만 확인한다.
 * 결과 JSON 한 줄. 사용: node tests/ui/v41_stations.js http://127.0.0.1:8189 [스크린샷폴더] */
const { chromium, request } = require('playwright');
const BASE = process.argv[2], SHOT = process.argv[3] || '', PW = 'teacher123';
const sleep = ms => new Promise(r => setTimeout(r, ms));
(async () => {
  const out = { errors: [], overflow: {}, smallTouch: {} };
  const b = await chromium.launch();
  const overflow = (p, name) => p.evaluate(() => {
    const W = document.documentElement.clientWidth;
    const bad = Array.from(document.querySelectorAll('body *')).filter(e => {
      const r = e.getBoundingClientRect(); return r.width && (r.right > W + 1 || r.left < -1);
    }).filter(e => !e.closest('.toast, .xs-toast')).map(e => e.tagName + '.' + e.className).slice(0, 5);
    return { sw: document.documentElement.scrollWidth, W, bad };
  }).then(v => { out.overflow[name] = v; return v; });
  const small = (p, name) => p.evaluate(() => Array.from(document.querySelectorAll('#act button, #act a.btn, .xs-result button, .xs-pin button, .sa-bar .btn, .sa-box .btn, .c-item button'))
    .filter(e => { const r = e.getBoundingClientRect(); return r.width && r.height < 47; }).map(e => e.textContent + ':' + Math.round(e.getBoundingClientRect().height)).slice(0, 5))
    .then(v => { if (v.length) out.smallTouch[name] = v; });
  const shot = async (p, n) => { if (SHOT) await p.screenshot({ path: SHOT + '/' + n + '.png', fullPage: true }); };
  let n = 0;
  async function phone(width, opts) {
    opts = opts || {};
    const ctx = await b.newContext({ viewport: { width, height: 760 }, isMobile: true, hasTouch: true });
    if (opts.skew) await ctx.addInitScript(sk => { const r = Date.now.bind(Date); Date.now = () => r() + sk; }, opts.skew);
    if (opts.noAudio) await ctx.addInitScript(() => { try { delete window.AudioContext; delete window.webkitAudioContext; window.AudioContext = undefined; window.webkitAudioContext = undefined; } catch (e) { } });
    const p = await ctx.newPage();
    const name = '학생' + '가나다라마바사아자차카타파하'.charAt(n % 14) + '가나다라마바사아자차카타파하'.charAt(Math.floor(n / 14)); n++;
    p.on('pageerror', e => out.errors.push(name + ': ' + e.message));
    const r = await (await p.request.post(BASE + '/api/signup', { data: { name, grade: '초4', pin: '1111' } })).json();
    if (!r.ok) throw new Error('signup ' + JSON.stringify(r));
    p._name = name;
    return p;
  }
  const view = (p, sid) => p.evaluate(async sid => (await fetch('/api/stations/' + sid)).json(), sid);
  const waitText = async (p, sel, text, ms) => {
    const end = Date.now() + (ms || 8000);
    while (Date.now() < end) {
      const t = await p.evaluate(s => Array.from(document.querySelectorAll(s)).map(e => e.textContent).join('\n'), sel).catch(() => '');
      if (t.indexOf(text) >= 0) return t;
      await sleep(250);
    }
    throw new Error('wait ' + sel + ' "' + text + '"');
  };
  const clickText = (p, sel, text) => p.locator(sel, { hasText: text }).first().click();
  try {
    const adm = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    await adm.post('/api/admin/settings', { data: { host_ip_override: '127.0.0.1', mode: 'free' } });
    out.pinSet = (await (await adm.post('/api/admin/stations/pin', { data: { pin: '1234' } })).json()).ok;
    // v4.6.0: 학생 휴대폰 [선생님 결과 입력]은 기본 끔 — 이 검사(v4.1 흐름)는 켜고 하며, 화면 글자는 예전 이름 '코인'으로 본다
    await adm.post('/api/admin/staff/settings', { data: { station_phone_result: true, point_name: '코인' } });
    await adm.post('/api/admin/stations/st_swing', { data: { timer_play_sec: 35 } });

    // ---------- 1. 다트: 참가 화면 320/375/430, 참가·시작·끝났어요 ----------
    const A = await phone(320), B = await phone(375);
    for (const w of [320, 375, 430]) {
      await A.setViewportSize({ width: w, height: 760 });
      await A.goto(BASE + '/station/st_darts');
      await A.waitForSelector('#act .btn');
      await overflow(A, 'station_free_' + w);
    }
    await A.setViewportSize({ width: 320, height: 760 });
    out.freeTitle = await A.textContent('#name');
    out.freeState = await A.textContent('#state');
    out.cards = await A.$$eval('#cards .st-card', e => e.length);
    out.rewards = await A.textContent('#rew');
    out.spaceHiddenDarts = await A.$eval('#space', e => e.hidden);
    await small(A, 'free');
    await clickText(A, '#act button', '참가하기');
    await waitText(A, '#act', '모이는 중');
    await B.goto(BASE + '/station/st_darts');
    await B.waitForSelector('#act .btn');
    await clickText(B, '#act button', '참가하기');
    out.gatherNamesA = await waitText(A, '#act .st-plist', B._name, 6000);
    await small(A, 'gather');
    await overflow(A, 'station_gather_320');
    await clickText(A, '#act button', '경기 시작');
    await waitText(A, '#act', '경기 중');
    await clickText(A, '#act button', '끝났어요');
    out.stepsA = await waitText(A, '#act .st-steps', '② 선생님 부름');
    out.stateB = await waitText(B, '#act', '결과 입력 대기');
    await overflow(A, 'station_resultwait_320');
    await small(A, 'resultwait');
    await shot(A, 'station_result_wait_320');

    // ---------- 2. 관리자 화면: 호출 띠·탭·설정 창·대시보드 ----------
    const actx = await b.newContext({ viewport: { width: 1280, height: 900 } });
    const ad = await actx.newPage();
    ad.on('pageerror', e => out.errors.push('admin: ' + e.message));
    await ad.request.post(BASE + '/api/admin/login', { data: { password: PW } });
    await ad.goto(BASE + '/admin');
    out.strip = await waitText(ad, '#station-strip', '끝났어요', 8000);
    await waitText(ad, '#main', '🎲 현장 보드게임', 8000);
    await ad.click('nav button:has-text("현장 게임 관리")');
    out.adminTab = await waitText(ad, '#main', '원숭이 꼬리 게임', 8000);
    out.adminPanels = await ad.$$eval('.xs-st', e => e.length);
    await ad.locator('.xs-st', { hasText: '얼음 부수기' }).locator('button', { hasText: '설정' }).click();
    await ad.waitForSelector('.xs-modal-box fieldset');
    out.settingsLegends = await ad.$$eval('.xs-modal-box legend', e => e.map(x => x.textContent));
    out.settingsHasCleanup = (await ad.textContent('.xs-modal-box')).indexOf('정리 시간(초)') >= 0;
    await ad.locator('.xs-modal-box button', { hasText: '닫기' }).last().click();
    await shot(ad, 'admin_stations');

    // ---------- 3. 호출판(선생님 휴대폰 375): 4자리 → 확인 → 결과 입력(승자 고르기) ----------
    const tctx = await b.newContext({ viewport: { width: 375, height: 760 }, isMobile: true, hasTouch: true });
    const T = await tctx.newPage();
    T.on('pageerror', e => out.errors.push('teacher: ' + e.message));
    await T.goto(BASE + '/teacher/calls');
    await T.waitForSelector('#login:not([hidden]) .xs-pin-k');
    await overflow(T, 'calls_login_375');
    await small(T, 'calls_login');
    for (const k of ['1', '2', '3', '4']) await clickText(T, '.xs-pin-k', k);
    out.callsList = await waitText(T, '#list', '끝났어요', 8000);
    await overflow(T, 'calls_list_375');
    await small(T, 'calls_list');
    await clickText(T, '.c-item button', '확인(가는 중)');
    out.ackOnStudent = await waitText(A, '#act .st-steps', '③ 선생님 오는 중', 8000);
    await clickText(T, '.c-item button', '결과 입력');
    await T.waitForSelector('.xs-result .xs-pick');
    out.question = await T.textContent('.xs-r-q');
    await clickText(T, '.xs-pick', A._name);
    await sleep(500);
    await overflow(T, 'calls_result_375');
    await small(T, 'calls_result');
    await clickText(T, '.xs-save', '저장하기');
    out.confirm = await waitText(T, '.xs-r-sum', '승리: ' + A._name);
    await clickText(T, '.xs-r-confirm button', '저장');
    await waitText(T, '.xs-r-done', '저장했어요');
    out.resultA = await waitText(A, '#result', '승리', 8000);
    out.resultB = await waitText(B, '#result', '다음엔 이길 수 있어요', 8000);
    await overflow(A, 'station_result_320');

    // ---------- 4. 학생 휴대폰에서 선생님 4자리 → 결과 입력(패자 고르기, 젠가) ----------
    const C = await phone(430), D = await phone(375);
    for (const p of [C, D]) { await p.goto(BASE + '/station/st_jenga'); await p.waitForSelector('#act .btn'); await clickText(p, '#act button', '참가하기'); }
    await waitText(C, '#act', '모이는 중');
    await clickText(C, '#act button', '경기 시작');
    await waitText(C, '#act', '경기 중');
    await clickText(C, '#act button', '선생님: 여기서 결과 입력');
    await C.waitForSelector('.xs-pin-k');
    out.pinInputs = await C.$$eval('#act input', e => e.length);   // 키보드 입력칸 없음
    for (const k of ['9', '9', '9', '9']) await clickText(C, '.xs-pin-k', k);
    out.wrongPin = await waitText(C, '.xs-pin-msg', '비밀번호가 맞지 않아요');
    for (const k of ['1', '2', '3', '4']) await clickText(C, '.xs-pin-k', k);
    await C.waitForSelector('.xs-result .xs-pick');
    out.jengaQ = await C.textContent('.xs-r-q');
    await clickText(C, '.xs-pick', D._name);
    await overflow(C, 'phone_result_430');
    await clickText(C, '.xs-save', '저장하기');
    await clickText(C, '.xs-r-confirm button', '저장');
    await waitText(C, '.xs-r-done', '저장했어요');
    out.resultC = await waitText(C, '#result', '승리', 8000);
    out.resultD = await waitText(D, '#result', '다음엔', 8000);
    out.cleanup = await waitText(D, '#state', '정리 중', 8000);

    // ---------- 5. 지도: 보드게임 존 + 줄 서기 띠 → 차례 알림(전체 화면) ----------
    const E = await phone(320), F = await phone(375), G = await phone(375);
    for (const p of [F, G]) { await p.goto(BASE + '/station/st_stick'); await p.waitForSelector('#act .btn'); await clickText(p, '#act button', '참가하기'); }
    await clickText(F, '#act button', '경기 시작');
    await E.goto(BASE + '/station/st_stick');
    await waitText(E, '#act', '줄 서기');
    await clickText(E, '#act button', '줄 서기');
    out.queueE = await waitText(E, '#act', '줄 1번째');
    await E.goto(BASE + '/map');
    out.zone = await waitText(E, '#board-zone', '🎲 보드게임 존', 8000);
    out.zoneItems = await E.$$eval('#board-zone .bz-item', e => e.length);
    out.bar = await waitText(E, '.sa-bar', '줄 1번째', 8000);
    await overflow(E, 'map_queue_320');
    await small(E, 'map_bar');
    const mid = (await view(F, 'st_stick')).match.id;
    const form = await (await adm.get('/api/stations/match/' + mid + '/form')).json();
    const outs = {}; form.participants.forEach((p, i) => { outs[p.student_id] = i ? 'lose' : 'win'; });
    out.saveStick = (await (await adm.post('/api/stations/match/' + mid + '/result', { data: { outcomes: outs, confirmed: true } })).json()).ok;
    out.alert = await waitText(E, '.sa-over', '차례예요', 8000);
    await overflow(E, 'map_alert_320');
    await small(E, 'map_alert');
    await shot(E, 'map_turn_alert_320');
    // v4.1.9: 결과는 공통 알림 상자(notify.js)로 한 번 — 결과 팝업(.sa-over) 대신
    out.resultPopupF = await waitText(F, '.xt-toast', '바잡기', 12000);

    // ---------- 6. 엉덩이 털기 타이머: 두 휴대폰 시간 맞춤(한 대는 시계 5초 어긋남)·카운트다운·소리 순서·새로고침 ----------
    const S1 = await phone(320), S2 = await phone(375, { skew: 5000 });
    for (const p of [S1, S2]) { await p.goto(BASE + '/station/st_swing'); await p.waitForSelector('#act .btn'); await clickText(p, '#act button', '참가하기'); }
    await waitText(S1, '#act', '게임 시작하기', 8000);
    await waitText(S2, '#act', '게임 시작하기', 8000);
    out.timerBefore = await S1.textContent('#act .xs-timer');
    await S1.evaluate(() => XS.sync(4));
    await S2.evaluate(() => XS.sync(4));
    out.skewOffsetMs = await S2.evaluate(() => XS.clock.offset);
    await clickText(S1, '#act button', '게임 시작하기');
    await S1.waitForSelector('.xs-count-over:not([hidden])', { timeout: 5000 });
    out.countNum = await S1.textContent('.xs-count-num');
    out.countFits = await S1.evaluate(() => { const r = document.querySelector('.xs-count-num').getBoundingClientRect(); return r.right <= document.documentElement.clientWidth + 1 && r.left >= -1; });
    await overflow(S1, 'swing_countdown_320');
    await shot(S1, 'swing_countdown_320');
    await waitText(S2, '#act .xs-timer', '경기 끝까지', 9000);
    await waitText(S1, '#act .xs-timer', '경기 끝까지', 9000);
    const diffs = [];
    for (let i = 0; i < 4; i++) {
      const [r1, r2] = await Promise.all([S1, S2].map(p => p.evaluate(() => parseFloat(document.querySelector('#act .xs-timer').getAttribute('data-remaining')))));
      diffs.push(Math.abs(r1 - r2));
      await sleep(700);
    }
    out.syncDiffs = diffs;
    // 새로고침 후 이어서
    await S2.reload();
    await waitText(S2, '#act .xs-timer', '경기 끝까지', 9000);
    await sleep(400);
    const [q1, q2] = await Promise.all([S1, S2].map(p => p.evaluate(() => parseFloat(document.querySelector('#act .xs-timer').getAttribute('data-remaining')))));
    out.afterReloadDiff = Math.abs(q1 - q2);
    out.afterReloadRemain = q2;
    await overflow(S2, 'swing_play_375');
    // 끝까지 기다림(경기 35초) → 결과 입력 대기 + 자동 호출
    await waitText(S1, '#act', '결과 입력 대기', 45000);
    await sleep(800);
    out.cueLog1 = await S1.evaluate(() => window.__xsCueLog.map(c => ({ cue: c.cue, wanted: c.wanted })));
    out.cueLog2 = await S2.evaluate(() => window.__xsCueLog.filter(c => c.wanted).map(c => c.cue));
    out.timerEndText = await S1.textContent('#act .xs-timer');
    const calls = await (await adm.get('/api/admin/stations/calls')).json();
    out.autoCall = calls.calls.filter(c => c.station_id === 'st_swing').map(c => c.kind);
    // 현황판
    const bctx = await b.newContext({ viewport: { width: 1280, height: 800 } });
    const BD = await bctx.newPage();
    BD.on('pageerror', e => out.errors.push('board: ' + e.message));
    await BD.goto(BASE + '/board');
    out.board = await waitText(BD, '#board-stations', '엉덩이 털기', 8000);
    out.boardCall = await waitText(BD, '#board-stations', '타이머 종료', 8000);
    // 결과(남은 공 적은 쪽) — 관리자 PC 결과 입력 창(개수 도우미)
    await ad.click('nav button:has-text("현장 게임 관리")');
    await waitText(ad, '#main', '엉덩이 털기', 8000);
    await ad.locator('.xs-st', { hasText: '엉덩이 털기' }).locator('button', { hasText: '결과 입력' }).first().click();
    await ad.waitForSelector('.xs-modal .xs-r-count');
    out.countRows = await ad.$$eval('.xs-modal .xs-r-count', e => e.length);
    await ad.locator('.xs-modal .xs-r-count').nth(0).locator('button', { hasText: '+' }).click();
    await ad.locator('.xs-modal .xs-r-count').nth(1).locator('button', { hasText: '+' }).click();
    await ad.locator('.xs-modal .xs-r-count').nth(1).locator('button', { hasText: '+' }).click();
    await clickText(ad, '.xs-modal button', '개수로 승패 고르기');
    await sleep(600);
    out.countOutcomes = await ad.$$eval('.xs-modal .xs-r-line', e => e.map(x => (x.querySelector('.xs-seg.on') || {}).textContent || ''));
    await clickText(ad, '.xs-modal .xs-save', '저장하기');
    await clickText(ad, '.xs-modal .xs-r-confirm button', '저장');
    await waitText(ad, '.xs-modal', '저장했어요', 6000);

    // ---------- 7. 소리를 낼 수 없는 휴대폰: 시작 버튼을 눌러도 화면 안내 ----------
    out.cleanupDoneAdmin = (await (await adm.post('/api/admin/stations/st_swing/cleanup_done')).json()).ok;
    const S3 = await phone(375, { noAudio: true }), S4 = await phone(375);
    for (const p of [S3, S4]) { await p.goto(BASE + '/station/st_swing'); await p.waitForSelector('#act .btn'); await clickText(p, '#act button', '참가하기'); }
    await waitText(S3, '#act', '게임 시작하기', 8000);
    await clickText(S3, '#act button', '게임 시작하기');
    out.soundOff = await waitText(S3, '#act', '소리가 꺼져 있어요', 8000);
    out.redoBtn = await waitText(S3, '#act', '다시 하기', 6000);
    const mid2 = (await view(S3, 'st_swing')).match.id;
    out.adminTimerStop = (await (await adm.post('/api/admin/stations/match/' + mid2 + '/timer_stop')).json()).ok;
    out.stoppedText = await waitText(S4, '#act .xs-timer', '선생님 종료', 8000).catch(() => S4.textContent('#act .xs-timer'));
    out.errors = out.errors.filter(x => !/ResizeObserver/.test(x));
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  }
  await b.close();
  console.log(JSON.stringify(out));
})();
