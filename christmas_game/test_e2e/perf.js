// 성능 측정 (Dart 서버가 실제로 보낸 바이트 기준, CDP Network.encodedDataLength = 압축 후 전송 크기).
//  1) 첫 접속(빈 캐시) /#/join: 전송 바이트 합계·파일 수·압축 해제 크기, 종류별
//  2) 다시 접속(캐시 있음): 서버에서 다시 받은 바이트 (해시 이름 파일은 immutable → 0 이어야)
//  3) 게임별 추가 조각: 지도 화면까지 연 뒤 게임 화면(소개)을 열 때 새로 받은 파일·바이트
//  4) 프레임: CPU 4배 느리게(Emulation.setCPUThrottlingRate 4) 게임 플레이 중 requestAnimationFrame 간격 평균·95%
// 사용: node perf.js <BASE> <라벨> <game_id,...> [--frames g_catch_gifts,...]
// 결과: 마지막 줄 JSON
'use strict';
const path = require('path');
const L = require(path.resolve(__dirname, '../apps/student_web/test_e2e/lib.js'));
const BASE = process.argv[2], LABEL = process.argv[3] || '';
const GAMES = (process.argv[4] || '').split(',').filter(Boolean);
const fi = process.argv.indexOf('--frames');
const FRAME_GAMES = fi > 0 ? process.argv[fi + 1].split(',') : GAMES.slice(0, 1);
const sleep = ms => new Promise(r => setTimeout(r, ms));

function kind(u) {
  const p = new URL(u).pathname;
  if (p.startsWith('/api/')) return 'api';
  if (/\.wasm$/.test(p)) return 'wasm';
  if (/\.(m?js)$/.test(p)) return 'js';
  if (/\.(ttf|otf|woff2?)$/.test(p)) return 'font';
  if (/\.(png|jpe?g|webp|gif)$/.test(p)) return 'image';
  if (/\.html$|^\/$/.test(p)) return 'html';
  return 'other';
}

async function recorder(page) {
  const cdp = await page.context().newCDPSession(page);
  await cdp.send('Network.enable');
  const reqs = new Map();
  const done = [];
  cdp.on('Network.requestWillBeSent', e => reqs.set(e.requestId, { url: e.request.url }));
  cdp.on('Network.responseReceived', e => {
    const r = reqs.get(e.requestId); if (!r) return;
    r.status = e.response.status; r.enc = (e.response.headers['content-encoding'] || e.response.headers['Content-Encoding'] || '');
    r.fromCache = e.response.fromDiskCache || e.response.fromMemoryCache || false;
  });
  cdp.on('Network.loadingFinished', e => {
    const r = reqs.get(e.requestId); if (!r) return;
    r.bytes = e.encodedDataLength; done.push(r);
  });
  cdp.on('Network.dataReceived', e => { const r = reqs.get(e.requestId); if (r) r.decoded = (r.decoded || 0) + e.dataLength; });
  return { cdp, done, mark: () => done.length };
}

function summarize(list) {
  const by = {};
  let total = 0, decoded = 0;
  for (const r of list) {
    if (!/^https?:/.test(r.url)) continue;
    const k = kind(r.url);
    by[k] = by[k] || { n: 0, bytes: 0 };
    by[k].n++; by[k].bytes += r.bytes || 0;
    total += r.bytes || 0; decoded += r.decoded || 0;
  }
  return { files: list.filter(r => /^https?:/.test(r.url)).length, bytes: total, decoded, by };
}

