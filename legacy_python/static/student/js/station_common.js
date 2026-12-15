/* v4.1 현장 보드게임 공통 도구 — 학생 휴대폰·선생님 호출판·관리자 PC·현황판이 함께 쓴다.
 * - XS.api: X-CG 헤더를 붙인 요청
 * - XS.clock: /api/ping 으로 서버 시각과의 차이를 재서 모든 기기가 같은 시각으로 타이머를 그림(기기 시계가 틀려도 됨)
 * - XS.sound: Web Audio 합성음(외부 소리 파일 없음). 재생 시점은 window.__xsCueLog 에 남는다(자동 테스트용)
 * - XS.timer: 경기 타이머(준비 카운트다운 → 경기 → 끝) 표시와 소리 신호
 * - XS.result: 결과 입력 화면(4가지 방식·개수 여러 판·팀전·빠른 선택·제외·확인 화면)
 * 게임 이름·개수·보상 값은 여기에 없다. 모든 문구는 서버 데이터에서 온다. 화면 출력은 textContent 만 쓴다. */
(function () {
  'use strict';
  var XS = window.XS = {};

  XS.el = function (tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined && text !== null) e.textContent = String(text);
    return e;
  };
  XS.btn = function (cls, text, fn) {
    var b = XS.el('button', 'btn ' + (cls || ''), text);
    b.type = 'button';
    if (fn) b.addEventListener('click', fn);
    return b;
  };
  XS.api = function (method, url, body, headers) {
    var init = { method: method, credentials: 'same-origin', headers: { 'X-CG': '1' } };
    Object.keys(headers || {}).forEach(function (k) { init.headers[k] = headers[k]; });
    if (body !== undefined) { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(body); }
    return fetch(url, init).then(function (r) {
      return r.json().catch(function () { return {}; }).then(function (d) {
        d._status = r.status;
        if (!r.ok && d.ok === undefined) d.ok = false;
        return d;
      });
    });
  };
  XS.toast = function (msg, ms) {
    if (window.XC && XC.toast) { XC.toast(msg, ms); return; }
    var t = document.getElementById('xs-toast');
    if (!t) { t = XS.el('div', 'xs-toast'); t.id = 'xs-toast'; t.setAttribute('role', 'status'); document.body.appendChild(t); }
    t.textContent = msg; t.classList.add('show');
    clearTimeout(t._h); t._h = setTimeout(function () { t.classList.remove('show'); }, ms || 2600);
  };
  XS.mmss = function (sec) {
    sec = Math.max(0, Math.ceil(sec));
    var m = Math.floor(sec / 60), s = sec % 60;
    return m + ':' + (s < 10 ? '0' : '') + s;
  };
  XS.deviceId = function () {   // 이 휴대폰을 구별하는 임의 값(개인정보 아님) — '시작 버튼 누른 기기만 소리'
    if (XS._dev) return XS._dev;
    var k = 'xs_device', v = null;
    try { v = localStorage.getItem(k); } catch (e) { v = null; }
    if (!v) {
      v = 'd' + Math.random().toString(36).slice(2, 10) + Date.now().toString(36).slice(-4);
      try { localStorage.setItem(k, v); } catch (e) { /* 저장 불가 → 이번 화면에서만 */ }
    }
    XS._dev = v;
    return v;
  };

  /* ---------------- 서버 시각 맞추기 ----------------
   * 왕복 시간이 가장 짧았던 측정의 (서버 시각 - 기기 시각 중간값)을 쓴다. 기기 시계를 몇 초 어긋나게 해도 표시 시간은 같다. */
  var clock = XS.clock = { offset: 0, rtt: null, synced: false, at: 0 };
  function pingOnce() {
    var t0 = Date.now();
    return fetch('/api/ping', { cache: 'no-store', credentials: 'same-origin' }).then(function (r) { return r.json(); }).then(function (d) {
      var t1 = Date.now(), rtt = t1 - t0;
      if (typeof d.time !== 'number') return;
      var off = d.time * 1000 - (t0 + rtt / 2);
      if (clock.rtt === null || rtt <= clock.rtt + 15 || Date.now() - clock.at > 60000) {
        clock.offset = off; clock.rtt = rtt; clock.synced = true; clock.at = Date.now();
      }
    });
  }
  XS.sync = function (n) {
    n = n || 4;
    var p = Promise.resolve();
    for (var i = 0; i < n; i++) p = p.then(function () { return pingOnce().catch(function () {}); });
    return p;
  };
  XS.now = function () { return (Date.now() + clock.offset) / 1000; };   // 서버 기준 초
  XS.startSync = function () {
    if (XS._syncing) return XS._syncing;
    XS._syncing = XS.sync(4);
    setInterval(function () { clock.rtt = null; XS.sync(3); }, 60000);
    return XS._syncing;
  };

  /* ---------------- 소리(Web Audio 합성) ---------------- */
  var log = window.__xsCueLog = window.__xsCueLog || [];
  var snd = XS.sound = { ctx: null, enabled: false, failed: false, listeners: [] };
  snd.unlock = function () {   // 사용자가 누른 순간에만 호출(브라우저 자동 재생 정책)
    try {
      var AC = window.AudioContext || window.webkitAudioContext;
      if (!AC) { snd.failed = true; fire(); return false; }
      if (!snd.ctx) snd.ctx = new AC();
      if (snd.ctx.state === 'suspended' && snd.ctx.resume) snd.ctx.resume();
      var o = snd.ctx.createOscillator(), g = snd.ctx.createGain();
      g.gain.value = 0.0001; o.connect(g); g.connect(snd.ctx.destination); o.start(); o.stop(snd.ctx.currentTime + 0.02);
      snd.enabled = true; snd.failed = false;
    } catch (e) { snd.failed = true; }
    fire();
    return snd.enabled;
  };
  function fire() { snd.listeners.forEach(function (f) { try { f(snd); } catch (e) { /* 무시 */ } }); }
  snd.onChange = function (f) { snd.listeners.push(f); };
  snd.ok = function () { return !!(snd.enabled && snd.ctx && snd.ctx.state !== 'closed' && snd.ctx.state !== 'suspended'); };
  function tone(freq, dur, type, vol, when) {
    var c = snd.ctx, t = c.currentTime + (when || 0);
    var o = c.createOscillator(), g = c.createGain();
    o.type = type || 'sine'; o.frequency.value = freq;
    g.gain.setValueAtTime(0.0001, t);
    g.gain.exponentialRampToValueAtTime(vol || 0.3, t + 0.015);
    g.gain.exponentialRampToValueAtTime(0.0001, t + dur);
    o.connect(g); g.connect(c.destination); o.start(t); o.stop(t + dur + 0.02);
  }
  var CUES = {
    count: function () { tone(660, 0.18, 'square', 0.25); },
    start: function () { tone(880, 0.12, 'square', 0.3); tone(1320, 0.35, 'square', 0.3, 0.12); },
    half: function () { tone(740, 0.15, 'triangle', 0.3); tone(740, 0.15, 'triangle', 0.3, 0.22); },
    left: function () { tone(990, 0.12, 'square', 0.25); },
    end: function () { tone(523, 0.25, 'sawtooth', 0.3); tone(392, 0.25, 'sawtooth', 0.3, 0.25); tone(262, 0.6, 'sawtooth', 0.3, 0.5); },
    alert: function () { tone(880, 0.2, 'triangle', 0.35); tone(1175, 0.2, 'triangle', 0.35, 0.25); tone(1568, 0.35, 'triangle', 0.35, 0.5); },
    call: function () { tone(784, 0.18, 'sine', 0.35); tone(988, 0.3, 'sine', 0.35, 0.2); }
  };
  /* name: 기록 이름(예 '3', 'start', '30s', 'left5', 'end'), kind: 소리 종류. 반환 = 실제 재생 여부 */
  snd.play = function (kind, name, want) {
    var played = false;
    if (want !== false && snd.ok()) {
      try { (CUES[kind] || CUES.count)(); played = true; } catch (e) { snd.failed = true; fire(); }
    }
    log.push({ cue: name || kind, played: played, wanted: want !== false, t: XS.now() });
    if (log.length > 200) log.shift();
    return played;
  };
  XS.vibrate = function (p) { try { if (navigator.vibrate) navigator.vibrate(p); } catch (e) { /* 지원 안 함 */ } };

  /* ---------------- 경기 타이머 ----------------
   * XS.timer(box, opts) → {update(timerInfo, ctx)}  opts: {big: true(학생 전체 화면 카운트다운), compact: true(호출판·현황판)}
   * 소리: timerInfo.sound 이고 (이 기기가 시작 버튼을 누른 기기 || (sound_all && 소리 켜기 누름)) 일 때만. */
  XS.timer = function (box, opts) {
    opts = opts || {};
    var root = XS.el('div', 'xs-timer' + (opts.compact ? ' compact' : ''));
    var label = XS.el('div', 'xs-t-label');
    var num = XS.el('div', 'xs-t-num');
    var sub = XS.el('div', 'xs-t-sub');
    root.appendChild(label); root.appendChild(num); root.appendChild(sub);
    var over = null, overNum = null;
    if (opts.big) {
      over = XS.el('div', 'xs-count-over'); over.hidden = true;
      overNum = XS.el('div', 'xs-count-num'); over.appendChild(overNum);
      over.appendChild(XS.el('div', 'xs-count-sub', '준비!'));
      document.body.appendChild(over);
    }
    box.appendChild(root);
    var info = null, fired = {}, key = null, raf = 0, iv = 0, wantSound = false;
    function cueList(ti) {
      var L = [], k;
      for (k = Math.min(3, ti.ready_sec || 0); k >= 1; k--) L.push({ at: ti.start_at - k, name: String(k), kind: 'count' });
      L.push({ at: ti.start_at, name: 'start', kind: 'start' });
      if (ti.play_sec > 30) L.push({ at: ti.end_at - 30, name: '30s', kind: 'half' });
      for (k = Math.min(5, ti.play_sec - 1); k >= 1; k--) L.push({ at: ti.end_at - k, name: 'left' + k, kind: 'left' });
      L.push({ at: ti.end_at, name: 'end', kind: 'end' });
      return L;
    }
    function draw() {
      if (!info) { root.hidden = true; if (over) over.hidden = true; return; }
      root.hidden = false;
      var t = XS.now(), ti = info, remain, phase;
      if (ti.state === 'running') {
        if (t < ti.start_at) { phase = 'ready'; remain = ti.start_at - t; }
        else if (t < ti.end_at) { phase = 'play'; remain = ti.end_at - t; }
        else { phase = 'end'; remain = 0; }
        if (phase !== 'end') cues(t);
        else if (!fired.end && t - ti.end_at < 2) cues(t);
      } else if (ti.state === 'ended') { phase = 'stopped'; remain = ti.remaining || 0; }
      else { phase = 'none'; remain = ti.play_sec || 0; }
      root.setAttribute('data-phase', phase);
      root.setAttribute('data-remaining', phase === 'ready' ? (ti.play_sec || 0).toFixed(1) : remain.toFixed(2));
      root.classList.toggle('last10', phase === 'play' && remain <= 10);
      if (phase === 'ready') {
        label.textContent = '준비'; num.textContent = String(Math.ceil(remain)); sub.textContent = '곧 시작해요';
        if (over) { over.hidden = false; overNum.textContent = String(Math.max(1, Math.ceil(remain))); }
      } else {
        if (over) over.hidden = true;
        if (phase === 'play') { label.textContent = '⏱ 경기 끝까지'; num.textContent = XS.mmss(remain); sub.textContent = ''; }
        else if (phase === 'end') { label.textContent = '⏱ 시간 끝!'; num.textContent = '0:00'; sub.textContent = '선생님을 기다려 주세요'; }
        else if (phase === 'stopped') {
          label.textContent = '⏱ ' + (ti.end_reason_label || '타이머 멈춤'); num.textContent = XS.mmss(remain);
          sub.textContent = ti.end_reason === 'time' ? '' : '여기서 멈췄어요';
        } else { label.textContent = '경기 시간'; num.textContent = XS.mmss(ti.play_sec); sub.textContent = '[▶ 게임 시작하기]를 누르면 ' + (ti.ready_sec ? ti.ready_sec + '초 뒤 ' : '') + '시작해요'; }
      }
      if (opts.onTick) opts.onTick(phase, remain);
    }
    function cues(t) {
      cueList(info).forEach(function (c) {
        if (fired[c.name]) return;
        if (t >= c.at) {
          fired[c.name] = 1;
          if (t - c.at < 1.5) {   // 늦게 열린 화면(새로고침)은 지난 소리를 몰아서 내지 않는다
            snd.play(c.kind, c.name, wantSound);
            if (wantSound && (c.kind === 'start' || c.kind === 'end')) XS.vibrate(c.kind === 'end' ? [300, 120, 300] : 200);
          }
        }
      });
    }
    function loop() { draw(); raf = window.requestAnimationFrame ? requestAnimationFrame(loop) : 0; }
    iv = setInterval(draw, 200);   // 화면이 가려져 requestAnimationFrame 이 멈춰도 소리 시점은 지킨다
    loop();
    return {
      el: root,
      update: function (ti, ctx) {
        ctx = ctx || {};
        var k = ti ? [ti.pressed_at, ti.start_at, ti.redo_count].join('|') : null;
        if (k !== key) { fired = {}; key = k; }
        info = ti || null;
        wantSound = !!(ti && ti.sound && (ctx.mine || (ti.sound_all && ctx.soundOn)));
        draw();
      },
      destroy: function () { clearInterval(iv); if (raf && window.cancelAnimationFrame) cancelAnimationFrame(raf); if (over) over.remove(); root.remove(); }
    };
  };

  /* ---------------- 결과 입력 ----------------
   * XS.result(box, {mid, headers, by, onSaved, onClose})
   * 서버가 규칙을 한 곳에서 계산(/suggest) → 학생 폰·호출판·관리자 화면이 같은 결과를 고른다. */
  var OUT = [['win', '승리'], ['lose', '패배']];   // v4.6.0 무승부 없음. [제외]는 줄 끝 작은 버튼
  XS.result = function (box, opts) {
    var base = '/api/stations/match/' + opts.mid;
    var H = opts.headers || {};
    var root = XS.el('div', 'xs-result');
    box.textContent = '';
    box.appendChild(root);
    var form = null, outcomes = {}, counts = {}, teams = {}, picked = {}, saving = false, tieMsg = '';
    function api(m, u, b) { return XS.api(m, u, b, H); }
    function err(d) {
      if (d && d.need_pin) { XS.toast('2분이 지나 다시 잠겼어요. 선생님 비밀번호를 다시 넣어 주세요.'); if (opts.onExpired) opts.onExpired(); return; }
      XS.toast((d && d.error) || '서버에 연결할 수 없어요.');
    }
    function load() {
      root.textContent = '';
      root.appendChild(XS.el('p', 'muted', '불러오는 중…'));
      api('GET', base + '/form').then(function (d) {
        if (!d.ok) { err(d); root.textContent = ''; root.appendChild(XS.el('p', 'error', d.error || '결과 입력 화면을 열 수 없어요.')); return; }
        form = d;
        var ps = form.participants;
        ps.forEach(function (p) {
          var k = String(p.student_id);
          if (form.initial && form.initial[k]) outcomes[k] = form.initial[k];
          var r = form.station.rounds || 1;
          if (!counts[k]) { counts[k] = []; for (var i = 0; i < r; i++) counts[k].push(0); }
        });
        render();
      }).catch(function () { err(); });
    }
    function sids() { return form.participants.map(function (p) { return String(p.student_id); }); }
    function suggest(body) {
      return api('POST', base + '/suggest', body).then(function (d) {
        if (!d.ok) { err(d); return; }
        if (d.teams) { teams = d.teams; render(); return; }
        tieMsg = d.tie ? (d.message || '같은 점수예요. 승자를 직접 골라 주세요') : '';
        if (body.action === 'count') activeIds().forEach(function (k) { if (!d.outcomes[k]) delete outcomes[k]; });   // 같은 점수 → 비워 두고 직접 고르기
        Object.keys(d.outcomes || {}).forEach(function (k) { if (outcomes[k] !== 'excluded') outcomes[k] = d.outcomes[k]; });
        render();
      });
    }
    function activeIds() { return sids().filter(function (k) { return outcomes[k] !== 'excluded'; }); }
    function render() {
      root.textContent = '';
      var st = form.station;
      var head = XS.el('div', 'xs-r-head');
      head.appendChild(XS.el('div', 'xs-r-title', st.emoji + ' ' + st.name + ' 결과 입력'));
      if (form.timer && form.timer.state === 'ended') head.appendChild(XS.el('div', 'xs-r-note', '⏱ ' + (form.timer.end_reason_label || '타이머 끝')));
      root.appendChild(head);
      if (!form.can_save) { root.appendChild(XS.el('p', 'error', '아직 결과를 넣을 수 없는 경기예요(참가자 ' + st.min_players + '명 이상 필요).')); }
      var mode = st.result_mode;
      var ids = sids();
      var byId = {}; form.participants.forEach(function (p) { byId[String(p.student_id)] = p; });
      // ---- 팀전(3명 이상) ----
      if (form.teams_enabled) {
        var tb = XS.el('div', 'xs-r-sec');
        tb.appendChild(XS.el('div', 'xs-r-q', '팀 나누기'));
        var row = XS.el('div', 'xs-r-row');
        row.appendChild(XS.btn('btn-ghost', '🔀 자동으로 나누기', function () { suggest({ action: 'auto_teams' }); }));
        tb.appendChild(row);
        ids.forEach(function (k) {
          var line = XS.el('div', 'xs-r-team');
          line.appendChild(XS.el('span', 'xs-r-name', byId[k].name));
          ['A', 'B'].forEach(function (tm) {
            var b = XS.btn('xs-seg' + (teams[k] === tm ? ' on' : ''), tm + '팀', function () { teams[k] = tm; render(); });
            b.setAttribute('aria-pressed', teams[k] === tm ? 'true' : 'false');
            line.appendChild(b);
          });
          tb.appendChild(line);
        });
        var ready = ids.every(function (k) { return teams[k]; });
        var row2 = XS.el('div', 'xs-r-row');
        ['A', 'B'].forEach(function (tm) {
          var b = XS.btn('btn-green', '🏆 ' + tm + '팀 승리', function () { suggest({ action: 'team', teams: teams, team: tm }); });
          b.disabled = !ready; row2.appendChild(b);
        });
        tb.appendChild(row2);
        root.appendChild(tb);
      }
      // ---- 고르기 / 개수 ----
      if (mode === 'pick_loser' || mode === 'pick_winner') {
        var pb = XS.el('div', 'xs-r-sec');
        pb.appendChild(XS.el('div', 'xs-r-q', st.result_question || (mode === 'pick_loser' ? '진 사람은?' : '이긴 사람은?')));
        var grid = XS.el('div', 'xs-r-pick');
        ids.forEach(function (k) {
          var b = XS.btn('xs-pick' + (picked[k] ? ' on' : ''), byId[k].name, function () {
            if (picked[k]) delete picked[k]; else picked[k] = 1;
            var list = Object.keys(picked).filter(function (x) { return outcomes[x] !== 'excluded'; });
            suggest({ action: 'pick', picked: list });
          });
          b.setAttribute('aria-pressed', picked[k] ? 'true' : 'false');
          grid.appendChild(b);
        });
        pb.appendChild(grid);
        pb.appendChild(XS.el('div', 'muted', mode === 'pick_loser' ? '고른 사람 = 패배, 나머지 = 승리 (아래에서 바꿀 수 있어요)' : '고른 사람 = 승리, 나머지 = 패배 (아래에서 바꿀 수 있어요)'));
        root.appendChild(pb);
      } else if (mode === 'count') {
        var cb = XS.el('div', 'xs-r-sec');
        var rounds = st.rounds || 1;
        cb.appendChild(XS.el('div', 'xs-r-q', '🔢 ' + (st.count_label || '개수') + ' (' + (st.count_win === 'more' ? '많은 쪽' : '적은 쪽') + ' 승리' + (rounds > 1 ? ' · ' + rounds + '판 합계' : '') + ')'));
        ids.forEach(function (k) {
          var line = XS.el('div', 'xs-r-count');
          line.appendChild(XS.el('span', 'xs-r-name', byId[k].name));
          var cells = XS.el('div', 'xs-r-cells');
          for (var i = 0; i < rounds; i++) (function (i) {
            var cell = XS.el('div', 'xs-step');
            if (rounds > 1) cell.appendChild(XS.el('span', 'xs-step-r', (i + 1) + '판'));
            var minus = XS.btn('xs-step-b', '−', function () { counts[k][i] = Math.max(0, (counts[k][i] || 0) - 1); render(); });
            minus.setAttribute('aria-label', byId[k].name + ' ' + (i + 1) + '판 하나 빼기');
            var val = XS.el('span', 'xs-step-v', counts[k][i] || 0);
            var plus = XS.btn('xs-step-b', '+', function () { counts[k][i] = Math.min(999, (counts[k][i] || 0) + 1); render(); });
            plus.setAttribute('aria-label', byId[k].name + ' ' + (i + 1) + '판 하나 더하기');
            cell.appendChild(minus); cell.appendChild(val); cell.appendChild(plus);
            cells.appendChild(cell);
          })(i);
          if (rounds > 1) cells.appendChild(XS.el('span', 'xs-sum', '합 ' + counts[k].reduce(function (a, b) { return a + (b || 0); }, 0)));
          line.appendChild(cells);
          cb.appendChild(line);
        });
        var r3 = XS.el('div', 'xs-r-row');
        r3.appendChild(XS.btn('btn-green', '✨ 개수로 승패 고르기', function () {
          var c = {}; activeIds().forEach(function (k) { c[k] = counts[k]; });
          suggest({ action: 'count', counts: c });
        }));
        cb.appendChild(r3);
        root.appendChild(cb);
      }
      // ---- 빠른 선택 ----
      var qb = XS.el('div', 'xs-r-row xs-r-quick');
      qb.appendChild(XS.btn('btn-ghost', '모두 승리', function () { suggest({ action: 'all_win' }); }));
      qb.appendChild(XS.btn('btn-ghost', '모두 패배', function () { suggest({ action: 'all_lose' }); }));
      root.appendChild(qb);
      // ---- 한 명씩(직접 바꾸기·제외) ----
      var list = XS.el('div', 'xs-r-sec');
      list.appendChild(XS.el('div', 'xs-r-q', mode === 'manual' ? '한 명씩 골라 주세요' : '결과 확인 · 직접 바꾸기'));
      if (tieMsg) list.appendChild(XS.el('p', 'xs-r-tie', tieMsg));
      ids.forEach(function (k) {
        var line = XS.el('div', 'xs-r-line');
        line.appendChild(XS.el('span', 'xs-r-name', byId[k].name + (teams[k] ? ' (' + teams[k] + '팀)' : '')));
        var seg = XS.el('div', 'xs-r-seg');
        OUT.forEach(function (o) {
          var b = XS.btn('xs-seg o-' + o[0] + (outcomes[k] === o[0] ? ' on' : ''), o[1], function () { outcomes[k] = o[0]; render(); });
          b.setAttribute('aria-pressed', outcomes[k] === o[0] ? 'true' : 'false');
          seg.appendChild(b);
        });
        line.appendChild(seg);
        if (outcomes[k] !== 'excluded') {   // v4.6.0 빠른 버튼: 이 사람만 승리(나머지 패배) / 이 사람만 패배(나머지 승리)
          var qk = XS.el('div', 'xs-r-qk');
          qk.appendChild(XS.btn('btn-ghost xs-only', '이 사람만 승리', function () { suggest({ action: 'pick', picked: [k], as: 'win' }); }));
          qk.appendChild(XS.btn('btn-ghost xs-only', '이 사람만 패배', function () { suggest({ action: 'pick', picked: [k], as: 'lose' }); }));
          line.appendChild(qk);
        }
        var ex = XS.btn('xs-ex' + (outcomes[k] === 'excluded' ? ' on' : ''), outcomes[k] === 'excluded' ? '제외됨 · 되돌리기' : '제외', function () {
          if (outcomes[k] === 'excluded') delete outcomes[k]; else outcomes[k] = 'excluded';
          render();
        });
        ex.setAttribute('aria-pressed', outcomes[k] === 'excluded' ? 'true' : 'false');
        line.appendChild(ex);
        list.appendChild(line);
      });
      root.appendChild(list);
      var missing = ids.filter(function (k) { return !outcomes[k]; }).length;
      var save = XS.btn('btn-primary btn-block xs-save', missing ? '아직 ' + missing + '명 남았어요' : '저장하기', function () { submit(false); });
      save.disabled = !!missing || !form.can_save;
      root.appendChild(save);
      if (opts.onClose) root.appendChild(XS.btn('btn-ghost btn-block', '닫기', opts.onClose));
    }
    function payload(confirmed) {
      var c = {}, t = {};
      if (form.station.result_mode === 'count') sids().forEach(function (k) { if (outcomes[k] !== 'excluded') c[k] = counts[k]; });
      Object.keys(teams).forEach(function (k) { t[k] = teams[k]; });
      return { outcomes: outcomes, counts: c, teams: form.teams_enabled ? t : {}, confirmed: !!confirmed };
    }
    function submit(confirmed) {
      if (saving) return;
      saving = true;
      api('POST', base + '/result', payload(confirmed)).then(function (d) {
        saving = false;
        if (!d.ok) { err(d); return; }
        if (d.need_confirm) { confirmScreen(d.summary); return; }
        root.textContent = '';
        root.appendChild(XS.el('div', 'xs-r-done', d.duplicate ? '이미 저장된 경기예요.' : '✅ 저장했어요!'));
        root.appendChild(XS.el('p', 'muted', d.summary || ''));
        if (opts.onSaved) opts.onSaved(d);
      }).catch(function () { saving = false; err(); });
    }
    function confirmScreen(summary) {
      root.textContent = '';
      var cf = XS.el('div', 'xs-r-confirm');
      cf.appendChild(XS.el('div', 'xs-r-q', '이대로 저장할까요?'));
      cf.appendChild(XS.el('p', 'xs-r-sum', summary));
      var row = XS.el('div', 'xs-r-row');
      row.appendChild(XS.btn('btn-ghost', '← 돌아가기', render));
      row.appendChild(XS.btn('btn-primary', '저장', function () { submit(true); }));
      cf.appendChild(row);
      root.appendChild(cf);
    }
    load();
    return { reload: load };
  };

  /* ---------------- 선생님 4자리 비밀번호 숫자판(키보드 없이) ---------------- */
  XS.pinPad = function (box, onDone, title) {
    var v = '';
    var root = XS.el('div', 'xs-pin');
    root.appendChild(XS.el('div', 'xs-pin-title', title || '🔒 선생님 비밀번호 4자리'));
    var dots = XS.el('div', 'xs-pin-dots');
    root.appendChild(dots);
    var msg = XS.el('div', 'xs-pin-msg');
    root.appendChild(msg);
    var grid = XS.el('div', 'xs-pin-grid');
    function paint() {
      dots.textContent = '';
      for (var i = 0; i < 4; i++) dots.appendChild(XS.el('span', 'xs-dot' + (i < v.length ? ' on' : ''), i < v.length ? '●' : '○'));
    }
    ['1', '2', '3', '4', '5', '6', '7', '8', '9', '지우기', '0', '확인'].forEach(function (k) {
      var b = XS.btn('xs-pin-k', k, function () {
        if (k === '지우기') v = v.slice(0, -1);
        else if (k === '확인') { if (v.length === 4) go(); return; }
        else if (v.length < 4) v += k;
        paint();
        if (v.length === 4) go();
      });
      grid.appendChild(b);
    });
    root.appendChild(grid);
    function go() {
      var p = v; v = ''; paint();
      onDone(p, function (text) { msg.textContent = text || ''; });
    }
    paint();
    box.appendChild(root);
    return root;
  };
})();
