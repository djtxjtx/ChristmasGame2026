/* 게임 자동 완주 실행기 (실제 서버 + 실제 게임 화면 + 서버 결과 검증)
 * 사용: node tests/ui/run_bot.js --base http://localhost:8130 --module catch_gifts [--difficulty lv1] [--mode assist|challenge] [--width 360] [--pw teacher123]
 *  - 관리자(미리보기)로 /play/<게임ID>?preview=1&difficulty=..&debug=1 을 열고 [시작하기] → tests/ui/bots/<모듈>.js 의 play(page, info) 실행
 *  - 프레임워크 결과 화면이 뜨면 {stars, score, title, rejected, checks, errors} JSON 출력
 *  - 미리보기도 서버가 결과를 검증한다(검증 실패 시 rejected=true). 기록·보상에는 반영되지 않는다. */
const path = require('path');
const { chromium } = require('playwright');
const args = {}; process.argv.slice(2).forEach((a, i, arr) => { if (a.startsWith('--')) args[a.slice(2)] = arr[i + 1]; });
const BASE = args.base || 'http://localhost:8130', MOD = args.module, DIFF = args.difficulty || 'lv1', MODE = args.mode || '';
const W = +(args.width || 360), PW = args.pw || 'teacher123';
(async () => {
  const bot = require(path.join(__dirname, 'bots', MOD + '.js'));
  const browser = await chromium.launch();
  const ctx = await browser.newContext({ viewport: { width: W, height: 740 }, hasTouch: true, isMobile: true });
  const page = await ctx.newPage();
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  page.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
  page.on('dialog', d => d.accept());
  // 관리자 로그인(최초면 비밀번호 설정)
  let r = await page.request.post(BASE + '/api/admin/setup', { data: { password: PW } });
  r = await page.request.post(BASE + '/api/admin/login', { data: { password: PW } });
  if (!(await r.json()).ok) throw new Error('admin login failed');
  const games = (await (await page.request.get(BASE + '/api/admin/games')).json()).games;
  const g = games.find(x => x.module === MOD && !x.archived);
  if (!g) throw new Error('no game for module ' + MOD);
  await page.goto(`${BASE}/play/${g.id}?preview=1&difficulty=${DIFF}${MODE ? '&mode=' + MODE : ''}&debug=1`);
  await page.waitForSelector('#btn-start:not([disabled])', { timeout: 15000 });
  const t0 = Date.now();
  await page.click('#btn-start');
  await page.waitForSelector('#screen-stage:not([hidden]) .game-root > *', { timeout: 15000 });
  const out = (await bot.play(page, { difficulty: DIFF, mode: MODE || 'normal', width: W, gameId: g.id })) || {};
  await page.waitForSelector('#screen-result:not([hidden]), #screen-message:not([hidden])', { timeout: 240000 });
  const res = await page.evaluate(() => {
    const vis = id => !document.getElementById(id).hidden;
    return {
      result: vis('screen-result'),
      stars: document.querySelectorAll('#res-stars .star.on').length,
      score: document.getElementById('res-score').textContent,
      title: document.getElementById('res-title').textContent,
      message: vis('screen-message') ? document.getElementById('msg-title').textContent + ' ' + document.getElementById('msg-body').textContent : ''
    };
  });
  const report = { module: MOD, difficulty: DIFF, mode: MODE || 'normal', width: W, seconds: Math.round((Date.now() - t0) / 1000), ...res,
    rejected: !res.result, checks: out.checks || {}, errors };
  console.log(JSON.stringify(report));
  await browser.close();
  process.exit(report.rejected || errors.length || Object.values(report.checks).some(v => v !== true) ? 1 : 0);
})().catch(e => { console.log(JSON.stringify({ module: MOD, fatal: String(e && e.stack || e) })); process.exit(2); });
