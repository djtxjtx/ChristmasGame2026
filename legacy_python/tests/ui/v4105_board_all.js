// v4.10.5 모든 학생 랭킹(/board/all) 화면 시험. 결과 JSON 한 줄.
const { chromium } = require('playwright');
const [BASE, SHOT] = process.argv.slice(2);
(async () => {
  const out = { errors: [] };
  const b = await chromium.launch();
  try {
    const state = p => p.evaluate(() => {
      const li = [...document.querySelectorAll('#list li')], card = document.querySelector('.ba-card').getBoundingClientRect();
      return {
        names: li.map(x => x.querySelector('.n').textContent),
        pages: document.getElementById('pager').hidden ? 1 : +document.getElementById('page').textContent.split('/')[1],
        // 이름이 잘리거나 줄이 상자 밖으로 나가면 안 된다
        clipped: li.filter(x => { const n = x.querySelector('.n'), r = x.getBoundingClientRect(); return n.scrollWidth > n.clientWidth + 1 || x.scrollWidth > x.clientWidth + 1 || r.bottom > card.bottom || r.right > card.right; }).length,
        fits: document.documentElement.scrollHeight <= innerHeight, noHScroll: document.documentElement.scrollWidth <= innerWidth
      };
    });
    for (const [w, h] of [[1920, 1080], [1280, 720], [375, 740]]) {
      const p = await b.newPage({ viewport: { width: w, height: h } });
      p.on('pageerror', e => out.errors.push(e.message));
      await p.goto(BASE + '/board/all');
      await p.waitForSelector('#list li');
      await p.waitForTimeout(600);
      const s = await state(p);
      if (SHOT) await p.screenshot({ path: SHOT + '/board_all_' + w + '.png' });
      for (let i = 1; i < s.pages; i++) {
        await p.click('#next');
        const t = await state(p);
        s.names = s.names.concat(t.names); s.clipped += t.clipped; s.fits = s.fits && t.fits;
      }
      out[w + 'x' + h] = s;
      if (w === 1920) {
        const a = await p.textContent('#page');
        await p.waitForTimeout(10500);
        out.auto = [a, await p.textContent('#page')];
      }
      await p.close();
    }
    const c = await b.newContext({ viewport: { width: 1280, height: 800 } });
    await c.request.post(BASE + '/api/admin/setup', { data: { password: 'test1234' } });
    await c.request.post(BASE + '/api/admin/login', { data: { password: 'test1234' } });
    const e = await c.newPage();
    e.on('pageerror', x => out.errors.push(x.message));
    await e.goto(BASE + '/admin');   // 로그인 API 로 들어오면 전문가 화면(쉬운 모드를 열면 비밀번호를 다시 묻는다)
    await e.waitForSelector('#board-links');
    await e.waitForTimeout(500);
    out.expert = await e.$$eval('#board-links a', x => x.map(a => a.getAttribute('href')));
    if (SHOT) await e.screenshot({ path: SHOT + '/expert.png' });
    await e.goto(BASE + '/admin/easy');
    await e.waitForSelector('#board-all');
    if (SHOT) await e.screenshot({ path: SHOT + '/easy.png' });
    const [pop] = await Promise.all([c.waitForEvent('page'), e.click('#board-all')]);
    await pop.waitForLoadState(); out.easy = new URL(pop.url()).pathname;
  } catch (x) { out.fatal = String(x && x.stack || x); }
  await b.close();
  console.log(JSON.stringify(out));
})();
