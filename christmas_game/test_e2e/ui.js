// 접근성(semantics) 트리 없이 화면을 찾고 누르는 도우미 — 실제 휴대폰과 같은 경로(semantics 꺼짐)로 검사할 때 쓴다.
// 학생 웹이 `?debug=1` 일 때 window.cgHarness.ui() 로 그린 글자(CGText)·Semantics 라벨과 화면 좌표를 알려 준다
// (apps/student_web/lib/src/play/play_host.dart _debugUiNodes). 누르기는 실제 터치(page.touchscreen.tap)다.
'use strict';

async function nodes(page) {
  const s = await page.evaluate(() => (window.cgHarness && window.cgHarness.ui ? window.cgHarness.ui() : '[]')).catch(() => '[]');
  let list;
  try { list = JSON.parse(s || '[]'); } catch (e) { list = []; }
  const vp = page.viewportSize();
  // 화면 안에 보이는 것만
  return list.filter((n) => n.r[2] > 0 && n.r[3] > 0 && n.r[0] + n.r[2] > 0 && n.r[1] + n.r[3] > 0 && n.r[0] < vp.width && n.r[1] < vp.height)
    .map((n) => ({ label: n.l, button: !!n.b, x: n.r[0], y: n.r[1], w: n.r[2], h: n.r[3], right: n.r[0] + n.r[2], bottom: n.r[1] + n.r[3] }));
}

const match = (q) => (typeof q === 'string' ? (l) => l === q : (l) => q.test(l));

async function find(page, q, { button } = {}) {
  const m = match(q);
  return (await nodes(page)).filter((n) => m(n.label) && (!button || n.button));
}
async function exists(page, q, opts) { return (await find(page, q, opts)).length > 0; }
async function waitFor(page, q, { timeout = 15000, button } = {}) {
  const t0 = Date.now();
  for (;;) {
    const f = await find(page, q, { button });
    if (f.length) return f[0];
    if (Date.now() - t0 > timeout) throw new Error('화면에서 찾지 못함: ' + q);
    await page.waitForTimeout(120);
  }
}
async function tap(page, q, opts = {}) {
  const n = await waitFor(page, q, opts);
  await page.touchscreen.tap(n.x + n.w / 2, n.y + n.h / 2);
  return n;
}
/** 가로 넘침: 문서 폭 + 그려진 글자·라벨이 화면 폭 밖으로 나가지 않음 */
async function overflow(page) {
  const vp = page.viewportSize();
  const docW = await page.evaluate(() => document.documentElement.scrollWidth);
  const s = await page.evaluate(() => (window.cgHarness && window.cgHarness.ui ? window.cgHarness.ui() : '[]')).catch(() => '[]');
  const bad = JSON.parse(s || '[]').filter((n) => n.r[2] > 0 && n.r[3] > 0 && n.r[1] < vp.height && n.r[1] + n.r[3] > 0 && (n.r[0] < -1 || n.r[0] + n.r[2] > vp.width + 1))
    .map((n) => `${String(n.l).slice(0, 30)} @${Math.round(n.r[0])}..${Math.round(n.r[0] + n.r[2])}`);
  return { docW, w: vp.width, ok: docW <= vp.width && bad.length === 0, bad: bad.slice(0, 5) };
}
/** semantics 트리가 켜졌는지 (flt-semantics 노드 수) */
async function semanticsOn(page) {
  return page.evaluate(() => document.querySelectorAll('[id^="flt-semantic-node-"]').length > 0);
}

module.exports = { nodes, find, exists, waitFor, tap, overflow, semanticsOn };
