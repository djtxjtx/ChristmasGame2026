// 게임 자동 완주 (실제 Dart 서버 + 실제 학생 웹 Flutter 빌드 + 서버 결과 검증). legacy tests/ui/run_bot.js 를 옮김.
// 관리자(미리보기)로 /?debug=1#/play/<게임ID>?preview=1&difficulty=..&mode=.. 를 휴대폰 폭(터치 에뮬레이션)으로 열고
// [▶ 시작하기] → 게임별 봇:
//   - packages/games/<모듈>/e2e/bot.mjs 가 있으면 그 봇 (batch B: 하네스와 같은 h 인터페이스)
//   - 없으면 ctx.setDebugTargets 지점만 누르는 일반 봇 (batch A: tool/game_harness/e2e/play_batch_a.mjs 와 같은 규칙)
// 확인: 백그라운드(visibilitychange) 자동 일시정지·시계 정지·[계속하기], 게임 중 공지·홍보·🙋 없음, 결과 화면,
//       서버가 결과를 받아들임(ok, 미리보기도 서버가 검증), 결과 키 = manifest result_schema, 제출 1번, 가로 넘침 없음, 외부 요청 0.
// 사용: node games.mjs --base http://127.0.0.1:PORT --module catch_gifts [--runs all|first] [--shots 폴더]
// 결과: 마지막 줄 JSON {module, runs:[{label, ok, result, stars, seconds, checks}], failures, external}
import { createRequire } from 'node:module';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const require = createRequire(import.meta.url);
const here = path.dirname(fileURLToPath(import.meta.url));
const L = require(path.resolve(here, '../apps/student_web/test_e2e/lib.js'));
const U = require(path.resolve(here, 'ui.js'));   // semantics 없이 화면 찾기·누르기 (cgHarness.ui)
const { playwright } = L;

const args = process.argv.slice(2);
const arg = (k, d) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
const BASE = arg('--base'), MOD = arg('--module'), RUNS = arg('--runs', 'all'), SHOTS = arg('--shots', '');
// --semantics off(기본) = 실제 휴대폰과 같은 경로(접근성 트리 꺼짐, 글자 입력도 보통 경로) / on = 접근성 트리 켬
const SEM = arg('--semantics', 'off') === 'on';
const PW = 'teacher123';
const gameDir = path.resolve(here, `../packages/games/${MOD}`);
const manifest = JSON.parse(fs.readFileSync(path.join(gameDir, 'manifest.json'), 'utf8'));
const botFile = path.join(gameDir, 'e2e/bot.mjs');
const bot = fs.existsSync(botFile) ? await import(pathToFileURL(botFile).href) : null;

const DEFAULT_RUNS = [
  { width: 320, height: 568, label: 'w320-lv3', query: 'level=lv3&mode=normal', pauseTest: true },
  { width: 430, height: 932, label: 'w430-lv1-assist', query: 'level=lv1&mode=assist' },
  { width: 320, height: 568, label: 'w320-lv6-challenge', query: 'level=lv6&mode=challenge' },
];
const EXTRA_CHECKS = {
  catch_gifts: (r) => [[r.caught > 0, `받은 선물 > 0 (${r.caught})`]],
  memory_cards: (r, s) => [[r.matched === s.pairs, `모든 짝 찾음 (${r.matched}/${s.pairs})`]],
  snow_maze: (r) => [[r.escaped === 1, `탈출 성공 (escaped=${r.escaped})`]],
  elf_tap: (r) => [[r.caught > 0, `잡은 요정 > 0 (${r.caught})`]],
  spot_diff: (r, s) => [[r.found === s.diff_count, `다른 곳 모두 찾음 (${r.found}/${s.diff_count})`]],
};

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const out = { module: MOD, semantics: SEM ? 'on' : 'off', bot: bot ? 'e2e/bot.mjs' : 'debug-targets', runs: [], failures: [], external: [], errors: [] };
let failures = out.failures;
let checks = {};
function check(cond, msg) { console.error(`${cond ? '  ✔' : '  ✘'} ${msg}`); checks[msg.slice(0, 90)] = !!cond; if (!cond) failures.push(msg); return cond; }

async function waitFor(page, fn, ms = 20000, label = '', argv) {
  const t0 = Date.now();
  for (;;) {
    const v = await page.evaluate(fn, argv).catch(() => null);
    if (v) return v;
    if (Date.now() - t0 > ms) throw new Error('시간 초과: ' + label);
    await sleep(80);
  }
}
const H = (page, f) => page.evaluate(`window.cgHarness && window.cgHarness.${f}()`);

async function chromeAbsent(page) {
  // 게임 조작 중: 공지 띠·홍보·🙋 도와주세요가 없어야 한다
  return {
    notice: await U.exists(page, /^notice-banner/),
    promo: await U.exists(page, /^promo-slot/),
    help: await U.exists(page, /🙋 선생님 도와주세요/),
  };
}

