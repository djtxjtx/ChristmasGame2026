// v4.10.6 엉덩이 털기: 태그 없이 열면 안내 → 두 명이 찍으면 바로 짝 → 게임 시작, 다음 두 명은 [왔어요! 시작하기]
const { chromium } = require('playwright');
const base = process.argv[2], shot = process.argv[3];
(async () => {
  const H = { 'X-CG': '1' }, o = { errors: [], overflow: {} };
  const b = await chromium.launch();
  const post = async (c, url, data) => (await c.request.post(base + url, { headers: H, data: data || {} })).json();
  const UA = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';
  try {
    const adm = await b.newContext();
    await post(adm, '/api/admin/setup', { password: 'teacher123', password2: 'teacher123' });
    await post(adm, '/api/admin/login', { password: 'teacher123' });
    const S = [];
    for (const name of ['학생가', '학생나', '학생다', '학생라']) {
      const c = await b.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, deviceScaleFactor: 2, userAgent: UA });
      const p = await c.newPage(); p.on('pageerror', e => o.errors.push(name + ' ' + e)); S.push(p);
      if (name === '학생가') {                          // 처음 온 학생: 태그 → 로그인 → 회원가입 → 다시 그 게임
        await p.goto(base + '/t/BOARD08');
        await p.click('#join-link');
        await p.waitForSelector('[data-grade]');
        await p.fill('#name', name); await p.click('[data-grade="초4"]'); await p.fill('#pin', '1111'); await p.click('#go');
        await p.waitForURL('**/station/**');
        await p.waitForFunction(() => document.getElementById('act').innerText.includes('짝을 기다리고'));
        o.signup = p.url();
      } else await post(c, '/api/signup', { name, grade: '초4', pin: '1111' });
    }
    const text = i => S[i].locator('#act').innerText();
    await S[1].goto(base + '/station/st_swing');
    await S[1].waitForSelector('#tag-guide');
    o.guide = await text(1);
    for (const w of [320, 390, 430]) { await S[1].setViewportSize({ width: w, height: 844 }); o.overflow[w] = await S[1].evaluate(() => document.documentElement.scrollWidth) - w; }
    await S[1].setViewportSize({ width: 390, height: 844 });
    await S[1].screenshot({ path: shot + '/tag_guide.png' });
    await S[1].goto(base + '/t/BOARD08');
    for (const i of [0, 1]) await S[i].waitForFunction(() => document.getElementById('act').innerText.includes('게임 시작하기'));
    o.pair = await text(0);
    await S[0].screenshot({ path: shot + '/pair.png' });
    for (const i of [2, 3]) { await S[i].goto(base + '/t/BOARD08'); await S[i].waitForFunction(() => /줄 \d/.test(document.getElementById('act').innerText)); }
    const m = (await (await adm.request.get(base + '/api/manage/st_swing')).json()).playing[0];
    await post(adm, '/api/manage/st_swing/result', { match_id: m.match_id, outcomes: { [m.people[0].student_id]: 'win', [m.people[1].student_id]: 'lose' } });
    for (const i of [2, 3]) await S[i].getByRole('button', { name: '왔어요! 시작하기' }).click();
    await S[2].waitForFunction(() => document.getElementById('act').innerText.includes('게임 시작하기'));
    o.next = await text(2);
  } catch (e) { o.fatal = String(e); }
  console.log(JSON.stringify(o));
  await b.close();
})();
