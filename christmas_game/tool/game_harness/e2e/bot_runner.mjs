// 게임별 봇(packages/games/<모듈>/e2e/bot.mjs)으로 하네스에서 게임을 끝까지 플레이하고 결과를 확인한다.
// 휴대폰 폭(320px·430px, 터치 에뮬레이션), 중간에 '백그라운드로 감'(visibilitychange) → 일시정지 동안 시계 정지 확인,
// 결과 JSON 이 manifest 검증 규칙(legacy games_registry.validate_result 와 같은 규칙)을 통과하는지 확인.
//
// 사용: (tool/game_harness 에서) flutter build web --release --no-web-resources-cdn [-o <폴더>]
//       NODE_PATH=$(npm root -g) node e2e/bot_runner.mjs --module bell_memory [--web <빌드 폴더>] [--shots <폴더>] [--only <label>]
import { createRequire } from 'node:module';
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const require = createRequire(import.meta.url);
let playwright;
for (const p of [process.env.PLAYWRIGHT_PATH, 'playwright', '/opt/node-tools/node_modules/playwright']) {
  if (!p) continue;
  try { playwright = require(p); break; } catch (e) { /* 다음 */ }
}
if (!playwright) { console.error('playwright 를 찾을 수 없습니다'); process.exit(2); }

const here = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const arg = (k, d) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
const module_ = arg('--module');
const webRoot = path.resolve(arg('--web', path.resolve(here, '../build/web')));
const shots = arg('--shots', null);
const only = arg('--only', null);
const gameDir = path.resolve(here, `../../../packages/games/${module_}`);
const manifest = JSON.parse(fs.readFileSync(path.join(gameDir, 'manifest.json'), 'utf8'));
const bot = await import(pathToFileURL(path.join(gameDir, 'e2e/bot.mjs')).href);

function resolveRule(spec, settings, dflt) {
  if (spec === undefined || spec === null) return dflt;
  if (typeof spec === 'number') return spec;
  if (typeof spec === 'object' && 'setting' in spec) {
    const base = settings[spec.setting];
    if (base === undefined || base === null) return dflt;
    return base * (spec.times ?? 1) + (spec.plus ?? 0);
  }
  return dflt;
}
function validateResult(m, settings, result, activeSec) {
  if (!result || typeof result !== 'object') return [false, '결과 형식이 올바르지 않습니다'];
  const clean = {};
  for (const [key, spec] of Object.entries(m.result_schema)) {
    if (!(key in result)) { if (key === 'score') return [false, '점수가 없습니다']; continue; }
    const raw = result[key];
    if (typeof raw !== 'number' || !Number.isFinite(raw)) return [false, `${key} 값 형식 오류`];
    if ('min' in spec && raw < spec.min) return [false, `${key} 값이 허용 범위보다 작습니다`];
    if ('max' in spec && raw > spec.max) return [false, `${key} 값이 허용 범위를 넘었습니다`];
    clean[key] = (spec.type ?? 'int') === 'int' ? Math.round(raw) : raw;
  }
  const v = m.validation, score = clean.score;
  const minD = resolveRule(v.min_duration_sec, settings, 0), maxD = resolveRule(v.max_duration_sec, settings, null);
  const maxS = resolveRule(v.max_score, settings, null), rate = resolveRule(v.max_score_per_sec, settings, null);
  if (activeSec + 0.5 < (minD || 0)) return [false, '너무 빨리 끝났습니다(시간 검증 실패)'];
  if (maxD !== null && activeSec > maxD) return [false, '제한 시간을 넘었습니다(시간 검증 실패)'];
  if (maxS !== null && score > maxS) return [false, '최대 점수를 넘었습니다(점수 검증 실패)'];
  if (rate !== null && score > rate * Math.max(activeSec, 1) + 1) return [false, '점수 증가 속도가 비정상입니다(점수 검증 실패)'];
  return [true, '', clean];
}

const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.json': 'application/json',
  '.wasm': 'application/wasm', '.png': 'image/png', '.otf': 'font/otf', '.ttf': 'font/ttf', '.css': 'text/css' };
