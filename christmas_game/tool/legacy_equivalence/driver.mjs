// legacy game.js 를 실제 Chromium 에서 '손으로 돌리는 시계'로 실행해 결과를 기록한다 (Flutter 판과의 동등성 확인용).
//
//  * legacy_python/games/<모듈>/game.js 를 그대로 불러온다 (고치지 않음). Math.random 은 시드 고정 mulberry32 로 바꾼다.
//  * ctx 는 legacy framework.js 와 같은 모양. 시계는 프레임마다 dt 만큼만 흐른다 (elapsed = dt 의 합).
//  * 게임별 '정책(policy)' 함수가 매 프레임 legacy 디버그 창구(window.__xxxDebug)·DOM 을 보고 입력을 넣으며,
//    넣은 입력을 actions 로 기록한다 → Dart 테스트가 같은 프레임에 같은 입력을 넣어 결과를 비교한다.
import { createRequire } from 'node:module';
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
let playwright;
for (const p of [process.env.PLAYWRIGHT_PATH, 'playwright', '/opt/node-tools/node_modules/playwright']) {
  if (!p) continue;
  try { playwright = require(p); break; } catch (e) { /* 다음 */ }
}
if (!playwright) { console.error('playwright 를 찾을 수 없습니다 (NODE_PATH 지정)'); process.exit(2); }

const here = path.dirname(fileURLToPath(import.meta.url));
export const legacyRoot = path.resolve(here, '../../../legacy_python');

/** legacy 서버 코드로 계산한 실제 설정값 {"lv1/normal": {...}} */
export function legacySettings(module) {
  return JSON.parse(execFileSync('python3', [path.join(here, 'settings.py'), module], { encoding: 'utf8' }));
}

const DRIVER_HTML = `<!doctype html><html lang="ko"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>html,body{margin:0;height:100%;background:#111}#stage{position:relative;width:360px;height:600px;overflow:hidden}
.game-root{position:absolute;inset:0;overflow:hidden}</style></head><body><div id="stage"></div>
<script>
window.XmasGame = { define: function (f) { window.__factory = f; } };
window.mulberry32 = function (a) { return function () { a |= 0; a = a + 0x6D2B79F5 | 0; var t = Math.imul(a ^ a >>> 15, 1 | a);
  t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; }; };
</script></body></html>`;

const types = { '.js': 'text/javascript', '.json': 'application/json', '.css': 'text/css', '.html': 'text/html', '.png': 'image/png' };

async function startServer() {
  const server = http.createServer((req, res) => {
    const p = decodeURIComponent(new URL(req.url, 'http://x').pathname);
    if (p === '/__driver.html') { res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' }); res.end(DRIVER_HTML); return; }
    const f = path.join(legacyRoot, p);
    if (!f.startsWith(legacyRoot) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { res.writeHead(404); res.end(); return; }
    res.writeHead(200, { 'Content-Type': (types[path.extname(f)] || 'application/octet-stream') + '; charset=utf-8' });
    fs.createReadStream(f).pipe(res);
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  return server;
}

/**
 * 시나리오들을 legacy 로 실행.
 * @param {string} module
 * @param {Array<object>} scenarios  {id, level, mode, seed, lowFx, settings, dt, maxFrames, ...정책 인자}
 * @param {string} policySrc  in-page 함수 소스: (api) => void  (매 프레임, 시계를 움직이기 전에 불림)
 */
export async function runLegacy(module, scenarios, policySrc, { width = 360, height = 600 } = {}) {
  const server = await startServer();
  const base = `http://127.0.0.1:${server.address().port}`;
  const browser = await playwright.chromium.launch();
  const out = {};
  try {
    for (const sc of scenarios) {
      const page = await browser.newPage({ viewport: { width, height: height + 40 } });
      const errors = [];
      page.on('pageerror', (e) => errors.push(e.message));
      await page.goto(`${base}/__driver.html?debug=1`);
      await page.addStyleTag({ url: `/games/${module}/game.css` });
      await page.addScriptTag({ url: `/games/${module}/game.js` });
      const r = await page.evaluate(async ({ module, sc, policySrc, width, height }) => {
        const stage = document.getElementById('stage');
        stage.style.width = width + 'px'; stage.style.height = height + 'px';
        const root = document.createElement('div');
        const lvNum = parseInt(String(sc.level).replace('lv', ''), 10);
        const big = lvNum === 1 || sc.mode === 'assist';
        root.className = 'game-root diff-' + sc.level + ' mode-' + sc.mode + (big ? ' big-touch' : '');
        stage.appendChild(root);
        Math.random = window.mulberry32(sc.seed);
        if (sc.noBank) window.fetch = () => Promise.reject(new Error('noBank'));   // 자료 파일 불러오기 실패 시나리오
        let T = 0, loops = [], done = false, result = null, doneFrame = -1, paused = false;
        const hud = {}, actions = [];
        const ctx = {
          root, settings: JSON.parse(JSON.stringify(sc.settings)), difficulty: sc.level, level: sc.level, levelNum: lvNum, mode: sc.mode,
          bigTouch: big, gameId: 'eq', preview: true, lowFx: !!sc.lowFx,
          get width() { return root.clientWidth; }, get height() { return root.clientHeight; },
          asset: (p) => '/games/' + module + '/' + p.replace(/^\/+/, ''),
          elapsed: () => T,
          loop: (fn) => { loops.push(fn); return () => { const i = loops.indexOf(fn); if (i >= 0) loops.splice(i, 1); }; },
          onResize: () => {},
          hud: (o) => { Object.assign(hud, o); },
          vibrate: () => {},
          onSwipe: () => () => {},
          complete: () => { if (done) return; done = true; loops = []; mod.end && mod.end(); result = mod.submit(); },
          isPaused: () => paused,
        };
        const mod = window.__factory(ctx);
        await Promise.resolve(mod.load && mod.load());
        mod.start && mod.start();
        const policy = eval('(' + policySrc + ')');
        const api = { mod, ctx, root, sc, hud, frame: 0, get T() { return T; }, flush: false,
          record: (a) => { actions.push(Object.assign({ f: api.frame }, a)); },
          pause: () => { paused = true; mod.pause && mod.pause(); }, resume: () => { paused = false; mod.resume && mod.resume(); },
          state: {} };
        for (let f = 0; f < sc.maxFrames && !done; f++) {
          api.frame = f;
          policy(api);
          if (api.flush) { api.flush = false; await new Promise((r) => setTimeout(r, 0)); }
          if (done) { doneFrame = f; break; }
          T += sc.dt;
          loops.slice().forEach((fn) => fn(sc.dt));
          if (done) doneFrame = f;
        }
        // 끝나지 않았으면(legacy 가 멈춘 경우) 그때의 submit() 값을 따로 기록
        const stuckResult = done ? null : (mod.submit ? mod.submit() : null);
        return { result, stuckResult, doneFrame, elapsed: T, actions, hud: JSON.parse(JSON.stringify(hud)), extra: api.state.extra || null };
      }, { module, sc, policySrc, width, height });
      if (errors.length) r.errors = errors;
      out[sc.id] = r;
      await page.close();
    }
  } finally {
    await browser.close();
    server.close();
  }
  return out;
}

/** 정책용 시드 난수 (Node·페이지 공통 소스) */
export const mulberrySrc = `function (a) { return function () { a |= 0; a = a + 0x6D2B79F5 | 0; var t = Math.imul(a ^ a >>> 15, 1 | a);
  t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; }; }`;
