/* v35 붐비지 않는 미션 안내 — 미션 지도(320px·430px)에 혼잡도 배지(🟢 여유/🟡 보통/🔴 붐빔)와 추천 문구가
 * 가로 넘침 없이 보이는지 검사. 결과 JSON 한 줄 출력. 사용: node tests/ui/v35_crowd_map.js http://127.0.0.1:8171 */
const { chromium, request } = require('playwright');
const BASE = process.argv[2] || 'http://127.0.0.1:8171', PW = 'teacher123';
const NAMES = ['김가람', '김나래', '김다솜', '김라온', '김마루', '김바다', '김사랑', '김아라', '김자람', '김차미'];
(async () => {
  const out = { errors: [], views: [] };
  const b = await chromium.launch();
  try {
    const adm = await request.newContext({ baseURL: BASE, extraHTTPHeaders: { 'X-CG': '1' } });
    await adm.post('/api/admin/setup', { data: { password: PW } });
    await adm.post('/api/admin/login', { data: { password: PW } });
    await adm.post('/api/admin/settings', { data: { mode: 'free', crowd_free_max: 2, crowd_busy_min: 6 } });
    const games = (await (await adm.get('/api/admin/games')).json()).games.filter(g => g.active && !g.archived);
    const tags = (await (await adm.get('/api/admin/tags')).json()).tags;
    const tagOf = gid => (tags.find(t => t.game_id === gid && t.kind === 'GAME') || {}).code;
    if (tags.find(t => t.code === tagOf(games[2].id))) await adm.post('/api/admin/tags/' + tagOf(games[2].id), { data: { location: '2층 라운지 창가 쪽 긴 복도 끝' } });
    // 첫 미션: 6명 플레이(붐빔) / 두 번째 미션: 3명 태그(보통) / 나머지: 여유
    for (let i = 0; i < 9; i++) {
      const s = await request.newContext({ baseURL: BASE });
      const r = await (await s.post('/api/signup', { data: { name: NAMES[i], grade: '초3', pin: '1234' } })).json();
      if (!r.ok) out.errors.push('signup ' + JSON.stringify(r));
      if (i < 6) {
        const st = await (await s.post('/api/session/start', { data: { game_id: games[0].id } })).json();
        if (!st.ok) out.errors.push('start ' + JSON.stringify(st));
      } else {
        await s.get('/t/' + tagOf(games[1].id), { maxRedirects: 0 });
      }
    }
    for (const w of [320, 375, 430]) {
      const ctx = await b.newContext({ viewport: { width: w, height: 740 }, hasTouch: true, isMobile: true });
      const p = await ctx.newPage();
      p.on('pageerror', e => out.errors.push(e.message));
      await p.request.post(BASE + '/api/signup', { data: { name: ['이보람', '이새봄', '이한별'][[320, 375, 430].indexOf(w)], grade: '초3', pin: '1234' } });
      await p.goto(BASE + '/map');
      await p.waitForSelector('.mission .crowd');
      const r = await p.evaluate(() => {
        const ms = [...document.querySelectorAll('.mission:not([data-teacher-mission])')];
        const badges = ms.map(m => m.querySelector('.crowd'));
        const inside = ms.every((m, i) => {
          const a = m.getBoundingClientRect(), c = badges[i] && badges[i].getBoundingClientRect();
          return c && c.left >= a.left - 0.5 && c.right <= a.right + 0.5 && c.top >= a.top - 0.5 && c.bottom <= a.bottom + 0.5;
        });
        const grid = document.getElementById('grid').getBoundingClientRect();
        const rec = document.getElementById('crowd-rec');
        return {
          missions: ms.length, withBadge: badges.filter(Boolean).length,
          labels: [...new Set(badges.filter(Boolean).map(x => x.textContent))],
          badgesInside: inside,
          gridInside: grid.left >= 0 && grid.right <= innerWidth,
          noHScroll: document.documentElement.scrollWidth <= innerWidth && document.body.scrollWidth <= innerWidth,
          recShown: !!rec && !rec.hidden && rec.getBoundingClientRect().right <= innerWidth, recText: rec ? rec.textContent : '',
          recommendedCards: document.querySelectorAll('.mission.recommended').length,
          ellipsis: badges.filter(Boolean).every(x => x.scrollWidth <= x.clientWidth + 1)
        };
      });
      r.width = w;
      out.views.push(r);
      if (w === 320 && process.env.CROWD_SHOT) await p.screenshot({ path: process.env.CROWD_SHOT, fullPage: true }).catch(() => {});
      await ctx.close();
    }
  } catch (e) {
    out.fatal = String(e && e.stack || e);
  }
  await b.close();
  console.log(JSON.stringify(out));
})();
