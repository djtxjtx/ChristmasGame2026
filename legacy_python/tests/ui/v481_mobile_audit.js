/* v4.8.1 안정화 — 모든 화면 모바일 자동 점검.
 * 조건: 폭 320·375·390·430 × 글꼴 100%·130% × 기기 2종(아이폰 사파리 흉내·안드로이드 크롬 흉내).
 *   ※ 이 컴퓨터에는 WebKit 이 없어(내려받기 막힘) 두 기기 모두 Chromium 에뮬레이션이다(사용자 에이전트·터치·화면 크기만 흉내).
 *     실제 iPhone Safari 의 입력칸 자동 확대는 "입력칸 글자 16px 미만" 검사로 대신 잡는다. 실기 확인은 TEST_REPORT.md 에 미검증.
 *   ※ 글꼴 130%: 휴대폰 글자 크기 설정 흉내 — 검사 직전 화면의 모든 요소 글자 크기를 1.3배로 키운다(원래 값은 되돌릴 수 있게 보관).
 * 검사: 가로 스크롤 · 화면 밖 요소 · 글자 잘림 · 글자 겹침 · 입력칸 글자 16px 이상 · 버튼 높이(학생 44px, 담당 선생님 72px)
 *       · 입력칸을 누른 상태(포커스)에서 다시 검사 · JavaScript 오류.
 * 사용: node tests/ui/v481_mobile_audit.js http://127.0.0.1:8300 [스크린샷폴더] [--quick]
 *   --quick: 폭 375·글꼴 100%·안드로이드만(빠른 확인용). 결과 JSON 한 줄. */
const fs = require('fs');
const path = require('path');
const { chromium, request } = require('playwright');

const BASE = process.argv[2];
const SHOT = process.argv[3] && !process.argv[3].startsWith('--') ? process.argv[3] : '';
const QUICK = process.argv.includes('--quick');
const ONLY = (process.argv.find(a => a.startsWith('--only=')) || '').slice(7);
const PW = process.env.CG_AUDIT_PW || 'teacher123';   // 인터넷 사이트 방식은 12자 이상(CG_AUDIT_PW 로 바꿈)
const sleep = ms => new Promise(r => setTimeout(r, ms));

const WIDTHS = QUICK ? [375] : [320, 375, 390, 430];
const SCALES = QUICK ? [100] : [100, 130];
const PROF_ARG = (process.argv.find(a => a.startsWith('--profile=')) || '').slice(10);
const PROFILES = PROF_ARG ? [PROF_ARG] : QUICK ? ['android'] : ['iphone', 'android'];
const UA = {
  iphone: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1',
  android: 'Mozilla/5.0 (Linux; Android 14; SM-S921N) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
};
const SCREENSHOT_KEEP = { width: 375, scale: 100, profile: 'iphone' };   // 저장소에 남기는 대표 스크린샷 조건(전체는 --all-shots)
const ALL_SHOTS = process.argv.includes('--all-shots');

/* ---------------------------------------------------------------- 화면 안에서 도는 검사 */
function scaleFonts(f) {
  // 이전에 키운 글자를 되돌린 뒤, 지금 화면 전체의 원래 글자 크기를 한꺼번에 재고 f 배로 바꾼다.
  document.querySelectorAll('[data-a-fs]').forEach(e => { e.style.fontSize = e.getAttribute('data-a-fs') === '-' ? '' : e.getAttribute('data-a-fs'); e.removeAttribute('data-a-fs'); });
  if (f === 1) return;
  const all = [document.documentElement, ...document.querySelectorAll('body, body *')];
  const sizes = all.map(e => parseFloat(getComputedStyle(e).fontSize));
  all.forEach((e, i) => {
    if (!(sizes[i] > 0) || e instanceof SVGElement) return;
    e.setAttribute('data-a-fs', e.style.fontSize || '-');
    e.style.setProperty('font-size', (sizes[i] * f).toFixed(2) + 'px', 'important');
  });
}

