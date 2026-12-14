// 렌더러 지원 표: 어떤 빌드(JS / Wasm)와 엔진(CanvasKit / skwasm)이 실제로 쓰였는지, 화면이 떴는지.
// 사용: node renderer.js <JS 빌드 BASE> <Wasm 빌드 BASE>
// Playwright 에 Chromium 만 있으므로 Safari·Firefox 는 이 표에 없다(미검증).
'use strict';
const L = require('./lib');
const [JS_BASE, WASM_BASE] = process.argv.slice(2);

const VARIANTS = [
  { name: 'JS 빌드 · Chromium', base: JS_BASE, args: [] },
  { name: 'Wasm 빌드 · Chromium (WasmGC 있음)', base: WASM_BASE, args: [] },
  { name: 'Wasm 빌드 · Chromium WasmGC 끔 (--no-experimental-wasm-gc)', base: WASM_BASE, args: ['--js-flags=--no-experimental-wasm-gc'] },
  // Chromium 158 은 WasmGC 를 끄는 플래그가 듣지 않는다 → 로더가 쓰는 WasmGC 검사(WebAssembly.validate)만 false 로 바꿔
  // "WasmGC 없는 브라우저(예: 구형 Safari)"를 흉내 낸다.
  { name: 'Wasm 빌드 · WasmGC 없음 흉내 (validate→false)', base: WASM_BASE, args: [], noGc: true },
  { name: 'JS 빌드 · Chromium WebGL 끔 (--disable-webgl)', base: JS_BASE, args: ['--disable-webgl', '--disable-webgl2'] },
  { name: 'Wasm 빌드 · Chromium WebGL 끔', base: WASM_BASE, args: ['--disable-webgl', '--disable-webgl2'] },
];

(async () => {
  const rows = [];
  for (const v of VARIANTS) {
    if (!v.base) continue;
    const b = await L.playwright.chromium.launch({ args: v.args });
    const ctx = await L.newPhone(b, 375);
    if (v.noGc) {
      await ctx.addInitScript(() => {
        const orig = WebAssembly.validate;
        WebAssembly.validate = function (bytes) {
          const u = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
          if (u.length > 11 && u[8] === 1 && u[11] === 95) return false;   // GC struct 타입 검사
          return orig.apply(this, arguments);
        };
      });
    }
    const p = await ctx.newPage();
    const reqs = [], errors = [];
    L.audit(p, reqs);
    p.on('pageerror', e => errors.push(e.message));
    const csp = [];
    p.on('console', m => { if (/Content Security Policy/i.test(m.text())) csp.push(m.text().slice(0, 200)); });
    const t0 = Date.now();
    await p.goto(v.base + '/#/join');
    const shown = await L.waitFor(p, '가입하고 시작하기', { timeout: 40000 }).then(() => true).catch(() => false);
    const ms = Date.now() - t0;
    const info = await p.evaluate(() => ({
      wasmGC: (() => { try { return WebAssembly.validate(new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0, 1, 5, 1, 95, 1, 120, 0])); } catch (e) { return false; } })(),
      isolated: self.crossOriginIsolated === true,
      loaderGone: !document.getElementById('cg-loading'),
    }));
    const paths = reqs.map(r => new URL(r.url).pathname);
    // 배포 형태(해시 이름: main.dart.<h>.wasm, canvaskit.<h>/…)와 원래 이름 둘 다
    const main = paths.some(x => /^\/main\.dart(\.[0-9a-f]{16})?\.wasm$/.test(x)) ? 'main.dart.wasm (dart2wasm)'
      : paths.some(x => /^\/main\.dart(\.[0-9a-f]{16})?\.js$/.test(x)) ? 'main.dart.js (dart2js)' : '?';
    const engine = (paths.find(x => /canvaskit(\.[0-9a-f]{16})?\/.*\.wasm$/.test(x)) || '?').replace(/^\/canvaskit(\.[0-9a-f]{16})?\//, '/canvaskit/');
    rows.push({ variant: v.name, wasmGC: info.wasmGC, crossOriginIsolated: info.isolated, main, engine: engine.replace('/canvaskit/', ''),
      firstScreenMs: ms, shown, loaderRemoved: info.loaderGone, errors: errors.slice(0, 3), external: L.externalOf(reqs).length, csp: csp.slice(0, 3) });
    await b.close();
  }
  console.log(JSON.stringify(rows));
})();
