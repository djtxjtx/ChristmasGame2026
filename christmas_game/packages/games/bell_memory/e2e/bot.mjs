// 루돌프의 종소리 기억하기 봇 (legacy tests/ui/bots/bell_memory.js 를 하네스용으로 옮김): 보여 준 차례를 읽어 그대로 누른다(실제 터치).
// 확인: 소리 끄기 / 종 크기(lv1·보조 96px, 그 외 72px) / 보여 주는 동안 터치 무시 / 일부러 틀리면 목숨 −1·같은 라운드 다시 /
//       lv1·보조 정답 종 반짝임 / 입력 중 일시정지 → [계속하기] → 라운드 처음부터 다시 / 소리 끈 채 끝까지.
export const runs = [
  { width: 320, height: 568, label: 'w320-lv3', query: 'level=lv3&mode=normal&seed=7', pauseTest: true },
  { width: 430, height: 932, label: 'w430-lv1-assist', query: 'level=lv1&mode=assist&seed=11', pauseTest: true },
  { width: 320, height: 568, label: 'w320-lv6-challenge', query: 'level=lv6&mode=challenge&seed=5', pauseTest: true },
];

const dbg = (h) => h.page.evaluate(() => (window.__bellDebug ? JSON.parse(window.__bellDebug()) : null));

async function waitPhase(h, ph, ms = 30000) {
  const end = Date.now() + ms;
  while (Date.now() < end) {
    const p = await h.phase();
    if (p !== 'playing' && p !== 'paused') return null;
    const d = await dbg(h);
    if (d && d.phase === ph) return d;
    await h.sleep(60);
  }
  return dbg(h);
}
async function tapBell(h, d, i) { const [x, y] = d.centers[i]; await h.tap(x, y); }

export async function play(h) {
  const big = /level=lv1|mode=assist/.test(h.opts.query);
  let d = await dbg(h);
  await h.tap(d.mute[0], d.mute[1]);
  d = await dbg(h);
  h.check(d.muted === true, '소리 끄기 버튼');
  h.check(d.size >= (big ? 96 : 72), `종 크기 ${d.size}px ≥ ${big ? 96 : 72}px`);
  d = await waitPhase(h, 'show', 8000);
  const before = d;
  await tapBell(h, d, 0); await tapBell(h, d, 1);
  d = await dbg(h);
  h.check(d.ignoredTaps >= before.ignoredTaps + 2 && d.lives === before.lives && d.phase === 'show', '보여 주는 동안 터치 무시');
  let didWrong = false, didPause = false;
  for (;;) {
    d = await waitPhase(h, 'input', 40000);
    if (!d) break;
    if (!didWrong) {
      didWrong = true;
      const wrongBell = (d.expected[0] + 1) % d.bells;
      const s0 = d.showCount, lv0 = d.lives, len0 = d.len;
      await h.sleep(300);
      await tapBell(h, d, wrongBell);
      if (big) {
        await h.sleep(900);
        const dh = await dbg(h);
        h.check(dh.hintLit.includes(d.expected[0]), '보조: 정답 종 한 번 더 반짝임');
      }
      const d2 = await waitPhase(h, 'show', 5000);
      h.check(d2.lives === lv0 - 1, '틀리면 목숨 −1');
      h.check(d2.showCount === s0 + 1 && d2.len === len0, '틀리면 같은 라운드 다시 보여 줌');
      continue;
    }
    if (!didPause) {
      didPause = true;
      const s0 = d.showCount, len0 = d.len;
      await h.pauseNow();
      const d3 = await dbg(h);
      h.check(d3.phase === 'show' && d3.showCount === s0 + 1 && d3.len === len0, `일시정지 후 라운드 처음부터 다시 (${d3.phase})`);
      continue;
    }
    for (const b of d.expected) {
      await h.sleep(150 + Math.random() * 200);
      await tapBell(h, d, b);
    }
    await h.sleep(150);
  }
  h.check((await h.page.evaluate(() => localStorage.getItem('xmas_bell_mute'))) === '1', '소리 끈 상태 저장(localStorage xmas_bell_mute)');
  await h.page.evaluate(() => localStorage.removeItem('xmas_bell_mute'));
  return {};
}

export function expect(h, result) {
  h.check(result.success === 1, `목표 길이까지 성공 (${JSON.stringify(result)})`);
  h.check(result.mistakes === 1 && result.lives_left === h.settings.lives - 1, '일부러 1번 틀린 것만 기록');
}
