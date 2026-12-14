/* 봇 예시(샘플 게임): 보이는 별을 누른다. play 가 끝나지 않아도 실행기가 결과 화면을 기다린다. */
module.exports.play = async function (page, info) {
  const end = Date.now() + 30000;
  while (Date.now() < end) {
    if (await page.$('#screen-result:not([hidden])')) break;
    const s = await page.$('.tstar');
    if (s) { try { await s.tap({ timeout: 300 }); } catch (e) { } }
    await page.waitForTimeout(250);
  }
  return { checks: {} };
};
