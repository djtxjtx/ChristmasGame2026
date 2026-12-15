/* v4.6.5 NFC 바로 쓰기(Web NFC) · 앱 방식 · 설정 안내 · 여기서 쓰기 UI 검사.
 * 모의 NDEFReader(Playwright addInitScript)로 쓰기·읽기를 흉내 낸 것이며, 실제 안드로이드 크롬·실제 NFC 태그 동작은 미검증이다.
 * 사용: node tests/ui/v465.js http://127.0.0.1:8330 → 결과 JSON 한 줄 */
const { chromium, request } = require('playwright');
const BASE = process.argv[2], PW = 'teacher123';
const sleep = ms => new Promise(r => setTimeout(r, ms));
const BANNED = ['스와이프', '길게 누르', '두 번 누르', '세션', 'API', '동기화', '키보드'];
const ANDROID_UA = 'Mozilla/5.0 (Linux; Android 14; SM-S918N) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

/* 모의 NFC: __mock.tap() = 태그를 댐(present), __mock.away() = 뗌. 쓰기·읽기·잠그기는 태그가 대어져 있을 때 처리. */
function MOCK() {
  const M = window.__mock = { present: false, url: '', empty: true, readers: [], writer: null, locker: null, writes: [], locks: 0,
    scanErr: null, readErr: false, writeErr: null, corrupt: false, log: [] };
  const enc = s => { const u = new TextEncoder().encode(s); return new DataView(u.buffer); };
  M.message = () => ({ records: M.empty ? [] : [{ recordType: 'url', data: enc(M.url) }] });
  M.flush = () => {
    if (!M.present) return;
    if (M.writer) {
      const w = M.writer; M.writer = null;
      if (M.writeErr) { const e = M.writeErr; M.writeErr = null; w.rej(new DOMException(e.message, e.name)); return; }
      const rec = w.msg.records[0];
      M.url = M.corrupt ? 'http://10.9.9.9:1/t/WRONG' : rec.data; M.empty = false; M.writes.push(rec.data); M.log.push('write');
      w.res();
      return;
    }
    if (M.locker) { const l = M.locker; M.locker = null; M.locks++; M.log.push('lock'); l.res(); return; }
    const live = M.readers.filter(r => !r.aborted);
    if (!live.length) return;
    const r = live[live.length - 1];
    M.readers = M.readers.filter(x => x !== r);
    if (M.readErr) { M.readErr = false; M.log.push('readerror'); r.reader.onreadingerror && r.reader.onreadingerror(new Event('readingerror')); return; }
    M.log.push('read');
    r.reader.onreading && r.reader.onreading({ serialNumber: '04:a1:b2', message: M.message() });
  };
  M.tap = () => { M.present = true; setTimeout(M.flush, 30); };
  M.away = () => { M.present = false; };
  class MockNDEFReader extends EventTarget {
    constructor() { super(); this.onreading = null; this.onreadingerror = null; }
    scan(o) {
      if (M.scanErr) { const e = M.scanErr; return Promise.reject(new DOMException(e.message, e.name)); }
      const ent = { reader: this, aborted: false };
      if (o && o.signal) o.signal.addEventListener('abort', () => { ent.aborted = true; });
      M.readers.push(ent);
      if (M.present) setTimeout(M.flush, 60);
      return Promise.resolve();
    }
    write(msg) { return new Promise((res, rej) => { M.writer = { msg, res, rej }; if (M.present) setTimeout(M.flush, 60); }); }
    makeReadOnly() { return new Promise((res, rej) => { M.locker = { res, rej }; if (M.present) setTimeout(M.flush, 60); }); }
  }
  window.__MockNDEFReader = MockNDEFReader;
  if (!window.__noReader) window.NDEFReader = MockNDEFReader;
  if (window.__insecure) Object.defineProperty(window, 'isSecureContext', { get: () => false, configurable: true });
}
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
    const list = (await (await adm.get('/api/admin/staff')).json()).staff;
    const nfcRow = list.filter(r => r.nfc)[0];
    await adm.post('/api/admin/staff/' + nfcRow.id, { data: { name: '최태그', pin: '8642' } });
    const tagsNow = async () => (await (await adm.get('/api/admin/tags')).json()).tags;
    const urlOf = async code => (await tagsNow()).filter(t => t.code === code)[0].url;

    async function open(opts, flags) {
      const ctx = await b.newContext(Object.assign({ viewport: { width: 375, height: 740 }, hasTouch: true, isMobile: true, locale: 'ko-KR' }, opts || {}));
      await ctx.addInitScript(f => { Object.assign(window, f); }, flags || {});
      await ctx.addInitScript(MOCK);
      const p = await ctx.newPage();
      p.on('pageerror', e => out.errors.push('page: ' + e.message));
      await p.goto(BASE + '/staff?n=' + nfcRow.no);
      await p.waitForSelector('#login-pad');
      await p.waitForFunction(() => /선생님, 비밀번호/.test(document.getElementById('login-title').textContent));
      for (const d of '8642') await p.locator('#login-pad button', { hasText: new RegExp('^' + d + '$') }).click();
      const later = p.locator('text=다음에 할게요');
      try { await later.waitFor({ timeout: 3000 }); await later.click(); } catch (e) { /* 안내 없음 */ }
      await p.waitForSelector('#nfc-progress', { timeout: 8000 });
      return { ctx, p };
    }
    const audit = async (p, name) => {
      for (const w of [320, 375, 430]) {
        await p.setViewportSize({ width: w, height: 760 });
        await sleep(120);
        out.audits[name + w] = await p.evaluate(staffAudit, BANNED);
      }
      await p.evaluate(() => { document.documentElement.style.fontSize = '130%'; });
      for (const w of [320, 375]) {
        await p.setViewportSize({ width: w, height: 760 });
        await sleep(120);
        out.audits[name + '_font130_' + w] = await p.evaluate(staffAudit, BANNED);
      }
      await p.evaluate(() => { document.documentElement.style.fontSize = ''; });
      await p.setViewportSize({ width: 375, height: 740 });
    };
    const tap = p => p.evaluate(() => window.__mock.tap());
    const away = p => p.evaluate(() => window.__mock.away());
    const goTag = async (p, code) => {   // 목록에서 태그 고르기
      await p.goto(BASE + '/staff');
      await p.waitForSelector('#nfc-list');
      await p.click('#nfc-list .nfc-card[data-code="' + code + '"]');
    };

    // ================================================================ 1. 방식 판별
    const A = await open();
    C.detectA = await A.p.evaluate(() => window.XNfc.detect());
    C.bannerA = await A.p.$('#nfc-setup-banner') !== null;
    await A.ctx.close();
    const B = await open({}, { __noReader: true });
    C.detectB = await B.p.evaluate(() => window.XNfc.detect());
    await B.ctx.close();
    const I = await open({}, { __insecure: true });
    C.detectInsecure = await I.p.evaluate(() => window.XNfc.detect());
    await I.ctx.close();
    C.classify = await (async () => {
      const x = await open({}, {});
      const r = await x.p.evaluate(() => [['NetworkError', 'IO error'], ['NotAllowedError', 'Tag is read-only'], ['NotSupportedError', 'tag not supported'],
        ['NotReadableError', 'NFC is disabled'], ['ReadingError', 'reading error'], ['NotAllowedError', 'Permission denied by user'], ['AbortError', 'x']]
        .map(a => window.XNfc._classify({ name: a[0], message: a[1] })));
      await x.ctx.close();
      return r;
    })();

    // ================================================================ 2. 바로 쓰기(A)
    const W = await open();
    const p = W.p;
    // 2-1 빈 태그: [다음 태그] → [📲 태그 쓰기] → 대기 → 쓰기 → 다시 읽기 → 서버 확인
    const firstCode = (await p.textContent('#btn-now')).replace(/^다음 태그:\s*/, '').split(' ')[0];
    await p.click('#btn-now');
    await p.waitForSelector('#nfc-write');
    C.writeBtn = await p.textContent('#nfc-write');
    await audit(p, 'write');
    await p.click('#nfc-write');
    await p.waitForSelector('#nfc-wait');
    C.waitText = await p.textContent('#nfc-wait');
    await audit(p, 'wait');
    C.beforeTap = (await tagsNow()).filter(t => t.code === firstCode)[0].nfc_state;
    await tap(p);
    await p.waitForSelector('#nfc-ok', { timeout: 8000 });
    await away(p);
    C.okText = await p.textContent('#nfc-ok');
    C.firstCode = firstCode;
    C.mockLog1 = await p.evaluate(() => window.__mock.log.slice());
    C.written1 = await p.evaluate(() => window.__mock.writes.slice());
    C.url1 = await urlOf(firstCode);
    C.afterTap = (await tagsNow()).filter(t => t.code === firstCode)[0].nfc_state;
    C.skip = await p.$('#nfc-skip') !== null;
    C.nextBtn = await p.textContent('#btn-now');
    await audit(p, 'placeA');
    // 2-2 [다음 태그] → 다음 태그 쓰기 화면
    await p.click('#btn-now');
    await p.waitForSelector('#nfc-write');
    C.nextTitle = await p.textContent('#nfc-tag-title');
    // 2-3 다른 주소 → 덮어쓸까요? → 취소 / 덮어쓰기
    const t2 = C.nextTitle.split(' ')[0];
    const url5 = await urlOf('GAME05');
    await p.evaluate(u => { window.__mock.url = u; window.__mock.empty = false; }, t2 === 'GAME05' ? await urlOf('GAME06') : url5);
    await p.click('#nfc-write');
    await p.waitForSelector('#nfc-wait');
    await tap(p);
    await p.waitForSelector('#nfc-ow-q', { timeout: 8000 });
    await away(p);
    C.owText = await p.textContent('#nfc-ow-q');
    await audit(p, 'overwrite');
    await p.click('#nfc-ow-cancel');
    await p.waitForSelector('#nfc-write');
    C.owCancelState = (await tagsNow()).filter(t => t.code === t2)[0].nfc_state;
    await p.click('#nfc-write');
    await tap(p);
    await p.waitForSelector('#nfc-ow-q', { timeout: 8000 });
    await p.click('#nfc-overwrite');
    await p.waitForSelector('#nfc-ok', { timeout: 8000 });
    await away(p);
    C.owOk = await p.textContent('#nfc-ok');
    C.owState = (await tagsNow()).filter(t => t.code === t2)[0].nfc_state;
    // 2-4 같은 주소 → 쓰지 않고 바로 "이미 등록된 태그예요 ✅"
    const t3 = 'GAME07';
    await goTag(p, t3);
    await p.waitForSelector('#nfc-write');
    const writesBefore = await p.evaluate(() => window.__mock.writes.length);
    await p.evaluate(u => { window.__mock.url = u; window.__mock.empty = false; }, await urlOf(t3));
    await p.click('#nfc-write');
    await tap(p);
    await p.waitForSelector('#nfc-ok', { timeout: 8000 });
    await away(p);
    C.sameText = await p.textContent('#nfc-ok');
    C.sameNoWrite = (await p.evaluate(() => window.__mock.writes.length)) === writesBefore;
    C.sameState = (await tagsNow()).filter(t => t.code === t3)[0].nfc_state;
    // 2-5 다시 읽은 주소가 다르면 완료 아님
    const t4 = 'GAME08';
    await goTag(p, t4);
    await p.waitForSelector('#nfc-write');
    await p.evaluate(() => { window.__mock.empty = true; window.__mock.corrupt = true; });
    await p.click('#nfc-write');
    await tap(p);
    await p.waitForSelector('#nfc-fail', { timeout: 8000 });
    await away(p);
    C.mismatch = { kind: await p.getAttribute('#nfc-fail', 'data-kind'), text: await p.textContent('#nfc-fail'),
      state: (await tagsNow()).filter(t => t.code === t4)[0].nfc_state };
    await p.evaluate(() => { window.__mock.corrupt = false; });
    // 2-6 실패 4가지 + [다시 하기]
    C.fails = {};
    const failCase = async (name, setup) => {
      await goTag(p, t4);
      await p.waitForSelector('#nfc-write');
      await p.evaluate(setup);
      await p.click('#nfc-write');
      await tap(p);
      await p.waitForSelector('#nfc-fail', { timeout: 8000 });
      await away(p);
      C.fails[name] = { kind: await p.getAttribute('#nfc-fail', 'data-kind'), text: await p.textContent('#nfc-fail'),
        retry: await p.textContent('#btn-now'), retryH: await p.$eval('#btn-now', e => e.getBoundingClientRect().height),
        offPic: await p.$('#nfc-off-pic') !== null };
      await p.evaluate(() => { const M = window.__mock; M.scanErr = null; M.readErr = false; M.writeErr = null; M.empty = true; });
    };
    await failCase('short', () => { window.__mock.readErr = true; });
    await failCase('locked', () => { window.__mock.writeErr = { name: 'NotAllowedError', message: 'Failed to write: the tag is read-only' }; });
    await failCase('unsupported', () => { window.__mock.writeErr = { name: 'NotSupportedError', message: 'NDEF not supported on this tag' }; });
    await failCase('off', () => { window.__mock.scanErr = { name: 'NotReadableError', message: 'NFC is disabled' }; });
    await audit(p, 'fail');
    // [다시 하기] → 이번에는 성공
    await p.click('#btn-now');
    await p.waitForSelector('#nfc-wait');
    await tap(p);
    await p.waitForSelector('#nfc-ok', { timeout: 8000 });
    await away(p);
    C.retryOk = (await tagsNow()).filter(t => t.code === t4)[0].nfc_state;
    C.failStateWasTodo = C.mismatch.state;

    // 2-7 태그 잠그기: 기본 숨김 → 설정 켬 → 빨간 경고 + 두 번 확인
    await goTag(p, firstCode);
    await p.waitForSelector('#nfc-act-scan');
    C.lockHidden = await p.$('#nfc-lock') === null;
    await adm.post('/api/admin/staff/settings', { data: { nfc_lock_enabled: true } });
    await goTag(p, firstCode);
    await p.waitForSelector('#nfc-lock', { timeout: 8000 });
    await p.click('#nfc-lock');
    await p.waitForSelector('#nfc-lock-warn');
    C.lockWarn = await p.textContent('#nfc-lock-warn');
    C.lockWarnColor = await p.$eval('#nfc-lock-warn', e => getComputedStyle(e).color);
    out.audits.lockWarn = await p.evaluate(staffAudit, BANNED);
    await p.click('#nfc-lock-1');
    await p.waitForSelector('#nfc-lock-warn2');
    C.lockWarn2 = await p.textContent('#nfc-lock-warn2');
    C.lockedBefore2 = await p.evaluate(() => window.__mock.locks);
    await p.click('#nfc-lock-2');
    await p.waitForSelector('#nfc-wait');
    await p.evaluate(u => { window.__mock.url = u; window.__mock.empty = false; }, C.url1);
    await tap(p);
    await p.waitForSelector('#nfc-locked', { timeout: 8000 });
    await away(p);
    C.locks = await p.evaluate(() => window.__mock.locks);
    C.lockedApi = (await tagsNow()).filter(t => t.code === firstCode)[0].locked;
    // 2-8 여기서 쓰기
    for (const [c, pl] of [['GAME06', '3층 복도'], ['GAME09', '3층 복도'], ['GAME10', '1층 입구']]) {
      await adm.post('/api/admin/tags/' + c, { data: { planned_location: pl } });
    }
    await p.goto(BASE + '/staff');
    await p.waitForSelector('#nfc-here');
    await p.click('#nfc-here');
    await p.waitForSelector('#nfc-here-places .chip');
    C.herePlaces = await p.$$eval('#nfc-here-places .chip', xs => xs.map(x => x.getAttribute('data-place')));
    out.audits.hereSheet = await p.evaluate(staffAudit, BANNED);
    await p.click('#nfc-here-places .chip[data-place="3층 복도"]');
    await p.waitForSelector('#nfc-here-now');
    C.hereCards = await p.$$eval('#nfc-list .nfc-card', xs => xs.map(x => x.getAttribute('data-code')));
    C.hereNext = await p.textContent('#btn-now');
    await audit(p, 'here');
    await p.click('#btn-now');
    await p.waitForSelector('#nfc-write');
    await p.evaluate(() => { window.__mock.empty = true; });
    await p.click('#nfc-write');
    await tap(p);
    await p.waitForSelector('#nfc-ok', { timeout: 8000 });
    await away(p);
    C.herePlaced = (await tagsNow()).filter(t => t.code === 'GAME06')[0].location;
    await p.click('#btn-now');   // 다음 = 같은 장소의 다음 태그
    await p.waitForSelector('#nfc-write');
    C.hereNextTitle = await p.textContent('#nfc-tag-title');
    await W.ctx.close();

    // ================================================================ 3. 앱 방식(B) — 안드로이드 크롬(설정 전): 안내 띠 · 주소 복사 · 찍기만 · 다음 주소
    const AB = await open({ userAgent: ANDROID_UA }, { __noReader: true });
    const q = AB.p;
    C.bannerB = await q.textContent('#nfc-setup-banner');
    await audit(q, 'listB');
    await q.click('#btn-now');
    await q.waitForSelector('#nfc-copy');
    const bTitle = await q.textContent('#nfc-tag-title');
    const bCode = bTitle.split(' ')[0];
    C.bOne = { url: await q.textContent('#nfc-url'), strip: await q.$$eval('#nfc-strip .nfc-strip-step', xs => xs.map(x => x.textContent)),
      written: await q.$('text=태그에 다 썼어요') !== null, banner: await q.$('#nfc-setup-banner') !== null };
    await q.click('#nfc-copy');
    await q.waitForFunction(() => document.getElementById('nfc-copy-msg').textContent.length > 0);
    C.bCopied = await q.evaluate(() => window.__nfcCopied);
    await audit(q, 'copyB');
    await q.goto(BASE + new URL(C.bOne.url).pathname + new URL(C.bOne.url).search);   // 태그 찍기(흉내)
    await q.waitForSelector('#nfc-ok', { timeout: 8000 });
    C.bOk = await q.textContent('#nfc-ok');
    C.bState = (await tagsNow()).filter(t => t.code === bCode)[0].nfc_state;
    await q.click('#nfc-skip');
    await q.waitForSelector('#nfc-copy');
    C.bNext = { title: await q.textContent('#nfc-tag-title'), url: await q.textContent('#nfc-url') };
    // 설정 안내: 학원 주소 복사 · 돌아오면 다시 검사
    await q.click('#nfc-setup-open');
    await q.waitForSelector('#nfc-host');
    C.host = await q.textContent('#nfc-host');
    C.hostApi = (await (await adm.get('/api/admin/tags')).json()).tags[0].url.replace(/\/t\/.*$/, '');
    C.setupPics = await q.$$eval('#nfc-setup-pics .cap', xs => xs.map(x => x.textContent));
    C.setupNote = await q.textContent('#nfc-setup-note');
    C.readyBefore = await q.textContent('#nfc-ready');
    await q.click('#nfc-host-copy');
    await q.waitForFunction(() => document.getElementById('nfc-host-msg').textContent.length > 0);
    C.hostCopied = await q.evaluate(() => window.__nfcCopied);
    await audit(q, 'setup');
    await q.evaluate(() => { window.NDEFReader = window.__MockNDEFReader; window.dispatchEvent(new Event('focus')); });   // 설정하고 돌아옴
    await q.waitForFunction(() => /준비 완료/.test(document.getElementById('nfc-ready').textContent), null, { timeout: 4000 });
    C.readyAfter = await q.textContent('#nfc-ready');
    await AB.ctx.close();
    // 아이폰(앱 방식, 안내 띠 없음)
    const IP = await open({ userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1' }, { __noReader: true });
    C.iphone = { mode: (await IP.p.evaluate(() => window.XNfc.detect())).mode, banner: await IP.p.$('#nfc-setup-banner') !== null };
    await IP.ctx.close();
    // 업체용 엑셀
    const x = await adm.get('/api/admin/tags/vendor.xlsx');
    C.xlsx = { status: x.status(), type: x.headers()['content-type'], size: (await x.body()).length };
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  } finally {
    await b.close();
  }
  console.log(JSON.stringify(out));
})();
