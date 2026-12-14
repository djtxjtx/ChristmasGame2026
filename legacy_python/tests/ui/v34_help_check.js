/* v3.4 도움말 번역(ru·zh) 휴대폰 화면 검사 (Chromium 모바일 에뮬레이션 — 실제 기기·실제 음성 아님).
 * 사용: node tests/ui/v34_help_check.js http://127.0.0.1:8164
 * 결과 JSON 한 줄을 출력한다. tests/ui_v34_help_test.py 가 검사한다. */
const { chromium } = require('playwright');
const BASE = process.argv[2] || 'http://127.0.0.1:8164', PW = 'teacher123';
const SIZES = [[320, 568], [375, 667], [430, 932]];
const HDR = { 'X-CG': '1' };

async function adminCtx(b, vp, lang) {
  const ctx = await b.newContext({ viewport: vp || { width: 320, height: 568 }, hasTouch: true, isMobile: true });
  if (lang) await ctx.addInitScript(l => { try { localStorage.setItem('xmas_help_lang', l); } catch (e) { } }, lang);
  const p = await ctx.newPage();
  await p.request.post(BASE + '/api/admin/setup', { data: { password: PW } });
  const r = await (await p.request.post(BASE + '/api/admin/login', { data: { password: PW } })).json();
  if (!r.ok) throw new Error('admin login');
  await p.request.post(BASE + '/api/admin/shop', { headers: { 'X-CG': '1' }, data: { enabled: true } });   // v4.1.10: 상점 기본 끔 → 이 검사는 '상점 켬'에서 그대로
  return { ctx, p };
}

/* 페이지 안에서: 가로 넘침·카드 넘침·시트 넘침 측정 */
function measure() {
  const W = innerWidth;
  const over = el => { const r = el.getBoundingClientRect(); return r.left < -1 || r.right > W + 1 || el.scrollWidth > el.clientWidth + 1; };
  const cards = [...document.querySelectorAll('.hc')];
  const subs = [...document.querySelectorAll('.hc-sub')];
  const sheet = document.querySelector('.help-sheet');
  const st = document.getElementById('btn-start');
  const sr = st ? st.getBoundingClientRect() : null;
  return {
    docOver: document.documentElement.scrollWidth > W,
    cardOver: cards.some(over),
    subOver: subs.some(s => { const r = s.getBoundingClientRect(), c = s.closest('.hc').getBoundingClientRect(); return r.left < c.left - 1 || r.right > c.right + 1; }),
    subs: subs.map(s => s.textContent),
    texts: [...document.querySelectorAll('.hc-text')].map(s => s.textContent),
    startVisible: sr ? (sr.bottom <= innerHeight && sr.top >= 0) : null, startBottom: sr ? Math.round(sr.bottom) : null,
    sheetOver: sheet ? (over(sheet) || [...sheet.querySelectorAll('.help-item, .help-main, .help-ko, .help-lang-btn, .help-close')].some(e => { const r = e.getBoundingClientRect(), s = sheet.getBoundingClientRect(); return r.left < s.left - 1 || r.right > s.right + 1; })) : null,
    sheetFits: sheet ? sheet.getBoundingClientRect().height <= innerHeight + 1 : null,
    sheetItems: sheet ? sheet.querySelectorAll('.help-item').length : 0
  };
}