const server = http.createServer((req, res) => {
  let p = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  if (p.endsWith('/')) p += 'index.html';
  const f = path.join(webRoot, p);
  if (!f.startsWith(webRoot) || !fs.existsSync(f)) { res.writeHead(404); res.end(); return; }
  res.writeHead(200, { 'Content-Type': types[path.extname(f)] || 'application/octet-stream' });
  fs.createReadStream(f).pipe(res);
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const base = `http://127.0.0.1:${server.address().port}/`;

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const failures = [];
function check(cond, msg) { console.log(`${cond ? '  ✔' : '  ✘'} ${msg}`); if (!cond) failures.push(msg); return cond; }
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

async function pauseTest(page, label, width, height) {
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
  await page.touchscreen.tap(width / 2, 90); // 일시정지 화면의 버튼이 아닌 곳
  const e2 = parseFloat(await H(page, 'elapsed'));
  const hud2 = JSON.parse(await H(page, 'hud'));
  check(Math.abs(e2 - e1) < 0.001, `일시정지 동안 게임 시계 정지 (${e1} → ${e2})`);
  check(hud1.score === hud2.score && hud1.time === hud2.time, '일시정지 동안 점수·남은 시간 그대로');
  await page.evaluate(() => { delete document.hidden; delete document.visibilityState; document.dispatchEvent(new Event('visibilitychange')); });
  await sleep(300);
  if (shots) await page.screenshot({ path: path.join(shots, `${module_}-${label}-paused.png`) });
  const resume = page.getByRole('button', { name: '계속하기' });
  const rb = await resume.boundingBox();
  check(rb && rb.height >= 48, '계속하기 버튼 48px 이상');
  await resume.tap();
  await waitFor(page, () => window.cgHarness.phase() === 'playing', 5000, 'resume');
  await sleep(500);
  const e3 = parseFloat(await H(page, 'elapsed'));
  check(e3 > e2 + 0.2, `계속하기 후 시계 다시 흐름 (${e2} → ${e3})`);
}

async function run(r) {
  const { width, height, query, label } = r;
  console.log(`\n▶ ${module_} ${label} (${width}×${height}) ${query}`);
  const browser = await playwright.chromium.launch();
  const bctx = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, locale: 'ko-KR' });
  const page = await bctx.newPage();
  page.on('console', (m) => { if (m.type() === 'error') console.log('   [console.error]', m.text().slice(0, 300)); });
  page.on('pageerror', (e) => { console.log('   [pageerror]', e.message); failures.push(`${label}: pageerror ${e.message}`); });
  await page.goto(base + '?' + query + '&module=' + module_ + '&debug=1');
  await waitFor(page, () => window.cgHarness && window.cgHarness.phase() === 'intro', 30000, 'intro');
  const start = page.getByRole('button', { name: '▶ 시작하기' });
  await start.waitFor({ timeout: 15000 });
  await start.tap();
  await waitFor(page, () => window.cgHarness.phase() === 'playing', 40000, 'playing');
  const settings = JSON.parse(await H(page, 'settings'));
  const cdp = await bctx.newCDPSession(page);
  let paused = false;
  const h = {
    page, cdp, width, height, settings, check, sleep, label, shots, module: module_, opts: r,
    H: (f) => H(page, f),
    waitFor: (fn, ms, lbl, a) => waitFor(page, fn, ms, lbl, a),
    phase: () => H(page, 'phase'),
    elapsed: async () => parseFloat(await H(page, 'elapsed')),
    targets: async () => JSON.parse(await H(page, 'targets')),
    playing: async () => (await H(page, 'phase')) === 'playing' || (await H(page, 'phase')) === 'paused',
    shot: async (name) => { if (shots) await page.screenshot({ path: path.join(shots, `${module_}-${label}-${name}.png`) }); },
    /** 봇이 루프마다 부른다: 정해진 시각이 되면 한 번 백그라운드 일시정지 시험 */
    async tick() {
      if (r.pauseAt == null || paused) return false;
      if ((await h.elapsed()) < r.pauseAt) return false;
      paused = true;
      await h.shot('playing');
      await pauseTest(page, label, width, height);
      return true;
    },
    /** 지금 바로 백그라운드 일시정지 시험 */
    async pauseNow() { paused = true; await h.shot('playing'); await pauseTest(page, label, width, height); },
    touchStart: (x, y) => cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y, id: 1 }] }),
    touchMove: (x, y) => cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x, y, id: 1 }] }),
    touchEnd: () => cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] }),
    tap: (x, y) => page.touchscreen.tap(x, y),
  };
  const t0 = Date.now();
  const out = (await bot.play(h)) || {};
  await waitFor(page, () => ['result', 'message'].includes(window.cgHarness.phase()), 60000, 'result');
  const phase = await H(page, 'phase');
  check(phase === 'result', `결과 화면 (${phase})`);
  await h.shot('result');
  const res = JSON.parse(await H(page, 'result'));
  const item = JSON.parse(await H(page, 'submitItem'));
  console.log('   결과 JSON:', JSON.stringify(item.result), 'active_sec', res.active_sec, 'client_elapsed', item.client_elapsed, `(${Math.round((Date.now() - t0) / 1000)}초)`);
  const keys = Object.keys(item.result).sort().join(',');
  check(keys === Object.keys(manifest.result_schema).sort().join(','), `결과 키 = result_schema 키 (${keys})`);
  const [ok, reason] = validateResult(manifest, settings, item.result, res.active_sec);
  check(ok, `manifest 검증 규칙 통과 (독립 JS 검증) ${reason}`);
  check(res.valid === true, `하네스 가짜 서버 검증 통과 ${res.reason || ''}`);
  check((await H(page, 'submitCalls')) === '1', '결과 제출 정확히 1번');
  check((await H(page, 'problems')) === '[]', '결과 키 문제 없음');
  if (r.pauseAt != null || r.pauseTest) check(paused, '일시정지 시험을 했음');
  if (bot.expect) bot.expect(h, item.result, out);
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth + 1);
  check(!overflow, '가로 스크롤 없음');
  await browser.close();
  return { label, result: item.result, active_sec: res.active_sec };
}

const summary = [];
try {
  if (shots) fs.mkdirSync(shots, { recursive: true });
  for (const r of bot.runs) {
    if (only && r.label !== only) continue;
    try { summary.push(await run(r)); } catch (e) { console.error('실패:', e.message); failures.push(`${r.label}: ${e.message}`); }
  }
} finally {
  server.close();
}
console.log('\nSUMMARY ' + JSON.stringify(summary));
console.log(failures.length ? `\n✘ 실패 ${failures.length}건:\n - ${failures.join('\n - ')}` : '\n✔ 모두 통과');
process.exit(failures.length ? 1 : 0);
