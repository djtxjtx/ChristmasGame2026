// [batch A: catch_gifts·memory_cards·snow_maze·elf_tap·spot_diff] play_template.mjs 를 일반화한 봇 플레이.
// 하네스로 게임을 휴대폰 폭(320px·430px, 터치 에뮬레이션)에서 debug 지점(ctx.setDebugTargets)만 눌러 끝까지 플레이하고
// 결과 JSON 이 manifest 검증 규칙(legacy games_registry.validate_result 와 같은 규칙)을 통과하는지 확인한다.
// 중간에 '백그라운드로 감'(visibilitychange)을 흉내 내 일시정지 동안 게임 시계가 멈추는지도 확인한다.
//
// 사용: (tool/game_harness 에서) flutter build web --release --no-web-resources-cdn
//       NODE_PATH=$(npm root -g) node e2e/play_batch_a.mjs --module catch_gifts [--web <빌드 폴더>] [--shots <폴더>]
// 게임이 불러온 지연 로딩 조각(main.dart.js_N.part.js)과 gzip 크기도 출력한다.
import { createRequire } from 'node:module';
import http from 'node:http';
import fs from 'node:fs';
import zlib from 'node:zlib';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
let playwright;
for (const p of [process.env.PLAYWRIGHT_PATH, 'playwright', '/opt/node-tools/node_modules/playwright']) {
  if (!p) continue;
  try { playwright = require(p); break; } catch (e) { /* 다음 후보 */ }
}
if (!playwright) { console.error('playwright 를 찾을 수 없습니다 (NODE_PATH 또는 PLAYWRIGHT_PATH 지정)'); process.exit(2); }
const { chromium } = playwright;

const here = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const arg = (k, d) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
const webRoot = path.resolve(arg('--web', path.resolve(here, '../build/web')));
const module_ = arg('--module', 'catch_gifts');
const shots = arg('--shots', null);
const manifest = JSON.parse(fs.readFileSync(path.resolve(here, `../../../packages/games/${module_}/manifest.json`), 'utf8'));

// ---------- 서버 규칙 (legacy app/games_registry.py 를 그대로 옮김, 독립 확인용) ----------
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

// ---------- 정적 서버 ----------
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
function check(cond, msg) { console.log(`${cond ? '  ✔' : '  ✘'} ${msg}`); if (!cond) failures.push(msg); }

async function waitFor(page, fn, ms = 20000, label = '') {
  const t0 = Date.now();
  for (;;) {
    const v = await page.evaluate(fn).catch(() => null);
    if (v) return v;
    if (Date.now() - t0 > ms) throw new Error('시간 초과: ' + label);
    await sleep(100);
  }
}
const H = (page, f) => page.evaluate(`window.cgHarness && window.cgHarness.${f}()`);

