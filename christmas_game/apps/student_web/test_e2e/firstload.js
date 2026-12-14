// 첫 접속(빈 캐시)에서 실제로 받은 파일 목록. 결과 JSON 한 줄: { urls: [...], external: [...] }
// 사용: node firstload.js <BASE> [해시 경로, 기본 /join] [--no-wasmgc]
'use strict';
const L = require('./lib');
const BASE = process.argv[2], PATH = process.argv[3] || '/join';
const noGc = process.argv.includes('--no-wasmgc');

(async () => {
  const b = await L.playwright.chromium.launch(noGc ? { args: ['--js-flags=--no-experimental-wasm-gc'] } : {});
  const ctx = await b.newContext({ viewport: { width: 375, height: 720 }, isMobile: true, hasTouch: true });
  const p = await ctx.newPage();
  const reqs = [];
  L.audit(p, reqs);
  await p.goto(BASE + '/#' + PATH);
  await p.waitForFunction(() => !document.getElementById('cg-loading'), null, { timeout: 30000 }).catch(() => { });
  await p.waitForTimeout(3000);
  console.log(JSON.stringify({ urls: reqs.map(r => r.url), external: L.externalOf(reqs).map(r => r.url) }));
  await b.close();
})();
