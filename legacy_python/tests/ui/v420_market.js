/* v4.2.0~v4.2.2 산타 마켓 UI 검사 (Chromium 에뮬레이션 — 실제 태블릿·실제 스피커·실제 TTS 아님).
 * 키오스크 1024×768 가로·768×1024 세로, /santa-market 1024 태블릿·320~430 휴대폰, 학생 휴대폰 화면,
 * 음성: window.speechSynthesis 를 가짜로 바꿔(초기화 스크립트) 읽은 문장·순서를 기록한다. 결과 JSON 한 줄.
 * 사용: node tests/ui/v420_market.js http://127.0.0.1:8200 [스크린샷폴더] */
const { chromium, request } = require('playwright');
const BASE = process.argv[2], SHOT = process.argv[3] || '', PW = 'teacher123', STAFF = '1234';
const sleep = ms => new Promise(r => setTimeout(r, ms));

/* 가짜 음성: koVoice=true 면 한국어 목소리 1개, false 면 영어 목소리만. 말하기는 글자 수에 비례해 짧게 끝난다. */
function speechStub(koVoice) {
  return `(() => {
    const voices = ${koVoice} ? [{ name: 'Test Korean', lang: 'ko-KR', voiceURI: 'test-ko', localService: true, default: true }]
                              : [{ name: 'Test English', lang: 'en-US', voiceURI: 'test-en', localService: true, default: true }];
    window.__speakLog = [];
    class U { constructor(t) { this.text = t; this.onend = null; this.onerror = null; } }
    window.SpeechSynthesisUtterance = U;
    const synth = {
      speaking: false, queue: [],
      getVoices() { return voices; },
      addEventListener() {}, removeEventListener() {},
      cancel() { window.__speakLog.push({ ev: 'cancel', t: Date.now() }); },
      speak(u) {
        window.__speakLog.push({ ev: 'speak', text: u.text, voice: u.voice && u.voice.name, rate: u.rate, volume: u.volume, t: Date.now() });
        if (!u.text.trim()) return;
        setTimeout(() => { window.__speakLog.push({ ev: 'end', text: u.text, t: Date.now() }); u.onend && u.onend({}); }, 200 + u.text.length * 10);
      }
    };
    Object.defineProperty(window, 'speechSynthesis', { value: synth, configurable: true });
  })();`;
}
async function overflow(p) { return p.evaluate(() => ({ sw: document.documentElement.scrollWidth, W: document.documentElement.clientWidth })); }
async function pad(p, scope, digits) {
  for (const d of digits) await p.click(`${scope} .mk-pad-k[data-k="${d}"]`);
}

