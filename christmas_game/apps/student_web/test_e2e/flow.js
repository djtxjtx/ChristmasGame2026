// 학생 사이트 전체 흐름 E2E (Chromium 휴대폰 에뮬레이션, 터치 켬). 결과는 JSON 한 줄.
// 사용: node flow.js <BASE(dev proxy)> <폭 320|375|430> [스크린샷 폴더]
// 흐름: 가입 → 로그아웃·로그인 → 태그 주소(/t/코드) → 소개 화면 → 지도 → 보물 태그 → 상점 신청(→선생님 승인→수령 QR)
//       → 랭킹 → 도움말 언어(러시아어) → 공지 띠 → 선생님 도와주세요 → (GameHost 게임 중 공지·홍보·도와주세요 숨김)
'use strict';
const L = require('./lib');
const { playwright } = L;
const BASE = process.argv[2], W = +(process.argv[3] || 375), SHOT = process.argv[4] || '';
const PW = 'teacher123';
const lt = n => (n.label || n.text || '').replace(/\s+/g, ' ').trim();

(async () => {
  const out = { width: W, steps: {}, errors: [], overflow: {}, promo: {}, requests: 0, external: [] };
  const step = (k, v) => { out.steps[k] = v; };
  const browser = await playwright.chromium.launch();
  const reqs = [];
  try {
    // ---------------- 선생님(관리자) 준비 — API 로만
    const adm = await playwright.request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    let r = await (await adm.post('/api/admin/login', { data: { password: PW } })).json();
    if (!r.ok) throw new Error('admin login ' + JSON.stringify(r));
    await adm.post('/api/admin/settings', { data: { mode: 'free' } });
    await adm.post('/api/admin/announce/clear', { data: {} });   // 이전 실행의 공지 내림
    await adm.post('/api/admin/games/g_sample/state', { data: { active: true, confirm: true } });
    await adm.post('/api/admin/tags', { data: { code: 'E2EGAME', name: '샘플 카드', kind: 'GAME', game_id: 'g_sample', location: '1층' } });
    await adm.post('/api/admin/treasures', { data: { code: 'E2ETR' + W, name: '반짝 종 ' + W, emoji: '🔔', bonus_coins: 20, found_msg: '찾았다!', hint: '트리 아래', show_hint: true } });
    const prods = (await (await adm.get('/api/admin/products')).json()).products || [];
    if (!prods.some(p => p.name === '사탕')) await adm.post('/api/admin/products', { multipart: { name: '사탕', price: '5', stock: '100', per_student_limit: '0' } });
    const sp = (await (await adm.get('/api/admin/promo')).json());
    if (!(sp.sponsors || []).some(s => s.name === '테스트 협찬')) {
      await adm.post('/api/admin/promo/sponsors', { data: { name: '테스트 협찬', short_text: '아주 긴 홍보 문구 '.repeat(12), slots: ['map_banner', 'shop_top', 'auth_footer'], active: true } });
    }

    // ---------------- 학생 휴대폰
    const ctx = await L.newPhone(browser, W);
    const p = await ctx.newPage();
    L.audit(p, reqs);
    p.on('pageerror', e => out.errors.push('pageerror: ' + e.message));
    const SYL = '가나다라마바사아자차카타파하별눈꽃산타';
    const name = '김' + Array.from({ length: 4 }, () => SYL[Math.floor(Math.random() * SYL.length)]).join('');
    const pin = '4826';

    // 1) 가입
    await L.go(p, BASE, '/join');
    await L.waitFor(p, '가입하고 시작하기');
    out.overflow.join = await L.overflow(p);
    out.promo.auth_footer = await promoBox(p, 'promo-slot auth_footer');
    await L.typeInto(p, 0, name, { ime: true });
    await L.tap(p, '초등 3학년');
    await L.typeInto(p, 1, pin);
    if (SHOT) await p.screenshot({ path: `${SHOT}/join_${W}.png` });
    await L.tap(p, '가입하고 시작하기');
    await L.waitUrl(p, /#\/map/, 15000);
    step('signup', p.url().replace(BASE, ''));

    // 2) 로그아웃 → 로그인 (잘못된 비밀번호 문구 확인)
    // 가입 직후 NFC 켜는 법 안내가 한 번 뜬다
    const nfc = await L.waitFor(p, /NFC 켰어요/, { timeout: 5000 }).catch(() => null);
    step('nfcGuideAfterSignup', !!nfc);
    if (nfc) await L.tap(p, /NFC 켰어요/);
    await L.waitFor(p, /^mission /, { timeout: 15000 }).catch(() => { });
    await L.tap(p, '로그아웃');
    await L.tap(p, /^확인$/, { role: 'button' });
    await L.waitUrl(p, /#\/login/, 15000);
    await L.waitFor(p, /^로그인$/);
    await L.typeInto(p, 0, name, { ime: true });
    await L.typeInto(p, 1, '0000');
    await L.tap(p, /^로그인$/, { role: 'button' });
    const e1 = await L.waitFor(p, /^error: /, { timeout: 8000 }).catch(() => null);
    step('loginWrongPin', e1 ? lt(e1) : null);
    await L.clearInput(p, 1);
    await L.typeInto(p, 1, pin);
    await L.tap(p, /^로그인$/, { role: 'button' });
    await L.waitUrl(p, /#\/map/, 15000);
    step('login', true);

    // 3) 태그 주소 → 미션 소개 화면
    await p.goto(BASE + '/t/E2EGAME');
    await L.waitUrl(p, /#\/play\/g_sample/, 15000);
    await L.waitFor(p, '▶ 시작하기', { timeout: 15000 });
    step('tagToPlay', p.url().replace(BASE, ''));
    out.overflow.intro = await L.overflow(p);
    if (SHOT) await p.screenshot({ path: `${SHOT}/intro_${W}.png` });

    // 4) 지도
    await L.go(p, BASE, '/map');
    const tile = await L.waitFor(p, /^mission /, { timeout: 15000 });
    step('mapTile', lt(tile));
    step('mapTreasure', (await L.find(p, 'treasure-count')).map(lt)[0] || null);
    out.overflow.map = await L.overflow(p);
    out.promo.map_banner = await promoBox(p, 'promo-slot map_banner');
    if (SHOT) await p.screenshot({ path: `${SHOT}/map_${W}.png` });

    // 5) 보물 태그 → 보물 화면 (보너스 20 코인)
    await p.goto(BASE + '/t/E2ETR' + W);
    await L.waitUrl(p, /#\/treasure/, 15000);
    const tr = await L.waitFor(p, /^treasure /, { timeout: 10000 });
    step('treasure', { url: decodeURIComponent(p.url().replace(BASE, '')).slice(0, 80), label: lt(tr) });
    out.overflow.treasure = await L.overflow(p);

    // 6) 상점: 사탕 교환 신청 → 선생님 승인 → 수령 번호 + QR
    await L.go(p, BASE, '/shop');
    await L.waitFor(p, /^product /, { timeout: 15000 });
    out.promo.shop_top = await promoBox(p, 'promo-slot shop_top');
    await L.tap(p, /^교환 신청$/, { role: 'button' });
    await L.tap(p, /^확인$/, { role: 'button' });
    await L.waitFor(p, /^order /, { timeout: 10000 });
    step('orderPending', lt((await L.find(p, /^order /))[0]));
    const orders = (await (await adm.get('/api/admin/orders')).json()).orders || [];
    const mine = orders.find(o => o.student === name && o.status === 'pending') || orders.find(o => o.status === 'pending');
    if (mine) {
      const ar = await (await adm.post(`/api/admin/orders/${mine.id}/approve`)).json();
      step('approve', ar.ok);
    }
    await p.reload();
    const qr = await L.waitFor(p, /^수령 번호 /, { timeout: 20000 }).catch(() => null);
    step('pickupQr', qr ? { label: lt(qr), w: Math.round(qr.w), h: Math.round(qr.h) } : null);
    out.overflow.shop = await L.overflow(p);
    if (SHOT) await p.screenshot({ path: `${SHOT}/shop_${W}.png` });

    // 7) 랭킹 (학년대 탭)
    await L.go(p, BASE, '/ranking');
    await L.waitFor(p, /^rank-row /, { timeout: 15000 });
    step('rankingTabs', (await L.find(p, /^tab /)).map(lt));
    step('rankingRows', (await L.find(p, /^rank-row /)).length);
    out.overflow.ranking = await L.overflow(p);

    // 8) 도움말 언어: 내 정보에서 러시아어 → 계정에 저장, 도움말 창은 DOM 글자(HtmlElementView)로
    await L.go(p, BASE, '/me');
    await L.tap(p, 'Русский');
    await p.waitForTimeout(800);
    const hl = await (await p.request.get(BASE + '/api/me/help_lang')).json();
    step('helpLangAccount', hl.lang || hl.help_lang || JSON.stringify(hl).slice(0, 80));
    await L.go(p, BASE, '/map');
    await L.tap(p, '도움말', { role: 'button' });
    await L.waitFor(p, /^help-item /, { timeout: 10000 });
    await p.waitForTimeout(800);
    step('helpDomRu', await p.evaluate(() => {
      const els = [...document.querySelectorAll('[data-cg-dom-text]')];
      return { count: els.length, cyr: els.filter(e => /[А-Яа-я]/.test(e.textContent)).length, lang: els.map(e => e.getAttribute('lang'))[0] || null };
    }));
    out.overflow.helpSheet = await L.overflow(p);
    if (SHOT) await p.screenshot({ path: `${SHOT}/help_ru_${W}.png` });
    await L.tap(p, /^닫기/);

    // 9) 공지 띠: 선생님 공지 → 지도에 보이고, 글자는 그대로(HTML 아님)
    // 확장 한글(똠·햏)과 글꼴에 없는 글자(⅔)를 넣어, 확장 글꼴이 이때만 내려받아지는지·글자가 DOM 으로 그대로 보이는지 확인
    const extBefore = reqs.filter(x => /fonts_ext/.test(x.url)).length;
    const ann = '<b>3층</b> 으로 모여요 똠햏 ⅔ ' + W;
    const annR = await (await adm.post('/api/admin/announce', { data: { text: ann, target: 'all', duration: 0, important: false } })).json();
    step('announce', annR.ok ? true : JSON.stringify(annR).slice(0, 200));
    await L.go(p, BASE, '/map');
    const nb = await L.waitFor(p, 'notice-banner map', { timeout: 20000 }).catch(() => null);
    step('noticeMap', !!nb);
    out.overflow.mapNotice = await L.overflow(p);
    await p.waitForTimeout(1500);
    step('extFont', { before: extBefore, after: reqs.filter(x => /fonts_ext/.test(x.url)).map(x => x.url.replace(BASE, '')) });
    step('noticeDomText', await p.evaluate(() => [...document.querySelectorAll('[data-cg-dom-text]')].map(e => e.textContent).filter(t => /⅔/.test(t))));
    if (SHOT) await p.screenshot({ path: `${SHOT}/map_notice_${W}.png` });

    // 10) 선생님 도와주세요 → 이유 고르기 → 상태 문구
    await L.tap(p, /🙋 선생님 도와주세요/);
    await L.tap(p, /^reason tag/);
    const hs = await L.waitFor(p, /^help-status /, { timeout: 10000 }).catch(() => null);
    step('helpRequest', hs ? lt(hs) : null);
    const hr = await (await adm.get('/api/admin/helpreq')).json();
    step('helpRequestAdmin', [JSON.stringify(hr)].some(x => JSON.stringify(x).includes(name)));

    // 11) 게임 자리(시작 후)에서는 공지 띠가 숨는다
    await L.go(p, BASE, '/play/g_sample');
    await L.waitFor(p, '▶ 시작하기', { timeout: 15000 });
    step('noticeIntro', await L.exists(p, 'notice-banner intro'));
    await L.tap(p, '▶ 시작하기', { role: 'button' });
    await L.waitFor(p, '나가기', { timeout: 15000 });          // GameHost 게임 화면(HUD ✕)
    await p.waitForTimeout(3500);                              // 카운트다운 3·2·1 → 플레이
    step('noticeDuringPlay', await L.exists(p, /^notice-banner/));
    step('promoDuringPlay', await L.exists(p, /^promo-slot/));
    step('helpDuringPlay', await L.exists(p, /🙋 선생님 도와주세요/));
    out.overflow.play = await L.overflow(p);
    if (SHOT) await p.screenshot({ path: `${SHOT}/play_${W}.png` });

    await ctx.close();
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  }
  out.requests = reqs.length;
  out.external = L.externalOf(reqs).map(x => x.url);
  await browser.close();
  console.log(JSON.stringify(out));
})();

async function promoBox(p, label) {
  const n = await L.waitFor(p, label, { timeout: 6000 }).catch(() => null);
  if (!n) return null;
  return { w: Math.round(n.w), h: Math.round(n.h), right: Math.round(n.right) };
}
