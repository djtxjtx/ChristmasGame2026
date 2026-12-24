/* v4.1 현장 보드게임 — 학생 휴대폰 화면 (/station/<id>)
 * 참가·줄 서기·나가기·경기 시작·선생님 호출(끝났어요/도움)·선생님 비밀번호 → 결과 입력·결과 보기·정리 끝·경기 타이머.
 * 게임 이름·인원·보상·문구는 모두 서버 데이터. 화면 출력은 textContent 만 쓴다. 3초마다 새로 고친다. */
(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  var el = XS.el, btn = XS.btn;
  var SID = document.body.getAttribute('data-station-id');
  var URL = '/api/stations/' + encodeURIComponent(SID);
  var V = null, busy = false, timerUi = null, soundOn = false, entry = null, entryTimer = 0, lastActKey = '', staticKey = '';
  var mode = null;   // null | 'pin' | 'result'  (선생님이 학생 폰으로 결과 넣는 중이면 새로 고침이 화면을 덮지 않음)
  var token = null, tokenUntil = 0;

  function post(action, body) {
    if (busy) return Promise.resolve({});
    busy = true;
    return XS.api('POST', URL + '/' + action, body || {}).then(function (d) {
      busy = false;
      return d;
    }).catch(function () { busy = false; XS.toast('서버에 연결할 수 없어요. Wi-Fi를 확인해 주세요.'); return {}; });
  }

  /* ---------------- 정적 정보(이름·사진·설명·카드·안전) ---------------- */
  function renderStatic(s) {
    var k = JSON.stringify([s.name, s.art, s.subtitle, s.description, s.photos, s.howto_cards, s.space_required, s.safety_notes, s.rewards_text, window.XH ? XH.lang() : 'ko']);
    if (k === staticKey) return;
    staticKey = k;
    document.title = s.name + ' · 현장 보드게임';
    $('name').textContent = s.emoji + ' ' + s.name;
    $('subtitle').textContent = s.subtitle || '';
    var art = $('art'); art.textContent = '';
    if (s.photos && s.photos.length) {
      var im = new Image(); im.alt = ''; im.src = s.photos[0];
      im.onerror = function () { im.remove(); art.textContent = s.art || s.emoji; };
      art.appendChild(im);
    } else art.textContent = s.art || s.emoji;
    var ph = $('photos'); ph.textContent = '';
    ph.hidden = !(s.photos && s.photos.length > 1);
    (s.photos || []).slice(1).forEach(function (u) { var i = new Image(); i.alt = s.name + ' 사진'; i.src = u; i.loading = 'lazy'; ph.appendChild(i); });
    var lang = window.XH ? XH.lang() : 'ko';
    var d = s.description || '';
    var tr = lang === 'ru' ? s.desc_ru : lang === 'zh' ? s.desc_zh : '';
    $('desc').textContent = d + (tr ? '\n' + tr : '');
    var cards = $('cards'); cards.textContent = '';
    (s.howto_cards || []).forEach(function (c) {
      var box = el('div', 'st-card');
      box.appendChild(el('div', 'ic', c.icon || '🎲'));
      box.appendChild(el('div', 'tx', c.text || ''));
      if (window.XH) XH.addCardSub(box, c, 'hc-sub');
      cards.appendChild(box);
    });
    var sp = $('space'); sp.textContent = '';
    var notes = s.safety_notes || [];
    sp.hidden = !s.space_required && !notes.length;
    if (s.space_required) { sp.appendChild(el('b', '', '📏 필요한 공간')); sp.appendChild(el('div', '', s.space_required)); }
    if (notes.length) {
      sp.appendChild(el('b', '', '⚠️ 안전 안내'));
      var ul = el('ul'); notes.forEach(function (n) { ul.appendChild(el('li', '', n)); }); sp.appendChild(ul);
    }
    $('rew').textContent = s.rewards_text || '';
  }

  function renderRecord(v) {
    var r = v.record || {}, s = v.station;
    var parts = [];
    if (r.win || r.draw || r.lose) parts.push('내 기록: 승 ' + (r.win || 0) + ' · 무 ' + (r.draw || 0) + ' · 패 ' + (r.lose || 0));
    if (s.reward_limit > 0) parts.push('보상 ' + Math.min(r.rewarded || 0, s.reward_limit) + '/' + s.reward_limit + '번 받음');
    if (v.reward_done) parts.push('이 게임 보상은 모두 받았어요(연습 경기로 참가할 수 있어요)');
    $('rec').textContent = parts.join(' · ');
  }

  /* ---------------- 결과 카드 ---------------- */
  function renderResult(r) {
    var box = $('result');
    if (!r) { box.hidden = true; return; }
    box.hidden = false; box.textContent = '';
    box.appendChild(el('div', 't', r.title));
    if (r.coin_line) box.appendChild(el('div', 'c', '🪙 ' + r.coin_line + (r.stars ? ' · ' + '★★★'.slice(0, r.stars) : '')));
    if (r.note) box.appendChild(el('p', 'muted', r.note));
    if (r.me) box.appendChild(el('p', '', '내 코인 ' + r.me.coins_earned + ' · 별 ' + r.me.stars));
    if (r.rank_band && r.rank_band.rank) box.appendChild(el('p', 'muted', (r.rank_band.group_name || '') + ' ' + r.rank_band.rank + '위'));
    if (r.rank_up && r.rank_up.up) box.appendChild(el('p', 'st-pre', '🎉 ' + r.rank_up.group + ' ' + r.rank_up.before + '위 → ' + r.rank_up.after + '위!'));
    box.appendChild(btn('btn-green btn-block', '확인', function () {
      XS.api('POST', '/api/stations/me/seen', { result_match: r.match_id }).then(load);
      box.hidden = true;
    }));
  }

  /* ---------------- 행동 영역 ---------------- */
  function steps(m) {
    var fc = m && m.finish_call;
    var n = !fc ? 0 : fc.acked ? 2 : 1;
    var row = el('div', 'st-steps');
    ['① 경기 중', '② 선생님 부름', '③ 선생님 오는 중', '④ 결과 입력'].forEach(function (t, i) {
      row.appendChild(el('span', i <= n ? 'on' : '', t));
    });
    return row;
  }
  function plist(m) {
    var ul = el('ul', 'st-plist');
    (m.participants || []).forEach(function (p) {
      var li = el('li', (p.me ? 'me ' : '') + (p.status === 'called' ? 'called' : ''), p.name + (p.status === 'called' ? ' (오는 중)' : ''));
      ul.appendChild(li);
    });
    return ul;
  }
  function callButtons(box, m) {
    var row = el('div', 'st-calls');
    var fc = m.finish_call, hc = m.help_call;
    var fin = btn('btn-green', fc && fc.status !== 'resolved' ? (fc.acked ? '🙋 선생님이 오고 계세요' : '🙋 다시 부르기') : '🙋 끝났어요', function () {
      post('call', { kind: 'finish' }).then(function (d) {
        if (d.ok) XS.toast(d.already ? (d.message || '이미 불렀어요') : d.recalled ? '선생님을 다시 불렀어요(급함)' : '선생님을 불렀어요! 잠시 기다려 주세요');
        else if (d.error) XS.toast(d.error);
        load();
      });
    });
    var help = btn('btn-ghost', hc && hc.status !== 'resolved' ? (hc.acked ? '🆘 선생님 확인함' : '🆘 도움 요청함') : '🆘 도움이 필요해요', function () {
      post('call', { kind: 'help' }).then(function (d) {
        if (d.ok) XS.toast(d.already ? (d.message || '이미 불렀어요') : '선생님께 도움을 요청했어요');
        else if (d.error) XS.toast(d.error);
        load();
      });
    });
    row.appendChild(fin); row.appendChild(help);
    box.appendChild(row);
  }
  function pinButton(box, m) {
    if (!V.pin_ready) return;
    box.appendChild(btn('btn-primary btn-block', '🔒 선생님: 여기서 결과 입력', function () { openPin(m.id); }));
  }

  function ensureTimer(box, m) {
    var ti = m.timer;
    if (!ti) { if (timerUi) { timerUi.destroy(); timerUi = null; } return; }
    if (!timerUi) timerUi = XS.timer(box, { big: true });
    else box.appendChild(timerUi.el);
    timerUi.update(ti, { mine: ti.sound_device && ti.sound_device === XS.deviceId(), soundOn: soundOn });
    if (ti.sound && (ti.sound_device === XS.deviceId() || (ti.sound_all && soundOn)) && !XS.sound.ok() && ti.state === 'running') {
      var so = el('div', 'st-sound-off', '🔇 소리가 꺼져 있어요 — 화면을 한 번 누르고, 휴대폰 무음 모드(아이폰 옆 스위치)를 확인해 주세요. 화면 숫자는 그대로 볼 수 있어요.');
      so.addEventListener('click', function () { XS.sound.unlock(); render(); });
      box.appendChild(so);
    }
    if (ti.sound && ti.sound_all && !soundOn && ti.state !== 'ended') {
      box.appendChild(btn('btn-ghost btn-block', '🔊 소리 켜기', function () {
        soundOn = XS.sound.unlock();
        if (!soundOn) XS.toast('이 휴대폰에서는 소리를 낼 수 없어요. 화면을 봐 주세요.');
        render();
      }));
    }
    if (ti.state === 'none') {
      box.appendChild(btn('btn-primary btn-block', '▶ 게임 시작하기', function () {
        XS.sound.unlock();
        post('start', { device_id: XS.deviceId() }).then(function (d) { if (!d.ok && d.error) XS.toast(d.error); load(); });
      }));
    } else if (ti.state === 'running') {
      var t = XS.now();
      if (ti.allow_finish_first && t >= ti.start_at) {
        box.appendChild(btn('btn-green btn-block', '🏁 먼저 끝났어요!', function () {
          if (!confirm('먼저 끝냈나요? 타이머가 멈추고 선생님을 기다려요.')) return;
          post('timer_finish').then(function (d) { if (!d.ok && d.error) XS.toast(d.error); load(); });
        }));
      }
      if (ti.redo_until && t <= ti.redo_until && ti.redo_count < ti.redo_max) {
        box.appendChild(btn('btn-ghost btn-block', '↺ 다시 하기 (' + (ti.redo_max - ti.redo_count) + '번 남음)', function () {
          post('timer_redo').then(function (d) { if (!d.ok && d.error) XS.toast(d.error); load(); });
        }));
      }
    }
  }

  function tagGuide(box) {
    var dev = XC.device(), ios = dev === 'iphone' || dev === 'ipad';
    var g = el('div', 'st-pre'); g.id = 'tag-guide';
    g.appendChild(el('b', '', '📡 테이블의 태그를 찍으면 바로 참가돼요'));
    g.appendChild(el('div', '', ios ? '① 휴대폰 윗부분을 태그에 1~2초 대요' : '① 휴대폰 뒷면을 태그에 1~2초 대요'));
    g.appendChild(el('div', '', ios ? '② 화면 위에 뜨는 알림을 꼭 눌러요' : '② 알림이나 앱 고르기가 뜨면 인터넷(크롬)을 눌러요'));
    g.appendChild(el('div', '', '③ 안 되면 옆에 있는 QR 을 카메라로 찍어요'));
    box.appendChild(g);
  }

  function render() {
    if (!V || mode) return;
    var v = V, s = v.station, me = v.me, m = v.match;
    renderStatic(s);
    renderRecord(v);
    renderResult(v.result);
    $('state').textContent = v.state.text;
    var box = $('act');
    var keep = timerUi && timerUi.el;
    box.textContent = '';
    if (v.event_ended && me.role === 'none') {
      box.appendChild(el('p', 'st-big', '🎁 행사가 끝나 새 경기를 시작할 수 없어요.'));
    }
    if (me.role === 'elsewhere') {
      var ew = el('div', 'st-elsewhere', (me.other_kind === 'queue' ? '지금 ' + me.other + ' 줄에 서 있어요.' : '지금 ' + me.other + ' 경기에 참가 중이에요.'));
      box.appendChild(ew);
      var a = el('a', 'btn btn-ghost btn-block', me.other + ' 화면 보기'); a.href = '/station/' + encodeURIComponent(me.other_id); box.appendChild(a);
    }
    if (s.paused && (me.role === 'none' || me.role === 'elsewhere')) box.appendChild(el('p', 'st-big', '⏸ 잠시 멈췄어요. 조금 뒤에 다시 와 주세요.'));
    if (v.cleanup && v.cleanup.active && (me.role === 'none' || me.role === 'queue' || me.role === 'elsewhere')) {
      var cl = el('div', 'st-pre', '🧹 ' + (v.cleanup.text || '정리하는 중') + ' · ' + XS.mmss(v.cleanup.left));
      box.appendChild(cl);
      box.appendChild(btn('btn-ghost btn-block', '🧹 정리 끝', function () { post('cleanup_done').then(load); }));
    }
    if (me.role === 'none' || me.role === 'elsewhere') {
      if (m && !m.mine && m.participants && m.participants.length) {
        box.appendChild(el('div', 'muted', m.status === 'gather' ? '모인 사람' : '경기 중'));
        box.appendChild(plist(m));
      }
      if (v.queue_len) box.appendChild(el('p', 'muted', '대기 ' + v.queue_len + '명 · ' + v.est_text));
      if (v.need_tag) tagGuide(box);   // v4.10.6 눌러도 안 되는 [참가하기] 대신 찍는 방법
      else if (v.can_join) box.appendChild(btn('btn-primary btn-block', '🙋 참가하기', function () { act('join'); }));
      else if (v.can_queue) box.appendChild(btn('btn-primary btn-block', '🕒 줄 서기 (' + v.est_text + ')', function () { act('queue'); }));
    } else if (me.role === 'queue') {
      box.appendChild(el('div', 'st-big', '🕒 줄 ' + me.pos + '번째 · ' + me.est_text));
      if (me.pre_text) box.appendChild(el('div', 'st-pre', me.pre_text));
      box.appendChild(el('p', 'muted', '차례가 되면 지도·게임 화면에서도 알려 줘요. 다른 미션을 하고 있어도 돼요.'));
      box.appendChild(btn('btn-ghost btn-block', '줄 나가기', function () { leave('줄에서 나갈까요?'); }));
    } else if (me.role === 'called') {
      box.appendChild(el('div', 'st-big', '🔔 내 차례예요!'));
      var left = Math.max(0, (me.deadline || 0) - XS.now());
      box.appendChild(el('div', 'st-pre', XS.mmss(left) + ' 안에 ' + (s.auto_match ? '테이블에 와서 아래 버튼을 누르거나 태그를 찍어 주세요' : '테이블에 와서 태그를 찍어 주세요')));
      if (s.auto_match) box.appendChild(btn('btn-primary btn-block', '🙋 왔어요! 시작하기', function () {
        post('arrive').then(function (d) { if (!d.ok && d.error) XS.toast(d.error); load(); });
      }));
      box.appendChild(btn('btn-ghost btn-block', '이번 차례 나가기', function () { leave('이번 차례를 나갈까요?'); }));
    } else if (me.role === 'gather') {
      box.appendChild(el('div', 'st-big', '👥 모이는 중 (' + m.arrived + '/' + m.max + '명)'));
      box.appendChild(plist(m));
      var startB = btn('btn-green btn-block', '▶ 경기 시작', function () {
        XS.sound.unlock();
        post('start', { device_id: XS.deviceId() }).then(function (d) { if (!d.ok && d.error) XS.toast(d.error); load(); });
      });
      startB.disabled = m.arrived < m.min;
      if (s.auto_match) box.appendChild(el('p', 'st-pre', '짝을 기다리고 있어요. 다음 친구가 태그를 찍으면 바로 시작해요!'));   // v4.10.0 순서대로 2명씩
      else box.appendChild(startB);
      if (!s.auto_match && m.arrived < m.min) box.appendChild(el('p', 'muted', m.min + '명이 모이면 시작할 수 있어요. ' + m.max + '명이 모이면 자동으로 시작해요.'));
      box.appendChild(btn('btn-ghost btn-block', '참가 취소', function () { leave('참가를 취소할까요?'); }));
    } else if (me.role === 'playing' || me.role === 'result_wait') {
      box.appendChild(el('div', 'st-big', (s.auto_match && m.max > 1 ? m.set_no + '번 팀 · ' : '') + (me.role === 'playing' ? '🎲 경기 중' : '🟠 결과 입력 대기')));
      box.appendChild(plist(m));
      if (m.over_max) box.appendChild(el('p', 'st-pre', '⏰ 경기 시간이 길어지고 있어요. 마무리해 주세요.'));
      ensureTimer(box, m);
      box.appendChild(steps(m));
      callButtons(box, m);
      pinButton(box, m);
      if (s.auto_match && m.max === 1) box.appendChild(btn('btn-ghost btn-block', '그만하기', function () { leave('이번 도전을 그만할까요? 결과와 포인트가 없어요.'); }));
      if (m.help_call && m.help_call.status !== 'resolved') box.appendChild(el('p', 'muted', m.help_call.acked ? '선생님이 도움 요청을 확인했어요.' : '도움 요청을 보냈어요.'));
    }
    if (me.role !== 'playing' && me.role !== 'result_wait' && timerUi) { timerUi.destroy(); timerUi = null; }
    if (keep && !timerUi) keep.remove();
  }

  function act(action, confirmed) {
    post(action, { confirm: !!confirmed }).then(function (d) {
      if (d.ok) { XS.toast(action === 'join' ? '참가했어요!' : '줄을 섰어요!'); load(); return; }
      if (d.need_switch) { if (confirm(d.error)) act(action, true); return; }
      if (d.queue_instead) { XS.toast(d.error); load(); return; }
      if (d.need_tag) { XS.toast(d.error || '테이블의 태그를 먼저 찍어 주세요'); return; }
      if (d.error) XS.toast(d.error);
      load();
    });
  }
  function leave(q) {
    if (!confirm(q)) return;
    post('leave').then(function (d) { if (!d.ok && d.error) XS.toast(d.error); load(); });
  }

  /* ---------------- 선생님 비밀번호 → 결과 입력(2분) ---------------- */
  function openPin(mid) {
    mode = 'pin';
    var box = $('act'); box.textContent = '';
    box.appendChild(el('p', 'muted', '선생님만 눌러 주세요. 결과 입력은 2분 동안 열려요.'));
    XS.pinPad(box, function (pin, say) {
      XS.api('POST', '/api/stations/match/' + mid + '/pin', { pin: pin }).then(function (d) {
        if (!d.ok) { say(d.error || '비밀번호가 맞지 않아요'); return; }
        token = d.token; tokenUntil = Date.now() + d.expires_in * 1000;
        openResult(mid);
      });
    });
    box.appendChild(btn('btn-ghost btn-block', '취소', closeMode));
  }
  function openResult(mid) {
    mode = 'result';
    var box = $('act'); box.textContent = '';
    var tl = el('div', 'muted'); box.appendChild(tl);
    var holder = el('div'); box.appendChild(holder);
    var iv = setInterval(function () {
      var left = (tokenUntil - Date.now()) / 1000;
      tl.textContent = left > 0 ? '🔓 결과 입력 ' + XS.mmss(left) + ' 남음' : '🔒 다시 잠겼어요';
      if (left <= 0) { clearInterval(iv); }
    }, 500);
    XS.result(holder, {
      mid: mid, headers: { 'X-Result-Token': token },
      onSaved: function () { clearInterval(iv); token = null; setTimeout(closeMode, 1500); },
      onExpired: function () { clearInterval(iv); token = null; openPin(mid); },
      onClose: function () { clearInterval(iv); token = null; closeMode(); }
    });
  }
  function closeMode() { mode = null; token = null; load(); }

  /* ---------------- 불러오기 ---------------- */
  function load() {
    return XS.api('GET', URL).then(function (d) {
      if (d.login_required) { location.href = '/login?next=/station/' + encodeURIComponent(SID); return; }
      if (!d.ok) { $('act').textContent = ''; $('act').appendChild(el('p', 'st-big', d.error || '현장 게임을 열 수 없어요.')); return; }
      V = d;
      render();
    }).catch(function () { XS.toast('서버에 연결할 수 없어요. Wi-Fi를 확인해 주세요.'); });
  }
  function coins() {
    XS.api('GET', '/api/me/status').then(function (d) { if (d.ok && d.me) $('coins').textContent = '🪙 ' + XC.coinText(d.me); }).catch(function () {});
  }
  XS.startSync();
  load(); coins();
  if (XC.qs && XC.qs('queued')) XS.toast('🕒 자리가 다 차서 줄을 섰어요. 차례가 되면 알려 줄게요');
  if (XC.qs && XC.qs('arrived')) XS.toast('✅ 도착 확인! 모두 모이면 경기를 시작해요');
  setInterval(function () { if (!document.hidden) load(); }, 3000);
  setInterval(function () { if (!document.hidden) coins(); }, 15000);
  setInterval(function () { if (!document.hidden && V && !mode && V.me && V.me.role === 'called') render(); }, 1000);
  document.addEventListener('visibilitychange', function () { if (!document.hidden) { XS.sync(2); load(); } });
  if (window.XH) XH.onChange(function () { staticKey = ''; render(); });
  window.__station = { view: function () { return V; } };   // 자동 테스트용(읽기만)
})();