(async () => {
  const b = await chromium.launch();
  const out = { errors: [], intro: [], sheet: [] };
  const watch = p => { p.on('pageerror', e => out.errors.push(e.message)); p.on('dialog', d => d.accept()); };

  // ---------------- 1) 소개 화면 카드 + 도움말 시트: 3언어 × 320/375/430 ----------------
  const A = await adminCtx(b);
  const games = (await (await A.p.request.get(BASE + '/api/admin/games')).json()).games.filter(g => g.active && !g.archived);
  out.gameCount = games.length;
  for (const [w, hgt] of SIZES) {
    for (const lang of ['ko', 'ru', 'zh']) {
      const { ctx, p } = await adminCtx(b, { width: w, height: hgt }, lang);
      watch(p);
      for (const g of games) {
        await p.goto(`${BASE}/play/${g.id}?preview=1&difficulty=lv1`);
        await p.waitForSelector('#btn-start:not([disabled])');
        await p.waitForTimeout(80);
        const m = await p.evaluate(measure);
        out.intro.push({ w, h: hgt, lang, module: g.module, cards: m.texts.length, subs: m.subs.length, docOver: m.docOver, cardOver: m.cardOver, subOver: m.subOver,
          startVisible: m.startVisible, startBottom: m.startBottom, noQ: false });
      }
      // 도움말 시트 (전체 항목 = 가장 긴 경우)
      await p.click('#intro-help');
      await p.waitForSelector('.help-sheet .help-item');
      await p.click('.help-more');
      await p.waitForFunction(() => document.querySelectorAll('.help-sheet .help-item').length >= 14);
      await p.waitForTimeout(300);
      const sm = await p.evaluate(measure);
      const sample = await p.evaluate(() => { const it = document.querySelector('.help-sheet .help-item[data-key="signup"] .help-main'); return it ? { text: it.textContent, lang: it.getAttribute('lang') } : null; });
      const title = await p.evaluate(() => document.querySelector('.help-sheet-title').textContent);
      out.sheet.push({ w, h: hgt, lang, items: sm.sheetItems, over: sm.sheetOver, fits: sm.sheetFits, docOver: sm.docOver, sample, title });
      await ctx.close();
    }
  }

  // ---------------- 2) 소개 화면에서 언어 바꾸기 (한국어 → Русский → 中文 → 한국어) ----------------
  {
    const { ctx, p } = await adminCtx(b, { width: 375, height: 667 });
    watch(p);
    const g = games.find(x => x.module === 'catch_gifts') || games[0];
    await p.goto(`${BASE}/play/${g.id}?preview=1&difficulty=lv1`);
    await p.waitForSelector('#btn-start:not([disabled])');
    const sw = {};
    sw.ko0 = (await p.evaluate(measure)).subs;
    await p.click('#intro-lang .help-lang-btn[data-lang="ru"]');
    sw.ru = (await p.evaluate(measure)).subs;
    sw.ruStored = await p.evaluate(() => localStorage.getItem('xmas_help_lang'));
    await p.click('#intro-lang .help-lang-btn[data-lang="zh"]');
    sw.zh = (await p.evaluate(measure)).subs;
    await p.click('#intro-lang .help-lang-btn[data-lang="ko"]');
    sw.ko1 = (await p.evaluate(measure)).subs;
    sw.koText = (await p.evaluate(measure)).texts;
    // 게임 시작 직후 시범 문구에도 번역 줄
    await p.click('#intro-lang .help-lang-btn[data-lang="ru"]');
    await p.click('#btn-start');
    await p.waitForSelector('.start-demo');
    sw.demo = await p.evaluate(() => ({ ko: (document.querySelector('.start-demo-text') || {}).textContent, sub: (document.querySelector('.start-demo-sub') || {}).textContent }));
    // 게임 조작 화면(#screen-stage)에는 [?] 가 없다
    await p.waitForTimeout(500);
    sw.stage = await p.evaluate(() => {
      const vis = e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0 && getComputedStyle(e).visibility !== 'hidden'; };
      return { inStage: document.querySelectorAll('#screen-stage .help-q, #screen-stage [data-help]').length,
               visibleQ: [...document.querySelectorAll('.help-q, [data-help]')].filter(vis).length,
               stageShown: !document.getElementById('screen-stage').hidden };
    });
    // 일시정지 → 오버레이의 [?] 는 보이고, 시트에 '게임이 멈췄을 때' 도움말
    await p.evaluate(() => { Object.defineProperty(document, 'hidden', { value: true, configurable: true }); document.dispatchEvent(new Event('visibilitychange')); });
    await p.waitForSelector('#pause-overlay:not([hidden])');
    await p.click('#pause-overlay .help-q');
    await p.waitForSelector('.help-sheet .help-item[data-key="paused"]');
    sw.pauseSheet = await p.evaluate(() => ({ first: document.querySelector('.help-sheet .help-item').getAttribute('data-key'),
      lang: document.querySelector('.help-sheet .help-main').getAttribute('lang'), text: document.querySelector('.help-sheet .help-main').textContent,
      pausedStill: !document.getElementById('pause-overlay').hidden }));
    out.switch = sw;
    await ctx.close();
  }

  // ---------------- 3) 기기 + 계정 저장 (가입 화면에서 ru → 계정 ru → 새 기기 로그인 시 ru 적용 → 내 정보에서 zh) ----------------
  {
    const name = '도움말테스트';
    const c1 = await b.newContext({ viewport: { width: 320, height: 640 }, hasTouch: true, isMobile: true });
    const p = await c1.newPage(); watch(p);
    await p.goto(BASE + '/join');
    await p.waitForSelector('.grade-row button');
    const per = {};
    per.joinHasSelector = await p.evaluate(() => !!document.querySelector('#f .help-lang') && document.querySelectorAll('#f .help-lang-btn').length === 3);
    per.joinHasQ = await p.evaluate(() => !!document.querySelector('.help-q[data-help="join"]'));
    per.joinInputs = await p.evaluate(() => [...document.querySelectorAll('#f input')].map(i => i.name || i.id).sort());
    await p.click('#f .help-lang-btn[data-lang="ru"]');
    await p.click('.help-q[data-help="join"]');
    await p.waitForSelector('.help-sheet .help-item[data-key="signup"]');
    per.joinSheetRu = await p.evaluate(() => document.querySelector('.help-sheet .help-item[data-key="signup"] .help-main').textContent);
    await p.click('.help-close');
    await p.fill('#name', name);
    await p.click('.grade-row button[data-grade="초3"]');
    await p.fill('#pin', '4321');
    await p.click('#go');
    await p.waitForURL(/\/map/);
    per.accountAfterJoin = (await (await p.request.get(BASE + '/api/me/help_lang')).json()).help_lang;
    // 지도 [?] → 러시아어
    await p.waitForSelector('.help-q[data-help="map"]');
    await p.click('.help-q[data-help="map"]');
    await p.waitForSelector('.help-sheet .help-item[data-key="map_read"]');
    per.mapSheet = await p.evaluate(() => { const m = document.querySelector('.help-sheet .help-item[data-key="map_read"] .help-main'); return { lang: m.getAttribute('lang'), text: m.textContent }; });
    per.mapHasMeLink = await p.evaluate(() => !!document.querySelector('a[href="/me"]'));
    // 새 기기(빈 저장소)에서 로그인 → 계정 값(ru)을 이 기기로
    const c2 = await b.newContext({ viewport: { width: 375, height: 667 }, hasTouch: true, isMobile: true });
    const q = await c2.newPage(); watch(q);
    await q.goto(BASE + '/login');
    per.loginHasSelector = await q.evaluate(() => document.querySelectorAll('#f .help-lang-btn').length === 3 && document.querySelector('#f .help-lang-btn.on').getAttribute('data-lang') === 'ko');
    per.loginHasQ = await q.evaluate(() => !!document.querySelector('.help-q[data-help="login"]'));
    await q.fill('#name', name); await q.fill('#pin', '4321');
    await q.click('#go');
    await q.waitForURL(/\/map/);
    per.device2Local = await q.evaluate(() => localStorage.getItem('xmas_help_lang'));
    // 내 정보 화면: 이름·학년·코인·별 + 언어 선택 + 로그아웃
    await q.goto(BASE + '/me');
    await q.waitForFunction(() => document.getElementById('me-name').textContent !== '-');
    per.me = await q.evaluate(() => ({ name: document.getElementById('me-name').textContent, grade: document.getElementById('me-grade').textContent,
      coins: document.getElementById('me-coins').textContent, stars: document.getElementById('me-stars').textContent,
      on: (document.querySelector('.help-lang-btn.on') || {}).getAttribute ? document.querySelector('.help-lang-btn.on').getAttribute('data-lang') : null,
      logout: !!document.getElementById('logout'), over: document.documentElement.scrollWidth > innerWidth }));
    await q.click('.help-lang-btn[data-lang="zh"]');
    await q.waitForTimeout(400);
    per.accountAfterMe = (await (await q.request.get(BASE + '/api/me/help_lang')).json()).help_lang;
    // 첫 기기: 기기에 저장된 값(ru)이 우선 — 다시 열어도 ru (기기 저장 유지)
    await p.goto(BASE + '/map'); await p.waitForTimeout(400);
    per.device1Local = await p.evaluate(() => localStorage.getItem('xmas_help_lang'));
    // 상점 [?] → 선물 교환
    await q.goto(BASE + '/shop');
    await q.click('.help-q[data-help="shop"]');
    await q.waitForSelector('.help-sheet .help-item[data-key="gift_exchange"]');
    per.shopSheet = await q.evaluate(() => document.querySelector('.help-sheet .help-item[data-key="gift_exchange"] .help-main').textContent);
    out.persist = per;
    await c1.close(); await c2.close();
  }

  // ---------------- 4) 관리자 화면에서 번역 수정 → 학생 화면 반영 (HTML 은 글자 그대로) + 번역 없음 → 한국어 ----------------
  {
    const { ctx, p } = await adminCtx(b, { width: 1280, height: 900 });
    watch(p);
    await p.goto(BASE + '/admin');
    await p.evaluate(() => { try { localStorage.setItem('xmas_admin_tab', 'settings'); } catch (e) { } });
    await p.goto(BASE + '/admin');
    await p.waitForSelector('#help-texts-panel textarea[data-key="paused"][data-lang="ru"]', { timeout: 15000 });
    const adm = {};
    adm.reviewNote = await p.evaluate(() => document.getElementById('help-texts-panel').textContent.indexOf('원어민 교사 검수 필요') >= 0);
    adm.sideBySide = await p.evaluate(() => ['ko', 'ru', 'zh'].every(l => !!document.querySelector('#help-texts-panel textarea[data-key="paused"][data-lang="' + l + '"]')));
    const EVIL = '<b>Пауза</b><img src=x onerror="window.__xss=1">';
    await p.fill('#help-texts-panel textarea[data-key="paused"][data-lang="ru"]', EVIL);
    await p.fill('#help-texts-panel textarea[data-key="rotate_screen"][data-lang="zh"]', '');
    await p.click('#help-texts-save');
    await p.waitForTimeout(600);
    const saved = (await (await p.request.get(BASE + '/api/admin/help_texts')).json()).items;
    adm.saved = saved.find(x => x.key === 'paused').ru === EVIL;
    // 카드 번역: 하나는 번역 있음(HTML 포함), 하나는 번역 없음
    const g = games[0];
    let r = await (await p.request.post(`${BASE}/api/admin/games/${g.id}`, { headers: HDR, data: { howto_cards: [
      { icon: '🦌', gesture: 'tap', text: '루돌프를 눌러요', text_ru: '<i>Олень</i>', text_zh: '点驯鹿' },
      { icon: '🔔', text: '종을 모아요' }] } })).json();
    adm.cardSave = r.ok;
    // 관리자 카드 편집기에 Русский/中文 입력칸
    await p.evaluate(() => { try { localStorage.setItem('xmas_admin_tab', 'games'); } catch (e) { } });
    adm.editorHasTrans = null;
    // 학생 화면(ru)
    const S = await adminCtx(b, { width: 320, height: 568 }, 'ru');
    watch(S.p);
    await S.p.goto(`${BASE}/play/${g.id}?preview=1&difficulty=lv1`);
    await S.p.waitForSelector('#btn-start:not([disabled])');
    const cm = await S.p.evaluate(measure);
    adm.cardSubs = cm.subs; adm.cardTexts = cm.texts;
    adm.cardNoHtml = await S.p.evaluate(() => !document.querySelector('.hc-sub i, .hc-sub b'));
    await S.p.click('#intro-help');
    await S.p.waitForSelector('.help-sheet .help-item');
    await S.p.click('.help-more');
    await S.p.waitForSelector('.help-sheet .help-item[data-key="paused"]');
    await S.p.waitForTimeout(200);
    adm.student = await S.p.evaluate(() => ({ text: document.querySelector('.help-item[data-key="paused"] .help-main').textContent,
      htmlEl: !!document.querySelector('.help-sheet b, .help-sheet img'), xss: !!window.__xss }));
    // 중국어 비운 항목 → 한국어로
    await S.p.click('.help-sheet .help-lang-btn[data-lang="zh"]');
    await S.p.waitForFunction(() => { const m = document.querySelector('.help-item[data-key="rotate_screen"] .help-main'); return m && m.getAttribute('lang') === 'ko'; });
    adm.zhFallback = await S.p.evaluate(() => { const it = document.querySelector('.help-item[data-key="rotate_screen"]'); return { cls: it.className, text: it.querySelector('.help-main').textContent, koDup: !!it.querySelector('.help-ko') }; });
    // 관리자 카드 편집기 입력칸 확인 (게임 관리 탭 > 수정)
    await p.goto(BASE + '/admin');
    await p.waitForTimeout(800);
    adm.editorHasTrans = await p.evaluate(async (gid) => {
      const btns = [...document.querySelectorAll('button')].filter(x => x.textContent.trim() === '수정');
      if (!btns.length) return 'no-edit-button';
      btns[0].click();
      await new Promise(r => setTimeout(r, 800));
      return document.querySelectorAll('#modal .card-trans input').length;
    }, g.id);
    // 되돌리기
    await p.request.post(`${BASE}/api/admin/games/${g.id}`, { headers: HDR, data: { howto_cards: null } });
    r = await (await p.request.post(`${BASE}/api/admin/help_texts`, { headers: HDR, data: { reset: true } })).json();
    adm.reset = r.ok && !r.items.some(x => x.custom);
    out.admin = adm;
    await S.ctx.close(); await ctx.close();
  }

  // ---------------- 5) 음성: 기기에 ko 음성만 있을 때 → 한국어로 읽고 안내 / ru 음성 있으면 러시아어 ----------------
  {
    const fakeVoices = langs => {
      const list = langs.map(l => ({ lang: l, name: 'fake-' + l, voiceURI: 'fake-' + l, localService: true, default: false }));
      const synth = window.speechSynthesis;
      window.__spoken = [];
      try {
        synth.getVoices = () => list;
        synth.speak = u => { window.__spoken.push({ lang: u.lang, text: u.text }); };
        synth.cancel = () => { };
      } catch (e) { }
    };
    const res = {};
    for (const [label, langs, chosen] of [['koOnlyRu', ['ko-KR'], 'ru'], ['koOnlyZh', ['ko-KR'], 'zh'], ['withRu', ['ko-KR', 'ru-RU'], 'ru'], ['withZh', ['ko-KR', 'zh-CN'], 'zh'], ['koChosen', ['ko-KR'], 'ko']]) {
      const { ctx, p } = await adminCtx(b, { width: 375, height: 667 }, chosen);
      await ctx.addInitScript(fakeVoices, langs);
      watch(p);
      const g = games.find(x => x.module === 'catch_gifts') || games[0];
      await p.goto(`${BASE}/play/${g.id}?preview=1&difficulty=lv1`);
      await p.waitForSelector('#btn-start:not([disabled])');
      const shown = await p.evaluate(() => !document.getElementById('btn-listen').hidden);
      await p.click('#btn-listen');
      await p.waitForTimeout(200);
      res[label] = await p.evaluate(() => ({ spoken: window.__spoken, toast: (document.getElementById('xc-toast') || {}).textContent || '', last: window.XH && XH.lastSpeech }));
      res[label].shown = shown;
      await ctx.close();
    }
    out.voice = res;
  }

  console.log(JSON.stringify(out));
  await b.close();
})().catch(e => { console.log(JSON.stringify({ fatal: String(e.stack || e) })); process.exit(2); });
