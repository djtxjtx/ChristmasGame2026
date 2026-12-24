/* 크리스마스 스탬프 투어 지도. 게임 수·이름·위치는 모두 서버 데이터에서 온다(개수 고정 없음). */
(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  var prevDone = null, games = [], allShown = false;
  try { prevDone = JSON.parse(sessionStorage.getItem('xmas_done') || 'null'); } catch (e) { prevDone = null; }
  try { $('lowfx').checked = localStorage.getItem('xmas_lowfx') === '1'; } catch (e) { }
  $('lowfx').onchange = function () { try { localStorage.setItem('xmas_lowfx', this.checked ? '1' : '0'); } catch (e) { } document.documentElement.classList.toggle('px-lowfx', this.checked); };

  function render(d) {
    $('who').textContent = '🎅 ' + d.me.name;
    $('coins').textContent = '🪙 ' + XC.coinText(d.me);
    $('stars').textContent = '⭐ ' + d.me.stars;
    if (d.event_name) $('event-name').textContent = d.event_name;
    $('done').textContent = d.progress.completed + '/' + d.progress.total;
    $('left').textContent = d.progress.remaining;
    $('rank').textContent = d.rank ? d.rank + '위' : '-';
    // v3.4 학년대 순위 (예: 초등 저학년 3위). 학년대가 없으면 전체 순위
    var rb = d.rank_band, rl = $('rank').nextElementSibling;
    if (rb && rb.rank) { $('rank').textContent = rb.rank + '위'; if (rl) rl.textContent = rb.group_name + ' 순위'; $('rank').parentNode.setAttribute('aria-label', rb.group_name + ' ' + rb.rank + '위'); }
    if (!d.rank) $('nav-rank').hidden = false;
    $('bar').style.width = d.progress.rate + '%';
    $('mode-note').textContent = d.mode === 'tour' ? '📱 학원 곳곳의 NFC 태그를 찾아 스마트폰을 대면 미션이 열려요!' :
      d.mode === 'ordered' ? '🧭 정해진 순서대로 미션을 진행해요.' : '🎮 원하는 미션을 골라 도전하세요!';
    // v3.6: 행사 시간 제한 없음(시간 표시 없음). 선생님이 [행사 종료]를 누른 뒤에만 안내
    var ev = d.event || {}, eb = $('event-banner');
    if (eb) { eb.hidden = !ev.ended; eb.textContent = ev.ended ? (XC.shopOn ? '🎁 ' : '🏆 ') + ev.ended_msg : ''; }
    games = d.games;
    // 붐비지 않는 미션 안내: 추천 문구(서버 계산, 혼잡도는 서버에서 30초마다 갱신)
    var rec = d.recommend || null, recEl = $('crowd-rec');
    if (recEl) { recEl.hidden = !rec; recEl.textContent = rec ? '✨ ' + rec.text : ''; }
    var grid = $('grid'); grid.textContent = '';
    // 관리자가 모든 게임의 지도 위치를 지정했다면 그 위치에, 아니면 게임 수에 맞춰 자동 배치(격자)
    var freePos = games.length > 0 && games.every(function (g) { return g.map_x !== null && g.map_y !== null; });
    $('map').classList.toggle('free-pos', freePos);
    var doneIds = [];
    games.forEach(function (g) {
      var a = XC.el('a', 'mission' + (g.done ? ' done' : '') + (!g.playable && !g.done ? ' locked' : ''));
      a.href = '/play/' + encodeURIComponent(g.id);
      if (freePos) { a.style.left = g.map_x + '%'; a.style.top = g.map_y + '%'; }
      var ico = XC.el('div', 'ico');
      if (g.icon_url) { var im = new Image(); im.alt = ''; im.src = g.icon_url; im.onerror = function () { im.remove(); ico.textContent = g.icon_emoji || '🎄'; }; ico.appendChild(im); }
      else ico.textContent = g.icon_emoji || '🎄';
      a.appendChild(ico);
      a.appendChild(XC.el('div', 'nm', g.name));
      if (g.crowd) a.appendChild(XC.el('div', 'crowd crowd-' + g.crowd.level, g.crowd.emoji + ' ' + g.crowd.label));
      if (rec && rec.game_id === g.id && !g.done) a.classList.add('recommended');
      if (g.done) {
        doneIds.push(g.id);
        a.appendChild(XC.el('div', 'stars', '★★★'.slice(0, g.stars) + '☆☆☆'.slice(0, 3 - g.stars)));
        var stamp = XC.el('div', 'stamp', '완료');
        if (prevDone && prevDone.indexOf(g.id) < 0) stamp.classList.add('anim');   // 새로 완료한 미션만 스탬프 애니메이션
        a.appendChild(stamp);
      } else {
        a.appendChild(XC.el('div', 'st', g.paused ? '잠시 쉬는 중' : g.playable ? '도전 가능!' : (d.mode === 'tour' ? '🔍 태그 찾기' : '🔒 잠김')));
      }
      a.addEventListener('click', function (e) {
        e.preventDefault(); showDetail(g, d.mode);
      });
      grid.appendChild(a);
    });
    // v4.10.8 선생님이 확인하는 미션(코스튬 등). 게임 위치를 직접 정한 지도에서는 겹치지 않게 아래 칸에 보인다
    var tms = d.teacher_missions || [], tmGrid = freePos ? $('grid-extra') : grid;
    $('grid-extra').textContent = ''; $('map-extra').hidden = !(freePos && tms.length);
    tms.forEach(function (m) {
      var b = XC.el('a', 'mission' + (m.done ? ' done' : ''));
      b.href = '#detail'; b.setAttribute('data-teacher-mission', m.id);
      b.appendChild(XC.el('div', 'ico', m.icon_emoji));
      b.appendChild(XC.el('div', 'nm', m.name));
      b.appendChild(XC.el('div', 'st', '🪙 +' + m.coins));
      if (m.done) {
        doneIds.push('tm:' + m.id);
        var s = XC.el('div', 'stamp', '완료');
        if (prevDone && prevDone.indexOf('tm:' + m.id) < 0) s.classList.add('anim');
        b.appendChild(s);
      }
      b.addEventListener('click', function (e) {
        e.preventDefault();
        openDetail(m.icon_emoji + ' ' + m.name, m.done ? ['✅ 완료한 미션이에요! 코인 ' + m.coins + '개를 받았어요.']
          : [m.description, '🎅 선생님이 확인하면 코인 ' + m.coins + '개를 바로 받아요.'], null);
      });
      tmGrid.appendChild(b);
    });
    try { sessionStorage.setItem('xmas_done', JSON.stringify(doneIds)); } catch (e) { }
    if (d.progress.all_complete && !allShown) {
      var seen = false; try { seen = sessionStorage.getItem('xmas_allclear') === '1'; } catch (e) { }
      if (!seen) { allShown = true; $('allclear').hidden = false; XC.loadPromo($('allclear')); try { sessionStorage.setItem('xmas_allclear', '1'); } catch (e) { } }
    }
    showNotices(d.notifications || []);
  }

  function showDetail(g, mode) {
    var lines = [];
    if (g.done) lines.push('✅ 완료한 미션이에요! (별 ' + g.stars + '개)' + (g.playable ? ' 다시 도전해서 기록을 올릴 수 있어요.' : ''));
    if (!g.playable && g.reason) lines.push(g.reason);
    if (g.crowd) lines.push('👥 지금 혼잡도: ' + g.crowd.emoji + ' ' + g.crowd.label);
    if (g.location) lines.push('📍 설치 장소: ' + g.location);
    if (g.hint) lines.push('💡 힌트: ' + g.hint);
    // NFC 투어 모드에서 아직 태그를 찾지 않은 게임은 시작 버튼 비활성
    openDetail((g.icon_emoji || '') + ' ' + g.name, lines, g.playable ? '/play/' + encodeURIComponent(g.id) : null);
  }
  function openDetail(title, lines, href) {
    $('d-name').textContent = title;
    $('d-body').textContent = lines.filter(Boolean).join('\n');
    var go = $('d-go');
    go.hidden = !href;
    if (href) go.href = href;
    $('detail').hidden = false;
    $('detail').scrollIntoView({ behavior: 'smooth', block: 'center' });
  }
  $('d-close').onclick = function () { $('detail').hidden = true; };
  $('ac-close').onclick = function () { $('allclear').hidden = true; };

  function showNotices(list) { XC.showNotices($('notices'), list); }

  function load() {
    return XC.api('GET', '/api/map').then(function (d) {
      if (d.login_required) { location.href = '/login?next=/map'; return; }
      if (d.ok) render(d);
    }).catch(function () { XC.toast('서버에 연결할 수 없어요. Wi-Fi를 확인해 주세요.'); });
  }
  load().then(function () { XC.loadPromo(document.querySelector('.wrap')); });
  if (XC.qs('joined')) XC.toast('이미 로그인되어 있어요!');
  if (XC.qs('welcome')) {
    XC.toast('가입 완료! 메리 크리스마스 🎄');
    var nfcOk = false; try { nfcOk = localStorage.getItem('xmas_nfc_ok') === '1'; } catch (e) { }
    if (!nfcOk) setTimeout(XC.showNfcGuide, 900);
  }
  $('nfc-help').onclick = XC.showNfcGuide;
  // 승인 알림·코인 변화 실시간 반영 (보이는 동안 15초 간격)
  setInterval(function () { if (!document.hidden) load(); }, 15000);
  document.addEventListener('visibilitychange', function () { if (!document.hidden) load(); });
  $('logout').onclick = function () { if (confirm('로그아웃할까요?')) XC.api('POST', '/api/logout', {}).then(function () { location.href = '/login'; }); };
})();