async function pauseTest(page, label, width) {
  await page.evaluate(() => {
    Object.defineProperty(document, 'hidden', { configurable: true, get: () => true });
    Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'hidden' });
    document.dispatchEvent(new Event('visibilitychange'));
  });
  await sleep(300);
  check((await H(page, 'phase')) === 'paused', '백그라운드로 가면 자동 일시정지');
  const e1 = parseFloat(await H(page, 'elapsed'));
  const hud1 = JSON.parse(await H(page, 'hud'));
  await sleep(2500);
  await page.touchscreen.tap(width / 2, 90);
  const e2 = parseFloat(await H(page, 'elapsed'));
  const hud2 = JSON.parse(await H(page, 'hud'));
  check(Math.abs(e2 - e1) < 0.001, `일시정지 동안 게임 시계 정지 (${e1} → ${e2})`);
  check(hud1.score === hud2.score && hud1.time === hud2.time, '일시정지 동안 점수·남은 시간 그대로');
  await page.evaluate(() => { delete document.hidden; delete document.visibilityState; document.dispatchEvent(new Event('visibilitychange')); });
  await sleep(300);
  if (SHOTS) await page.screenshot({ path: path.join(SHOTS, `${MOD}-${label}-paused.png`) });
  const rb = await U.waitFor(page, '계속하기', { button: true, timeout: 8000 }).catch(() => null);
  check(rb && rb.h >= 48, '계속하기 버튼 48px 이상');
  await U.tap(page, '계속하기', { button: true });
  await waitFor(page, () => window.cgHarness.phase() === 'playing', 8000, 'resume');
  await sleep(500);
  const e3 = parseFloat(await H(page, 'elapsed'));
  check(e3 > e2 + 0.2, `계속하기 후 시계 다시 흐름 (${e2} → ${e3})`);
}

async function genericPlay(h) {
  let paused = false;
  const t0 = Date.now();
  for (;;) {
    const phase = await h.phase();
    if (phase !== 'playing' && phase !== 'paused') break;
    if (h.opts.pauseTest && !paused && (await h.elapsed()) > 3) { paused = true; await h.pauseNow(); continue; }
    const targets = await h.targets();
    for (const [x, y] of targets) {
      if (x < 0 || y < 0 || x > h.width || y > h.height) continue;
      await h.tap(x, y);
    }
    await sleep(120);
    if (Date.now() - t0 > 150000) throw new Error('게임이 끝나지 않음');
  }
}

