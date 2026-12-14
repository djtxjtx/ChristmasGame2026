// 학생 휴대폰 흐름 E2E (Dart 서버 + Flutter 학생 웹, Chromium 휴대폰 에뮬레이션·터치). legacy tests/ui_mobile_test.py·intro_check.js 의
// 게임 화면 부분을 옮김. 결과: 마지막 줄 JSON.
//  A) 소개 화면 검사 (활성 게임 전부, 320×568): 그림 카드 2~4장, 스크롤 없이 [▶ 시작하기], 가로 넘침 없음, 홍보 슬롯 game_intro,
//     lv1 시작 직후 손가락 시범 4초 → 사라짐
//  B) 학생 플레이 (샘플 게임, 320·375·430): 소개 공지 띠·홍보 → 게임 중 공지·홍보·🙋 없음 → 백그라운드 일시정지(공지·🙋 보임)
//     → (375) 휴대폰 눕힘: 회전 안내 + 게임 일시정지 → 세로로 → 계속 → (320) 끝나기 직전 오프라인 → 결과 보관·재전송 안내
//     → 온라인 → 자동 재전송 → 결과 화면(홍보 game_result 같은 크기, 공지 띠, 🙋) → 서버 기록 1번
//  C) 네트워크 감사: 외부 요청 0, CSP 위반 0, 페이지 오류 0
// 사용: node student.js <BASE> [스크린샷 폴더]
'use strict';
const path = require('path');
const L = require(path.resolve(__dirname, '../apps/student_web/test_e2e/lib.js'));
const U = require(path.resolve(__dirname, 'ui.js'));   // semantics 없이 화면 찾기·누르기 (cgHarness.ui)
const { playwright } = L;
const BASE = process.argv[2];
const SHOT = process.argv[3] && !process.argv[3].startsWith('--') ? process.argv[3] : '';
// --semantics=on 이면 접근성 트리를 켠 채로, 기본(off)은 실제 휴대폰과 같은 보통 경로
const SEM = process.argv.includes('--semantics=on');
const PW = 'teacher123';
const sleep = ms => new Promise(r => setTimeout(r, ms));

