/* 산타의 비밀 방 봇: 그 단계 보통 아이 속도(1.5~3초에 한 번 누르기)로 방을 살피고 탈출한다.
 * guide=1(lv1·보조): 반짝이는 곳(.sr-guide)을 그대로 따라 누른다. 봇이 생각한 다음 할 일과 반짝이는 곳이 같은지도 확인한다.
 * guide 없음(lv2~): 같은 순서를 스스로 따라가되, 엉뚱한 물건을 두 번 눌러 보고, 💡 힌트를 한 번 쓰고, 자물쇠를 한 번 틀린다.
 * 자물쇠 숫자는 아이가 시계·종·벽난로·눈사람·편지에서 읽은 값 = debug 훅의 code 를 쓴다. 종·눈사람은 세는 시간을 준다.
 * checks guide_glow (guide=1) — 반짝이는 곳이 매 단계 존재하고 다음 할 일과 일치했으며, 그것만 따라 눌러 탈출함
 *        targets_64px (lv1·보조) — 매 단계 보이는 누르는 곳(방 물건·탭·가방 칸·힌트·창 버튼·자물쇠 바퀴)이 모두 64×64px 이상이고,
 *                                   가운데를 누르면 그 물건이 눌림(다른 물건에 가리지 않음) */
const SCENE = { clock: 0, window: 0, fireplace: 0, stocking: 0, tree: 0, rug: 0, keySpot: 0, batterySpot: 0,
  frame: 1, letterBSpot: 1, book: 1, drawer: 1, flashSpot: 1, letterASpot: 1, candle: 1, door: 1 };

function plan(st, order) {
  const has = x => st.inv.indexOf(x) >= 0;
  if (!st.drawerOpen) {
    if (!has('key')) return st.keySpot ? { obj: 'keySpot' } : { obj: 'rug' };
    return st.sel === 'key' ? { obj: 'drawer' } : { slot: 'key' };
  }
  if (!st.fireLit) {
    if (!has('flashlight') && !has('torch')) return { obj: 'flashSpot' };
    if (!has('battery') && !has('torch')) return st.batterySpot ? { obj: 'batterySpot' } : { obj: 'stocking' };
    if (!has('torch')) return st.sel === 'battery' ? { slot: 'flashlight' } : { slot: 'battery' };
    return st.sel === 'torch' ? { obj: 'fireplace' } : { slot: 'torch' };
  }
  if (order.includes('letter') && !st.letterRead) {
    if (!has('letter')) {
      if (!has('letterA')) return st.letterASpot ? { obj: 'letterASpot' } : { obj: 'book' };
      if (!has('letterB')) return st.letterBSpot ? { obj: 'letterBSpot' } : { obj: 'frame' };
      return st.sel === 'letterA' ? { slot: 'letterB' } : { slot: 'letterA' };
    }
    return { slot: 'letter' };
  }
  for (const k of order) {
    if (k === 'clock' && !st.clockSeen) return { obj: 'clock' };
    if (k === 'bell' && !st.treeSeen) return { obj: 'tree' };
    if (k === 'snow' && !st.snowSeen) return { obj: 'window' };
  }
  return { obj: 'door' };
}

