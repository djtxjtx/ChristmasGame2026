/* v4.1 ~ v4.1.8 관리자: [현장 게임 관리] 탭, 대시보드 요약, 모든 화면 위 "선생님 호출" 띠(소리 켜기/끄기).
 * 결과 입력 화면은 학생 휴대폰·호출판과 같은 XS.result 를 쓴다(/static/student/js/station_common.js).
 * 게임 이름·인원·보상·문구는 모두 서버 데이터이며, 여기의 글은 항목 이름(설정 칸 이름)뿐이다. 화면 출력은 textContent 만. */
(function () {
  'use strict';
  var A = function () { return window.XAdmin; };
  function h() { return A().h.apply(null, arguments); }
  function api(m, u, b) { return A().api(m, u, b); }
  function fmtT(t) { if (!t) return '-'; var d = new Date(t * 1000); return d.toLocaleString('ko-KR', { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' }); }
  function mmss(s) { s = Math.max(0, Math.round(s)); return Math.floor(s / 60) + '분 ' + (s % 60) + '초'; }

  var LABEL = {
    name: '이름', emoji: '이모지', art: '그림(이모지 조합)', subtitle: '부제', description: '설명(한국어)', desc_ru: '설명(러시아어)', desc_zh: '설명(중국어)',
    howto_cards: '그림 카드', min_players: '최소 인원', max_players: '최대 인원', max_players_cap: '최대 인원 상한(0=없음)',
    auto_match: '태그를 찍으면 바로 참가(2명 게임은 순서대로 2명씩) + 관리자 화면',
    reward_base: '기본 보상(0 = 전체 설정, 패배 = 기본 · 승리 = 기본×배수 올림)',
    win_points_max: '승리 포인트 직접 넣기: 한 판에 줄 수 있는 최대(0 = 직접 넣지 않음)',
    coins_win: '승리 코인', coins_draw: '무승부 코인', coins_lose: '패배 코인', stars_win: '승리 별', stars_draw: '무승부 별', stars_lose: '패배 별',
    reward_limit: '보상 받는 횟수(0=무제한)', cooldown_sec: '다시 참가까지 기다림(초)', count_mission: '미션 수에 포함', allow_draw: '무승부 허용',
    sets: '세트 수(동시에 하는 경기 수)', avg_min: '평균 경기 시간(분)', max_min: '최대 경기 시간(분, 0=평균의 2배)', arrival_sec: '도착 확인 시간(초)',
    noshow_rule: '미도착 처리', priority: '보상 못 받은 학생 먼저', alert_sound: '차례 알림 소리',
    cleanup_sec: '정리 시간(초)', cleanup_text: '정리 중 문구', result_mode: '결과 입력 방식', result_question: '결과 질문',
    count_label: '개수 이름', count_win: '개수 승리 기준', rounds: '판 수(합계, 1~3)', team_mode: '팀전(3명 이상)',
    space_required: '필요한 공간', safety_notes: '안전 안내(한 줄에 하나)', tag_placement_note: '태그 붙이는 위치 안내', table_card_note: '테이블 카드 한 줄',
    timer_enabled: '경기 타이머', timer_ready_sec: '준비 카운트다운(초)', timer_play_sec: '경기 시간(초)', timer_sound: '타이머 소리',
    timer_sound_all: '모든 참가자 휴대폰에서 소리([🔊 소리 켜기] 누른 기기)', timer_auto_call: '시간 끝나면 선생님 자동 호출', allow_finish_first: '[먼저 끝났어요] 버튼', tag: '태그 코드'
  };
  var STAFF_MODE = false;   // v4.8.1 담당 선생님 비밀번호로 운영 중(v4.6.0) → 예전 비밀번호(공통·테이블별) 칸 숨김
  var ENUM_LABEL = {
    pick_loser: '진 사람 고르기', pick_winner: '이긴 사람 고르기', count: '개수 입력 도우미', manual: '한 명씩 직접',
    more: '많은 쪽 승리', fewer: '적은 쪽 승리', back_once: '1번은 줄 뒤로, 2번째는 빼기', remove: '바로 줄에서 빼기'
  };
  var GROUPS = [
    ['기본', ['name', 'emoji', 'art', 'subtitle', 'description', 'desc_ru', 'desc_zh', 'howto_cards']],
    ['인원·보상', ['auto_match', 'min_players', 'max_players', 'max_players_cap', 'reward_base', 'win_points_max', 'stars_win', 'stars_lose', 'reward_limit', 'cooldown_sec', 'count_mission']],
    ['줄 서기·시간', ['sets', 'avg_min', 'max_min', 'arrival_sec', 'noshow_rule', 'priority', 'alert_sound', 'cleanup_sec', 'cleanup_text']],
    ['결과 입력', ['result_mode', 'result_question', 'count_label', 'count_win', 'rounds', 'team_mode']],
    ['공간·안전·안내', ['space_required', 'safety_notes', 'tag_placement_note', 'table_card_note']],
    ['경기 타이머', ['timer_enabled', 'timer_ready_sec', 'timer_play_sec', 'timer_sound', 'timer_sound_all', 'timer_auto_call', 'allow_finish_first']],
    // v4.8.1: '이전 방식(v4.1 승리·무승부·패배 코인)' 칸 묶음은 v4.6.0 부터 쓰지 않아 화면에서 뺐다(DB 값은 그대로 남음)
  ];
  function show(v) {
    if (v === true) return '켜짐'; if (v === false) return '꺼짐';
    if (Array.isArray(v)) return v.map(function (x) { return typeof x === 'object' ? (x.icon || '') + ' ' + (x.text || '') : x; }).join(' / ');
    return ENUM_LABEL[v] || String(v);
  }

  /* ---------------- 결과 입력 창(관리자 PC) ---------------- */
  function resultModal(mid, after) {
    var ov = h('div', { cls: 'xs-modal' });
    var box = h('div', { cls: 'xs-modal-box' });
    ov.appendChild(box);
    document.body.appendChild(ov);
    function close() { ov.remove(); if (after) after(); }
    XS.result(box, { mid: mid, onSaved: function () { setTimeout(close, 900); }, onClose: close });
  }

  /* ---------------- 모든 관리자 화면 위: 선생님 호출 띠 ---------------- */
  var strip = null, stripKnown = {}, stripFirst = true, soundUnlocked = false;
  function startStrip() {
    if (strip || !window.XAdmin) return;
    strip = h('div', { cls: 'xs-strip', id: 'station-strip', hidden: true });
    var hdr = document.querySelector('header') || document.body.firstChild;
    if (hdr && hdr.parentNode) hdr.parentNode.insertBefore(strip, hdr.nextSibling); else document.body.insertBefore(strip, document.body.firstChild);
    function load() {
      if (document.hidden) return;
      api('GET', '/api/admin/stations/calls').then(function (d) {
        if (!d.ok) return;
        var calls = d.calls || [];
        strip.hidden = !calls.length && !soundUnlocked && !d.sound;
        strip.textContent = '';
        var fresh = 0;
        calls.forEach(function (c) { if (!stripKnown[c.id] && c.status === 'open') fresh++; stripKnown[c.id] = 1; });
        var sb = h('button', { type: 'button', cls: 'xs-strip-snd', onclick: function () {
          if (!soundUnlocked) { soundUnlocked = XS.sound.unlock(); if (!d.sound) api('POST', '/api/admin/stations/settings', { station_admin_sound: true }); }
          else { api('POST', '/api/admin/stations/settings', { station_admin_sound: !d.sound }); }
          setTimeout(load, 200);
        } }, d.sound ? (soundUnlocked ? '🔊 호출 소리 켜짐' : '🔇 소리 켜기(눌러야 소리가 나요)') : '🔇 호출 소리 꺼짐');
        strip.appendChild(h('b', {}, '🔔 선생님 호출 ' + calls.filter(function (c) { return c.status === 'open'; }).length + '건'));
        calls.slice(0, 6).forEach(function (c) {
          var it = h('span', { cls: 'xs-strip-it' + (c.red ? ' red' : '') + (c.status === 'acked' ? ' acked' : '') },
            (c.emoji || '') + ' ' + (c.station_name || '') + ' · ' + c.kind_label + ' · ' + mmss(c.elapsed_sec) + (c.status === 'acked' ? ' · 확인함' : ''));
          if (c.status === 'open') it.appendChild(h('button', { type: 'button', onclick: function () { api('POST', '/api/admin/stations/calls/' + c.id + '/ack', {}).then(load); } }, '확인'));
          if (c.can_result) it.appendChild(h('button', { type: 'button', onclick: function () { resultModal(c.match_id, load); } }, '결과 입력'));
          if (c.can_resolve) it.appendChild(h('button', { type: 'button', onclick: function () { api('POST', '/api/admin/stations/calls/' + c.id + '/resolve', {}).then(load); } }, '해결'));
          strip.appendChild(it);
        });
        if (calls.length > 6) strip.appendChild(h('span', {}, '외 ' + (calls.length - 6) + '건 → [현장 게임 관리]'));
        strip.appendChild(sb);
        if (fresh && !stripFirst) XS.sound.play('call', 'admin_call', !!d.sound && soundUnlocked);
        stripFirst = false;
      }).catch(function () {});
    }
    load();
    setInterval(load, 4000);
  }

  /* ---------------- 대시보드 요약 ---------------- */
  function dashPanel(box) {
    var p = h('div', { cls: 'panel' }, h('h3', {}, '🎲 현장 보드게임'));
    box.appendChild(p);
    api('GET', '/api/admin/stations/dashboard').then(function (d) {
      if (!d.ok) return;
      (d.warnings || []).forEach(function (w) { p.appendChild(h('div', { cls: 'note red' }, '⚠️ ' + w.text)); });
      var tb = h('tbody');
      (d.stations || []).forEach(function (s) {
        tb.appendChild(h('tr', {}, h('td', {}, s.emoji + ' ' + s.name), h('td', {}, s.state_text), h('td', { cls: 'num' }, s.queue), h('td', { cls: 'num' }, s.matches), h('td', { cls: 'num' }, s.players)));
      });
      p.appendChild(h('table', {}, h('thead', {}, h('tr', {}, ['게임', '상태', '대기', '오늘 경기', '참가 인원'].map(function (x) { return h('th', {}, x); }))), tb));
      var cs = d.calls || {};
      p.appendChild(h('p', { cls: 'small muted' }, '호출 평균 응답 ' + (cs.avg_response_sec == null ? '-' : mmss(cs.avg_response_sec)) + ' · 응답 ' + (cs.responded || 0) + '건'));
    });
  }

  /* ---------------- 설정 창 ---------------- */
  function fieldInput(f, meta, v) {
    var k = meta.kind, inp;
    if (k === 'bool') { inp = h('input', { type: 'checkbox' }); inp.checked = !!v; inp._get = function () { return inp.checked; }; return inp; }
    if (k === 'enum') {
      inp = h('select', {}, meta.arg.map(function (o) { var op = h('option', { value: o }, ENUM_LABEL[o] || o); if (o === v) op.selected = true; return op; }));
      inp._get = function () { return inp.value; }; return inp;
    }
    if (k === 'int' || k === 'float') {
      inp = h('input', { type: 'number', min: meta.arg[0], max: meta.arg[1], step: k === 'float' ? '0.5' : '1', style: 'width:110px' }); inp.value = v;
      inp._get = function () { return inp.value === '' ? null : +inp.value; }; return inp;
    }
    if (k === 'list') {
      inp = h('textarea', { rows: 3 }); inp.value = (v || []).join('\n');
      inp._get = function () { return inp.value.split('\n').map(function (x) { return x.trim(); }).filter(Boolean); }; return inp;
    }
    if (k === 'cards') return cardsEditor(v || []);
    var long = (meta.arg || 0) > 60;
    inp = long ? h('textarea', { rows: 2, maxlength: meta.arg }) : h('input', { type: 'text', maxlength: meta.arg });
    inp.value = v || ''; inp._get = function () { return inp.value; }; return inp;
  }
  function cardsEditor(cards) {
    var wrap = h('div', { cls: 'xs-cards' }), rows = [];
    function row(c) {
      var r = { icon: h('input', { type: 'text', maxlength: 8, style: 'width:60px', value: c.icon || '' }), text: h('input', { type: 'text', maxlength: 40, value: c.text || '' }),
        ru: h('input', { type: 'text', maxlength: 80, value: c.text_ru || '', placeholder: 'Русский' }), zh: h('input', { type: 'text', maxlength: 40, value: c.text_zh || '', placeholder: '中文' }) };
      r.el = h('div', { cls: 'row' }, r.icon, r.text, r.ru, r.zh, h('button', { type: 'button', onclick: function () { rows.splice(rows.indexOf(r), 1); r.el.remove(); } }, '삭제'));
      rows.push(r); wrap.insertBefore(r.el, addBtn);
    }
    var addBtn = h('button', { type: 'button', onclick: function () { if (rows.length < 6) row({}); } }, '+ 카드 추가');
    wrap.appendChild(addBtn);
    cards.forEach(row);
    wrap._get = function () { return rows.map(function (r) { return { icon: r.icon.value, text: r.text.value, text_ru: r.ru.value, text_zh: r.zh.value }; }).filter(function (c) { return c.text; }); };
    return wrap;
  }
  function settingsModal(s, fields, after) {
    var ov = h('div', { cls: 'xs-modal' }), box = h('div', { cls: 'xs-modal-box wide' });
    ov.appendChild(box); document.body.appendChild(ov);
    function close() { ov.remove(); if (after) after(); }
    box.appendChild(h('h3', {}, s.emoji + ' ' + s.name + ' 설정'));
    var pend = s.pending_defaults || {};
    if (Object.keys(pend).length) {
      var pd = h('div', { cls: 'note' }, h('b', {}, '🆕 새 기본값이 있어요 (선생님이 고친 값은 그대로 두었어요)'));
      Object.keys(pend).forEach(function (f) {
        pd.appendChild(h('div', { cls: 'row' }, h('span', { style: 'flex:1' }, (LABEL[f] || f) + ': 지금 「' + show(s[f]) + '」 → 새 기본값 「' + show(pend[f]) + '」'),
          h('button', { type: 'button', onclick: function () { api('POST', '/api/admin/stations/' + s.id + '/apply_defaults', { fields: [f] }).then(function (d) { if (A().result(d, '새 기본값을 적용했습니다.')) close(); }); } }, '새 기본값 적용')));
      });
      pd.appendChild(h('button', { type: 'button', onclick: function () { api('POST', '/api/admin/stations/' + s.id + '/apply_defaults', {}).then(function (d) { if (A().result(d, '새 기본값을 모두 적용했습니다.')) close(); }); } }, '모두 새 기본값 적용'));
      box.appendChild(pd);
    }
    var inputs = {};
    GROUPS.forEach(function (g) {
      var fs = h('fieldset', {}, h('legend', {}, g[0]));
      g[1].forEach(function (f) {
        if (!fields[f]) return;
        var inp = fieldInput(f, fields[f], s[f]);
        inputs[f] = inp;
        fs.appendChild(h('label', { cls: 'xs-f' }, h('span', {}, LABEL[f] || f), inp));
      });
      box.appendChild(fs);
    });
    var act = h('input', { type: 'checkbox' }); act.checked = !!s.active;
    box.appendChild(h('label', { cls: 'xs-f' }, h('span', {}, '학생에게 보이기(켜기)'), act));
    var tagIn = h('input', { type: 'text', value: s.tag || '', maxlength: 24, style: 'width:140px' });
    box.appendChild(h('div', { cls: 'row' }, h('span', {}, '연결된 태그 코드 '), tagIn, h('button', { type: 'button', onclick: function () {
      api('POST', '/api/admin/stations/' + s.id + '/tag', { code: tagIn.value }).then(function (d) { A().result(d, '태그를 연결했습니다.'); });
    } }, '태그 연결')));
    // 사진(최대 3장, PNG·JPG·WebP)
    var ph = h('div', { cls: 'row' });
    (s.photos || []).forEach(function (u, i) {
      ph.appendChild(h('span', { cls: 'xs-ph' }, h('img', { src: u, alt: '', style: 'width:90px;height:68px;object-fit:cover;border-radius:8px' }),
        h('button', { type: 'button', onclick: function () { var fd = new FormData(); fd.append('remove', String(i)); A().api('POST', '/api/admin/stations/' + s.id + '/photo', fd, true).then(function (d) { if (A().result(d, '사진을 지웠습니다.')) close(); }); } }, '지우기')));
    });
    if ((s.photos || []).length < 3) {
      var fi = h('input', { type: 'file', accept: 'image/png,image/jpeg,image/webp', style: 'display:none', onchange: function () {
        if (!fi.files[0]) return; var fd = new FormData(); fd.append('file', fi.files[0]);
        A().api('POST', '/api/admin/stations/' + s.id + '/photo', fd, true).then(function (d) { if (A().result(d, '사진을 올렸습니다.')) close(); });
      } });
      ph.appendChild(fi); ph.appendChild(h('button', { type: 'button', onclick: function () { fi.click(); } }, '+ 사진 올리기(최대 3장)'));
    }
    box.appendChild(h('fieldset', {}, h('legend', {}, '사진(직접 찍은 테이블 사진만, 없으면 그림으로 표시)'), ph));
    if (!STAFF_MODE) {   // v4.8.1 담당 선생님 비밀번호로 운영 중이면 숨김
    // 테이블 비밀번호
    var pin = h('input', { type: 'password', inputmode: 'numeric', maxlength: 4, pattern: '[0-9]*', style: 'width:90px', autocomplete: 'off' });
    box.appendChild(h('fieldset', {}, h('legend', {}, '이 테이블만 쓰는 선생님 비밀번호(4자리) — 이전 방식(담당 선생님이 등록되면 쓰지 않음)'),
      h('p', { cls: 'small muted' }, s.has_own_pin ? '지금: 테이블 비밀번호 사용 중 (공통 비밀번호로는 이 테이블 결과를 넣을 수 없어요)' : '지금: 공통 비밀번호 사용'),
      h('div', { cls: 'row' }, pin,
        h('button', { type: 'button', onclick: function () { api('POST', '/api/admin/stations/' + s.id + '/pin', { pin: pin.value }).then(function (d) { if (A().result(d, '저장했습니다. 호출판 로그인이 모두 끊겼어요.')) close(); }); } }, '저장'),
        s.has_own_pin ? h('button', { type: 'button', onclick: function () { if (confirm('테이블 비밀번호를 지우고 공통 비밀번호를 쓸까요?')) api('POST', '/api/admin/stations/' + s.id + '/pin', { pin: '' }).then(function (d) { if (A().result(d)) close(); }); } }, '지우기(공통 사용)') : null)));
    }
    var save = h('button', { type: 'button', cls: 'primary', onclick: function () {
      var data = { active: act.checked };
      Object.keys(inputs).forEach(function (f) { data[f] = inputs[f]._get(); });
      api('POST', '/api/admin/stations/' + s.id, data).then(function (d) { if (A().result(d)) close(); });
    } }, '저장');
    box.appendChild(h('div', { cls: 'row' }, save, h('button', { type: 'button', onclick: close }, '닫기')));
  }

  /* ---------------- [현장 게임 관리] 탭 ---------------- */
  function tab(main, every) {
    main.appendChild(h('h2', {}, '🎲 현장 게임 관리'));
    var top = h('div', { cls: 'panel' });
    var live = h('div'), rec = h('div', { cls: 'panel tbl-wrap' });
    main.appendChild(top); main.appendChild(live); main.appendChild(rec);
    var fields = {};
    function topPanel(d) {
      top.textContent = '';
      STAFF_MODE = !!d.staff_mode;
      var gp = h('input', { type: 'password', inputmode: 'numeric', maxlength: 4, style: 'width:90px', autocomplete: 'off' });
      top.appendChild(h('div', { cls: 'row' },
        h('img', { src: '/api/admin/teacher_calls_qr.png', alt: '호출판 QR', style: 'width:110px;height:110px' }),
        h('div', { style: 'flex:1;min-width:240px' }, h('b', {}, '🔔 선생님 호출판'), h('p', { cls: 'small' }, d.teacher_url),
          h('p', { cls: 'small muted' }, '담당 선생님이 이 QR을 휴대폰으로 찍고 선생님 비밀번호 4자리로 들어가요. 호출판에서는 호출 확인·결과 입력·도움 해결·타이머 강제 종료만 할 수 있어요.'),
          h('div', { cls: 'row' }, h('a', { cls: 'btn', href: '/admin/print/teacher_calls', target: '_blank' }, '호출판 QR 인쇄'),
            h('a', { cls: 'btn', href: '/admin/print/stations', target: '_blank' }, '테이블 카드 인쇄'), h('a', { cls: 'btn', href: '/board', target: '_blank' }, '현황판 열기')))));
      if (STAFF_MODE) top.appendChild(h('p', { cls: 'small muted', id: 'xs-staff-mode' }, '👩‍🏫 담당 선생님 비밀번호로 운영 중이에요. 호출 확인·결과 입력은 담당 선생님 휴대폰(/staff)에서 해요. 예전 공통·테이블 비밀번호는 쓰지 않아요.'));
      else top.appendChild(h('div', { cls: 'row' }, h('b', {}, '공통 선생님 비밀번호(4자리) '), gp,
        h('button', { type: 'button', onclick: function () { api('POST', '/api/admin/stations/pin', { pin: gp.value }).then(function (r) { if (A().result(r, '저장했습니다. 기존 호출판 로그인은 모두 끊겼어요.')) gp.value = ''; }); } }, '저장'),
        h('span', { cls: 'small ' + (d.global_pin_set ? 'muted' : 'red') }, d.global_pin_set ? '설정됨' : '⚠️ 아직 없음 — 정해야 결과를 넣을 수 있어요')));
      top.appendChild(h('p', { cls: 'small muted' }, '⚠️ 4자리 비밀번호는 짧아서 옆에서 보고 외울 수 있어요. 학생 앞에서 누를 때 가려 주세요. 5번 틀리면 5분 잠기고 여기에 경고가 떠요.'));
      var st = d.settings || {};
      [['board_name_mask', '현황판에서 학생 이름 가리기(김*수)'], ['board_timer_sound', '현황판에서 타이머 소리'], ['station_admin_sound', '관리자 PC 호출 소리']].forEach(function (x) {
        var cb = h('input', { type: 'checkbox' }); cb.checked = !!st[x[0]];
        cb.onchange = function () { var b = {}; b[x[0]] = cb.checked; api('POST', '/api/admin/stations/settings', b).then(function (r) { A().result(r); }); };
        top.appendChild(h('label', { cls: 'row' }, cb, x[1]));
      });
    }
    var oldOpen = false;   // [보관한 게임]을 펼쳤는지(새로 고쳐도 유지)
    function liveView(d) {
      live.textContent = '';
      var gone = d.stations.filter(function (s) { return s.archived; });   // 보관한 게임은 맨 아래에 접어 둔다
      var old = h('details', { cls: 'panel', id: 'xs-archived' }, h('summary', {}, '📦 보관한 게임 ' + gone.length + '개 (학생 화면에 안 나와요. 기록은 그대로)'));
      old.open = oldOpen;
      old.addEventListener('toggle', function () { oldOpen = old.open; });
      (d.warnings || []).forEach(function (w) { live.appendChild(h('div', { cls: 'note red' }, '⚠️ ' + w.text)); });
      d.stations.forEach(function (s) {
        var p = h('div', { cls: 'panel xs-st' + (s.active ? '' : ' off') });
        p.appendChild(h('div', { cls: 'row' }, h('b', { style: 'font-size:1.1rem' }, s.emoji + ' ' + s.name), h('span', { cls: 'tag ' + (s.active ? 'on' : 'off') }, s.active ? '켜짐' : '꺼짐'),
          h('span', {}, s.state.text), h('span', { cls: 'small muted' }, s.tag ? '태그 ' + s.tag : '태그 없음'),
          h('span', { cls: 'small muted' }, '평균 ' + s.avg_effective + '분' + (s.avg_learned ? '(기록)' : '(기본값)') + ' · 최대 ' + s.eff_max + '명 · ' + s.sets + '세트'),
          Object.keys(s.pending_defaults || {}).length ? h('span', { cls: 'tag' }, '🆕 새 기본값') : null,
          h('span', { style: 'flex:1' }),
          s.auto_match && s.active && !s.archived ? h('a', { cls: 'btn', href: '/manage/' + s.id, target: '_blank' }, '🏆 관리자 화면 열기') : null,
          h('button', { type: 'button', onclick: function () { settingsModal(s, fields, load); } }, '설정'),
          h('button', { type: 'button', cls: s.paused ? 'danger' : '', onclick: function () { api('POST', '/api/admin/stations/' + s.id + '/pause', { paused: !s.paused }).then(load); } }, s.paused ? '⏸ 멈춤 → 다시 열기' : '잠시 멈춤'),
          h('button', { type: 'button', onclick: function () { api('POST', '/api/admin/stations/' + s.id + '/call_next', {}).then(function (r) { A().result(r, '다음 차례를 불렀습니다.'); load(); }); } }, '다음 차례 부르기'),
          h('button', { type: 'button', onclick: function () { api('POST', '/api/admin/stations/' + s.id + '/cleanup_done', {}).then(load); } }, '정리 끝')));
        (s.matches || []).forEach(function (m) {
          var row = h('div', { cls: 'row xs-m' + (m.over_max ? ' red' : '') },
            h('span', {}, m.set_no + '세트 · ' + ({ gather: '모집', playing: '경기 중', result_wait: '결과 대기' }[m.status] || m.status) + (m.started_at ? ' · ' + mmss(m.elapsed_sec) : '')),
            h('span', { style: 'flex:1' }, (m.participants_full || []).map(function (p) { return p.name + (p.status === 'called' ? '(오는 중)' : ''); }).join(', ')));
          if (m.timer && m.timer.state === 'running') {
            var tb = h('span', { cls: 'xs-adm-timer' }); row.appendChild(tb);
            var tm = XS.timer(tb, { compact: true }); tm.update(m.timer, {});
            row.appendChild(h('button', { type: 'button', onclick: function () { if (confirm('타이머를 멈출까요?')) api('POST', '/api/admin/stations/match/' + m.id + '/timer_stop', {}).then(load); } }, '타이머 강제 종료'));
          }
          if (m.status !== 'gather' || m.arrived >= m.min) row.appendChild(h('button', { type: 'button', cls: 'primary', onclick: function () { resultModal(m.id, load); } }, '결과 입력'));
          row.appendChild(h('button', { type: 'button', cls: 'danger', onclick: function () {
            if (confirm('이 경기를 강제 종료할까요? 보상은 주지 않고 다음 차례를 불러요.')) api('POST', '/api/admin/stations/match/' + m.id + '/force_end', {}).then(load);
          } }, '강제 종료'));
          p.appendChild(row);
        });
        if (s.queue && s.queue.length) {
          var ql = h('ol', { cls: 'xs-q' });
          s.queue.forEach(function (q, i) {
            ql.appendChild(h('li', {}, q.name + (q.grade ? ' (' + q.grade + ')' : '') + (q.prio ? ' · 보상 다 받음(뒤로)' : '') + (q.noshow ? ' · 미도착 ' + q.noshow + '회' : ''),
              h('button', { type: 'button', disabled: i === 0, onclick: function () { api('POST', '/api/admin/stations/queue/' + q.id + '/move', { dir: 'up' }).then(load); } }, '↑'),
              h('button', { type: 'button', disabled: i === s.queue.length - 1, onclick: function () { api('POST', '/api/admin/stations/queue/' + q.id + '/move', { dir: 'down' }).then(load); } }, '↓'),
              h('button', { type: 'button', onclick: function () { if (confirm(q.name + ' 학생을 줄에서 뺄까요?')) api('POST', '/api/admin/stations/queue/' + q.id + '/remove', {}).then(load); } }, '빼기')));
          });
          p.appendChild(h('div', {}, h('b', {}, '줄 ' + s.queue.length + '명 '),
            h('button', { type: 'button', onclick: function () { if (confirm('줄을 모두 비울까요? 학생들에게 안내가 가요.')) api('POST', '/api/admin/stations/' + s.id + '/queue_clear', {}).then(load); } }, '줄 비우기'), ql));
        }
        (s.archived ? old : live).appendChild(p);
      });
      if (gone.length) live.appendChild(old);
    }
    function records() {
      api('GET', '/api/admin/stations/records?limit=60').then(function (d) {
        rec.textContent = '';
        rec.appendChild(h('h3', {}, '경기 기록 (결과 취소는 저장 후 30분 안에만)'));
        var tb = h('tbody');
        (d.records || []).forEach(function (r) {
          tb.appendChild(h('tr', {}, h('td', {}, fmtT(r.ended_at)), h('td', {}, r.emoji + ' ' + r.name), h('td', {}, r.summary || r.end_reason),
            h('td', {}, r.participants.map(function (p) { return p.name + ' ' + p.outcome + (p.counts ? '(' + p.counts.join('+') + ')' : '') + (p.team ? '[' + p.team + ']' : '') + (p.coins ? ' +' + p.coins : '') + (p.practice ? ' 연습' : ''); }).join(', ')),
            h('td', {}, r.saved_by || ''), h('td', {}, r.status === 'result_cancelled' ? '취소됨' : r.status === 'forced' ? '강제 종료' : ''),
            h('td', {}, r.can_cancel ? h('button', { type: 'button', cls: 'danger', onclick: function () {
              if (confirm('이 경기 결과를 취소할까요? 지급한 코인·별을 되돌려요.')) api('POST', '/api/admin/stations/match/' + r.id + '/cancel_result', {}).then(function (x) { A().result(x, '결과를 취소했습니다.'); records(); });
            } }, '결과 취소') : null)));
        });
        rec.appendChild(h('table', {}, h('thead', {}, h('tr', {}, ['시각', '게임', '결과', '참가자', '입력', '상태', ''].map(function (x) { return h('th', {}, x); }))), tb));
      });
    }
    var first = true;
    function load() {
      api('GET', '/api/admin/stations').then(function (d) {
        if (!d.ok) return;
        fields = d.fields || {};
        if (first) { topPanel(d); first = false; }
        liveView(d);
      });
    }
    load(); records();
    every(4, load);
    every(20, records);
  }

  window.XStations = { tab: tab, dashPanel: dashPanel, startStrip: startStrip, resultModal: resultModal };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', function () { setTimeout(startStrip, 0); });
  else setTimeout(startStrip, 0);
})();
