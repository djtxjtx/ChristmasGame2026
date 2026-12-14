/* v3.7 관리자: 🙋 도움 요청(대시보드 맨 위 + 메뉴 빨간 배지 + 새 요청 알림음) · 📢 전체 공지(입력·빠른 공지·내리기·기록).
   알림음은 WebAudio 로 직접 만든다(외부 파일 없음). 소리 끄기는 이 컴퓨터(localStorage)에 기억한다.
   글자는 모두 textContent 로만 넣는다(XAdmin.h). 학년대 이름·빠른 공지 문구는 서버 데이터에서 온다. */
(function () {
  'use strict';
  function X() { return window.XAdmin; }
  var MUTE_KEY = 'xmas_admin_help_mute';
  var POLL_SEC = 5;

  function hhmm(t) {
    if (!t) return '-';
    var d = new Date(t * 1000);
    return ('0' + d.getHours()).slice(-2) + ':' + ('0' + d.getMinutes()).slice(-2);
  }
  function ago(t, now) {
    var s = Math.max(0, Math.round((now || Date.now() / 1000) - t));
    return s < 60 ? s + '초 전' : Math.floor(s / 60) + '분 전';
  }
  function muted() { try { return localStorage.getItem(MUTE_KEY) === '1'; } catch (e) { return false; } }
  function setMuted(v) { try { localStorage.setItem(MUTE_KEY, v ? '1' : '0'); } catch (e) { } }

  /* ---------------- 알림음 (WebAudio, 첫 클릭 뒤부터 소리 남 — 브라우저 자동 재생 제한) ---------------- */
  var actx = null;
  function unlockAudio() {
    try {
      if (!actx) actx = new (window.AudioContext || window.webkitAudioContext)();
      if (actx.state === 'suspended') actx.resume();
    } catch (e) { actx = null; }
  }
  document.addEventListener('pointerdown', unlockAudio, true);
  document.addEventListener('keydown', unlockAudio, true);
  function beep() {
    window.XNoticeBeeps = (window.XNoticeBeeps || 0) + 1;   // 자동 테스트용 횟수(실제 소리는 미검증)
    if (muted()) return;
    var a = actx; if (!a || a.state !== 'running') return;
    try {
      [[880, 0], [1175, 0.18], [880, 0.36]].forEach(function (x) {
        var o = a.createOscillator(), g = a.createGain(), t0 = a.currentTime + x[1];
        o.type = 'sine'; o.frequency.value = x[0];
        g.gain.setValueAtTime(0.0001, t0); g.gain.exponentialRampToValueAtTime(0.25, t0 + 0.02); g.gain.exponentialRampToValueAtTime(0.0001, t0 + 0.16);
        o.connect(g); g.connect(a.destination); o.start(t0); o.stop(t0 + 0.17);
      });
    } catch (e) { }
  }

  /* ---------------- 도움 요청: 전역 조회(모든 화면) → 메뉴 배지·알림음·대시보드 패널 ---------------- */
  var data = null, lastId = null, panel = null, polling = false, busy = false;
  function navBadge(n) {
    var b = X() && X().navBtns && X().navBtns.dash;
    if (!b) return;
    var s = b.querySelector('.xn-nav-badge');
    if (!n) { if (s) s.remove(); return; }
    if (!s) { s = document.createElement('span'); s.className = 'badge xn-nav-badge'; s.title = '도움 요청'; b.appendChild(s); }
    s.textContent = '🙋' + n;
  }
  function poll() {
    if (busy || !X()) return;
    busy = true;
    var full = !!(panel && panel.isConnected);
    X().api('GET', '/api/admin/helpreq' + (full ? '' : '?brief=1')).then(function (d) {
      busy = false;
      if (!d || !d.ok) return;
      var newOnes = lastId === null ? [] : d.open.filter(function (r) { return r.id > lastId; });
      lastId = Math.max(lastId || 0, d.latest_id || 0);
      if (full || !data) data = d; else { data.open = d.open; data.open_count = d.open_count; data.now = d.now; }
      navBadge(d.open_count);
      if (newOnes.length) {
        beep();
        X().toast('🙋 새 도움 요청: ' + newOnes.map(function (r) { return r.name + '(' + r.reason_label + ')'; }).join(', '));
      }
      drawPanel();
    }).catch(function () { busy = false; });
  }
  function startPolling() {
    if (polling) return;
    polling = true;
    poll();
    setInterval(function () { if (!document.hidden) poll(); }, POLL_SEC * 1000);
  }
  window.addEventListener('load', function () { if (X()) startPolling(); });

  function act(r, action) {
    X().api('POST', '/api/admin/helpreq/' + r.id, { action: action }).then(function (d) { X().result(d); poll(); });
  }
  function openStudent(name) {
    X().go('students');
    // 학생 관리 화면의 이름 검색칸에 이름을 넣어 그 학생만 보이게 한다(비밀번호 재설정·잠금 해제 등은 그 줄에서).
    var tries = 0;
    (function fill() {
      var q = document.querySelector('#main input[type=search]');
      if (!q) { if (tries++ < 20) setTimeout(fill, 100); return; }
      q.value = name; q.dispatchEvent(new Event('input'));
    })();
  }
  function where(r) {
    if (!r.tag_code) return '최근 태그 기록 없음';
    var place = r.tag_location || r.tag_name || r.tag_code;
    return '📍 ' + place + ' (' + hhmm(r.tag_at) + ' 태그)';
  }
  function drawPanel() {
    if (!panel || !panel.isConnected || !data) return;
    var h = X().h;
    var list = panel.querySelector('.xn-help-list'), cnt = panel.querySelector('.xn-help-count'), hist = panel.querySelector('.xn-help-hist');
    cnt.textContent = data.open_count ? String(data.open_count) + '건' : '없음';
    cnt.className = 'xn-help-count' + (data.open_count ? ' on' : '');
    panel.classList.toggle('has-open', !!data.open_count);
    list.textContent = '';
    if (!data.open.length) list.appendChild(h('p', { cls: 'muted small', style: 'margin:4px 0' }, '지금 도움을 기다리는 학생이 없습니다.'));
    data.open.forEach(function (r) {
      var going = r.status === 'going';
      list.appendChild(h('div', { cls: 'xn-help-row' + (going ? ' going' : ''), 'data-id': r.id },
        h('div', { cls: 'xn-help-who' }, h('b', {}, r.name), ' ', h('span', { cls: 'muted' }, r.grade),
          ' ', h('span', { cls: 'xn-reason-tag' }, r.reason_label), going ? h('span', { cls: 'tag on' }, '🏃 가는 중') : h('span', { cls: 'tag warn' }, '기다리는 중')),
        h('div', { cls: 'xn-help-meta small' }, where(r), ' · 화면: ', r.screen_label, ' · 요청 ', hhmm(r.created_at), ' (', ago(r.created_at, data.now), ')'),
        h('div', { cls: 'row' },
          h('button', { cls: 'xn-going', disabled: going, onclick: function () { act(r, 'going'); } }, '가는 중'),
          h('button', { cls: 'primary xn-resolve', onclick: function () { act(r, 'resolve'); } }, '해결'),
          h('button', { cls: 'xn-student', onclick: function () { openStudent(r.name); } }, '학생 관리 (비밀번호 재설정 등)'))));
    });
    hist.textContent = '';
    var rows = data.history || [];
    var sum = h('summary', {}, '해결된 요청 기록 (' + rows.length + '건)');
    var tb = h('tbody');
    rows.forEach(function (r) {
      tb.appendChild(h('tr', {}, h('td', {}, hhmm(r.created_at)), h('td', {}, r.name + ' ' + r.grade), h('td', {}, r.reason_label),
        h('td', {}, where(r)), h('td', {}, r.screen_label), h('td', {}, hhmm(r.resolved_at))));
    });
    var det = h('details', { cls: 'xn-help-histbox' }, sum,
      rows.length ? h('div', { cls: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, ['요청', '학생', '이유', '마지막 태그 위치', '화면', '해결'].map(function (x) { return h('th', {}, x); }))), tb))
        : h('p', { cls: 'muted small' }, '아직 해결된 요청이 없습니다.'));
    if (hist._open) det.open = true;
    det.addEventListener('toggle', function () { hist._open = det.open; });
    hist.appendChild(det);
  }

  function helpPanel(main) {
    var h = X().h;
    var muteBtn = h('button', { cls: 'xn-mute' });
    function drawMute() { muteBtn.textContent = muted() ? '🔇 알림음 꺼짐' : '🔔 알림음 켜짐'; muteBtn.setAttribute('aria-pressed', muted() ? 'true' : 'false'); }
    muteBtn.onclick = function () { setMuted(!muted()); drawMute(); unlockAudio(); };
    drawMute();
    panel = h('div', { cls: 'panel xn-help-panel', id: 'xn-helpreq' },
      h('div', { cls: 'row xn-help-head' }, h('h3', { style: 'margin:0' }, '🙋 도움 요청 '), h('span', { cls: 'xn-help-count' }, '…'), h('span', { style: 'flex:1' }), muteBtn),
      h('div', { cls: 'xn-help-list' }),
      h('div', { cls: 'xn-help-hist' }));
    main.appendChild(panel);
    drawPanel();
    startPolling();
    poll();
  }

  /* ---------------- 📢 전체 공지 (입력칸은 고정, 아래 '게시 중·기록'만 5초마다 새로고침) ---------------- */
  function announcePanel(main, every) {
    var h = X().h, api = X().api, result = X().result;
    var MAX = 60;
    var text = h('input', { type: 'text', maxlength: MAX, cls: 'xn-ann-text', placeholder: '학생 휴대폰 맨 위에 보일 공지 (60자 이내)' });
    var cnt = h('span', { cls: 'counter xn-ann-count' });
    function upd() { var n = MAX - text.value.length; cnt.textContent = '남은 글자 ' + n + ' / ' + MAX; cnt.classList.toggle('over', n < 0); }
    text.addEventListener('input', upd); upd();
    var target = h('select', { cls: 'xn-ann-target', 'aria-label': '대상' }, h('option', { value: 'all' }, '전체'));
    var dur = h('select', { cls: 'xn-ann-dur', 'aria-label': '게시 시간' },
      h('option', { value: '0' }, '내릴 때까지'), h('option', { value: '60' }, '1분'), h('option', { value: '300' }, '5분'));
    var imp = h('select', { cls: 'xn-ann-imp', 'aria-label': '중요도' }, h('option', { value: '0' }, '일반'), h('option', { value: '1' }, '중요 (진동)'));
    var force = h('input', { type: 'checkbox', cls: 'xn-ann-force', id: 'xn-ann-force' });   // v4.3.3 모든 화면에 강제 표시(기본 끔)
    var placesBox = h('div', { cls: 'xn-places', id: 'xn-places' });   // v4.3.3 공지를 보여줄 화면
    var quick = h('div', { cls: 'row xn-quick' });
    var quickEdit = h('textarea', { cls: 'xn-quick-edit', rows: 4 });
    var liveBox = h('div', { cls: 'xn-ann-live' });
    var sendBtn = h('button', { cls: 'primary xn-ann-send' }, '공지 보내기');
    var clearBtn = h('button', { cls: 'danger xn-ann-clear' }, '공지 내리기');
    sendBtn.onclick = function () {
      var t = text.value.trim();
      if (!t) { alert('공지 내용을 입력하세요.'); text.focus(); return; }
      sendBtn.disabled = true;
      api('POST', '/api/admin/announce', { text: t, target: target.value, duration: +dur.value, important: imp.value === '1', force_all: force.checked }).then(function (d) {
        sendBtn.disabled = false;
        if (result(d, '공지를 보냈습니다.')) { text.value = ''; force.checked = false; upd(); refresh(); }
      }).catch(function () { sendBtn.disabled = false; alert('서버에 연결할 수 없습니다.'); });
    };
    clearBtn.onclick = function () {
      api('POST', '/api/admin/announce/clear', {}).then(function (d) { result(d); refresh(); });
    };
    function drawQuick(list) {
      quick.textContent = '';
      quick.appendChild(h('span', { cls: 'small muted' }, '빠른 공지:'));
      list.forEach(function (q) {
        quick.appendChild(h('button', { cls: 'xn-quick-btn', type: 'button', onclick: function () { text.value = q; upd(); text.focus(); } }, q));
      });
      if (document.activeElement !== quickEdit) quickEdit.value = list.join('\n');
    }
    var bandsSig = '';
    function drawBands(bands) {
      var sig = JSON.stringify(bands);
      if (sig === bandsSig) return;
      bandsSig = sig;
      var cur = target.value;
      target.textContent = '';
      target.appendChild(h('option', { value: 'all' }, '전체'));
      bands.forEach(function (b) { target.appendChild(h('option', { value: b.key }, b.name + (b.grades.length ? ' (' + b.grades.join('·') + ')' : ''))); });
      target.value = bands.some(function (b) { return b.key === cur; }) ? cur : 'all';
    }
    function drawLive(d) {
      liveBox.textContent = '';
      var live = d.live || [];
      liveBox.appendChild(h('h4', { style: 'margin:10px 0 4px' }, '지금 게시 중 (' + live.length + ')'));
      if (!live.length) liveBox.appendChild(h('p', { cls: 'muted small', style: 'margin:0' }, '게시 중인 공지가 없습니다.'));
      live.forEach(function (a) {
        liveBox.appendChild(h('div', { cls: 'xn-ann-row live' + (a.important ? ' important' : ''), 'data-id': a.id },
          h('b', { cls: 'xn-ann-rowtext' }, a.text), ' ', a.force_all ? h('span', { cls: 'tag warn' }, '모든 화면 강제') : null, ' ',
          h('span', { cls: 'small muted' }, '대상 ' + a.target_name + ' · ' + (a.important ? '중요' : '일반') + ' · ' +
            (a.expires_at ? '남은 ' + (a.remaining_sec >= 60 ? Math.floor(a.remaining_sec / 60) + '분 ' : '') + (a.remaining_sec % 60) + '초' : '내릴 때까지')),
          ' ', h('button', { onclick: function () { api('POST', '/api/admin/announce/clear', { id: a.id }).then(function (r) { result(r); refresh(); }); } }, '내리기')));
      });
      var tb = h('tbody');
      (d.history || []).forEach(function (a) {
        var state = a.live ? '게시 중' : a.cleared_at ? '내림 ' + hhmm(a.cleared_at) : '시간 끝';
        tb.appendChild(h('tr', {}, h('td', {}, hhmm(a.created_at)), h('td', { cls: 'xn-hist-text' }, a.text), h('td', {}, a.target_name),
          h('td', {}, a.duration_sec ? a.duration_sec / 60 + '분' : '내릴 때까지'), h('td', {}, a.important ? '중요' : '일반'), h('td', {}, state)));
      });
      liveBox.appendChild(h('details', { cls: 'xn-ann-hist', open: liveBox._histOpen || null, ontoggle: function (e) { liveBox._histOpen = e.target.open; } },
        h('summary', {}, '보낸 공지 기록 (' + (d.history || []).length + '건)'),
        (d.history || []).length ? h('div', { cls: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, ['시각', '공지', '대상', '게시 시간', '중요도', '상태'].map(function (x) { return h('th', {}, x); }))), tb))
          : h('p', { cls: 'muted small' }, '아직 보낸 공지가 없습니다.')));
    }
    function drawPlaces(list) {
      var sig = JSON.stringify(list);
      if (placesBox._sig === sig) return;
      placesBox._sig = sig;
      placesBox.textContent = '';
      placesBox.appendChild(h('b', {}, '공지를 보여줄 화면: '));
      list.forEach(function (p) {
        var cb = h('input', { type: 'checkbox', checked: p.on, 'data-place': p.key, onchange: function () {
          var v = {}; v[p.key] = cb.checked;
          api('POST', '/api/admin/announce/places', { places: v }).then(function (r) { if (result(r)) { placesBox._sig = ''; drawPlaces(r.places); } });
        } });
        placesBox.appendChild(h('label', { cls: 'xn-place' }, cb, ' ' + p.label + (p.default ? '' : ' (기본 끔)')));
      });
    }
    function refresh() {
      return api('GET', '/api/admin/announce').then(function (d) {
        if (!d || !d.ok) return;
        if (d.places) drawPlaces(d.places);
        drawBands(d.bands || []);
        if (!quick._drawn || quick._sig !== JSON.stringify(d.quick)) { drawQuick(d.quick || []); quick._drawn = true; quick._sig = JSON.stringify(d.quick); }
        drawLive(d);
      });
    }
    var p = h('div', { cls: 'panel xn-ann-panel', id: 'xn-announce' },
      h('h3', { style: 'margin-top:0' }, '📢 전체 공지'),
      h('p', { cls: 'small muted', style: 'margin:0 0 6px' }, '학생 휴대폰(지도·게임 소개·결과·상점·랭킹·내 정보) 맨 위 띠와 교실 대형 화면에 크게 보입니다. 게임 조작 중에는 보이지 않고, 일시정지 화면·결과 화면에서 보입니다. 학생 화면에는 10~15초 안에 반영됩니다.'),
      h('div', { cls: 'xn-ann-input' }, text, cnt),
      h('div', { cls: 'row' }, h('label', {}, '대상 ', target), h('label', {}, '게시 시간 ', dur), h('label', {}, '중요도 ', imp), h('label', { title: '대피·행사 종료 안내처럼 꼭 알려야 할 때: 아래 화면 설정과 관계없이 랭킹 화면에도 보입니다' }, force, ' 모든 화면에 강제 표시'), sendBtn, clearBtn),
      placesBox,
      quick,
      h('details', { cls: 'xn-quick-box' }, h('summary', {}, '빠른 공지 문구 편집'),
        h('p', { cls: 'small muted' }, '한 줄에 문구 하나 (각 60자 이내, 최대 8개).'), quickEdit,
        h('div', {}, h('button', { onclick: function () {
          api('POST', '/api/admin/announce/quick', { texts: quickEdit.value.split('\n') }).then(function (d) { if (result(d)) { quickEdit.blur(); drawQuick(d.quick); quick._sig = JSON.stringify(d.quick); } });
        } }, '빠른 공지 문구 저장'))),
      liveBox);
    main.appendChild(p);
    refresh();
    if (every) every(5, refresh);
  }

  window.XNotice = { helpPanel: helpPanel, announcePanel: announcePanel, poll: poll };
})();
