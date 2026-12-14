// NFC 태그 등록 도우미(/setup) 흐름. 결과 JSON 한 줄. (실제 NFC 태그 쓰기·읽기는 미검증 — 태그 접속은 /t/<코드> 주소 열기로 흉내)
// 관리자 [휴대폰으로 태그 등록하기] → /setup/<토큰> → 목록 → 주소 복사 → [기록했어요] → 태그 접속(/t/코드) → 확인됨 → 장소 저장
// 사용: node setup.js <BASE>
'use strict';
const L = require('./lib');
const BASE = process.argv[2], PW = 'teacher123';

(async () => {
  const out = { checks: {}, errors: [] };
  const b = await L.playwright.chromium.launch();
  const reqs = [];
  try {
    const adm = await L.playwright.request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    await adm.post('/api/admin/tags', { data: { code: 'E2ESET', name: '등록 시험 카드', kind: 'GAME', game_id: 'g_sample' } });
    const st = await (await adm.post('/api/admin/tag_setup/new', { data: {} })).json();
    const path = new URL(st.token.url).pathname;

    const ctx = await L.newPhone(b, 360, { ctx: { permissions: ['clipboard-read', 'clipboard-write'] } });
    const p = await ctx.newPage();
    L.audit(p, reqs);
    p.on('pageerror', e => out.errors.push(e.message));
    await p.goto(BASE + path);
    await L.waitUrl(p, /#\/setup/, 15000);
    await L.waitFor(p, /^su-tag E2ESET/, { timeout: 15000 });
    out.checks.list = true;
    await L.tap(p, /^su-tag E2ESET/);
    await p.waitForTimeout(500);
    out.checks.domUrlInput = await p.evaluate(() => { const e = document.getElementById('su-url-E2ESET'); return e ? { tag: e.tagName, readOnly: e.readOnly, value: e.value } : null; });
    await L.tap(p, /URL 복사/);
    await p.waitForTimeout(500);
    out.checks.clipboard = await p.evaluate(() => navigator.clipboard.readText().catch(e => 'ERR ' + e.message));
    out.checks.overflowList = (await L.overflow(p)).ok;
    await L.tap(p, /기록했어요, 확인하기/);
    await L.waitFor(p, /^su-wait/, { timeout: 10000 });
    out.checks.wait = true;
    // 태그를 찍은 것처럼 태그 주소 열기
    await p.goto(BASE + '/t/E2ESET');
    await L.waitUrl(p, /#\/setup/, 15000);
    const ok = await L.waitFor(p, /^su-scan ok/, { timeout: 15000 }).catch(() => null);
    out.checks.scanUrl = p.url().replace(BASE, '');
    out.checks.scanOk = !!ok;
    await L.typeInto(p, 0, '2층 복도', { ime: true });
    await L.tap(p, /저장하고 다음 태그/);
    await p.waitForTimeout(1500);
    const tags = (await (await adm.get('/api/admin/tags')).json()).tags || [];
    const t = tags.find(x => x.code === 'E2ESET') || {};
    out.checks.saved = { location: t.location, verified: !!(t.verified_at || t.setup_verified_at || t.verified) };
    out.checks.progress = ((await L.find(p, /^su-prog/))[0] || {}).text || null;
    await L.tap(p, /^등록 끝내기/);
    await L.tap(p, /^확인$/, { role: 'button' });
    out.checks.ended = !!(await L.waitFor(p, /^su-none/, { timeout: 10000 }).catch(() => null));
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  }
  out.external = L.externalOf(reqs).map(x => x.url);
  await b.close();
  console.log(JSON.stringify(out));
})();