function audit(opt) {
  window.scrollTo(0, 0);
  const W = document.documentElement.clientWidth || innerWidth;
  const out = { hscroll: 0, offscreen: [], clipped: [], overlap: [], inputFont: [], shortBtn: [], coinWord: [] };
  const sw = Math.max(document.documentElement.scrollWidth, document.body ? document.body.scrollWidth : 0);
  if (sw > W + 1) out.hscroll = sw - W;
  const label = e => ((e.getAttribute && (e.getAttribute('aria-label') || e.id)) || '') + '|' + (e.innerText || e.value || e.placeholder || e.tagName).trim().replace(/\s+/g, ' ').slice(0, 24);
  const hiddenUp = e => {
    if (e.checkVisibility && !e.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true })) return true;   // 닫힌 <details> 안 등
    for (let x = e; x && x.nodeType === 1; x = x.parentElement) {
      const s = getComputedStyle(x);
      if (x.hidden || s.display === 'none' || s.visibility === 'hidden' || parseFloat(s.opacity) < 0.05 || x.getAttribute('aria-hidden') === 'true') return true;
    }
    return false;
  };
  // 화면 읽기 프로그램 전용(1~2px·clip) 요소는 보이는 글자가 아니다
  const srOnly = e => { const r = e.getBoundingClientRect(); const s = getComputedStyle(e); return r.width <= 2 || r.height <= 2 || (s.clip && s.clip !== 'auto') || (s.clipPath && s.clipPath.startsWith('inset(50%')); };
  const vis = e => { const r = e.getBoundingClientRect(); return r.width > 0.5 && r.height > 0.5 && !hiddenUp(e) && !srOnly(e); };
  // 조상 중 내용을 자르거나 스크롤하는 상자(그 상자가 화면 안이면 의도한 가로 스크롤·잘라 보이기로 본다)
  const clipAncestor = e => {
    for (let x = e.parentElement; x && x !== document.body && x !== document.documentElement; x = x.parentElement) {
      const s = getComputedStyle(x);
      if (s.overflowX !== 'visible') return x;
      if (s.position === 'fixed') return null;
    }
    return null;
  };
  const skip = e => opt.skip && e.closest(opt.skip);
  const ownText = e => [...e.childNodes].some(n => n.nodeType === 3 && n.textContent.trim());
  const isCtl = e => /^(BUTTON|INPUT|SELECT|TEXTAREA|A|IMG|CANVAS|VIDEO|LABEL|SUMMARY)$/.test(e.tagName) || e.getAttribute('role') === 'button';
  const leaves = [];
  document.querySelectorAll('body *').forEach(e => {
    if (e.closest('script,style,template,noscript')) return;
    if (!(ownText(e) || isCtl(e))) return;
    if (!vis(e) || skip(e)) return;
    const r = e.getBoundingClientRect();
    const s = getComputedStyle(e);
    // 화면 밖(가로)
    if (r.right > W + 1 || r.left < -1) {
      const ca = clipAncestor(e);
      let ok = false;
      if (ca) { const cr = ca.getBoundingClientRect(); ok = cr.left >= -1 && cr.right <= W + 1; }
      if (!ok && s.position === 'fixed' && (r.right <= 0 || r.left >= W)) ok = true;   // 밖에 숨겨 둔 서랍·알림
      if (!ok) out.offscreen.push(label(e) + ' @' + Math.round(r.left) + '~' + Math.round(r.right));
    }
    // 글자 잘림(넘친 글자를 잘라 숨김·말줄임)
    if (ownText(e) && !/^(INPUT|SELECT|TEXTAREA)$/.test(e.tagName)) {
      const cutX = e.scrollWidth > e.clientWidth + 1 && s.overflowX !== 'visible' && e.clientWidth > 0;
      const cutY = e.scrollHeight > e.clientHeight + 2 && (s.overflowY === 'hidden' || s.overflowY === 'clip') && e.clientHeight > 0;
      if (cutX || cutY) out.clipped.push(label(e) + (cutX ? ' (가로)' : ' (세로)'));
      if (s.textOverflow === 'ellipsis' && e.scrollWidth > e.clientWidth + 1) out.clipped.push(label(e) + ' (말줄임)');
    }
    // 입력칸 글자 16px 이상(아이폰 사파리 자동 확대 방지)
    if (/^(INPUT|SELECT|TEXTAREA)$/.test(e.tagName) && !/^(checkbox|radio|range|color|file|hidden|button|submit|reset|image)$/.test(e.type || '')) {
      if (parseFloat(s.fontSize) < 15.95) out.inputFont.push(label(e) + ':' + s.fontSize);
    }
    // 버튼 높이
    const btnLike = e.tagName === 'BUTTON' || e.getAttribute('role') === 'button' || (e.tagName === 'A' && /\bbtn\b/.test(e.className)) || (e.tagName === 'INPUT' && /^(button|submit)$/.test(e.type));
    if (opt.minBtn && btnLike && !(opt.btnSkip && e.closest(opt.btnSkip))) {
      if (r.height < opt.minBtn - 0.5) out.shortBtn.push(label(e) + ':' + Math.round(r.height) + 'px');
    }
    // 겹침 검사는 보통 흐름의 글자만(떠 있는 띠·배지·끈끈이 머리줄 안의 글자는 일부러 겹쳐 놓는 것)
    const floating = x => { for (let y = x; y && y !== document.body; y = y.parentElement) { const p = getComputedStyle(y).position; if (p === 'absolute' || p === 'fixed' || p === 'sticky') return true; } return false; };
    if (ownText(e) && !floating(e)) {
      // 실제 글자 줄 상자(Range.getClientRects): 여러 줄로 감긴 인라인 요소의 바깥 상자끼리 겹쳐 보이는 것은 겹침이 아님
      const rs = [];
      e.childNodes.forEach(n => { if (n.nodeType === 3 && n.textContent.trim()) { const rg = document.createRange(); rg.selectNodeContents(n); for (const q of rg.getClientRects()) if (q.width > 0.5 && q.height > 0.5) rs.push(q); } });
      if (rs.length) leaves.push({ e, rs });
    }
    // 포인트 이름: 학생·담당 선생님·마켓 화면에는 설정한 이름(기본 '포인트')만 — 예전 이름 '코인'이 남았는지
    if (opt.pointName && opt.pointName !== '코인' && ownText(e) && /코인/.test([...e.childNodes].filter(n => n.nodeType === 3).map(n => n.textContent).join(''))) out.coinWord.push(label(e));
  });
  // 글자 겹침: 서로 다른(조상·자손 아닌) 글자 상자가 작은 쪽 넓이의 30% 이상 겹침
  for (let i = 0; i < leaves.length && out.overlap.length < 10; i++) {
    for (let j = i + 1; j < leaves.length; j++) {
      const a = leaves[i], b = leaves[j];
      if (a.e.contains(b.e) || b.e.contains(a.e)) continue;
      let hit = false;
      for (const ra of a.rs) { for (const rb of b.rs) {
        const x = Math.min(ra.right, rb.right) - Math.max(ra.left, rb.left);
        const y = Math.min(ra.bottom, rb.bottom) - Math.max(ra.top, rb.top);
        if (x <= 0 || y <= 0) continue;
        const small = Math.min(ra.width * ra.height, rb.width * rb.height);
        if (x * y > small * 0.3) { hit = true; break; }
      } if (hit) break; }
      if (hit) { out.overlap.push(label(a.e) + ' ↔ ' + label(b.e)); break; }
    }
  }
  return out;
}