async function run(browser, gameId, r) {
  const { width, height, label, query } = r;
  failures = [];
  checks = {};
  console.error(`\n▶ ${MOD} ${label} (${width}×${height}) ${query}`);
  const q = new URLSearchParams(query);
  const ctx = await L.newPhone(browser, width, { height, semantics: SEM });
  const page = await ctx.newPage();
  const reqs = [];
  L.audit(page, reqs);
  page.on('pageerror', (e) => { out.errors.push(`${label}: ${e.message}`); failures.push(`${label}: pageerror ${e.message}`); });
  page.on('console', (m) => { if (/Content Security Policy/i.test(m.text())) failures.push('CSP 위반: ' + m.text().slice(0, 200)); });
  let res = await (await page.request.post(BASE + '/api/admin/login', { data: { password: PW } })).json();
  if (!res.ok) throw new Error('admin login ' + JSON.stringify(res));
  const t0 = Date.now();
  await page.goto(`${BASE}/?debug=1#/play/${gameId}?preview=1&difficulty=${q.get('level') || 'lv3'}&mode=${q.get('mode') || 'normal'}`);
  await waitFor(page, () => window.cgHarness && window.cgHarness.phase() === 'intro', 40000, 'intro');
  await U.waitFor(page, '▶ 시작하기', { button: true, timeout: 15000 });
  await sleep(500);
  const sb = (await U.find(page, '▶ 시작하기', { button: true }))[0];
  check(sb && sb.y >= 0 && sb.bottom <= height + 0.5 && sb.h >= 48, `시작 버튼 스크롤 없이 화면 안·48px 이상 (y=${sb && Math.round(sb.y)}..${sb && Math.round(sb.bottom)}, 화면 ${height})`);
  check((await U.semanticsOn(page)) === SEM, `접근성(semantics) 트리 ${SEM ? '켜짐' : '꺼짐'}`);
  const ov0 = await U.overflow(page);
  check(ov0.ok, `소개 화면 가로 넘침 없음 ${JSON.stringify(ov0.bad)}`);
  if (SHOTS) await page.screenshot({ path: path.join(SHOTS, `${MOD}-${label}-intro.png`) });
  await U.tap(page, '▶ 시작하기', { button: true });
  await waitFor(page, () => window.cgHarness.phase() === 'playing', 40000, 'playing');
  const settings = JSON.parse(await H(page, 'settings'));
  const ch = await chromeAbsent(page);
  check(!ch.notice && !ch.promo && !ch.help, `게임 중 공지·홍보·도와주세요 없음 ${JSON.stringify(ch)}`);
  const ov1 = await U.overflow(page);
  check(ov1.ok, `게임 화면(HUD 포함) 가로 넘침 없음 ${JSON.stringify(ov1.bad)}`);
  const cdp = await ctx.newCDPSession(page);
  let paused = false;
  const h = {
    page, cdp, width, height, settings, check, sleep, label, shots: SHOTS || null, module: MOD, opts: r,
    get pausedOnce() { return paused; },
    set pausedOnce(v) { /* 봇이 기록용으로 써도 됨 — 실제 상태는 tick()/pauseNow() 가 관리 */ },
    H: (f) => H(page, f),
    waitFor: (fn, ms, lbl, a) => waitFor(page, fn, ms, lbl, a),
    phase: () => H(page, 'phase'),
    elapsed: async () => parseFloat(await H(page, 'elapsed')),
    targets: async () => JSON.parse(await H(page, 'targets')),
    playing: async () => ['playing', 'paused'].includes(await H(page, 'phase')),
    shot: async (name) => { if (SHOTS) await page.screenshot({ path: path.join(SHOTS, `${MOD}-${label}-${name}.png`) }); },
    async tick() {
      if (r.pauseAt == null || paused) return false;
      if ((await h.elapsed()) < r.pauseAt) return false;
      paused = true;
      await pauseTest(page, label, width);
      return true;
    },
    async pauseNow() { paused = true; await pauseTest(page, label, width); },
    touchStart: (x, y) => cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y, id: 1 }] }),
    touchMove: (x, y) => cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x, y, id: 1 }] }),
    touchEnd: () => cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] }),
    tap: (x, y) => page.touchscreen.tap(x, y),
  };
  const botOut = bot ? ((await bot.play(h)) || {}) : (await genericPlay(h), {});
  await waitFor(page, () => ['result', 'message'].includes(window.cgHarness.phase()), 90000, 'result');
  const phase = await H(page, 'phase');
  check(phase === 'result', `결과 화면 (${phase})`);
  await sleep(1200);
  if (SHOTS) await page.screenshot({ path: path.join(SHOTS, `${MOD}-${label}-result.png`) });
  const resp = JSON.parse(await H(page, 'result') || 'null') || {};
  const item = JSON.parse(await H(page, 'submitItem') || 'null') || {};
  check(resp.ok === true, `서버가 결과를 받아들임 (ok) ${resp.ok ? '' : JSON.stringify(resp).slice(0, 200)}`);
  const keys = Object.keys(item.result || {}).sort().join(',');
  check(keys === Object.keys(manifest.result_schema).sort().join(','), `결과 키 = result_schema 키 (${keys})`);
  check((await H(page, 'submitCalls')) === '1', '결과 제출 정확히 1번');
  check((await H(page, 'problems')) === '[]', '결과 키 문제 없음');
  check((await H(page, 'pending')) === '0', '보관함(미전송 결과) 비어 있음');
  if (r.pauseAt != null || r.pauseTest) check(paused, '일시정지 시험을 했음');
  const extra = !bot && EXTRA_CHECKS[MOD];
  if (extra) for (const [c, m] of extra(item.result || {}, settings)) check(c, m);
  if (bot && bot.expect) {
    try { bot.expect(h, item.result || {}, botOut); } catch (e) { check(false, 'bot.expect: ' + e.message); }
  }
  const title = await U.exists(page, /미션 성공!|아쉬워요/);
  check(title, '결과 제목 표시');
  const ov2 = await U.overflow(page);
  check(ov2.ok, `결과 화면 가로 넘침 없음 ${JSON.stringify(ov2.bad)}`);
  const ext = L.externalOf(reqs).map((x) => x.url);
  out.external.push(...ext);
  check(ext.length === 0, `외부 요청 0 (${ext.length})`);
  const parts = [...new Set(reqs.map((x) => new URL(x.url).pathname).filter((p) => /part\.[0-9a-f]+\.js$/.test(p)))];
  out.runs.push({ label, width, query, ok: failures.length === 0, seconds: Math.round((Date.now() - t0) / 1000),
    result: item.result, stars: resp.result && resp.result.stars, parts, failures: failures.slice(), checks });
  out.failures_all = (out.failures_all || []).concat(failures.map((f) => `${label}: ${f}`));
  await ctx.close();
}

const browser = await playwright.chromium.launch();
try {
  const api = await playwright.request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
  await api.post('/api/admin/setup', { data: { password: PW } });
  await api.post('/api/admin/login', { data: { password: PW } });
  const games = (await (await api.get('/api/admin/games')).json()).games || [];
  const g = games.find((x) => x.module === MOD && !x.archived);
  if (!g) throw new Error('no game for module ' + MOD);
  let runs = bot ? bot.runs : DEFAULT_RUNS;
  if (RUNS === 'first') runs = runs.slice(0, 1);
  for (const r of runs) {
    try { await run(browser, g.id, r); } catch (e) {
      out.failures_all = (out.failures_all || []).concat([`${r.label}: ${e.message}`]);
      out.runs.push({ label: r.label, ok: false, fatal: String(e.message || e), failures: failures.slice(), checks });
    }
  }
} catch (e) {
  out.fatal = String(e && e.stack || e);
} finally {
  await browser.close();
}
out.failures = out.failures_all || [];
delete out.failures_all;
console.log(JSON.stringify(out));
process.exit(out.fatal || out.failures.length ? 1 : 0);