async function run({ width, height, query, label, testPause, offline }) {
  console.log(`\n▶ ${label} (${width}×${height}) ${query}`);
  const browser = await chromium.launch();
  const ctx = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, locale: 'ko-KR' });
  const page = await ctx.newPage();
  const logs = [];
  page.on('console', (m) => { const t = m.text(); if (t.startsWith('CG ')) logs.push(t); if (m.type() === 'error') console.log('   [console.error]', t.slice(0, 300)); });
  const parts = new Set();
  page.on('request', (q) => { const m = /main\.dart\.js_\d+\.part\.js/.exec(q.url()); if (m) parts.add(m[0]); });
  page.on('pageerror', (e) => { console.log('   [pageerror]', e.message); failures.push(`${label}: pageerror ${e.message}`); });
  await page.goto(base + '?' + query);
  await waitFor(page, () => window.cgHarness && window.cgHarness.phase() === 'intro', 30000, 'intro');
  check(true, '소개 화면 표시');
  const start = page.getByRole('button', { name: '▶ 시작하기' });
  await start.waitFor({ timeout: 15000 });
  // 하네스 아래쪽 로그 패널 때문에 320×568 에서는 시작 버튼이 접힌 아래에 있다 → 스크롤 후 잰다.
  await sleep(800);
  const box0 = await start.boundingBox();
  if (box0 && (box0.height < 48 || box0.y + box0.height > height - 80)) {
    console.log(`   (참고) 시작 버튼이 첫 화면 아래로 걸침: 보이는 높이 ${box0.height.toFixed(0)}px → 소개 화면을 위로 밀어서 확인`);
    await page.mouse.move(width / 2, height / 2);
    await page.mouse.wheel(0, 600);
    await sleep(500);
  }
  const box = await start.boundingBox();
  check(box && box.height >= 48 && box.x >= 0 && box.x + box.width <= width + 0.5, `시작 버튼 48px 이상·화면 안 (h=${box && box.height.toFixed(0)})`);
  // 가로 넘침 확인
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth + 1);
  check(!overflow, '가로 스크롤 없음');
  if (shots) await page.screenshot({ path: path.join(shots, `${label}-intro.png`) });
  await start.tap();
  await waitFor(page, () => window.cgHarness.phase() === 'countdown' || window.cgHarness.phase() === 'playing', 15000, 'countdown');
  check(true, '카운트다운 시작');
  const settings = JSON.parse(await H(page, 'settings'));
  await waitFor(page, () => window.cgHarness.phase() === 'playing', 10000, 'playing');
  check(true, '게임 시작');
  let taps = 0, paused = false;
  const t0 = Date.now();
  while (true) {
    const phase = await H(page, 'phase');
    if (phase !== 'playing' && phase !== 'paused') break;
    const el = parseFloat(await H(page, 'elapsed'));
    if (testPause && !paused && el > 3) {
      paused = true;
      if (shots) await page.screenshot({ path: path.join(shots, `${label}-playing.png`) });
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
      // 일시정지 중 화면을 눌러도 점수가 오르지 않아야 함
      await page.touchscreen.tap(width / 2, height / 2);
      const e2 = parseFloat(await H(page, 'elapsed'));
      const hud2 = JSON.parse(await H(page, 'hud'));
      check(Math.abs(e2 - e1) < 0.001, `일시정지 동안 게임 시계 정지 (${e1} → ${e2})`);
      check(hud1.score === hud2.score && hud1.time === hud2.time, '일시정지 동안 점수·남은 시간 그대로');
      await page.evaluate(() => {
        delete document.hidden; delete document.visibilityState;
        document.dispatchEvent(new Event('visibilitychange'));
      });
      await sleep(300);
      if (shots) await page.screenshot({ path: path.join(shots, `${label}-paused.png`) });
      const resume = page.getByRole('button', { name: '계속하기' });
      const rb = await resume.boundingBox();
      check(rb && rb.height >= 48, '계속하기 버튼 48px 이상');
      await resume.tap();
      await waitFor(page, () => window.cgHarness.phase() === 'playing', 5000, 'resume');
      await sleep(500);
      const e3 = parseFloat(await H(page, 'elapsed'));
      check(e3 > e2 + 0.2, `계속하기 후 시계 다시 흐름 (${e2} → ${e3})`);
      continue;
    }
    const targets = JSON.parse(await H(page, 'targets'));
    for (const [x, y] of targets) {
      if (x < 0 || y < 0 || x > width || y > height) continue;
      await page.touchscreen.tap(x, y);
      taps++;
    }
    await sleep(120);
    if (Date.now() - t0 > 90000) throw new Error('게임이 끝나지 않음');
  }
  await waitFor(page, () => window.cgHarness.phase() === 'result' || window.cgHarness.phase() === 'message', offline ? 20000 : 10000, 'result');
  const phase = await H(page, 'phase');
  check(phase === 'result', `결과 화면 (${phase})`);
  if (shots) await page.screenshot({ path: path.join(shots, `${label}-result.png`) });
  const r = JSON.parse(await H(page, 'result'));
  const item = JSON.parse(await H(page, 'submitItem'));
  console.log('   결과 JSON:', JSON.stringify(item.result), 'active_sec', r.active_sec, 'client_elapsed', item.client_elapsed);
  const keys = Object.keys(item.result).sort().join(',');
  check(keys === Object.keys(manifest.result_schema).sort().join(','), `결과 키 = result_schema 키 (${keys})`);
  const [ok, reason] = validateResult(manifest, settings, item.result, r.active_sec);
  check(ok, `manifest 검증 규칙 통과 (독립 JS 검증) ${reason}`);
  check(r.valid === true, `하네스 가짜 서버 검증 통과 ${r.reason || ''}`);
  check(item.result.score > 0, `점수 > 0 (${item.result.score}, 누른 횟수 ${taps})`);
  const extra = gameChecks[module_];
  if (extra) for (const [c, m] of extra(item.result, settings)) check(c, m);
  if (testPause) check(r.active_sec >= item.client_elapsed - 0.2 && r.active_sec < item.client_elapsed + 8,
    `서버 측 활동 시간(일시정지 2.5초 제외) ≈ 게임 시간 + 준비 3초 + 끝 연출·일시정지 전환 여유 (${r.active_sec} vs ${item.client_elapsed})`);
  check((await H(page, 'submitCalls')) === '1', '결과 제출 정확히 1번 (중복 제출 없음)');
  check((await H(page, 'problems')) === '[]', '결과 키 문제 없음');
  if (offline) check(logs.some((l) => l.includes('연결 실패 흉내')), '연결 실패 후 자동 재전송으로 저장');
  const title = await page.getByText(/미션 성공!|아쉬워요/).count();
  check(title > 0, '결과 제목 표시');
  const overflow2 = await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth + 1);
  check(!overflow2, '결과 화면 가로 스크롤 없음');
  const partList = [...parts].sort();
  const gz = partList.map((p) => { const f = path.join(webRoot, p); return fs.existsSync(f) ? zlib.gzipSync(fs.readFileSync(f), { level: 9 }).length : 0; });
  console.log(`   불러온 지연 조각: ${partList.map((p, i) => `${p}(gzip ${gz[i]}B)`).join(', ')}  합계 gzip ${gz.reduce((a, b) => a + b, 0)}B`);
  chunkReport[label] = { parts: partList, gzip: gz.reduce((a, b) => a + b, 0) };
  await browser.close();
}