(async () => {
  const out = { label: LABEL, base: BASE };
  const browser = await L.playwright.chromium.launch();
  try {
    // 1)·2) 첫 접속 / 다시 접속 (같은 컨텍스트 = 같은 HTTP 캐시)
    {
      const ctx = await L.newPhone(browser, 375);
      const p = await ctx.newPage();
      const rec = await recorder(p);
      const t0 = Date.now();
      await p.goto(BASE + '/#/join');
      await L.waitFor(p, /가입|이름/, { timeout: 40000 }).catch(() => { });
      out.firstInteractiveMs = Date.now() - t0;
      await sleep(2500);
      out.cold = summarize(rec.done);
      out.cold.list = rec.done.filter(r => !r.url.includes('/api/')).map(r => ({ path: new URL(r.url).pathname, bytes: r.bytes, enc: r.enc }))
        .sort((a, b) => b.bytes - a.bytes).slice(0, 12);
      const n0 = rec.mark();
      const t1 = Date.now();
      await p.reload();
      await L.waitFor(p, /가입|이름/, { timeout: 40000 }).catch(() => { });
      out.warmInteractiveMs = Date.now() - t1;
      await sleep(2000);
      const warm = rec.done.slice(n0).filter(r => !r.url.includes('/api/'));
      out.warm = summarize(warm);
      out.warm.network = warm.filter(r => !r.fromCache).map(r => `${new URL(r.url).pathname} ${r.status} ${r.bytes}`);
      await ctx.close();
    }
    // 3) 게임별 추가 조각 + 4) 프레임
    const ctx = await L.newPhone(browser, 375, { height: 740 });
    const p = await ctx.newPage();
    const SYL = '가나다라마바사아자차카타파하';
    const nm = '성' + Array.from({ length: 3 }, () => SYL[Math.floor(Math.random() * SYL.length)]).join('');
    await p.request.post(BASE + '/api/signup', { data: { name: nm, grade: '초3', pin: '4826' } });
    const rec = await recorder(p);
    await p.goto(BASE + '/?debug=1#/map');
    await sleep(5000);
    out.games = {};
    for (const g of GAMES) {
      const n = rec.mark();
      await p.goto(`${BASE}/?debug=1#/play/${g}`);
      const t0 = Date.now();
      for (let i = 0; i < 300; i++) {
        const ph = await p.evaluate('window.cgHarness && window.cgHarness.phase()').catch(() => null);
        if (ph === 'intro') break;
        await sleep(100);
      }
      const introMs = Date.now() - t0;
      await sleep(1500);
      const extra = rec.done.slice(n).filter(r => !r.url.includes('/api/') && !r.fromCache && !/\/(index\.html)?$/.test(new URL(r.url).pathname));
      const s = summarize(extra);
      out.games[g] = { introMs, files: s.files, bytes: s.bytes, decoded: s.decoded, paths: extra.map(r => new URL(r.url).pathname.replace(/^.*\//, '') + ' ' + r.bytes) };
      if (FRAME_GAMES.includes(g)) {
        await rec.cdp.send('Emulation.setCPUThrottlingRate', { rate: 4 });
        await L.tap(p, '▶ 시작하기', { role: 'button' }).catch(() => { });
        for (let i = 0; i < 200; i++) {
          if (await p.evaluate('window.cgHarness.phase()') === 'playing') break;
          await sleep(100);
        }
        await sleep(500);
        const deltas = await p.evaluate(() => new Promise(res => {
          const d = []; let last = 0; const t0 = performance.now();
          function f(t) { if (last) d.push(t - last); last = t; if (t - t0 < 6000) requestAnimationFrame(f); else res(d); }
          requestAnimationFrame(f);
        }));
        // 플레이 중 조작도 하면서 (대상 누르기) — 측정과 별도로 1초 동안
        const tg = JSON.parse(await p.evaluate('window.cgHarness.targets()') || '[]');
        for (const [x, y] of tg.slice(0, 3)) await p.touchscreen.tap(x, y);
        await rec.cdp.send('Emulation.setCPUThrottlingRate', { rate: 1 });
        deltas.sort((a, b) => a - b);
        const avg = deltas.reduce((a, b) => a + b, 0) / Math.max(1, deltas.length);
        out.games[g].frames4x = {
          n: deltas.length, avgMs: +avg.toFixed(1), p95Ms: +(deltas[Math.floor(deltas.length * 0.95)] || 0).toFixed(1),
          maxMs: +(deltas[deltas.length - 1] || 0).toFixed(1), fps: +(1000 / avg).toFixed(1), over33ms: deltas.filter(x => x > 33.4).length,
        };
        await p.evaluate('window.cgHarness && 0');
      }
    }
    await ctx.close();
  } catch (e) { out.fatal = String(e.stack || e); }
  await browser.close();
  console.log(JSON.stringify(out));
})();
