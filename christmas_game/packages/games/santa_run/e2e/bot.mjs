// 산타의 눈길 달리기 봇 (legacy tests/ui/bots/santa_run.js 를 하네스용으로 옮김, 그 단계의 보통 아이처럼)
// - 눈더미가 다가오면 화면 위쪽을 톡(점프). 가끔(lv1 15%, lv2 12%, 그 위 8%) 0.15~0.35초 너무 이르거나 늦게.
// - 나뭇가지가 다가오면 슬라이딩 버튼을 손가락으로 꾹(CDP 터치) 누르고 지나가면 뗀다.
// checks: lives_ok, jump_works, slide_button 64/48px, slide_works, warn_ok, assist_helps, challenge_speed
export const runs = [
  { width: 320, height: 568, label: 'w320-lv3', query: 'level=lv3&mode=normal&seed=7', pauseAt: 10 },
  { width: 430, height: 932, label: 'w430-lv1-assist', query: 'level=lv1&mode=assist&seed=11', pauseAt: 15 },
  { width: 320, height: 568, label: 'w320-lv6-challenge', query: 'level=lv6&mode=challenge&seed=5', pauseAt: 8 },
];
const rnd = (a, b) => a + Math.random() * (b - a);
const st = (h) => h.page.evaluate(() => (window.__santaDebug ? JSON.parse(window.__santaDebug()) : null));

export async function play(h) {
  const q = new URLSearchParams(h.opts.query), lv = q.get('level'), mode = q.get('mode');
  const s0 = await st(h);
  const expectLives = { lv1: 5, lv2: 4 }[lv] || 3;
  h.check(s0.lives0 === expectLives && s0.lives === expectLives, `목숨 ${s0.lives0}개`);
  if (mode === 'assist') h.check(s0.big === true && s0.float === 1 && s0.warn === 1, '보조: 큰 터치·둥실 점프·미리 알림');
  const base = { lv1: 4.0, lv2: 5.2, lv3: 6.2, lv4: 7.0, lv5: 8.0, lv6: 9.0 }[lv];
  if (mode === 'challenge') h.check(Math.abs(s0.v0 - base * 1.15) < 0.02, `도전: 처음 속도 ×1.15 (${s0.v0})`);
  const [bx, by, bw, bh] = s0.btn;
  const minT = s0.big ? 64 : 48;
  h.check(bw >= minT && bh >= minT, `슬라이딩 버튼 ${Math.round(bw)}×${Math.round(bh)} ≥ ${minT}px`);
  const [rx, ry, rw] = s0.root;
  const jumpPt = { x: rx + rw * 0.45, y: ry + s0.groundY * 0.3 };
  let holding = false, branchSeen = false, warnSeen = false, slideSeen = false, jumped = false;
  const handled = new Set(), plan = new Map();
  while (await h.playing()) {
    if (!h.pausedOnce && (await h.elapsed()) >= h.opts.pauseAt) {
      if (holding) { holding = false; await h.touchEnd(); }
      h.pausedOnce = await h.tick();
    }
    const s = await st(h);
    if (!s || s.over) { await h.sleep(80); continue; }
    if (s.warnBranch) warnSeen = true;
    if (s.sliding) slideSeen = true;
    if (!s.onGround) jumped = true;
    const ahead = s.obstacles.map((o) => ({ ...o, a: o.x - s.santaX, key: Math.round(o.x + s.dist) })).filter((o) => o.a + o.w > -0.6).sort((p, r) => p.a - r.a);
    const o = ahead[0];
    const br = ahead.find((x) => x.type === 'branch' && x.a < s.speed * 0.7 && x.a + x.w > -0.7);
    if (br) branchSeen = true;
    if (br && !holding) { holding = true; await h.touchStart(bx + bw / 2, by + bh / 2); }
    else if (!br && holding) { holding = false; await h.touchEnd(); }
    if (!holding && o && o.type === 'drift' && !handled.has(o.key)) {
      if (!plan.has(o.key)) {
        const hh = (o.w > 1.1 ? 0.85 : 0.7) - 0.08, d = Math.sqrt(s.jumpV * s.jumpV - 2 * s.grav * hh);
        const tc = ((s.jumpV - d) / s.grav + (s.jumpV + d) / s.grav) / 2 + 0.05;
        const r = Math.random(), bad = { lv1: 0.15, lv2: 0.12 }[lv] || 0.08;
        plan.set(o.key, tc + (r < bad / 2 ? rnd(0.25, 0.35) : r < bad ? -rnd(0.15, 0.25) : rnd(-0.05, 0.05)));
      }
      if (o.a <= s.speed * plan.get(o.key) - o.w / 2 && s.onGround) { handled.add(o.key); await h.tap(jumpPt.x, jumpPt.y); }
    }
    await h.sleep(15);
  }
  if (holding) await h.touchEnd().catch(() => {});
  h.check(jumped, '화면을 톡 → 점프');
  if (branchSeen) h.check(slideSeen, '슬라이딩 버튼 꾹 → 몸 낮추기');
  if (branchSeen && s0.warn) h.check(warnSeen, '나뭇가지 미리 알림(버튼 깜빡임)');
  const last = await st(h);
  return { hitLog: last ? last.hitLog : [] };
}

export function expect(h, result, out) {
  h.check(result.distance > 30, `달린 거리 ${result.distance}m, 선물 ${result.gifts}개, 부딪힘 ${result.hits}번 ${JSON.stringify(out.hitLog || [])}`);
  h.check(result.score === result.distance + result.gifts * h.settings.gift_points, '점수 = 거리 + 선물 × 선물 점수');
}