// 게임별 추가 확인 (봇은 debug 지점만 누르므로 실수가 없어야 한다)
const chunkReport = {};
const gameChecks = {
  catch_gifts: (r) => [[r.caught > 0, `받은 선물 > 0 (${r.caught})`]],
  memory_cards: (r, s) => [[r.matched === s.pairs, `모든 짝 찾음 (${r.matched}/${s.pairs})`], [r.misses === 0, `틀린 뒤집기 0 (${r.misses})`]],
  snow_maze: (r) => [[r.escaped === 1, `탈출 성공 (escaped=${r.escaped})`]],
  elf_tap: (r) => [[r.caught > 0, `잡은 요정 > 0 (${r.caught})`], [r.avg_reaction_ms > 0, `평균 반응 시간 (${r.avg_reaction_ms}ms)`]],
  spot_diff: (r, s) => [[r.found === s.diff_count, `다른 곳 모두 찾음 (${r.found}/${s.diff_count})`], [r.wrong === 0, `틀린 터치 0 (${r.wrong})`]],
};

try {
  if (shots) fs.mkdirSync(shots, { recursive: true });
  await run({ width: 320, height: 568, label: 'w320', query: `module=${module_}&level=lv3&mode=normal&seed=7&offline=1`, testPause: true, offline: true });
  await run({ width: 430, height: 932, label: 'w430', query: `module=${module_}&level=lv1&mode=assist&seed=11`, testPause: false });
  await run({ width: 320, height: 568, label: 'w320-lv6', query: `module=${module_}&level=lv6&mode=challenge&seed=3`, testPause: false });
} catch (e) {
  console.error('실패:', e.message);
  failures.push(e.message);
} finally {
  server.close();
}
console.log('CHUNKS ' + JSON.stringify({ module: module_, ...chunkReport }));
console.log(failures.length ? `\n✘ 실패 ${failures.length}건:\n - ${failures.join('\n - ')}` : '\n✔ 모두 통과');
process.exit(failures.length ? 1 : 0);
