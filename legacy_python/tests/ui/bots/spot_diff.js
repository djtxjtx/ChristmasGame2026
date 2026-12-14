/* 다른 그림 찾기 봇 (그 단계의 보통 아이처럼)
 * - 다른 곳 하나를 찾는 데 걸리는 시간 ≈ 제한 시간 × 0.35 / 개수 (±25%). lv1 이면 약 14초에 하나.
 *   (별 2개 '목표 점수'는 제한 시간의 55% 를 쓰고 1번 틀리고 힌트 1번 쓰는 아이 기준 → 이 봇은 그보다 조금 잘한다)
 * - 두 번째 찾기 전에 한 번 같은 곳(틀린 곳)을 누른다.
 * - 힌트가 있으면 마지막 하나는 남겨 두고 20초가 지나도록 기다린 뒤 힌트를 쓴다:
 *   20초 전에는 힌트 버튼이 안 보임 → 20초 뒤 보임 → 누르면 못 찾은 곳 하나가 반짝(약 1초) → 점수 30점 감소 → 반짝인 곳을 누름.
 * checks: hint_* (힌트가 있는 설정), targets_64px(큰 터치: lv1·보조) / targets_48px(그 밖)
 */
const rnd = (a, b) => a + Math.random() * (b - a);

module.exports.play = async function (page, info) {
  const checks = {};
  await page.waitForFunction(() => !!window.__spotDiffDebug, null, { timeout: 10000 });
  const dbg = (fn, arg) => page.evaluate(([f, a]) => { const d = window.__spotDiffDebug; if (!d) return null; const v = d[f]; return typeof v === 'function' ? v(...(a || [])) : v; }, [fn, arg]);
  const done = async () => !!(await page.$('#screen-result:not([hidden]), #screen-message:not([hidden])'));
  const hintBox = () => page.evaluate(() => {
    const b = document.querySelector('.g-spot-diff .sd-hint');
    if (!b || b.hidden || getComputedStyle(b).display === 'none') return null;
    const r = b.getBoundingClientRect();
    return r.width > 0 && r.height > 0 ? { x: r.left, y: r.top, width: r.width, height: r.height } : null;
  });
  const tapDiff = async (i, pic) => { const p = await dbg('clientPoint', [i, pic]); await page.touchscreen.tap(p.x + rnd(-6, 6), p.y + rnd(-6, 6)); };
  const t0 = Date.now();
  const sec = () => (Date.now() - t0) / 1000;

  const big = await dbg('big');
  const minT = big ? 64 : 48;
  const tk = big ? 'targets_64px' : 'targets_48px';
  const diffs = await dbg('diffs');
  const N = diffs.length;
  const hintMax = await dbg('hintMax');
  // 터치 판정 지름
  let minHit = 1e9;
  for (let i = 0; i < N; i++) minHit = Math.min(minHit, 2 * (await dbg('hitRadius', [i, 0])), 2 * (await dbg('hitRadius', [i, 1])));
  checks[tk] = minHit >= minT;

  const T = await page.evaluate(() => { const t = document.getElementById('hud-time'); return t ? +(t.textContent.replace(/[^0-9]/g, '')) : 0; });
  const per = Math.max(3, (T || 100) * 0.35 / N);
  if (hintMax > 0) { checks.hint_hidden_before_20s = false; checks.hint_visible_after_20s = false; checks.hint_glow = false; checks.hint_cost_30 = false; }

  await page.waitForTimeout(2000);
  if (hintMax > 0) checks.hint_hidden_before_20s = !(await hintBox());
  const order = diffs.map((d, i) => i);
  const last = hintMax > 0 ? order.pop() : null;   // 힌트로 찾을 마지막 하나
  for (let k = 0; k < order.length; k++) {
    await page.waitForTimeout(per * 1000 * rnd(0.75, 1.25) - (k === 0 ? 2000 : 0));
    if (await done()) return { checks };
    if (k === 1) {
      // 틀린 터치: 모든 다른 곳에서 멀리 떨어진 점
      const pics = await dbg('pics');
      const p = pics[0];
      const ds = await dbg('diffs');
      let best = null, bestD = -1;
      for (let gx = 0.1; gx <= 0.9; gx += 0.1) for (let gy = 0.1; gy <= 0.9; gy += 0.1) {
        const m = Math.min(...ds.map(d => Math.hypot((gx - d.x) * p.w, (gy - d.y) * p.h)));
        if (m > bestD) { bestD = m; best = [gx, gy]; }
      }
      const box = await page.$eval('.g-spot-diff .sd-canvas', c => { const r = c.getBoundingClientRect(); return { x: r.left, y: r.top }; });
      await page.touchscreen.tap(box.x + p.x + best[0] * p.w, box.y + p.y + best[1] * p.h);
      await page.waitForTimeout(rnd(1500, 2500));
    }
    await tapDiff(order[k], Math.random() < 0.5 ? 0 : 1);
  }
  if (hintMax > 0) {
    if (sec() < 18.5) {
      while (sec() < 18.5) await page.waitForTimeout(250);
      if (await hintBox()) checks.hint_hidden_before_20s = false;
    }
    await page.waitForFunction(() => { const d = window.__spotDiffDebug; return d && d.hint().ready; }, null, { timeout: 15000 });
    await page.waitForTimeout(800);
    const bb = await hintBox();
    checks.hint_visible_after_20s = !!bb;
    if (bb && (bb.width < minT || bb.height < minT)) checks[tk] = false;
    const s0 = await dbg('score');
    if (bb) await page.touchscreen.tap(bb.x + bb.width / 2, bb.y + bb.height / 2);
    await page.waitForTimeout(150);
    const h1 = await dbg('hint');
    const s1 = await dbg('score');
    checks.hint_cost_30 = h1.used === 1 && h1.cost === 30 && s0 - s1 === 30;
    let glowPix = false;
    if (h1.glowing && h1.idx === last) {
      const pt = await dbg('clientPoint', [h1.idx, 0]);
      const r = await dbg('hitRadius', [h1.idx, 0]);
      // 반짝임 원 테두리 위의 점을 여러 방향에서 본다(그림 밖으로 잘린 쪽이 있어도 됨)
      glowPix = await page.evaluate(([x, y, r]) => {
        const d = window.__spotDiffDebug;
        for (let a = 0; a < 16; a++) for (const f of [0.95, 1.0, 1.05, 1.1, 1.15]) {
          const c = d.canvasPixel(x + Math.cos(a * Math.PI / 8) * r * f, y + Math.sin(a * Math.PI / 8) * r * f);
          if (c && c[0] > 200 && c[1] > 170 && c[2] < 120) return true;
        }
        return false;
      }, [pt.x, pt.y, r]);
    }
    await page.waitForTimeout(1300);
    const h2 = await dbg('hint');
    checks.hint_glow = !!(h1.glowing && glowPix && h2 && !h2.glowing);
    await page.waitForTimeout(rnd(800, 1500));
    await tapDiff(h1.idx >= 0 ? h1.idx : last, 1);
  }
  return { checks };
};
