/* v34 학년대별 랭킹 화면 검사 (실제 서버 + Chromium 에뮬레이션). 결과 JSON 한 줄 출력.
 * 사용: node tests/ui/v34_rank_check.js http://127.0.0.1:8161
 *  - 학생 /ranking: 320·375·430px 에서 탭 [내 학년대][학년대…][전체], 터치 48px, 가로 넘침 없음, 학년대가 많으면 탭만 가로 스크롤
 *  - 학생 /map: '초등 저학년 순위' + N위
 *  - 결과 화면: 게임으로 학년대 순위가 오르면 '순위가 N계단 올랐어요!'
 *  - 교실 /board (1280×720): (가) 학년대 칸 같은 크기·빈 학년대 '아직 기록이 없어요' (나) 10초마다 바뀜 (다) 전체
 *  - 관리자: 대시보드 학년대 현황, 학생 관리 학년대 필터, 설정 '랭킹 학년대' 편집·저장
 * ※ 에뮬레이션입니다. 실제 스마트폰·교실 TV 로는 확인하지 않았습니다. */
const { chromium, request } = require('playwright');
const BASE = process.argv[2] || 'http://127.0.0.1:8161', PW = 'teacher123';
const H = { 'X-CG': '1' };
const DEFAULT = [
  { key: 'g1', name: '초등 저학년', grades: ['초1', '초2', '초3'] }, { key: 'g2', name: '초등 고학년', grades: ['초4', '초5', '초6'] },
  { key: 'g3', name: '중학생', grades: ['중1', '중2', '중3'] }, { key: 'g4', name: '고등학생', grades: ['고1', '고2', '고3'] }];
const MANY = [
  { name: '초1반', grades: ['초1'] }, { name: '초2반', grades: ['초2'] }, { name: '초3반', grades: ['초3'] }, { name: '초4반', grades: ['초4'] },
  { name: '초5반', grades: ['초5'] }, { name: '초6반', grades: ['초6'] }, { name: '중학생', grades: ['중1', '중2', '중3'] }, { name: '고등학생', grades: ['고1', '고2', '고3'] }];

