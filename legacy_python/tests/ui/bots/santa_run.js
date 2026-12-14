/* 산타의 눈길 달리기 봇 (그 단계의 보통 아이처럼)
 * - 눈더미가 다가오면 화면 위쪽을 톡(점프). 누르는 때는 '알맞은 때 ±0.05초'(점프 높이·속도로 계산)이고,
 *   가끔(lv1 15%, lv2 12%, 그 위 8%) 0.15~0.35초 너무 이르거나 늦게 누른다.
 * - 나뭇가지가 다가오면 슬라이딩 버튼을 손가락으로 꾹 누르고(CDP 터치) 지나가면 뗀다.
 * checks: lives_ok(lv1 5개·lv2 4개·그 밖 3개), lives_5(lv1), jump_works, slide_button_64px(큰 터치)/slide_button_48px,
 *         slide_works(가지가 나왔을 때), warn_ok(미리 알림이 켜진 설정에서 가지가 나왔을 때),
 *         assist_helps(보조 모드: 둥실 점프·미리 알림 켜짐), challenge_speed(도전 모드: 처음 속도 ×1.15)
 */
const rnd = (a, b) => a + Math.random() * (b - a);

module.exports.play = async function (page, info) {
  const checks = { lives_ok: false, jump_works: false, slide_works: true };
  const lv = info.difficulty, mode = info.mode || 'normal';
  if (lv === 'lv1') checks.lives_5 = false;
  await page.waitForFunction(() => typeof window.__santaDebug === 'function', null, { timeout: 10000 });
  const cdp = await page.context().newCDPSession(page);
  const st = () => page.evaluate(() => typeof window.__santaDebug === 'function' ? window.__santaDebug() : null);
  const done = async () => !!(await page.$('#screen-result:not([hidden]), #screen-message:not([hidden])'));

  const s0 = await st();
  const expectLives = { lv1: 5, lv2: 4 }[lv] || 3;
  checks.lives_ok = s0.lives0 === expectLives && s0.lives === expectLives;
  if (lv === 'lv1') {
    const hud = await page.evaluate(() => (document.getElementById('hud-text') || {}).textContent || '');
    checks.lives_5 = s0.lives0 === 5 && /5/.test(hud);
  }
  if (mode === 'assist') checks.assist_helps = s0.big === true && s0.float === 1 && s0.warn === 1;
  const base = { lv1: 4.0, lv2: 5.2, lv3: 6.2, lv4: 7.0, lv5: 8.0, lv6: 9.0 }[lv];
  if (mode === 'challenge') checks.challenge_speed = Math.abs(s0.v0 - base * 1.15) < 0.02;
  const sb = await (await page.$('.g-santa-run .sr-slide')).boundingBox();
  const minT = s0.big ? 64 : 48;
  checks['slide_button_' + minT + 'px'] = sb.width >= minT && sb.height >= minT;
  const root = await (await page.$('.g-santa-run')).boundingBox();
  const jumpPt = { x: root.x + root.width * 0.45, y: root.y + root.height * 0.2 };

  let last = null, holding = false, branchSeen = false, warnSeen = false, slideSeen = false;
  const handled = new Set();
  const plan = new Map();   // 장애물 키 → 부딪히기 몇 초 전에 누를지
  const end = Date.now() + 120000;
  while (Date.now() < end) {
    if (await done()) break;
    const s = await st();
    if (s) last = s;
    if (!s || s.over) { await page.waitForTimeout(100); continue; }
    if (s.warnBranch) warnSeen = true;
    if (s.sliding) slideSeen = true;
    if (!s.onGround) checks.jump_works = true;
    const ahead = s.obstacles.map(o => ({ ...o, a: o.x - s.santaX, key: Math.round(o.x + s.dist) })).filter(o => o.a + o.w > -0.6).sort((p, q) => p.a - q.a);
    const o = ahead[0];
    // 슬라이딩
    const br = ahead.find(x => x.type === 'branch' && x.a < s.speed * 0.7 && x.a + x.w > -0.7);
    if (br) branchSeen = true;
    if (br && !holding) {
      holding = true;
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: sb.x + sb.width / 2, y: sb.y + sb.height / 2, id: 1 }] });
    } else if (!br && holding) {
      holding = false;
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
    }
    // 점프 (눈더미)
    if (!holding && o && o.type === 'drift' && !handled.has(o.key)) {
      if (!plan.has(o.key)) {
        // 눈더미 꼭대기를 넘는 동안(공중 t1~t2초)의 가운데에 눈더미 한가운데가 오도록 + 손가락 반응 지연 0.05초
        const h = (o.w > 1.1 ? 0.85 : 0.7) - 0.08, d = Math.sqrt(s.jumpV * s.jumpV - 2 * s.grav * h);
        const tc = ((s.jumpV - d) / s.grav + (s.jumpV + d) / s.grav) / 2 + 0.05;
        const r = Math.random();
        const bad = { lv1: 0.15, lv2: 0.12 }[lv] || 0.08;   // 너무 이르거나 늦게 누르는 비율(학년이 높을수록 적게)
        plan.set(o.key, tc + (r < bad / 2 ? rnd(0.25, 0.35) : r < bad ? -rnd(0.15, 0.25) : rnd(-0.05, 0.05)));
      }
      if (o.a <= s.speed * plan.get(o.key) - o.w / 2 && s.onGround) {
        handled.add(o.key);
        await page.touchscreen.tap(jumpPt.x, jumpPt.y);
      }
    }
    await page.waitForTimeout(30);
  }
  if (holding) await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] }).catch(() => {});
  if (process.env.BOT_LOG && last) console.error('santa hits', last.hits, 'dist', Math.round(last.dist), last.hitLog.join(','));
  if (branchSeen) checks.slide_works = slideSeen;
  if (branchSeen && s0.warn) checks.warn_ok = warnSeen;
  return { checks };
};