module.exports.play = async function (page, info) {
  const L = parseInt(String(info.difficulty || 'lv1').replace('lv', ''), 10) || 1;
  const big = L === 1 || info.mode === 'assist';
  const sleep = ms => page.waitForTimeout(ms);
  const rand = (a, b) => a + Math.floor(Math.random() * (b - a + 1));
  // 손가락 탭: 통통 튀는(애니메이션) 물건도 아이처럼 그 자리를 누른다
  const tap = async sel => {
    const loc = page.locator(sel).first();
    await loc.waitFor({ state: 'visible', timeout: 10000 });
    const b = await loc.boundingBox();
    await page.touchscreen.tap(b.x + b.width / 2, b.y + b.height / 2);
  };
  // 보이는 누르는 곳 크기·가림 검사 (방 물건은 방 영역에 보이는 부분만)
  const measure = () => page.evaluate(() => {
    const root = document.querySelector('.g-secret-room'); if (!root) return null;
    const scenes = root.querySelector('.sr-scenes').getBoundingClientRect();
    const modal = root.querySelector('.sr-modal');
    const list = modal ? Array.from(modal.querySelectorAll('button'))
      : Array.from(root.querySelectorAll('.sr-obj, .sr-tab, .sr-slot, .sr-hint'));
    const bad = [];
    let min = 999;
    list.forEach(e => {
      if (e.offsetParent === null || e.closest('[hidden]')) return;
      let r = e.getBoundingClientRect();
      let w = r.width, h = r.height;
      if (e.classList.contains('sr-obj')) { w = Math.min(r.right, scenes.right) - Math.max(r.left, scenes.left); h = Math.min(r.bottom, scenes.bottom) - Math.max(r.top, scenes.top); }
      const cx = Math.max(r.left, scenes.left) + w / 2, cy = (e.classList.contains('sr-obj') ? Math.max(r.top, scenes.top) : r.top) + h / 2;
      const hit = document.elementFromPoint(cx, cy);
      const ok = hit && (hit === e || e.contains(hit));
      min = Math.min(min, w, h);
      if (w < 64 || h < 64 || !ok) bad.push((e.getAttribute('data-obj') || e.className) + ':' + Math.round(w) + 'x' + Math.round(h) + (ok ? '' : ':covered'));
    });
    return { min, bad };
  });
  const done = async () => !!(await page.$('#screen-result:not([hidden]), #screen-message:not([hidden])'));
  await page.waitForFunction(() => !!window.__secret_roomDebug, null, { timeout: 15000 });
  const dbg = await page.evaluate(() => ({ code: window.__secret_roomDebug.code, order: window.__secret_roomDebug.order, guide: window.__secret_roomDebug.guideOn }));
  const { code, order } = dbg, low = dbg.guide, codeLen = code.length;
  let steps = 0, glowSteps = 0, glowMismatch = 0, glowMissing = 0, glowAnimated = false, oddTaps = 0, wrongTry = false, hintUsed = false;
  let minTarget = 999; const badTargets = new Set(); let measured = 0;
  const check64 = async () => { if (!big) return; const m = await measure().catch(() => null); if (m) { measured++; minTarget = Math.min(minTarget, m.min); m.bad.forEach(b => badTargets.add(b)); } };
  const end = Date.now() + 600000;
  await sleep(1500);
  while (Date.now() < end) {
    if (await done()) break;
    await sleep(rand(1500, 3000));                                   // 아이가 보고 생각하는 시간
    if (await done()) break;
    const v = await page.evaluate(() => {
      const d = window.__secret_roomDebug; if (!d) return null;
      const m = document.querySelector('.g-secret-room .sr-modal');
      const glows = Array.from(document.querySelectorAll('.g-secret-room .sr-guide')).filter(e => e.offsetParent !== null);
      const desc = e => ({ obj: e.getAttribute('data-obj'), slot: e.getAttribute('data-slot'), tab: e.getAttribute('data-scene'), close: e.classList.contains('sr-close'),
        anim: getComputedStyle(e).animationName, shadow: getComputedStyle(e).boxShadow });
      return { st: d.state(), modal: m ? (m.querySelector('.sr-lockbox') ? 'lock' : 'view') : null, glows: glows.map(desc), escaped: d.state().escaped };
    }).catch(() => null);
    if (!v) { await sleep(200); continue; }
    if (v.escaped) { await sleep(500); continue; }
    await check64();
    if (v.modal === 'lock') {
      // 자물쇠: 단서 숫자대로 바퀴를 돌린다 (가까운 쪽으로)
      const cur = await page.$$eval('.g-secret-room .sr-wnum', els => els.map(e => +e.textContent));
      for (let i = 0; i < codeLen; i++) {
        let target = code[i];
        if (!low && !wrongTry && i === codeLen - 1) target = (target + 1) % 10;   // guide 없는 단계 봇은 한 번 틀린다
        const upN = (target - cur[i] + 10) % 10, dnN = (cur[i] - target + 10) % 10;
        const sel = upN <= dnN ? `[data-up="${i}"]` : `[data-down="${i}"]`;
        for (let k = 0; k < Math.min(upN, dnN); k++) { await tap('.g-secret-room ' + sel); await sleep(rand(250, 450)); }
      }
      await sleep(600);
      await tap('.g-secret-room .sr-open-btn');
      if (!low && !wrongTry) { wrongTry = true; await sleep(1500); }
      continue;
    }
    if (v.modal === 'view') {
      // 확대 보기: 종·눈사람은 세는 시간, 시계는 바늘 보는 시간
      const counting = await page.$('.g-secret-room .sr-modal .sr-tree-art, .g-secret-room .sr-modal .sr-snowview');
      await sleep(counting ? rand(2500, 4000) : rand(1200, 2000));
      if (low) {
        const g = v.glows.find(x => x.close);
        if (!g) glowMissing++; else glowSteps++;
      }
      await tap('.g-secret-room .sr-modal .sr-close');
      continue;
    }
    const want = plan(v.st, order);
    const wantScene = want.obj ? SCENE[want.obj] : null;
    if (!low && oddTaps < 2 && (steps === 2 || steps === 6)) {      // 엉뚱한 물건도 눌러 본다
      oddTaps++; steps++;
      await tap(v.st.scene === 0 ? '.g-secret-room [data-obj="fireplace"]' : '.g-secret-room [data-obj="candle"]');
      await sleep(1200);
      continue;
    }
    if (!low && !hintUsed && steps === 8) {                          // 막혀서 💡 힌트를 한 번 쓴다
      hintUsed = true; steps++;
      await tap('.g-secret-room .sr-hint');
      await sleep(rand(2000, 3000));                                 // 힌트 읽기
      continue;
    }
    let sel;
    if (low) {
      // 반짝이는 곳만 따라 누른다: 다른 방이면 방 탭이 반짝인다
      const tabGlow = v.glows.find(x => x.tab !== null && x.obj === null);
      const g = tabGlow || v.glows.find(x => x.obj || x.slot);
      if (!g) { glowMissing++; await sleep(300); continue; }
      if (g.anim && g.anim !== 'none' && g.shadow && g.shadow !== 'none') glowAnimated = true;
      const expect = want.obj ? (wantScene !== v.st.scene ? { tab: String(wantScene) } : { obj: want.obj }) : { slot: want.slot };
      const match = (expect.tab !== undefined && g.tab === expect.tab && !g.obj) || (expect.obj && g.obj === expect.obj) || (expect.slot && g.slot === expect.slot);
      if (!match) glowMismatch++;
      glowSteps++;
      sel = g.tab !== null && !g.obj ? `.g-secret-room .sr-tab[data-scene="${g.tab}"]` : g.obj ? `.g-secret-room [data-obj="${g.obj}"]` : `.g-secret-room .sr-slot[data-slot="${g.slot}"]`;
    } else {
      if (want.obj && wantScene !== v.st.scene) sel = `.g-secret-room .sr-tab[data-scene="${wantScene}"]`;
      else sel = want.obj ? `.g-secret-room [data-obj="${want.obj}"]` : `.g-secret-room .sr-slot[data-slot="${want.slot}"]`;
    }
    await tap(sel);
    steps++;
  }
  const checks = low ? { guide_glow: glowSteps >= 12 && glowMismatch === 0 && glowMissing === 0 && glowAnimated } : { played: steps > 5 };
  if (big) checks.targets_64px = measured >= 10 && badTargets.size === 0;
  if (process.env.BOT_DEBUG) console.error(JSON.stringify({ L, order, steps, glowSteps, glowMismatch, glowMissing, glowAnimated, minTarget, bad: [...badTargets], measured }));
  return { checks, info: { order, minTarget, bad: [...badTargets] } };
};