(async () => {
  const b = await chromium.launch();
  const out = { errors: [], student: [], board: {}, admin: {} };
  const watch = p => { p.on('pageerror', e => out.errors.push(e.message)); p.on('console', m => { if (m.type() === 'error' && !/favicon/.test(m.text())) out.errors.push(m.text()); }); p.on('dialog', d => d.accept()); };

  // ---------- 관리자 준비
  const actx = await b.newContext({ viewport: { width: 1280, height: 800 } });
  const ap = await actx.newPage(); watch(ap);
  await ap.request.post(BASE + '/api/admin/setup', { data: { password: PW } });
  if (!(await (await ap.request.post(BASE + '/api/admin/login', { data: { password: PW } })).json()).ok) throw new Error('admin login failed');
  const apost = async (url, data) => (await ap.request.post(BASE + url, { data, headers: H })).json();
  await apost('/api/admin/settings', { mode: 'free' });
  const gs = await apost('/api/admin/games/g_sample/state', { active: true, confirm: true });
  if (!gs.ok) throw new Error('sample enable: ' + JSON.stringify(gs));
  await apost('/api/admin/rank_groups', { groups: DEFAULT, board_mode: 'bands' });

  // ---------- 학생들 (중학생 학년대는 비워 둔다 → 빈 학년대 표시)
  const others = [['앞사람일', '초1', 5], ['앞사람이', '초3', 20], ['고학년생', '초5', 40], ['고등학생', '고2', 70], ['고등동점', '고3', 70]];
  for (const [name, grade] of others) {
    const rc = await request.newContext();
    const r = await (await rc.post(BASE + '/api/signup', { data: { name, grade, pin: '1234' } })).json();
    if (!r.ok) throw new Error('signup ' + name + ': ' + JSON.stringify(r));
    await rc.dispose();
  }
  const sctx = await b.newContext({ viewport: { width: 360, height: 740 }, hasTouch: true, isMobile: true });
  const sp = await sctx.newPage(); watch(sp);
  const su = await (await sp.request.post(BASE + '/api/signup', { data: { name: '도전자', grade: '초2', pin: '1234' } })).json();
  if (!su.ok) throw new Error('signup me ' + JSON.stringify(su));
  const ids = {}; ((await (await ap.request.get(BASE + '/api/admin/students')).json()).students).forEach(s => { ids[s.name] = s.id; });
  let k = 0;
  for (const [name, , coins] of others) {
    const r = await apost('/api/admin/awards', { student_ids: [ids[name]], coins, stars: 0, activity: '준비', request_key: 'v34ui' + Date.now() + (k++) });
    if (!r.ok) throw new Error('award ' + JSON.stringify(r));
  }

  // ---------- 학생 랭킹 화면: 폭별
  async function rankingCheck(width) {
    await sp.setViewportSize({ width, height: 740 });
    await sp.goto(BASE + '/ranking');
    await sp.waitForSelector('#rank-tabs .rank-tab');
    await sp.waitForTimeout(200);
    const r = await sp.evaluate(() => {
      const tabs = [...document.querySelectorAll('#rank-tabs .rank-tab')];
      const box = document.getElementById('rank-tabs');
      return {
        tabs: tabs.map(t => t.textContent), selected: tabs.filter(t => t.getAttribute('aria-selected') === 'true').map(t => t.textContent),
        minTabH: Math.min(...tabs.map(t => t.getBoundingClientRect().height)),
        noHScroll: document.documentElement.scrollWidth <= innerWidth, tabsScroll: box.scrollWidth > box.clientWidth,
        rows: [...document.querySelectorAll('#rows tr')].map(tr => tr.textContent), me: (document.querySelector('#rows tr.me') || {}).textContent || '',
        title: document.getElementById('band-title').textContent, sub: document.getElementById('sub').textContent
      };
    });
    await sp.click('#rank-tabs .rank-tab[data-tab="all"]');
    await sp.waitForTimeout(150);
    r.allRows = await sp.evaluate(() => document.querySelectorAll('#rows tr').length);
    r.allSelected = await sp.evaluate(() => document.querySelector('#rank-tabs .rank-tab[aria-selected="true"]').textContent);
    await sp.click('#rank-tabs .rank-tab[data-tab="g3"]');
    await sp.waitForTimeout(150);
    r.emptyBand = await sp.evaluate(() => { const e = document.getElementById('empty'); return e.hidden ? '' : e.textContent; });
    r.width = width;
    return r;
  }
  for (const w of [320, 375, 430]) out.student.push(await rankingCheck(w));
  // 학년대가 많을 때(8개) → 탭만 가로 스크롤
  await apost('/api/admin/rank_groups', { groups: MANY });
  for (const w of [320, 430]) {
    await sp.setViewportSize({ width: w, height: 740 });
    await sp.goto(BASE + '/ranking');
    await sp.waitForSelector('#rank-tabs .rank-tab');
    out.student.push(Object.assign({ width: w, many: true }, await sp.evaluate(() => {
      const box = document.getElementById('rank-tabs'), tabs = [...box.querySelectorAll('.rank-tab')];
      return { tabs: tabs.map(t => t.textContent), tabsScroll: box.scrollWidth > box.clientWidth, noHScroll: document.documentElement.scrollWidth <= innerWidth,
        minTabH: Math.min(...tabs.map(t => t.getBoundingClientRect().height)), selected: tabs.filter(t => t.getAttribute('aria-selected') === 'true').map(t => t.textContent) };
    })));
  }
  await apost('/api/admin/rank_groups', { groups: DEFAULT });

  // ---------- 지도 상단
  await sp.setViewportSize({ width: 320, height: 740 });
  await sp.goto(BASE + '/map');
  await sp.waitForFunction(() => document.getElementById('rank').textContent !== '-');
  out.map = await sp.evaluate(() => ({ rank: document.getElementById('rank').textContent, label: document.getElementById('rank').nextElementSibling.textContent,
    noHScroll: document.documentElement.scrollWidth <= innerWidth }));

  // ---------- 결과 화면: 순위 상승 메시지 (실제 게임 화면으로 샘플 게임 완주)
  await sp.setViewportSize({ width: 360, height: 740 });
  await sp.goto(BASE + '/play/g_sample');
  await sp.waitForSelector('#btn-start:not([disabled])', { timeout: 15000 });
  await sp.click('#btn-start');
  const end = Date.now() + 60000;
  while (Date.now() < end) {
    if (await sp.$('#screen-result:not([hidden])')) break;
    const s = await sp.$('.tstar');
    if (s) { try { await s.tap({ timeout: 300 }); } catch (e) { } }
    await sp.waitForTimeout(250);
  }
  await sp.waitForSelector('#screen-result:not([hidden])', { timeout: 60000 });
  out.result = await sp.evaluate(() => {
    const e = document.getElementById('res-rankup');
    return { coins: document.getElementById('res-coins').textContent, rankup: e && !e.hidden ? e.textContent : '', noHScroll: document.documentElement.scrollWidth <= innerWidth };
  });

  // ---------- 교실 화면 1280×720
  const bctx = await b.newContext({ viewport: { width: 1280, height: 720 } });
  const bp = await bctx.newPage(); watch(bp);
  async function boardState() {
    return bp.evaluate(() => {
      const cells = [...document.querySelectorAll('.band-cell')].map(c => { const r = c.getBoundingClientRect(); return { w: Math.round(r.width), h: Math.round(r.height), top: Math.round(r.top), bottom: Math.round(r.bottom), band: c.getAttribute('data-band'), text: c.textContent, rows: c.querySelectorAll('li').length }; });
      const slot = document.querySelector('.promo-slot[data-slot="ranking_board"]');
      const grid = document.getElementById('band-grid'), card = document.getElementById('rows').closest('.card');
      return {
        mode: document.body.getAttribute('data-mode'), cells, gridVisible: !grid.hidden, cardVisible: !card.hidden,
        noHScroll: document.documentElement.scrollWidth <= innerWidth, scrollH: document.documentElement.scrollHeight,
        overflowCells: [...document.querySelectorAll('.band-cell')].filter(c => c.scrollHeight > c.clientHeight + 1 || c.scrollWidth > c.clientWidth + 1).length,
        slotAfter: !!slot && !!(grid.compareDocumentPosition(slot) & Node.DOCUMENT_POSITION_FOLLOWING) && !!(card.compareDocumentPosition(slot) & Node.DOCUMENT_POSITION_FOLLOWING),
        title: document.getElementById('band-title').hidden ? '' : document.getElementById('band-title').textContent,
        rows: [...document.querySelectorAll('#rows tr')].map(tr => tr.textContent), empty: document.getElementById('empty').hidden ? '' : document.getElementById('empty').textContent
      };
    });
  }
  await apost('/api/admin/rank_groups', { board_mode: 'bands' });
  await bp.goto(BASE + '/board'); await bp.waitForSelector('.band-cell'); await bp.waitForTimeout(300);
  out.board.bands = await boardState();
  if (process.env.V34_SHOT) await bp.screenshot({ path: process.env.V34_SHOT });
  // 학년대 6개여도 칸 크기는 같다
  await apost('/api/admin/rank_groups', { groups: DEFAULT.concat([{ name: '특별반', grades: [] }, { name: '선생님반', grades: [] }]) });
  await bp.reload(); await bp.waitForSelector('.band-cell'); await bp.waitForTimeout(300);
  out.board.bands6 = await boardState();
  await apost('/api/admin/rank_groups', { groups: DEFAULT, board_mode: 'rotate' });
  await bp.reload(); await bp.waitForSelector('#band-title:not([hidden])'); await bp.waitForTimeout(300);
  out.board.rotate = await boardState();
  await bp.waitForTimeout(10600);
  out.board.rotate2 = await boardState();
  await bp.waitForTimeout(10300);
  out.board.rotate3 = await boardState();
  await apost('/api/admin/rank_groups', { board_mode: 'all' });
  await bp.reload(); await bp.waitForSelector('#rows tr'); await bp.waitForTimeout(300);
  out.board.all = await boardState();
  await apost('/api/admin/rank_groups', { board_mode: 'bands' });

  // ---------- 관리자 화면
  await actx.addInitScript(() => { try { const t = sessionStorage.getItem('v34tab'); if (t) localStorage.setItem('xmas_admin_tab', t); } catch (e) { } });
  async function openTab(t) {
    await ap.goto(BASE + '/admin'); await ap.evaluate(t => { localStorage.setItem('xmas_admin_tab', t); }, t); await ap.goto(BASE + '/admin');
  }
  await openTab('dash');
  await ap.waitForSelector('#rank-band-panel tr[data-band]');
  out.admin.dash = await ap.evaluate(() => ({
    rows: [...document.querySelectorAll('#rank-band-panel tr[data-band]')].map(tr => [...tr.children].map(td => td.textContent)),
    csv: !!document.querySelector('#rank-band-panel a[data-rank-export="csv"]'), xlsx: !!document.querySelector('#rank-band-panel a[data-rank-export="xlsx"]')
  }));
  await openTab('students');
  await ap.waitForSelector('#band-filter option[value="g4"]', { state: 'attached' });
  await ap.waitForSelector('select[aria-label$=" 학년"]');
  const before = await ap.evaluate(() => document.querySelectorAll('select[aria-label$=" 학년"]').length);
  await ap.selectOption('#band-filter', 'g4');
  await ap.waitForTimeout(150);
  const g4 = await ap.evaluate(() => [...document.querySelectorAll('select[aria-label$=" 학년"]')].map(s => s.value));
  await ap.selectOption('#band-filter', 'g3');
  await ap.waitForTimeout(150);
  const g3 = await ap.evaluate(() => document.querySelectorAll('select[aria-label$=" 학년"]').length);
  out.admin.students = { before, g4, g3 };
  await openTab('settings');
  await ap.waitForSelector('#rank-groups-panel tbody tr');
  const rowsBefore = await ap.evaluate(() => document.querySelectorAll('#rank-groups-panel tbody tr').length);
  // 새 학년대 추가: 이름 입력, 고3 체크 → 고등학생에서 자동으로 빠짐, 저장
  await ap.click('#rank-groups-panel button:has-text("+ 학년대 추가")');
  const last = '#rank-groups-panel tbody tr:last-child';
  await ap.fill(last + ' input[type=text]', '수험생');
  await ap.check(last + ' input[data-grade="고3"]');
  const moved = await ap.evaluate(() => [...document.querySelectorAll('#rank-groups-panel tbody tr')][3].querySelector('input[data-grade="고3"]').checked);
  // 중1 을 빼면 '학년대 없음' 보고
  await ap.uncheck('#rank-groups-panel tbody tr:nth-child(3) input[data-grade="중1"]');
  const report = await ap.textContent('#rank-unassigned');
  await ap.selectOption('#rank-board-mode', 'rotate');
  await ap.click('#rank-groups-save');
  await ap.waitForTimeout(400);
  const saved = await (await ap.request.get(BASE + '/api/admin/rank_groups')).json();
  out.admin.settings = { rowsBefore, moved, report, groups: saved.groups, board_mode: saved.board_mode };
  // 학생 화면에 바로 반영
  await sp.goto(BASE + '/ranking'); await sp.waitForSelector('#rank-tabs .rank-tab');
  out.admin.studentTabsAfter = await sp.evaluate(() => [...document.querySelectorAll('#rank-tabs .rank-tab')].map(t => t.textContent));

  console.log(JSON.stringify(out));
  if (process.env.V34_DUMP) require('fs').writeFileSync(process.env.V34_DUMP, JSON.stringify(out, null, 1));
  await b.close();
})().catch(e => { console.log(JSON.stringify({ fatal: String(e && e.stack || e) })); process.exit(2); });