(async () => {
  const out = { errors: [], overflow: {}, kiosk: {}, santa: {}, student: {}, voice: {}, admin: {} };
  const b = await chromium.launch();
  try {
    const adm = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    await adm.post('/api/admin/settings', { data: { host_ip_override: '127.0.0.1', mode: 'free' } });
    await adm.post('/api/admin/staff/settings', { data: { point_name: '코인' } });   // v4.6.0 포인트 이름(기본 '포인트') — 이 검사는 예전 이름 '코인'으로 본다
    const j = async r => (await r).json();
    out.admin.pin = (await j(adm.post('/api/admin/market/staff_pin', { data: { pin: STAFF } }))).ok;
    out.admin.settings = (await j(adm.post('/api/admin/market/settings', { data: {
      market_mode: 'both', market_plus_amounts: '5',
      market_timing: { idle_sec: 4, countdown_sec: 2, done_after_voice_sec: 1, done_max_sec: 8, staff_done_sec: 1 } } }))).ok;
    const cat = (await j(adm.post('/api/admin/market/categories', { data: { name: '과자', name_ru: 'Печенье', name_zh: '饼干' } }))).id;
    const mk = async d => (await j(adm.post('/api/admin/market/items', { data: Object.assign({ category_id: cat, on_sale: true }, d) }))).id;
    const choco = await mk({ name: '초코과자', price: 10, stock: 20 });
    const kitkat = await mk({ name: 'Kitkat', read_name: '킷캣', price: 15, stock: 3, per_limit: 2, allergy: '밀, 우유' });
    const candy = await mk({ name: '사탕', price: 5, stock: '' });
    const jelly = await mk({ name: '젤리', price: 5, stock: 10 });
    await adm.post('/api/admin/market/items/' + jelly, { data: { sold_out: true } });
    // 학생: 이름이 비슷한 두 명 + 코인이 적은 학생
    const studs = [['김하늘', '초3', 60], ['김하람', '초4', 30], ['박서준', '초5', 5]];
    const sctx = {};
    for (const [name, grade] of studs) {
      const c = await b.newContext({ viewport: { width: 375, height: 760 }, isMobile: true, hasTouch: true });
      const r = await (await c.request.post(BASE + '/api/signup', { data: { name, grade, pin: '1111' } })).json();
      if (!r.ok) throw new Error('signup ' + JSON.stringify(r));
      sctx[name] = c;
    }
    const all = (await j(adm.get('/api/admin/students'))).students;
    const sid = n => all.find(s => s.name === n).id;
    for (const [name, , coins] of studs) await adm.post('/api/admin/awards', { data: { student_ids: [sid(name)], coins, stars: 0, activity: '눈싸움', request_key: 'mkuikey' + sid(name) } });

    // ================= 키오스크 1024×768 =================
    const kctx = await b.newContext({ viewport: { width: 1024, height: 768 }, hasTouch: true });
    await kctx.addInitScript(speechStub(true));
    const k = await kctx.newPage();
    k.on('pageerror', e => out.errors.push('kiosk: ' + e.message));
    await k.goto(BASE + '/kiosk');
    await k.waitForSelector('#s-pair:not([hidden])');
    out.kiosk.pairShown = true;
    const code = (await j(adm.post('/api/admin/market/pair', { data: { name: '1층 키오스크' } }))).code;
    await pad(k, '#pair-pad', code.split('').concat(['OK']));
    await k.waitForSelector('#s-start:not([hidden])');
    out.kiosk.title = await k.textContent('#title');
    out.kiosk.startText = await k.textContent('#start-btn');
    // 키오스크 쿠키로는 관리자·관리 화면 API 불가(403)
    out.kiosk.adminApi = (await k.request.get(BASE + '/api/admin/market', { headers: { 'X-CG': '1' } })).status();
    out.kiosk.staffApi = (await k.request.get(BASE + '/api/market/staff/recent', { headers: { 'X-CG': '1' } })).status();
    if (SHOT) await k.screenshot({ path: SHOT + '/v420_kiosk_start.png' });
    // 언어 바꾸기(러시아어) → 처음으로 돌아오면 한국어
    await k.click('#langs button[data-lang="ru"]');
    await sleep(400);
    out.kiosk.startRu = await k.textContent('#start-btn');
    await k.click('#langs button[data-lang="ko"]');
    await sleep(400);
    // 시작 → 학년대 → 이름
    await k.click('#start-btn');
    await k.click('#id-list');   // v4.9.0 아이디 입력 화면 → 이름 목록
    await k.waitForSelector('#s-band:not([hidden])');
    out.kiosk.bands = await k.$$eval('#bands button', e => e.map(x => x.textContent));
    await k.click('#bands button[data-band="1"]');   // 초3~4
    await k.waitForSelector('#s-names:not([hidden]) #names button');
    out.kiosk.names = await k.$$eval('#names button', e => e.map(x => x.textContent));
    out.kiosk.namesHaveCoins = (await k.textContent('#s-names')).indexOf('🪙') >= 0;
    // 화면 키보드: ㄱㅣㅁㅎㅏ → '김하' (둘 다), ㄴ 추가 → '김한' (입력 중 글자 → 김하늘만)
    await k.click('#kb-toggle');
    for (const jm of ['ㄱ', 'ㅣ', 'ㅁ', 'ㅎ', 'ㅏ']) await k.click(`#kb button[data-jamo="${jm}"]`);
    out.kiosk.kbText1 = await k.textContent('#kb-text');
    out.kiosk.names1 = await k.$$eval('#names button', e => e.map(x => x.textContent));
    await k.click('#kb button[data-jamo="ㄴ"]');
    out.kiosk.kbText2 = await k.textContent('#kb-text');
    out.kiosk.names2 = await k.$$eval('#names button', e => e.map(x => x.textContent));
    await k.click('#kb button[data-jamo="CLR"]');
    await k.click('#cho button[data-cho="ㄱ"]');
    out.kiosk.namesCho = await k.$$eval('#names button', e => e.map(x => x.textContent));
    await k.click('#names button:has-text("김하늘")');
    await k.waitForSelector('#s-pin:not([hidden])');
    await pad(k, '#pin-pad', ['9', '9', '9', '9', 'OK']);
    await sleep(500);
    out.kiosk.wrongPin = await k.textContent('#pin-pad .mk-pad-msg');
    await pad(k, '#pin-pad', ['1', '1', '1', '1', 'OK']);
    await k.waitForSelector('#s-menu:not([hidden]) .k-card');
    out.kiosk.who = await k.textContent('#who');
    out.kiosk.soldOutCard = await k.getAttribute(`.k-card[data-item="${jelly}"]`, 'class');
    out.kiosk.allergy = await k.textContent(`.k-card[data-item="${kitkat}"] .al`);
    await k.click(`.k-card[data-item="${choco}"]`);
    await k.click(`.k-card[data-item="${choco}"]`);
    await k.click(`.k-card[data-item="${kitkat}"]`);
    await k.click(`.k-line[data-line="${kitkat}"] button[data-act="plus"]`);
    out.kiosk.kitkatPlusDisabled = await k.$eval(`.k-line[data-line="${kitkat}"] button[data-act="plus"]`, x => x.disabled);   // 1인 2개 제한
    await k.click(`.k-line[data-line="${kitkat}"] button[data-act="minus"]`);
    out.kiosk.sum = await k.textContent('#sum');
    out.kiosk.left = await k.textContent('#left');
    out.overflow.kiosk_menu_1024 = await overflow(k);
    if (SHOT) await k.screenshot({ path: SHOT + '/v420_kiosk_menu_1024.png' });
    await k.click('#pay-btn');
    await k.waitForSelector('#o-confirm:not([hidden])');
    out.kiosk.confirm = await k.textContent('#confirm-text');
    await k.click('#confirm-pay');
    await k.waitForSelector('#s-done:not([hidden])');
    out.kiosk.orderNo = await k.textContent('#order-no');
    out.kiosk.sentence = await k.textContent('#sentence');
    if (SHOT) await k.screenshot({ path: SHOT + '/v420_kiosk_done.png' });
    const tDone = Date.now();
    await k.waitForSelector('#s-start:not([hidden])', { timeout: 12000 });
    out.kiosk.backAfterMs = Date.now() - tDone;
    out.voice.kioskSpeak = await k.evaluate(() => window.__speakLog.filter(x => x.ev === 'speak' && x.text.trim()).map(x => ({ text: x.text, voice: x.voice })));
    out.voice.kioskLog = await k.evaluate(() => window.__mkVoiceLog.map(x => x.ev));
    out.kiosk.coinsAfter = (await j(adm.get('/api/admin/students'))).students.find(s => s.name === '김하늘');
    // v4.10.4 [처음으로]: 버튼이 있는 모든 화면에서 눌러 본다(말풍선 시간이 아니라 버튼으로 돌아가는지 1.5초 안에 확인)
    out.kiosk.home = {};
    const toBand = async () => { await k.tap('#start-btn'); await k.tap('#id-list'); await k.waitForSelector('#s-band:not([hidden])'); };
    const toNames = async () => { await toBand(); await k.tap('#bands button[data-band="1"]'); await k.waitForSelector('#s-names:not([hidden]) #names button'); };
    const toPin = async () => { await toNames(); await k.tap('#names button:has-text("김하늘")'); await k.waitForSelector('#s-pin:not([hidden])'); };
    const toMenu = async () => { await toPin(); await pad(k, '#pin-pad', ['1', '1', '1', '1', 'OK']); await k.waitForSelector('#s-menu:not([hidden]) .k-card'); };
    const steps = { id: async () => { await k.tap('#start-btn'); await k.fill('#id-in', '김하늘'); }, band: toBand, names: toNames, pin: toPin,
      menu: async () => { await toMenu(); await k.tap(`.k-card[data-item="${candy}"]`); } };
    for (const name of Object.keys(steps)) {
      await steps[name]();
      await k.tap(`#s-${name} [data-home]`);
      out.kiosk.home[name] = await k.waitForSelector('#s-start:not([hidden])', { timeout: 1500 }).then(() => true).catch(() => false);
    }
    out.kiosk.homeCleared = await k.evaluate(() => ({ who: __kiosk.who, auth: __kiosk.auth, cart: Object.keys(__kiosk.cart).length, id: document.getElementById('id-in').value }));
    // 와이파이가 느릴 때: 비밀번호 확인 답이 늦게 와도 처음 화면에 머물고, 다음 학생에게 앞 학생 메뉴가 열리지 않는다
    await toPin();
    await k.route('**/api/kiosk/verify', async r => { await sleep(1200); await r.continue(); });
    await k.route('**/api/kiosk/config', async r => { await sleep(1200); await r.continue(); });
    await pad(k, '#pin-pad', ['1', '1', '1', '1', 'OK']);
    await k.tap('#s-pin [data-home]');
    await sleep(300);
    out.kiosk.homeSlowNow = await k.evaluate(() => __kiosk.screen);
    await k.tap('#start-btn');
    await sleep(2000);
    out.kiosk.homeSlowLater = await k.evaluate(() => ({ screen: __kiosk.screen, auth: __kiosk.auth }));
    await k.unroute('**/api/kiosk/verify');
    await k.unroute('**/api/kiosk/config');
    await k.tap('#s-id [data-home]');
    await k.waitForSelector('#s-start:not([hidden])');
    // 쉬는 시간: 4초 누르지 않으면 "계속할까요? 2" → 처음으로
    await k.click('#start-btn');
    await k.click('#id-list');   // v4.9.0 아이디 입력 화면 → 이름 목록
    await k.waitForSelector('#s-band:not([hidden])');
    await k.waitForSelector('#o-idle:not([hidden])', { timeout: 8000 });
    out.kiosk.idleQ = await k.textContent('#idle-q');
    await k.waitForSelector('#s-start:not([hidden])', { timeout: 6000 });
    out.kiosk.idleReset = true;
    // 오른쪽 위 3초 누르기 → 직원 PIN → 음성 설정·시험 듣기
    const box = await k.$('#corner');
    const bb = await box.boundingBox();
    await k.mouse.move(bb.x + 20, bb.y + 20);
    await k.mouse.down();
    await sleep(1200);
    await k.mouse.up();
    await sleep(300);
    out.kiosk.shortPressNoMenu = await k.$eval('#o-staff', x => x.hidden);
    await k.mouse.down();
    await sleep(3300);
    await k.mouse.up();
    await k.waitForSelector('#o-staff:not([hidden])');
    await pad(k, '#staff-box', STAFF.split('').concat(['OK']));
    await k.waitForSelector('#voice-test');
    out.voice.warnHiddenKo = await k.$eval('#voice-warn', x => x.hidden);
    out.voice.voiceOptions = await k.$$eval('#voice-select option', e => e.map(x => x.textContent));
    await k.click('#voice-rate button[data-rate="slow"]');
    await k.evaluate(() => { window.__speakLog.length = 0; });
    await k.click('#voice-test');
    await sleep(2500);
    out.voice.test = await k.evaluate(() => window.__speakLog.filter(x => x.ev === 'speak' && x.text.trim()).map(x => ({ text: x.text, rate: x.rate })));
    // 순서 대기열: 앞 안내를 끊지 않고 차례대로
    await k.evaluate(() => { window.__speakLog.length = 0; window.__q = []; ['첫째 안내', '둘째 안내', '셋째 안내'].forEach(t => XVoice.announce(t).then(r => window.__q.push(t + ':' + r))); });
    await sleep(5000);
    out.voice.queue = await k.evaluate(() => ({ log: window.__speakLog.filter(x => x.text && x.text.trim()).map(x => x.ev + ':' + x.text), done: window.__q }));
    await k.click('#staff-exit');
    await k.waitForSelector('#s-ended:not([hidden])');
    out.kiosk.ended = true;
    // 세로 768×1024: 장바구니는 아래
    await k.setViewportSize({ width: 768, height: 1024 });
    await k.click('#restart');
    await k.waitForSelector('#s-start:not([hidden])');
    await k.click('#start-btn');
    await k.click('#id-list');   // v4.9.0 아이디 입력 화면 → 이름 목록
    await k.click('#bands button[data-band="1"]');
    await k.waitForSelector('#names button');
    await k.click('#names button:has-text("김하람")');
    await pad(k, '#pin-pad', ['1', '1', '1', '1', 'OK']);
    await k.waitForSelector('#s-menu:not([hidden]) .k-card');
    await k.click(`.k-card[data-item="${candy}"]`);
    out.kiosk.portrait = await k.evaluate(() => {
      const c = document.getElementById('cart').getBoundingClientRect(), m = document.getElementById('cards').getBoundingClientRect();
      return { cartBelow: c.top >= m.top + 10, cartW: Math.round(c.width), W: document.documentElement.clientWidth };
    });
    out.overflow.kiosk_menu_768 = await overflow(k);
    if (SHOT) await k.screenshot({ path: SHOT + '/v420_kiosk_menu_768.png', fullPage: true });
    // 기기 연결 끊기 → 바로 막힘
    const devs = (await j(adm.get('/api/admin/market'))).devices;
    await adm.post('/api/admin/market/devices/' + devs[0].id + '/revoke', { data: {} });
    out.kiosk.afterRevoke = (await k.request.get(BASE + '/api/kiosk/config', { headers: { 'X-CG': '1' } })).status();

    // ================= 음성 대체(한국어 목소리 없음) =================
    const fctx = await b.newContext({ viewport: { width: 1024, height: 768 } });
    await fctx.addInitScript(speechStub(false));
    const f = await fctx.newPage();
    f.on('pageerror', e => out.errors.push('fallback: ' + e.message));
    await f.goto(BASE + '/kiosk');
    await f.waitForSelector('#s-pair:not([hidden])');
    const code2 = (await j(adm.post('/api/admin/market/pair', { data: { name: '2층 키오스크' } }))).code;
    await f.goto(BASE + '/kiosk?code=' + code2);
    await f.waitForSelector('#s-start:not([hidden])');
    out.voice.fallback = await f.evaluate(async () => { const r = await XVoice.announce('김하늘 학생이 사탕을 주문했어요'); return { r, log: window.__mkVoiceLog.map(x => x.ev + (x.reason ? ':' + x.reason : '')), spoke: window.__speakLog.filter(x => x.ev === 'speak' && x.text.trim()).length }; });
    const fb = await (await f.$('#corner')).boundingBox();
    await f.mouse.move(fb.x + 20, fb.y + 20); await f.mouse.down(); await sleep(3300); await f.mouse.up();
    await f.waitForSelector('#o-staff:not([hidden])');
    await pad(f, '#staff-box', STAFF.split('').concat(['OK']));
    await f.waitForSelector('#voice-warn');
    await sleep(1800);
    out.voice.fallbackWarn = await f.$eval('#voice-warn', x => (x.hidden ? '' : x.textContent));

    // ================= /santa-market 태블릿 1024 =================
    const tctx = await b.newContext({ viewport: { width: 1024, height: 768 }, hasTouch: true });
    await tctx.addInitScript(speechStub(true));
    const t = await tctx.newPage();
    t.on('pageerror', e => out.errors.push('santa: ' + e.message));
    await t.goto(BASE + '/santa-market');
    await t.waitForSelector('#v-login:not([hidden])');
    await pad(t, '#login-pad', ['0', '0', '0', '0', 'OK']);
    await sleep(400);
    out.santa.wrongPin = await t.textContent('#login-pad .mk-pad-msg');
    await pad(t, '#login-pad', STAFF.split('').concat(['OK']));
    await t.waitForSelector('#v-main:not([hidden])');
    // 직원 세션으로는 학생·코인·설정 변경 불가
    out.santa.adminApi = (await t.request.post(BASE + '/api/admin/market/settings', { data: { market_name: 'x' }, headers: { 'X-CG': '1' } })).status();
    out.santa.adminAward = (await t.request.post(BASE + '/api/admin/awards', { data: { student_ids: [1], coins: 999 }, headers: { 'X-CG': '1' } })).status();
    // 초성 검색 'ㅂㅅㅈ' → 박서준 (🪙 5)
    await t.fill('#q', 'ㅂㅅㅈ');
    await t.waitForSelector('#results .sm-stu');
    out.santa.search = await t.$$eval('#results .sm-stu', e => e.map(x => x.textContent));
    await t.click('#results .sm-stu');
    await t.waitForSelector('#st-2:not([hidden])');
    out.santa.who = await t.textContent('#who');
    await t.click('#quick button[data-quick="10"]');
    out.santa.previewBad = { text: await t.textContent('#preview'), cls: await t.getAttribute('#preview', 'class') };
    out.santa.payEnabled = await t.$eval('#pay', x => !x.disabled);
    await t.click('#pay');
    out.santa.confirm = await t.textContent('#confirm-text');
    await t.click('#confirm-ok');
    await t.waitForSelector('#o-short:not([hidden])');
    out.santa.shortTitle = await t.textContent('#short-title');
    if (SHOT) await t.screenshot({ path: SHOT + '/v420_santa_short.png' });
    await t.click('#short-home');
    // 입력 중 글자: '김하' → 김하늘·김하람, 학년대 필터
    await t.fill('#q', '김하');
    await sleep(600);
    out.santa.search2 = await t.$$eval('#results .sm-stu', e => e.map(x => x.textContent));
    await t.click('#bands button[data-band="2"]');   // 초5~6 → 김하늘·김하람 없음
    await sleep(600);
    out.santa.searchBand = await t.$$eval('#results .sm-stu', e => e.map(x => x.textContent));
    await t.click('#bands button[data-band=""]');
    await t.fill('#q', '김하늘');
    await sleep(600);
    await t.click('#results .sm-stu');
    await t.waitForSelector('#st-2:not([hidden])');
    out.santa.who2 = await t.textContent('#who');
    await t.click(`#menu-btns button[data-item="${candy}"]`);
    out.santa.amountFromMenu = await t.textContent('#amount');
    out.santa.memo = await t.inputValue('#memo');
    await t.click('#quick button[data-plus="5"]');
    out.santa.amountPlus = await t.textContent('#amount');
    await t.click(`#menu-btns button[data-item="${candy}"]`);
    out.santa.previewOk = { text: await t.textContent('#preview'), cls: await t.getAttribute('#preview', 'class') };
    await t.click('#pay');
    await t.click('#confirm-ok');
    await t.waitForSelector('#o-done:not([hidden])');
    out.santa.done = await t.textContent('#done-text');
    await t.waitForSelector('#o-done', { state: 'hidden', timeout: 5000 });
    out.santa.backToStep1 = await t.getAttribute('body', 'data-step');
    out.santa.qCleared = await t.inputValue('#q');
    await sleep(800);
    out.santa.recent = await t.$$eval('#recent .sm-o', e => e.map(x => x.textContent));
    // 환불: 취소하면 그대로, [네, 환불해요]면 비밀번호 없이 환불(v4.10.9)
    await t.click('#recent .sm-o button[data-refund]');
    await t.waitForSelector('#o-refund:not([hidden])');
    await t.click('#refund-cancel');
    await sleep(400);
    out.santa.recentCancel = await t.$$eval('#recent .sm-o', e => e.map(x => x.textContent));
    await t.click('#recent .sm-o button[data-refund]');
    out.santa.refundPad = await t.$$eval('#o-refund .mk-pad', e => e.length);
    if (SHOT) await t.screenshot({ path: SHOT + '/refund.png' });
    await t.click('#refund-ok');
    await t.waitForSelector('#o-refund', { state: 'hidden' });
    await sleep(800);
    out.santa.recentAfter = await t.$$eval('#recent .sm-o', e => e.map(x => x.textContent));
    // 품절 / 다시 판매
    await t.click('#soldout-box summary');
    await t.click(`#soldout button[data-soldout="${choco}"]`);
    await sleep(500);
    out.santa.soldBtn = await t.textContent(`#soldout button[data-soldout="${choco}"]`);
    await t.click(`#soldout button[data-soldout="${choco}"]`);
    await sleep(500);
    out.santa.resaleBtn = await t.textContent(`#soldout button[data-soldout="${choco}"]`);
    // 음성 옵션(기본 꺼짐) → 켜고 결제하면 금액 문장
    out.santa.voiceDefault = await t.$eval('#voice-on', x => x.checked);
    await t.click('#voice-box summary');
    await t.check('#voice-on');
    await t.fill('#q', '김하람');
    await sleep(600);
    await t.click('#results .sm-stu');
    await t.click('#quick button[data-quick="5"]');
    await t.click('#pay'); await t.click('#confirm-ok');
    await t.waitForSelector('#o-done:not([hidden])');
    await sleep(2000);
    out.voice.staffSpeak = await t.evaluate(() => window.__speakLog.filter(x => x.ev === 'speak' && x.text.trim()).map(x => x.text));
    out.overflow.santa_1024 = await overflow(t);
    if (SHOT) await t.screenshot({ path: SHOT + '/v420_santa_1024.png', fullPage: true });

    // ================= /santa-market 휴대폰 320~430 =================
    for (const w of [320, 375, 430]) {
      const pc = await b.newContext({ viewport: { width: w, height: 760 }, isMobile: true, hasTouch: true });
      const pp = await pc.newPage();
      pp.on('pageerror', e => out.errors.push('santa' + w + ': ' + e.message));
      await pp.goto(BASE + '/santa-market');
      await pp.waitForSelector('#v-login:not([hidden])');
      out.overflow['santa_login_' + w] = await overflow(pp);
      await pad(pp, '#login-pad', STAFF.split('').concat(['OK']));
      await pp.waitForSelector('#v-main:not([hidden])');
      await pp.fill('#q', '김');
      await sleep(600);
      await pp.click('#results .sm-stu');
      await pp.waitForSelector('#st-2:not([hidden])');
      out.overflow['santa_' + w] = await overflow(pp);
      out.santa['keys_' + w] = await pp.$eval('#amount-pad .mk-pad-k', x => Math.round(x.getBoundingClientRect().height));
      if (SHOT) await pp.screenshot({ path: SHOT + '/v420_santa_' + w + '.png', fullPage: true });
      await pc.close();
    }

    // ================= 학생 휴대폰 =================
    const sp = await sctx['김하늘'].newPage();
    sp.on('pageerror', e => out.errors.push('student: ' + e.message));
    for (const w of [320, 375, 430]) {
      await sp.setViewportSize({ width: w, height: 760 });
      await sp.goto(BASE + '/me');
      await sp.waitForSelector('#me-market-list .mk-o');
      out.overflow['me_' + w] = await overflow(sp);
    }
    out.student.note = await sp.textContent('#me-market-note');
    out.student.orders = await sp.$$eval('#me-market-list .mk-o', e => e.map(x => x.textContent));
    if (SHOT) await sp.screenshot({ path: SHOT + '/v420_me_430.png', fullPage: true });
    await sp.setViewportSize({ width: 320, height: 760 });
    await sp.goto(BASE + '/t/SHOP');
    await sp.waitForSelector('#mk-menu');
    await sleep(600);
    out.student.tagPath = new URL(sp.url()).pathname;
    out.student.where = await sp.textContent('#mk-where');
    out.student.coins = await sp.textContent('#mk-coins');
    out.student.menuText = await sp.textContent('#mk-menu');
    out.student.hasBuyButton = await sp.$$eval('#mk-menu button', e => e.length);
    out.overflow.market_320 = await overflow(sp);
    if (SHOT) await sp.screenshot({ path: SHOT + '/v420_market_320.png', fullPage: true });

    // ================= 관리자 화면 1280 =================
    const actx = await b.newContext({ viewport: { width: 1280, height: 900 } });
    const a = await actx.newPage();
    a.on('pageerror', e => out.errors.push('admin: ' + e.message));
    a.on('dialog', d => d.accept());
    await a.request.post(BASE + '/api/admin/login', { data: { password: PW }, headers: { 'X-CG': '1' } });
    await a.goto(BASE + '/admin');
    await a.waitForSelector('#nav button');
    await a.evaluate(() => XAdmin.go('dash'));
    await a.waitForSelector('#mk-dash .kpi', { timeout: 8000 });
    out.admin.dash = await a.$$eval('#mk-dash .kpi', e => e.map(x => x.textContent));
    out.admin.nav = await a.$$eval('#nav button', e => e.map(x => x.textContent));
    await a.evaluate(() => XAdmin.go('market'));
    await a.waitForSelector('#mk-save');
    out.admin.name = await a.inputValue('#mk-market_name');
    await a.click('#mk-subnav button[data-sub="menu"]');
    await a.waitForSelector('#mk-items tbody tr');
    out.admin.items = await a.$$eval('#mk-items tbody tr', e => e.length);
    await a.click('#mk-item-new');
    await a.fill('#mk-f-name', '쿠키');
    await a.fill('#mk-f-price', '7');
    await a.click('#mk-f-save');
    await sleep(800);
    out.admin.itemsAfter = await a.$$eval('#mk-items tbody tr', e => e.length);
    await a.click('#mk-subnav button[data-sub="devices"]');
    await a.click('#mk-pair');
    await a.waitForSelector('#mk-pair-code');
    out.admin.pairCode = await a.textContent('#mk-pair-code');
    out.admin.qr = await a.$eval('#mk-pair-box img', x => x.naturalWidth > 0);
    await a.click('#mk-subnav button[data-sub="orders"]');
    await a.waitForSelector('#mk-orders tbody tr');
    out.admin.orders = await a.$$eval('#mk-orders tbody tr', e => e.map(x => x.textContent));
    await a.click('#mk-subnav button[data-sub="stats"]');
    await a.waitForSelector('.kpis .kpi');
    out.admin.stats = await a.$$eval('.kpis .kpi', e => e.map(x => x.textContent));
    if (SHOT) await a.screenshot({ path: SHOT + '/v420_admin_stats.png', fullPage: true });
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  } finally {
    await b.close();
    console.log(JSON.stringify(out));
  }
})();