function focusTargets() {
  const xs = [...document.querySelectorAll('input, select, textarea')].filter(e => {
    if (/^(checkbox|radio|range|color|file|hidden|button|submit|reset|image)$/.test(e.type || '')) return false;
    const r = e.getBoundingClientRect(); const s = getComputedStyle(e);
    return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && !e.disabled && !e.readOnly;
  });
  xs.forEach((e, i) => e.setAttribute('data-a-focus', String(i)));
  return Math.min(xs.length, 3);
}

/* ---------------------------------------------------------------- 실행 */
(async () => {
  const out = { errors: [], screens: 0, runs: 0, fails: [], consoleErrors: [], webkit: false, notes: [] };
  const browser = await chromium.launch();
  const j = async r => (await r).json();
  try {
    // ---------- 준비: 관리자·담당자 8명·마켓·학생
    const adm = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    await adm.post('/api/admin/settings', { data: { mode: 'free', host_ip_override: '127.0.0.1' } });
    const staffList = (await j(adm.get('/api/admin/staff'))).staff;
    const STAFF = { 1: ['김마켓', '3030'], 2: ['이볼링', '2121'], 3: ['박원숭', '3131'], 4: ['박다트', '4821'], 5: ['정바잡', '5151'], 6: ['한엉덩', '6161'], 7: ['최테이블', '2468'], 8: ['윤엔에프', '8181'] };
    for (const r of staffList) if (STAFF[r.no]) await adm.post('/api/admin/staff/' + r.id, { data: { name: STAFF[r.no][0], pin: STAFF[r.no][1] } });
    await adm.post('/api/admin/market/settings', { data: { market_enabled: true, market_mode: 'both', market_open: true } });
    const cat = (await j(adm.post('/api/admin/market/categories', { data: { name: '과자' } }))).id;
    for (const [n, p] of [['초코과자', 10], ['아주아주긴이름의크리스마스특별선물과자세트', 25], ['사탕', 5]]) await adm.post('/api/admin/market/items', { data: { category_id: cat, on_sale: true, name: n, price: p, stock: 20 } });
    const STUDENTS = [['김하늘', '초1'], ['박서준', '고3']];
    for (const [n, g] of STUDENTS) {
      const r = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
      await r.post('/api/signup', { data: { name: n, grade: g, pin: '1111' } });
      await r.dispose();
    }
    const games = (await j(adm.get('/api/admin/games'))).games.filter(g => !g.archived && g.module !== '_template' && g.active !== false);
    const tags = (await j(adm.get('/api/admin/tags'))).tags || [];
    const gameTag = id => (tags.find(t => t.game_id === id && t.kind === 'GAME') || {}).code;

    // ---------- 화면 목록
    // kind: student(버튼 44px) · staff(72px) · admin(쉬운 모드·로그인 44px, 전문가 모드는 버튼 기준 없음) · kiosk(44px)
    const R = [];
    const add = (name, auth, url, kind, extra) => R.push(Object.assign({ name, auth, url, kind }, extra || {}));
    add('첫 화면', 'none', '/', 'student');
    add('학생 로그인', 'none', '/login', 'student');
    add('학생 회원가입', 'none', '/join', 'student');
    add('네트워크 확인', 'none', '/net-test', 'student');
    add('랭킹(학생)', 'student', '/ranking', 'student');
    add('랭킹판(큰 화면)', 'none', '/board', 'board');
    add('시상 화면', 'none', '/board?mode=awards', 'board');
    add('미션 지도', 'student', '/map', 'student');
    add('내 정보', 'student', '/me', 'student');
    add('가방(협찬 아이템)', 'student', '/bag', 'student');
    add('마켓 안내', 'student', '/market', 'student');
    add('선물 상점(꺼짐 안내)', 'student', '/shop', 'student');
    for (const g of games) {
      const code = gameTag(g.id);
      if (code) add('미니게임 · ' + g.name, 'student', '/t/' + code, 'student', { play: true, skip: '#stage', btnSkip: '#stage' });
    }
    add('보드게임 · 다트', 'student', '/station/st_darts', 'student');
    add('보드게임 · 포켓볼', 'student', '/station/st_pool', 'student');
    add('보드게임 · 태그(볼링)', 'student', '/t/BOARD09', 'student');
    add('관리자 로그인', 'none', '/admin', 'admin', { minBtn: 44 });
    add('관리자 쉬운 모드', 'admin_easy', '/admin/easy', 'admin', { minBtn: 44, sub: '.tiles .tile' });
    add('관리자 전문가 모드', 'admin', '/admin', 'admin', { sub: '#nav button' });
    add('물품 수령(관리자)', 'admin', '/admin/pickup', 'admin');
    add('선생님 호출판', 'admin', '/teacher', 'admin', { minBtn: 44 });
    add('선생님 호출 목록', 'admin', '/teacher/calls', 'admin', { minBtn: 44 });
    add('선생님 호출판 로그인', 'none', '/teacher', 'admin', { minBtn: 44 });
    add('담당 선생님 로그인', 'none', '/staff?n=4', 'staff');
    add('담당 선생님 로그인(번호 없음)', 'none', '/staff', 'staff');
    add('담당 · 산타 마켓', 'staff1', '/staff', 'staff');
    add('담당 · 볼링', 'staff2', '/staff', 'staff');
    add('담당 · 다트', 'staff4', '/staff', 'staff');
    add('담당 · 테이블 게임(5개)', 'staff7', '/staff', 'staff');
    add('담당 · NFC 등록', 'staff8', '/staff', 'staff');
    add('산타 마켓 관리 화면', 'none', '/santa-market', 'staff');
    add('키오스크', 'none', '/kiosk', 'kiosk');
    add('마켓 직원 화면(없어짐 안내)', 'none', '/market-staff', 'student');
    const ROUTES = ONLY ? R.filter(r => r.name.includes(ONLY) || r.url.includes(ONLY)) : R;
    out.routes = ROUTES.map(r => r.name + ' ' + r.url);

    // ---------- 로그인된 컨텍스트 만들기
    async function makeCtx(profile, auth) {
      const ctx = await browser.newContext({ viewport: { width: 375, height: 760 }, userAgent: UA[profile], isMobile: true, hasTouch: true, deviceScaleFactor: 1, locale: 'ko-KR' });
      await ctx.addInitScript(() => { try { localStorage.setItem('easy_toured', '1'); } catch (e) {} });
      const rq = ctx.request;
      const H = { headers: { 'X-CG': '1' } };
      if (auth === 'student') await rq.post(BASE + '/api/login', Object.assign({ data: { name: '김하늘', pin: '1111' } }, H));
      if (auth === 'admin' || auth === 'admin_easy') await rq.post(BASE + '/api/admin/login', Object.assign({ data: { password: PW } }, H));
      const m = /^staff(\d)$/.exec(auth);
      if (m) {
        const r = await j(rq.post(BASE + '/api/staff/login', Object.assign({ data: { no: +m[1], pin: STAFF[m[1]][1] } }, H)));
        if (!r.ok) out.errors.push('staff login ' + auth + ' ' + JSON.stringify(r));
      }
      return ctx;
    }

    const failKey = new Set();
    function record(route, cond, sub, a, phase) {
      const where = route.name + (sub ? ' › ' + sub : '');
      const push = (check, detail) => {
        const k = [where, check, cond, phase].join('|');
        if (failKey.has(k)) return; failKey.add(k);
        out.fails.push({ screen: where, url: route.url, cond, phase, check, detail });
      };
      if (a.hscroll) push('가로 스크롤', a.hscroll + 'px 넘침');
      if (a.offscreen.length) push('화면 밖 요소', a.offscreen.slice(0, 4).join(' / '));
      if (a.clipped.length) push('글자 잘림', a.clipped.slice(0, 4).join(' / '));
      if (a.overlap.length) push('글자 겹침', a.overlap.slice(0, 3).join(' / '));
      if (a.inputFont.length) push('입력칸 글자 16px 미만', a.inputFont.slice(0, 4).join(' / '));
      if (a.shortBtn.length) push('버튼 높이 부족', a.shortBtn.slice(0, 5).join(' / '));
      if (a.coinWord.length) push("'코인' 글자 남음", a.coinWord.slice(0, 4).join(' / '));
    }
    const minBtnOf = r => r.minBtn !== undefined ? r.minBtn : r.kind === 'staff' ? 72 : (r.kind === 'student' || r.kind === 'kiosk') ? 44 : 0;
    const slug = s => s.replace(/[^\w가-힣]+/g, '_').replace(/^_|_$/g, '').slice(0, 60);

    async function check(page, route, cond, sub, w, scale, profile) {
      const opt = { minBtn: minBtnOf(route), skip: route.skip || null, btnSkip: route.btnSkip || null,
        pointName: route.kind === 'admin' ? '' : await page.evaluate(() => document.documentElement.getAttribute('data-point-name') || '') };
      await page.evaluate(scaleFonts, scale / 100);
      await sleep(80);
      const a = await page.evaluate(audit, opt);
      record(route, cond, sub, a, '보기');
      out.runs++;
      const keep = ALL_SHOTS || (w === SCREENSHOT_KEEP.width && scale === SCREENSHOT_KEEP.scale && profile === SCREENSHOT_KEEP.profile);
      if (SHOT && keep) {
        const f = path.join(SHOT, slug(route.name + (sub ? '__' + sub : '')) + `__${profile}_${w}_${scale}.jpg`);
        await page.screenshot({ path: f, type: 'jpeg', quality: 55, fullPage: true }).catch(() => {});
      }
      // 입력칸을 누른 상태
      const n = await page.evaluate(focusTargets);
      for (let i = 0; i < n; i++) {
        await page.focus(`[data-a-focus="${i}"]`).catch(() => {});
        await sleep(150);
        const f = await page.evaluate(audit, opt);
        const vv = await page.evaluate(() => (window.visualViewport ? visualViewport.scale : 1));
        if (vv > 1.01) f.hscroll = f.hscroll || 1;
        record(route, cond, sub, f, '입력칸 포커스');
        await page.evaluate(() => document.activeElement && document.activeElement.blur());
      }
      await page.evaluate(scaleFonts, 1);
    }

    async function settle(page) {
      // 여러 화면이 몇 초마다 새로 조회해 networkidle 이 늦게 온다 → load + 짧게 기다림
      await page.waitForLoadState('load', { timeout: 8000 }).catch(() => {});
      await page.waitForLoadState('networkidle', { timeout: 1500 }).catch(() => {});
      await sleep(400);
    }

    for (const profile of PROFILES) {
      const ctxs = {};
      for (const route of ROUTES) {
        if (!ctxs[route.auth]) ctxs[route.auth] = await makeCtx(profile, route.auth);
        const page = await ctxs[route.auth].newPage();
        page.on('dialog', d => d.dismiss().catch(() => {}));
        page.on('pageerror', e => out.consoleErrors.push({ screen: route.name, url: route.url, profile, msg: 'pageerror: ' + e.message }));
        page.on('console', m => {
          if (m.type() !== 'error') return;
          const t = m.text();
          // 로그인 전 화면의 "로그인 돼 있나요?" 확인 요청 401 은 정상 동작(브라우저가 자동으로 찍는 네트워크 줄)
          if (/status of 401/.test(t) && (route.auth === 'none' || route.url === '/teacher/calls')) { out.expected401 = (out.expected401 || 0) + 1; return; }
          out.consoleErrors.push({ screen: route.name, url: route.url, profile, msg: t.slice(0, 200) });
        });
        try {
          for (const w of WIDTHS) {
            await page.setViewportSize({ width: w, height: 760 });
            for (const scale of SCALES) {
              const cond = `${profile === 'iphone' ? '아이폰' : '안드로이드'} ${w}px 글꼴${scale}%`;
              await page.goto(BASE + route.url, { waitUntil: 'domcontentloaded' });
              await settle(page);
              out.screens++;
              await check(page, route, cond, '', w, scale, profile);
              if (route.play) {
                const ok = await page.waitForSelector('#btn-start:not([disabled])', { timeout: 8000 }).then(() => true).catch(() => false);
                if (ok) {
                  await page.click('#btn-start');
                  await page.waitForSelector('#screen-stage:not([hidden])', { timeout: 8000 }).catch(() => {});
                  await sleep(1800);
                  await check(page, route, cond, '게임 중', w, scale, profile);
                } else out.notes.push(route.name + ': 시작 버튼이 열리지 않음(' + cond + ')');
              }
              if (route.sub) {
                const count = await page.$$eval(route.sub, xs => xs.length);
                for (let i = 0; i < count; i++) {
                  if (i > 0 || route.sub.includes('tile')) { await page.goto(BASE + route.url, { waitUntil: 'domcontentloaded' }); await settle(page); }
                  const els = await page.$$(route.sub);
                  if (!els[i]) continue;
                  const nm = ((await els[i].innerText()) || '').replace(/\s+/g, ' ').trim().slice(0, 20);
                  await els[i].click().catch(() => {});
                  await settle(page);
                  out.screens++;
                  await check(page, route, cond, nm, w, scale, profile);
                }
              }
            }
          }
        } catch (e) {
          out.errors.push(route.name + ' ' + profile + ': ' + e.message.split('\n')[0]);
        }
        await page.close();
      }
      for (const k in ctxs) await ctxs[k].close();
    }
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  }
  await browser.close();
  console.log(JSON.stringify(out));
})();
