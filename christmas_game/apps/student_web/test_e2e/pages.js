// 해시 밖 주소·서버 안내 화면·기타 화면 검사. 결과 JSON 한 줄.
// /board, /board?mode=awards, /net-test (해시 밖), /t/<없는 코드>·/l/<잘못된 토큰> (서버 안내 → /#/msg),
// /#/setup (도우미 연결 없음), /#/about (라이선스 표시), 320px 넘침, 외부 요청 0
// 사용: node pages.js <BASE>
'use strict';
const L = require('./lib');
const BASE = process.argv[2];

(async () => {
  const out = { checks: {}, errors: [], external: [] };
  const b = await L.playwright.chromium.launch();
  const reqs = [];
  try {
    // 교실 대형 화면 (PC·TV, 가로)
    const big = await b.newContext({ viewport: { width: 1280, height: 720 } });
    await big.addInitScript(() => { try { localStorage.setItem('cg_semantics', '1'); } catch (e) { } });
    const bp = await big.newPage();
    L.audit(bp, reqs);
    bp.on('pageerror', e => out.errors.push('board: ' + e.message));
    await bp.goto(BASE + '/board');
    const mode = await L.waitFor(bp, /^board-mode /, { timeout: 20000 }).catch(() => null);
    out.checks.board = { url: bp.url().replace(BASE, ''), mode: mode && (mode.label || mode.text).split('\n')[0] };
    await bp.goto(BASE + '/board?mode=awards');
    const aw = await L.waitFor(bp, /시상식/, { timeout: 20000 }).catch(() => null);
    out.checks.awards = { url: bp.url().replace(BASE, ''), shown: !!aw };
    await big.close();

    const ctx = await L.newPhone(b, 320);
    const p = await ctx.newPage();
    L.audit(p, reqs);
    p.on('pageerror', e => out.errors.push('phone: ' + e.message));
    await p.goto(BASE + '/net-test');
    let nt = null;
    for (let i = 0; i < 40; i++) {
      nt = (await L.find(p, /^net-result/))[0] || null;
      if (nt && !/확인 중/.test(nt.label + nt.text)) break;
      await p.waitForTimeout(500);
    }
    out.checks.netTest = { url: p.url().replace(BASE, ''), result: nt && (nt.label || nt.text).replace(/\s+/g, ' ').slice(0, 80), overflow: (await L.overflow(p)).ok };

    await p.goto(BASE + '/t/NOPE999');
    await L.waitUrl(p, /#\/msg/, 15000).catch(() => { });
    await p.waitForTimeout(1500);
    out.checks.unknownTag = { url: decodeURIComponent(p.url().replace(BASE, '')).slice(0, 120), overflow: (await L.overflow(p)).ok };

    await p.goto(BASE + '/l/badtoken000');
    await L.waitUrl(p, /#\/msg/, 15000).catch(() => { });
    out.checks.badLoginLink = decodeURIComponent(p.url().replace(BASE, '')).slice(0, 120);

    await L.go(p, BASE, '/setup');
    const su = await L.waitFor(p, /^su-none/, { timeout: 15000 }).catch(() => null);
    out.checks.setupNoHelper = !!su;
    out.checks.setupOverflow = (await L.overflow(p)).ok;

    await L.go(p, BASE, '/about');
    await p.waitForTimeout(1500);
    const all = (await L.nodes(p)).map(n => n.label + ' ' + n.text).join(' ');
    out.checks.about = { pretendard: /Pretendard/.test(all) && /OFL|Open Font License/.test(all), twemoji: /Twemoji/.test(all) && /CC BY 4\.0/.test(all) };
    out.checks.aboutOverflow = (await L.overflow(p)).ok;

    // 서비스 워커(PWA) 없음
    out.checks.serviceWorkers = await p.evaluate(async () => ('serviceWorker' in navigator) ? (await navigator.serviceWorker.getRegistrations()).length : 0);
    out.checks.manifestLink = await p.evaluate(() => !!document.querySelector('link[rel=manifest]'));
    out.checks.viewport = await p.evaluate(() => document.querySelector('meta[name=viewport]').content);
    // 핀치 확대: body touch-action 과 CDP 두 손가락 확대 흉내 → visualViewport.scale (실제 휴대폰은 미검증)
    out.checks.touchAction = await p.evaluate(() => getComputedStyle(document.body).touchAction);
    try {
      const cdp = await ctx.newCDPSession(p);
      await cdp.send('Input.synthesizePinchGesture', { x: 160, y: 300, scaleFactor: 2, gestureSourceType: 'touch' });
      await p.waitForTimeout(500);
      out.checks.pinchScale = await p.evaluate(() => window.visualViewport ? window.visualViewport.scale : null);
    } catch (e) { out.checks.pinchScale = 'ERR ' + e.message; }
    // 옛 화면 주소를 직접 열면 해시 화면으로
    await p.goto(BASE + '/ranking');
    out.checks.legacyPath = p.url().replace(BASE, '');
    await ctx.close();
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  }
  out.requests = reqs.length;
  out.external = L.externalOf(reqs).map(x => x.url);
  await b.close();
  console.log(JSON.stringify(out));
})();
