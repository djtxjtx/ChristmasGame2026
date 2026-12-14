/* 봇: 산타의 선물 받기 (catch_gifts)
 * 보통 아이처럼 플레이: 화면을 누른 채 좌우로 끌어 썰매를 움직인다.
 * - 0.3~0.5초마다 한 번 화면을 보고 판단(반응 지연), 조준 오차 있음, 가끔 멍하니 쉼.
 * - 가장 먼저 내려올 선물 쪽으로 가고, 바로 아래쪽에 석탄·고드름이 있으면 조금 비켜 간다.
 * 게임의 debug=1 읽기 전용 정보(window.__catchGiftsDebug)로 물건 위치를 "본다".
 * 단계(info.difficulty lv1~lv6)가 높을수록 조금 더 빨리 반응하고(학년이 높은 학생), 딴짓을 덜 한다. */
module.exports.play = async function (page, info) {
  const checks = {};
  const rnd = (a, b) => a + Math.random() * (b - a);
  await page.waitForFunction(() => window.__catchGiftsDebug && window.__catchGiftsDebug(), null, { timeout: 10000 });
  let d = await page.evaluate(() => window.__catchGiftsDebug());
  const lv = parseInt(String(info.difficulty || 'lv1').replace('lv', ''), 10) || 1;
  if (lv === 1) {
    // 썰매(받는 판정) 너비가 기본(산타 크기 × 1.24)의 1.5배인지
    checks.wide_sled = Math.abs(d.sledHalf * 2 - d.santaSize * 1.24 * 1.5) < 1;
    checks.wide_sled_px = d.sledHalf * 2 >= 90; // 320px 화면에서도 썰매 폭 90px 이상
  }
  const cy = d.top + d.H * 0.55;
  let x = d.left + d.santaX;
  await page.mouse.move(x, cy);
  await page.mouse.down();
  const until = Date.now() + 120000;
  let maxItems = 0, sawIce = false;
  while (Date.now() < until) {
    await page.waitForTimeout(rnd(340, 540) - (lv - 1) * 25);
    d = await page.evaluate(() => window.__catchGiftsDebug ? window.__catchGiftsDebug() : null);
    if (!d || d.ended) break;
    maxItems = Math.max(maxItems, d.items.length);
    if (d.items.some(it => it.type === 'ice')) sawIce = true;
    if (Math.random() < 0.18 - lv * 0.015) continue; // 잠깐 딴짓
    const line = d.catchTop;
    const goods = d.items.filter(it => (it.type === 'gift' || it.type === 'gold') && it.y < line && it.y > d.H * 0.15);
    const bads = d.items.filter(it => (it.type === 'coal' || it.type === 'ice') && it.y < line + 10 && it.y > line - d.H * 0.3);
    if (!goods.length && !bads.length) continue;
    let tx = d.santaX;
    if (goods.length) {
      goods.sort((a, b) => b.y - a.y);
      tx = goods[0].x;
    }
    // 곧 떨어질 장애물이 목표 근처면 비켜 간다
    for (const b of bads) {
      if (Math.abs(b.x - tx) < d.santaSize * 0.6) tx = b.x + (tx >= b.x ? 1 : -1) * d.santaSize * 0.75;
    }
    tx += rnd(-0.75, 0.75) * d.sledHalf; // 조준 오차
    if (bads.length && Math.random() < 0.04) tx = bads[0].x; // 가끔 석탄을 못 보고 그쪽으로 감(실수)
    tx = Math.max(4, Math.min(d.W - 4, tx));
    const nx = d.left + tx;
    await page.mouse.move(nx, cy + rnd(-8, 8), { steps: 4 });
    x = nx;
  }
  await page.mouse.up();
  checks.items_seen = maxItems > 0;
  checks.coal_only_obstacles = !sawIce;
  return { checks };
};