(async () => {
  const out = { semantics: SEM ? 'on' : 'off', intro: [], plays: {}, errors: [], csp: [], external: [], requests: 0 };
  const reqs = [];
  const browser = await playwright.chromium.launch();
  const watch = p => {
    L.audit(p, reqs);
    p.on('pageerror', e => out.errors.push(e.message));
    p.on('console', m => { if (/Content Security Policy/i.test(m.text())) out.csp.push(m.text().slice(0, 200)); });
  };
  const H = (p, f) => p.evaluate(`window.cgHarness && window.cgHarness.${f}()`);
  const waitPhase = async (p, re, ms = 30000) => {
    const t0 = Date.now();
    for (;;) {
      const ph = await H(p, 'phase').catch(() => null);
      if (ph && re.test(ph)) return ph;
      if (Date.now() - t0 > ms) throw new Error('phase timeout ' + re + ' (now ' + ph + ')');
      await sleep(100);
    }
  };
  const box = async (p, label) => {
    const n = await U.waitFor(p, label, { timeout: 6000 }).catch(() => null);
    return n ? { w: Math.round(n.w), h: Math.round(n.h), left: Math.round(n.x), right: Math.round(n.right), top: Math.round(n.y) } : null;
  };
  try {
    // ---------------- 선생님 준비 (API)
    const adm = await playwright.request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    let r = await (await adm.post('/api/admin/login', { data: { password: PW } })).json();
    if (!r.ok) throw new Error('admin login ' + JSON.stringify(r));
    await adm.post('/api/admin/settings', { data: { mode: 'free' } });
    await adm.post('/api/admin/games/g_sample/state', { data: { active: true, confirm: true } });
    const sp = await (await adm.get('/api/admin/promo')).json();
    if (!(sp.sponsors || []).some(s => s.name === '게임 홍보 시험')) {
      await adm.post('/api/admin/promo/sponsors', { data: { name: '게임 홍보 시험', short_text: '아주 긴 홍보 문구 '.repeat(10), slots: ['game_intro', 'game_result'], active: true } });
    }
    const games = ((await (await adm.get('/api/admin/games')).json()).games || []).filter(g => g.active && !g.archived);

    // ---------------- A) 소개 화면 (320×568, 초1 = lv1)
    {
      const ctx = await L.newPhone(browser, 320, { height: 568, semantics: SEM });
      const p = await ctx.newPage();
      watch(p);
      r = await (await p.request.post(BASE + '/api/signup', { data: { name: '소개김' + Date.now() % 1000, grade: '초1', pin: '4826' } })).json();
      if (!r.ok) {
        const names = '가나다라마바사';
        r = await (await p.request.post(BASE + '/api/signup', { data: { name: '소개' + names[Date.now() % 7] + names[(Date.now() >> 3) % 7], grade: '초1', pin: '4826' } })).json();
      }
      for (const g of games) {
        const row = { id: g.id, module: g.module };
        try {
          await p.goto(`${BASE}/?debug=1#/play/${g.id}`);
          await waitPhase(p, /^intro$/, 40000);
          await sleep(700);
          const st = await U.waitFor(p, '▶ 시작하기', { button: true });
          row.startTop = Math.round(st.y); row.startBottom = Math.round(st.bottom);
          row.startVisible = st.y >= 0 && st.bottom <= 568 && st.h >= 48;
          row.semantics = await U.semanticsOn(p);
          const ov = await U.overflow(p);
          row.noHScroll = ov.ok;
          row.cards = +(await H(p, 'cards'));
          row.promo = await box(p, 'promo-slot game_intro');
          if (SHOT) await p.screenshot({ path: `${SHOT}/intro_${g.module}_320.png` });
          await U.tap(p, '▶ 시작하기', { button: true });
          await waitPhase(p, /^playing$/, 40000);
          const tStart = Date.now();
          await sleep(500);
          row.demoShown = (await H(p, 'demo')) === 'true';
          await sleep(Math.max(0, 3100 - (Date.now() - tStart)));
          row.demo4s = (await H(p, 'demo')) === 'true';
          await sleep(Math.max(0, 4600 - (Date.now() - tStart)));
          row.demoGone = (await H(p, 'demo')) === 'false';
          row.playOverflow = (await U.overflow(p)).ok;
        } catch (e) { row.error = String(e.message || e).slice(0, 200); }
        out.intro.push(row);
      }
      await ctx.close();
    }

    // ---------------- B) 학생 플레이 (샘플 게임) — 폭마다
    await adm.post('/api/admin/announce', { data: { text: '3층 강당으로 모여요 (게임 화면 시험)', target: 'all', duration: 0, important: false } });
    for (const W of [320, 375, 430]) {
      const s = {};
      out.plays[W] = s;
      const H0 = W === 320 ? 568 : W === 375 ? 667 : 932;
      const ctx = await L.newPhone(browser, W, { height: H0, semantics: SEM });
      const p = await ctx.newPage();
      watch(p);
      try {
        const SYL = '가나다라마바사아자차카타파하';
        const nm = '김' + Array.from({ length: 3 }, () => SYL[Math.floor(Math.random() * SYL.length)]).join('');
        r = await (await p.request.post(BASE + '/api/signup', { data: { name: nm, grade: '초3', pin: '4826' } })).json();
        s.signup = r.ok;
        const before = (await (await p.request.get(BASE + '/api/me/status')).json()).progress;
        await p.goto(`${BASE}/?debug=1#/play/g_sample`);
        await waitPhase(p, /^intro$/, 40000);
        await sleep(800);
        s.introNotice = await U.exists(p, 'notice-banner intro');
        s.introHelp = await U.exists(p, /🙋 선생님 도와주세요/);
        s.promoIntro = await box(p, 'promo-slot game_intro');
        s.introOverflow = await U.overflow(p);
        await U.tap(p, '▶ 시작하기', { button: true });
        await waitPhase(p, /^(countdown|playing)$/, 30000);
        s.countdownChrome = { notice: await U.exists(p, /^notice-banner/), promo: await U.exists(p, /^promo-slot/), help: await U.exists(p, /🙋/) };
        await waitPhase(p, /^playing$/, 10000);
        await sleep(600);
        s.playChrome = { notice: await U.exists(p, /^notice-banner/), promo: await U.exists(p, /^promo-slot/), help: await U.exists(p, /🙋/) };
        s.playOverflow = await U.overflow(p);
        if (SHOT) await p.screenshot({ path: `${SHOT}/play_sample_${W}.png` });
        // 별 몇 개 누르기
        for (let i = 0; i < 8; i++) {
          for (const [x, y] of JSON.parse(await H(p, 'targets'))) await p.touchscreen.tap(x, y);
          await sleep(250);
        }
        // 백그라운드 → 일시정지 화면: 공지·🙋 보임
        await p.evaluate(() => {
          Object.defineProperty(document, 'hidden', { configurable: true, get: () => true });
          Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'hidden' });
          document.dispatchEvent(new Event('visibilitychange'));
        });
        await sleep(400);
        s.bgPaused = (await H(p, 'phase')) === 'paused';
        const e1 = +(await H(p, 'elapsed'));
        await sleep(1500);
        s.clockStopped = Math.abs(+(await H(p, 'elapsed')) - e1) < 0.001;
        await p.evaluate(() => { delete document.hidden; delete document.visibilityState; document.dispatchEvent(new Event('visibilitychange')); });
        await sleep(400);
        s.pauseNotice = await U.exists(p, 'notice-banner pause');
        s.pauseHelp = await U.exists(p, /🙋 선생님 도와주세요/);
        s.pausePromo = await U.exists(p, /^promo-slot/);
        if (SHOT) await p.screenshot({ path: `${SHOT}/pause_sample_${W}.png` });
        await U.tap(p, '계속하기', { button: true });
        await waitPhase(p, /^playing$/, 8000);
        // 휴대폰 눕히기 (375 만): 회전 안내 + 게임 일시정지
        if (W === 375) {
          await p.setViewportSize({ width: 667, height: 375 });
          await sleep(900);
          s.rotateNotice = await U.exists(p, 'rotate-notice');
          s.rotatePaused = (await H(p, 'phase')) === 'paused';
          if (SHOT) await p.screenshot({ path: `${SHOT}/rotate_${W}.png` });
          await p.setViewportSize({ width: W, height: H0 });
          await sleep(900);
          s.rotateNoticeGone = !(await U.exists(p, 'rotate-notice'));
          await U.tap(p, '계속하기', { button: true });
          await waitPhase(p, /^playing$/, 8000);
        }
        // 끝나기 직전 오프라인 (320 만): 결과를 기기에 보관 → 온라인 되면 자동 재전송
        if (W === 320) {
          const settings = JSON.parse(await H(p, 'settings'));
          for (;;) {
            const el = +(await H(p, 'elapsed'));
            if (el > settings.time_limit - 2) break;
            for (const [x, y] of JSON.parse(await H(p, 'targets'))) await p.touchscreen.tap(x, y);
            await sleep(200);
          }
          await ctx.setOffline(true);
          await waitPhase(p, /^ending$/, 10000);
          await sleep(2500);
          s.offlinePending = +(await H(p, 'pending'));
          s.offlineStored = await p.evaluate(() => { try { return JSON.parse(localStorage.getItem('xmas_pending_results') || '[]').length; } catch (e) { return -1; } });
          s.offlineText = await U.exists(p, /연결이 끊겼어요/);
          if (SHOT) await p.screenshot({ path: `${SHOT}/offline_${W}.png` });
          await ctx.setOffline(false);
        }
        await waitPhase(p, /^(result|message)$/, 60000);
        s.phase = await H(p, 'phase');
        await sleep(1500);
        const resp = JSON.parse(await H(p, 'result') || 'null') || {};
        s.serverOk = resp.ok === true;
        s.submitCalls = +(await H(p, 'submitCalls'));
        s.pendingAfter = +(await H(p, 'pending'));
        s.resultNotice = await U.exists(p, 'notice-banner result');
        s.resultHelp = await U.exists(p, /🙋 선생님 도와주세요/);
        s.promoResult = await box(p, 'promo-slot game_result');
        s.resultOverflow = await U.overflow(p);
        if (SHOT) await p.screenshot({ path: `${SHOT}/result_sample_${W}.png` });
        const after = (await (await p.request.get(BASE + '/api/me/status')).json()).progress;
        s.progress = { before, after };
        const plays = await (await adm.get('/api/admin/students')).json().catch(() => null);
        s.recordedOnce = after && before && after.completed === before.completed + 1;
      } catch (e) { s.fatal = String(e.stack || e).slice(0, 400); if (process.env.E2E_FAIL_SHOT || SHOT) await p.screenshot({ path: `${SHOT || '/tmp'}/fail_${W}.png` }).catch(() => { }); }
      await ctx.close();
    }
    await adm.post('/api/admin/announce/clear', { data: {} });
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  }
  out.requests = reqs.length;
  out.external = L.externalOf(reqs).map(x => x.url);
  await browser.close();
  console.log(JSON.stringify(out));
})();
