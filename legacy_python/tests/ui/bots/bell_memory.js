/* 루돌프의 종소리 기억하기 봇: 보여준 순서를 읽어 그대로 누른다(실제 터치).
 * 확인(checks): 보여주는 동안 터치 무시 / 일부러 틀리면 목숨 −1·같은 라운드 다시 보여주기 / lv1 정답 종 반짝임 /
 *              일시정지 후 [계속하기] → 라운드 처음부터 다시 보여주기 / 소리 끈 상태로 끝까지 플레이 */
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function dbg(page) { return page.evaluate(() => { const d = window.__bellDebug; return d ? { phase: d.phase, expected: d.expected, len: d.len, goal: d.goal, lives: d.lives, ignored: d.ignoredTaps, shows: d.showCount, muted: d.muted } : null; }); }
async function tapBell(page, i) {
  const bb = await page.locator(`.bm-bell[data-bell="${i}"]`).boundingBox();
  await page.touchscreen.tap(bb.x + bb.width / 2, bb.y + bb.height / 2);
}
async function waitPhase(page, ph, ms) {
  const end = Date.now() + (ms || 30000);
  while (Date.now() < end) { const d = await dbg(page); if (!d || d.phase === ph) return d; if (await page.$('#screen-result:not([hidden])')) return null; await sleep(80); }
  return dbg(page);
}
module.exports.play = async function (page, info) {
  const checks = {};
  // 소리 끄기(불빛만으로 플레이)
  await page.locator('.bm-mute').tap();
  let d = await dbg(page);
  checks.muted_play = d.muted === true;
  // 최소 크기(lv1·보조 96px, 그 외 72px)
  const min = await page.$$eval('.bm-bell', bs => Math.min(...bs.map(b => Math.min(b.getBoundingClientRect().width, b.getBoundingClientRect().height))));
  checks.bell_size_ok = min >= ((info.difficulty === 'lv1' || info.mode === 'assist') ? 96 : 72) - 0.5;
  // 1) 보여주는 동안 터치 무시
  d = await waitPhase(page, 'show', 5000);
  const before = d;
  await tapBell(page, 0); await tapBell(page, 1);
  d = await dbg(page);
  checks.ignore_during_show = d.ignored >= before.ignored + 2 && d.lives === before.lives && d.phase === 'show';
  let didWrong = false, didPause = false;
  while (true) {
    d = await waitPhase(page, 'input', 40000);
    if (!d) break;
    // 2) 첫 라운드에서 일부러 틀리기
    if (!didWrong) {
      didWrong = true;
      const wrongBell = (d.expected[0] + 1) % (await page.$$('.bm-bell')).length;
      const s0 = d.shows, lv0 = d.lives, len0 = d.len;
      await sleep(600);
      await tapBell(page, wrongBell);
      await sleep(250);
      if (info.difficulty === 'lv1' || info.mode === 'assist') {
        await sleep(500);
        checks.hint_flash_correct = await page.evaluate(i => document.querySelector(`.bm-bell[data-bell="${i}"]`).classList.contains('hintlit'), d.expected[0]);
      }
      const d2 = await waitPhase(page, 'show', 5000);
      checks.wrong_life_minus_1 = d2.lives === lv0 - 1;
      checks.wrong_replays_same_round = d2.shows === s0 + 1 && d2.len === len0;
      continue;
    }
    // 3) 두 번째 라운드 입력 중 일시정지 → 계속하기 → 같은 라운드 다시 보여주기
    if (!didPause) {
      didPause = true;
      const s0 = d.shows, len0 = d.len;
      await page.evaluate(() => { Object.defineProperty(document, 'hidden', { configurable: true, get: () => true }); document.dispatchEvent(new Event('visibilitychange')); });
      await page.waitForSelector('#pause-overlay:not([hidden])', { timeout: 3000 });
      await page.evaluate(() => { Object.defineProperty(document, 'hidden', { configurable: true, get: () => false }); });
      await page.click('#btn-resume');
      await sleep(150);
      const d3 = await dbg(page);
      checks.pause_replays_round = d3.phase === 'show' && d3.shows === s0 + 1 && d3.len === len0;
      continue;
    }
    // 정상 입력: 보통 아이 속도(0.45~0.8초 간격)
    for (const b of d.expected) {
      await sleep(450 + Math.random() * 350);
      await tapBell(page, b);
    }
    await sleep(200);
  }
  checks.muted_whole_game = (await page.evaluate(() => localStorage.getItem('xmas_bell_mute'))) === '1';
  await page.evaluate(() => localStorage.removeItem('xmas_bell_mute'));
  return { checks };
};
