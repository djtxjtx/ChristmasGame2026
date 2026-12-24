/* v4.4.0 쉬운 관리 모드 (/admin/easy)
 * - 기존 관리자 기능(API)을 그대로 부른다. 코인·공지·결과 입력을 따로 만들지 않는다.
 * - 한 화면에 한 가지 일, 입력은 3개 이하, 단계 표시, 모든 화면에 [🏠 처음 화면]·[← 뒤로].
 * - 메시지는 저절로 사라지지 않고 [확인]을 눌러야 닫힌다. 쓰던 내용(초안)은 뒤로·처음 화면을 눌러도 남는다.
 * - 화면 출력은 textContent 만 쓴다(HTML 해석 없음). 외부 주소·외부 음성 없음(브라우저 내장 읽기만). */
(function () {
  'use strict';
  var screen = document.getElementById('screen');
  var titleEl = document.getElementById('title');
  var stepsEl = document.getElementById('steps');
  var dlg = document.getElementById('dlg'), dlgBox = document.getElementById('dlg-box');
  var UNDO_SEC = 1800;
  var cfg = { tiles: [], quick_notices: [], logout_min: 120 };
  var stack = [];          // [{name, params}]
  var timers = [];
  var E = window.XEasy = { log: [] };   // 자동 테스트용(읽어 주기 기록 등)

  /* ---------------- 작은 도구 ---------------- */
  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined && text !== null) e.textContent = String(text);
    return e;
  }
  function btn(text, cls, fn, id) {
    var b = el('button', 'eb ' + (cls || ''), text);
    b.type = 'button';
    if (id) b.id = id;
    if (fn) b.addEventListener('click', fn);
    return b;
  }
  function add(parent) { for (var i = 1; i < arguments.length; i++) if (arguments[i]) parent.appendChild(arguments[i]); return parent; }
  function store(k, v) { try { if (v === undefined) return JSON.parse(localStorage.getItem(k) || 'null'); localStorage.setItem(k, JSON.stringify(v)); } catch (e) { return null; } return v; }
  var drafts = store('easy_drafts') || {};
  function saveDrafts() { store('easy_drafts', drafts); }
  function api(method, url, body) {
    var init = { method: method, credentials: 'same-origin', headers: { 'X-CG': '1' } };
    if (body !== undefined) { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(body); }
    return fetch(url, init).then(function (r) {
      return r.json().catch(function () { return {}; }).then(function (d) {
        if (d.admin_login || r.status === 401 && /\/api\/admin\/(?!reauth)/.test(url)) { location.href = '/admin'; }
        if (!r.ok && d.ok === undefined) d.ok = false;
        return d;
      });
    }).catch(function () { return { ok: false, error: '서버에 연결할 수 없어요. 프로그램이 켜져 있는지 확인해 주세요.' }; });
  }
  function friendly(d) { return (d && (d.error || d.message)) || '잘 안 됐어요. 잠시 뒤에 다시 한 번 해 주세요.'; }
  function rid() {
    var a = new Uint8Array(8); (window.crypto || window.msCrypto).getRandomValues(a);
    return 'e' + Array.prototype.map.call(a, function (x) { return ('0' + x.toString(16)).slice(-2); }).join('');
  }
  function digits(s) { return String(s || '').replace(/[^0-9]/g, '').replace(/^0+(?=\d)/, '').slice(0, 6); }
  function hhmm(t) { var d = new Date(t * 1000); return d.getHours() + '시 ' + ('0' + d.getMinutes()).slice(-2) + '분'; }

  /* ---------------- 메시지(저절로 안 사라짐) ---------------- */
  var msg = document.getElementById('msg');
  function say(text, bad) {
    document.getElementById('msg-text').textContent = (bad ? '⚠️ ' : '') + text;
    msg.className = 'msg' + (bad ? ' bad' : '');
    msg.hidden = false;
    document.getElementById('msg-ok').focus();
  }
  document.getElementById('msg-ok').addEventListener('click', function () { msg.hidden = true; });

  /* ---------------- 확인 창 ---------------- */
  function openDlg(build, wide) {
    dlgBox.textContent = '';
    dlgBox.className = 'dlg-box' + (wide ? ' wide' : '');
    dlg.className = 'dlg';
    build(dlgBox);
    dlg.hidden = false;
    var f = dlgBox.querySelector('input, .eb.main, .eb');
    if (f) f.focus();
  }
  function closeDlg() { dlg.hidden = true; dlgBox.textContent = ''; }
  function ask(sentence, yesText, onYes, danger) {
    openDlg(function (box) {
      add(box, el('p', 'say', sentence),
        add(el('div', 'row'), btn(yesText, danger ? 'danger' : 'main', function () { closeDlg(); onYes(); }, 'dlg-yes'),
          btn('아니요, 그만둘래요', '', closeDlg, 'dlg-no')));
    });
  }

  /* ---------------- 글자 크기 3단계(기억) ---------------- */
  function setSize(n) {
    n = String(n === null || n === undefined ? 0 : n);
    if (!/^[012]$/.test(n)) n = '0';
    document.documentElement.setAttribute('data-size', n);
    Array.prototype.forEach.call(document.querySelectorAll('.fs-btn'), function (b) { b.setAttribute('aria-pressed', b.getAttribute('data-size') === n ? 'true' : 'false'); });
    try { localStorage.setItem('easy_font', n); } catch (e) { /* 저장 못 해도 이번 화면은 적용 */ }
  }
  Array.prototype.forEach.call(document.querySelectorAll('.fs-btn'), function (b) {
    b.addEventListener('click', function () { setSize(b.getAttribute('data-size')); });
  });
  try { setSize(localStorage.getItem('easy_font')); } catch (e) { setSize(0); }

  /* ---------------- 화면 이동 ---------------- */
  var SCREENS = {};
  function clearTimers() { timers.forEach(clearInterval); timers = []; }
  function every(sec, fn) { timers.push(setInterval(function () { if (!document.hidden) fn(); }, sec * 1000)); }
  function show(name, params) {
    clearTimers();
    msg.hidden = true;
    screen.textContent = '';
    stepsEl.hidden = true; stepsEl.textContent = '';
    var top = stack[stack.length - 1];
    document.getElementById('home-btn').hidden = name === 'home';
    document.getElementById('back-btn').hidden = name === 'home';
    document.body.setAttribute('data-screen', name);
    SCREENS[name](params || {}, top);
    window.scrollTo(0, 0);
  }
  function go(name, params) { stack.push({ name: name, params: params || {} }); show(name, params); }
  function home() { stack = [{ name: 'home', params: {} }]; show('home'); }
  function back() {
    var top = stack[stack.length - 1];
    if (top && top.params && top.params.onBack && top.params.onBack()) return;   // 화면 안의 단계 뒤로
    if (stack.length > 1) stack.pop();
    var t = stack[stack.length - 1] || { name: 'home', params: {} };
    show(t.name, t.params);
  }
  E.go = go; E.home = home; E.back = back;
  document.getElementById('home-btn').addEventListener('click', home);
  document.getElementById('back-btn').addEventListener('click', back);
  function setTitle(t) { titleEl.textContent = t; document.title = t + ' - 쉬운 관리 모드'; }
  function setSteps(names, now) {
    stepsEl.textContent = '';
    names.forEach(function (n, i) {
      var li = el('li', i + 1 === now ? 'now' : (i + 1 < now ? 'done' : ''), (i + 1 === now ? '▶ ' : '') + (i + 1) + ' ' + n);
      if (i + 1 === now) li.setAttribute('aria-current', 'step');
      stepsEl.appendChild(li);
    });
    stepsEl.appendChild(el('li', 'count', names.length + '단계 중 ' + now + '단계'));
    stepsEl.hidden = false;
  }

  /* ---------------- 되돌리기(30분) ---------------- */
  function undoList() { var now = Date.now() / 1000; return (store('easy_undo') || []).filter(function (u) { return now - u.at < UNDO_SEC && !u.done; }); }
  function pushUndo(u) { var l = undoList(); u.at = Date.now() / 1000; l.unshift(u); store('easy_undo', l.slice(0, 20)); }
  function undoBtn(u, after) {
    return btn('↩ 되돌리기 (' + hhmm(u.at + UNDO_SEC) + '까지)', '', function () {
      ask(u.undo_text, '네, 되돌립니다', function () {
        var url = u.kind === 'award' ? '/api/admin/awards/' + u.id + '/cancel'
          : u.kind === 'deduct' ? '/api/admin/coins/deduct/' + u.id + '/undo' : '/api/admin/announce/clear';
        api('POST', url, u.kind === 'notice' ? { id: u.id } : {}).then(function (d) {
          if (!d.ok) { say(friendly(d), true); return; }
          var l = store('easy_undo') || [];
          l.forEach(function (x) { if (x.kind === u.kind && x.id === u.id) x.done = true; });
          store('easy_undo', l);
          if (after) after();
          say('✅ 되돌렸어요. ' + u.undo_done);
        });
      }, true);
    }, 'undo-btn');
  }

  /* ---------------- 도와주세요(그림 3개 이하 + 읽어 주기) ---------------- */
  var HELP = {
    home: { pics: [['👆', '하고 싶은 일의 큰 버튼을 누르세요'], ['🏠', '길을 잃으면 [🏠 처음 화면]'], ['❓', '모르면 [❓ 도와주세요]']],
      text: '하고 싶은 일의 큰 버튼을 누르세요. 길을 잃으면 처음 화면 버튼을 누르면 돼요.' },
    students: { pics: [['⌨️', '이름이나 첫 글자(ㄱㅎㄴ)를 쓰세요'], ['👦', '학생 카드가 나와요'], ['🪙', '카드의 버튼을 누르세요']],
      text: '이름이나 이름의 첫 글자를 쓰면 학생 카드가 나와요. 카드에서 코인 주기, 코인 빼기를 누를 수 있어요.' },
    coins: { pics: [['👦', '학생 고르기'], ['🔢', '숫자 쓰기'], ['✅', '확인 누르기']],
      text: '학생을 고르고, 주기나 빼기를 고르고, 숫자를 쓰고, 이유를 고른 다음 확인을 누르세요. 30분 안에는 되돌릴 수 있어요.' },
    notice: { pics: [['✏️', '알릴 내용 쓰기'], ['👀', '미리 보기'], ['📢', '올리기']],
      text: '알릴 내용을 쓰고, 미리 보기를 확인한 다음 올리기를 누르세요. 다 알렸으면 내리기를 누르세요.' },
    stations: { pics: [['🎲', '테이블 카드 보기'], ['📝', '[결과 넣기] 누르기'], ['🏆', '이긴 학생 고르기']],
      text: '경기가 끝난 테이블 카드에서 결과 넣기를 누르고, 화면에서 결과를 고른 뒤 저장하세요.' },
    market: { pics: [['📱', '키오스크 고르기'], ['🏷', '상품과 가격 정하기'], ['↩', '잘못된 결제는 [환불하기]']],
      text: '학생용이나 선생님용 키오스크 버튼을 누르면 이 기기가 키오스크가 돼요. 상품과 가격도 여기서 정해요. 잘못 결제했으면 아래 목록에서 환불하기를 누르세요.' },
    status: { pics: [['📊', '숫자 카드 보기'], ['🔄', '저절로 새로 바뀌어요']],
      text: '오늘 행사의 숫자를 크게 보여 줘요. 저절로 새로 바뀌어요.' },
    santa: { pics: [['⏱', '몇 분 동안 할지 고르기'], ['✖️', '몇 배로 줄지 고르기'], ['🎅', '[시작] 누르기']],
      text: '몇 분 동안 할지 고르고, 코인을 몇 배로 줄지 고른 다음 시작을 누르세요. 진행 중에는 지금 끝내기나 연장을 누를 수 있어요.' },
    missions: { pics: [['👦', '학생 이름 찾기'], ['👆', '[주기] 누르기'], ['↩', '잘못 줬으면 [취소]']],
      text: '학생 이름을 찾아 주기 버튼을 누르면 포인트가 바로 들어가요. 한 학생에게 한 번만 줄 수 있어요. 잘못 줬으면 취소를 누르세요.' },
    ledger: { pics: [['📜', '받은 코인과 뺀 코인 목록'], ['🕒', '위가 가장 최근이에요']],
      text: '이 학생이 받은 코인과 뺀 코인이 시간 순서로 나와요. 위가 가장 최근이에요.' }
  };
  function speak(text) {
    var ss = window.speechSynthesis;
    var voices = ss && ss.getVoices ? ss.getVoices().filter(function (v) { return /^ko/i.test(v.lang || ''); }) : [];
    if (!ss || !window.SpeechSynthesisUtterance || !voices.length) {
      E.log.push('speak:none');
      return false;
    }
    try {
      ss.cancel();
      var u = new SpeechSynthesisUtterance(text);
      u.lang = 'ko-KR'; u.rate = 0.9;
      try { u.voice = voices[0]; } catch (e) { /* 목소리 지정 실패 → 언어만 */ }
      ss.speak(u);
      E.log.push('speak:' + text);
      return true;
    } catch (e) { E.log.push('speak:error'); return false; }
  }
  function openHelp() {
    var key = document.body.getAttribute('data-screen') || 'home';
    var hp = HELP[key] || HELP.home;
    openDlg(function (box) {
      add(box, el('h2', '', '❓ 이렇게 해요'));
      var pics = el('div', 'pics');
      hp.pics.slice(0, 3).forEach(function (p, i) {
        add(pics, add(el('div', 'pic'), el('span', 'em', p[0]), el('b', '', (i + 1) + '. ' + p[1])));
      });
      var note = el('p', 'hint', '');
      note.id = 'help-voice-note';
      add(box, pics, el('p', 'say', hp.text), note,
        add(el('div', 'row'), btn('🔊 읽어 주기', '', function () {
          if (!speak(hp.text)) note.textContent = '이 컴퓨터에는 읽어 주는 목소리가 없어요. 위의 글을 읽어 주세요.';
          else note.textContent = '읽고 있어요.';
        }, 'help-speak'), btn('닫기', 'main', function () { if (window.speechSynthesis) try { speechSynthesis.cancel(); } catch (e) { /* 없음 */ } closeDlg(); }, 'help-close')));
    });
  }
  document.getElementById('help-btn').addEventListener('click', openHelp);

  /* ---------------- 1분 둘러보기(5단계, [건너뛰기] 항상 보임) ---------------- */
  var TOUR = [
    ['.tiles', '하고 싶은 일은 이 큰 버튼들 중 하나를 누르면 돼요.'],
    ['#todo', '여기에는 지금 확인할 일이 나와요. 누르면 그 화면으로 가요.'],
    ['#help-btn', '모르는 것이 있으면 언제든 [❓ 도와주세요]를 누르세요. 읽어 주기도 돼요.'],
    ['.fs-btn[data-size="2"]', '글자가 작으면 여기에서 글자 크기를 크게 바꿀 수 있어요.'],
    ['#expert-btn', '설정을 바꾸는 전문가 모드는 여기예요. 평소에는 누르지 않아도 돼요.']
  ];
  function tour(i) {
    Array.prototype.forEach.call(document.querySelectorAll('.tour-mark'), function (x) { x.classList.remove('tour-mark'); });
    if (i >= TOUR.length) { closeDlg(); store('easy_toured', 1); return; }
    var target = document.querySelector(TOUR[i][0]);
    if (target) { target.classList.add('tour-mark'); target.scrollIntoView({ block: 'center' }); }
    openDlg(function (box) {
      add(box, el('h2', '', '1분 둘러보기 (' + (i + 1) + ' / ' + TOUR.length + ')'), el('p', 'say', TOUR[i][1]),
        add(el('div', 'row'), btn(i + 1 < TOUR.length ? '다음 →' : '다 봤어요', 'main', function () { tour(i + 1); }, 'tour-next'),
          btn('건너뛰기', '', function () { tour(TOUR.length); }, 'tour-skip')));
    });
    dlg.className = 'dlg tour';
  }

  /* ---------------- 전문가 모드(비밀번호 한 번 더) ---------------- */
  function expert() {
    openDlg(function (box) {
      var pw = el('input', 'big-in'); pw.type = 'password'; pw.id = 'ex-pw'; pw.autocomplete = 'current-password';
      pw.setAttribute('aria-label', '관리자 비밀번호');
      var er = el('p', 'warn', ''); er.id = 'ex-err'; er.setAttribute('role', 'alert');
      var send = function () {
        api('POST', '/api/admin/reauth', { password: pw.value }).then(function (d) {
          if (d.ok) { location.href = '/admin'; return; }
          er.textContent = friendly(d); pw.select();
        });
      };
      pw.addEventListener('keydown', function (e) { if (e.key === 'Enter') send(); });
      add(box, el('h2', '', '전문가 모드 (설정 바꾸기)'),
        el('p', 'say', '설정을 잘못 바꾸면 행사가 멈출 수 있어요. 계속할까요?'),
        el('p', '', '계속하려면 관리자 비밀번호를 한 번 더 넣어 주세요.'), pw,
        add(el('div', 'row'), btn('👁 비밀번호 보기', '', function (e) {
          var on = pw.type === 'password'; pw.type = on ? 'text' : 'password';
          e.target.textContent = on ? '🙈 비밀번호 가리기' : '👁 비밀번호 보기';
        }, 'ex-show')), er,
        add(el('div', 'row'), btn('계속하기', 'main', send, 'ex-go'), btn('그만둘래요', '', closeDlg, 'ex-no')));
    });
  }

  /* ================= 화면들 ================= */
  SCREENS.home = function () {
    setTitle('무엇을 할까요?');
    if (!store('easy_toured')) {
      add(screen, add(el('div', 'first'), el('p', '', '처음이신가요? 1분이면 쓰는 법을 볼 수 있어요.'),
        btn('▶ 1분 둘러보기', 'main', function () { tour(0); }, 'tour-start'),
        btn('괜찮아요', '', function () { store('easy_toured', 1); home(); }, 'tour-no')));
    }
    add(screen, santaHomeBtn());
    var tiles = el('div', 'tiles');
    cfg.tiles.filter(function (t) { return t.visible; }).forEach(function (t) {
      var b = btn('', 'tile', function () { openTile(t.key); }, 'tile-' + t.key);
      add(b, el('span', 'em', t.emoji), el('span', 'nm', t.name));
      tiles.appendChild(b);
    });
    add(screen, tiles);
    add(screen, add(el('div', 'panel'), el('h3', '', '🏆 큰 화면 랭킹'), add(el('div', 'row'),   // v4.10.5
      btn('학년대별 랭킹만 열기', '', function () { window.open('/board', '_blank'); }, 'board-bands'),
      btn('모든 학생 + 학년대별 랭킹 열기', '', function () { window.open('/board/all', '_blank'); }, 'board-all'))));
    var todo = el('div', 'panel soft'); todo.id = 'todo';
    add(todo, el('h3', '', '🔔 지금 확인할 일'));
    var list = el('div', ''); todo.appendChild(list);
    function loadTodo() {
      api('GET', '/api/admin/easy/todo').then(function (d) {
        list.textContent = '';
        var items = (d.items || []).slice(0, 3);
        if (!items.length) { list.appendChild(el('p', '', '지금은 확인할 일이 없어요. 👍')); return; }
        items.forEach(function (it) {
          list.appendChild(btn(it.icon + ' ' + it.text, 'todo-item', function () {
            if (it.go === 'expert_help') expert(); else openTile(it.go);
          }));
        });
      });
    }
    loadTodo(); every(15, loadTodo);
    add(screen, todo);
    var ul = undoList();
    if (ul.length) {
      var up = add(el('div', 'panel'), el('h3', '', '↩ 30분 안에 되돌릴 수 있는 일'));
      ul.slice(0, 3).forEach(function (u) { add(up, add(el('div', 'list-row'), el('span', 'tx', u.label), undoBtn(u, home))); });
      add(screen, up);
    }
    add(screen, add(el('div', 'foot'),
      btn('🖨 사용 안내 인쇄', '', function () { window.open('/admin/easy/print', '_blank'); }, 'print-btn'),
      btn('전문가 모드 (설정 바꾸기)', 'small', expert, 'expert-btn'),
      btn('🚪 로그아웃', 'small', logout, 'logout-btn')));
  };
  function openTile(key) {
    if (key === 'coins') { startCoins({}); return; }
    go(key);
  }

  /* ---- 학생 찾기 ---- */
  var studentsCache = null;
  function loadStudents(force) {
    if (studentsCache && !force) return Promise.resolve(studentsCache);
    return api('GET', '/api/admin/students').then(function (d) {
      studentsCache = (d.students || []).filter(function (s) { return !s.disabled; });
      return studentsCache;
    });
  }
  function searchBox(onPick, draftKey) {
    var wrap = el('div', '');
    var q = el('input', 'big-in'); q.id = 'st-q'; q.type = 'search'; q.autocomplete = 'off';
    q.placeholder = '이름 또는 첫 글자 (예: 김하늘, ㄱㅎㄴ)'; q.setAttribute('aria-label', '학생 이름');
    q.value = drafts[draftKey] || '';
    var res = el('div', 'cards'); res.id = 'st-list';
    var info = el('p', 'hint', '');
    function render(list) {
      var v = q.value.trim();
      drafts[draftKey] = q.value; saveDrafts();
      res.textContent = '';
      var hit = list.filter(function (s) { return !v || window.XHangul.matches(s.name, v); });
      info.textContent = v ? (hit.length ? '학생 ' + hit.length + '명이 나왔어요.' + (hit.length > 12 ? ' 처음 12명만 보여요. 이름을 더 써 주세요.' : '')
        : '그런 이름의 학생이 없어요. 글자를 다시 확인해 주세요.') : '이름을 쓰면 학생이 나와요. 지금은 처음 12명이에요.';
      hit.slice(0, 12).forEach(function (s) { res.appendChild(onPick(s)); });
    }
    q.addEventListener('input', function () { loadStudents().then(render); });
    add(wrap, q, info, res);
    loadStudents(true).then(render);
    setTimeout(function () { q.focus(); }, 0);
    return wrap;
  }
  function studentHead(card, s) {
    add(card, el('div', 'nm', s.name), el('div', 'meta', s.grade + ' · 🪙 코인 ' + s.coins_balance + '개'));
  }
  SCREENS.students = function () {
    setTitle('👦 학생 찾기');
    add(screen, searchBox(function (s) {
      var card = el('div', 'card'); card.setAttribute('data-sid', s.id);
      studentHead(card, s);
      add(card, add(el('div', 'acts'),
        btn('🪙 코인 주기', 'main', function () { startCoins({ student: s, mode: 'give', step: 3 }); }),
        btn('➖ 코인 빼기', '', function () { startCoins({ student: s, mode: 'deduct', step: 3 }); }),
        btn('🔑 비밀번호 다시 만들기', '', function () { newPin(s); }),
        btn('📜 기록 보기', '', function () { go('ledger', { student: s }); })));
      return card;
    }, 'st_q'));
  };
  function newPin(s) {
    ask(s.name + ' 학생의 비밀번호를 새로 만듭니다. 예전 비밀번호로는 이제 로그인할 수 없어요.', '네, 새로 만듭니다', function () {
      var a = new Uint8Array(4); window.crypto.getRandomValues(a);
      var pin = Array.prototype.map.call(a, function (x) { return String(x % 10); }).join('');
      api('POST', '/api/admin/students/' + s.id, { pin: pin }).then(function (d) {
        if (!d.ok) { say(friendly(d), true); return; }
        openDlg(function (box) {
          add(box, el('p', 'done-big', '✅ 완료했어요'), el('p', 'say', s.name + ' 학생의 새 비밀번호'),
            add(el('div', 'stat'), (function () { var x = el('span', 'n', pin); x.id = 'pin-new'; return x; })()),
            el('p', '', '학생에게 이 숫자 4개를 알려 주세요. 창을 닫으면 다시 볼 수 없어요.'),
            btn('학생에게 알려 줬어요 (닫기)', 'main', closeDlg, 'pin-close'));
        });
      });
    });
  }
  SCREENS.ledger = function (p) {
    var s = p.student;
    setTitle('📜 ' + s.name + ' 학생 코인 기록');
    var box = el('div', 'panel'); add(screen, box);
    box.appendChild(el('p', '', '불러오는 중이에요…'));
    api('GET', '/api/admin/students/' + s.id + '/ledger').then(function (d) {
      box.textContent = '';
      var rows = d.ledger || [];
      if (!rows.length) { box.appendChild(el('p', '', '아직 기록이 없어요.')); return; }
      rows.slice(0, 50).forEach(function (r) {
        var c = r.coins || 0;
        add(box, add(el('div', 'list-row'), el('span', 'tx', (r.at ? hhmm(r.at) + ' · ' : '') + r.what),
          el('b', c < 0 ? 'warn' : 'good', (c > 0 ? '받음 +' : c < 0 ? '뺌 ' : '') + c + '개' + (r.cancelled ? ' (되돌림)' : ''))));
      });
    });
  };

  /* ---- 코인 주기 · 빼기 (1 학생 → 2 주기/빼기 → 3 숫자 → 4 이유 → 5 확인 → 완료) ---- */
  var COIN_STEPS = ['학생 고르기', '주기 · 빼기', '숫자 쓰기', '이유 고르기', '확인'];
  var KIND_WORDS = { deduct: '쓸 수 있는 코인만 빼기 (순위는 그대로)', recover: '잘못 준 코인 되돌리기 (순위도 내려감)' };
  function startCoins(init) {
    var f = drafts.coin || {};
    if (init.student) f = { student: init.student, mode: init.mode, kind: 'deduct', step: init.step || 3 };
    else if (!f.step || f.step > 5) f = { step: 1, kind: 'deduct' };
    drafts.coin = f; saveDrafts();
    go('coins');
  }
  SCREENS.coins = function (p, top) {
    var f = drafts.coin || (drafts.coin = { step: 1, kind: 'deduct' });
    top.params.onBack = function () {
      if (f.step > 1 && f.step <= 5) { f.step -= 1; saveDrafts(); show('coins'); return true; }
      return false;
    };
    setTitle('🪙 코인 주기 · 빼기');
    if (f.step <= 5) setSteps(COIN_STEPS, f.step);
    function next() { f.step += 1; saveDrafts(); show('coins'); }
    var sName = f.student ? f.student.name : '';
    if (f.step === 1) {
      add(screen, el('h2', '', '1. 누구에게 할까요?'), searchBox(function (s) {
        var card = el('div', 'card'); card.setAttribute('data-sid', s.id);
        studentHead(card, s);
        card.appendChild(btn('✔ 이 학생 고르기', 'main wide', function () { f.student = s; next(); }));
        return card;
      }, 'coin_q'));
    } else if (f.step === 2) {
      add(screen, el('h2', '', '2. ' + sName + ' 학생에게 무엇을 할까요?'));
      var kinds = el('div', 'panel'); kinds.hidden = f.mode !== 'deduct';
      var give = btn('🪙 코인 주기', 'main', function () { f.mode = 'give'; next(); }, 'c-give');
      var take = btn('➖ 코인 빼기', '', function () { f.mode = 'deduct'; saveDrafts(); show('coins'); }, 'c-take');
      take.setAttribute('aria-pressed', f.mode === 'deduct' ? 'true' : 'false');
      add(screen, add(el('div', 'row'), give, take));
      if (f.mode === 'deduct') {
        add(kinds, el('h3', '', '어떻게 뺄까요?'));
        ['deduct', 'recover'].forEach(function (k) {
          var b = btn(KIND_WORDS[k], 'wide', function () { f.kind = k; saveDrafts(); show('coins'); }, 'c-kind-' + k);
          b.setAttribute('aria-pressed', f.kind === k ? 'true' : 'false');
          add(kinds, add(el('div', 'row'), b));
        });
        add(kinds, btn('다음 →', 'main', next, 'c-next'));
        add(screen, kinds);
      }
    } else if (f.step === 3) {
      var giving = f.mode === 'give';
      add(screen, el('h2', '', '3. 코인 몇 개를 ' + (giving ? '줄까요?' : '뺄까요?')));
      var amt = el('input', 'big-in amount'); amt.id = 'c-amt'; amt.type = 'text'; amt.setAttribute('inputmode', 'numeric');
      amt.setAttribute('aria-label', '코인 개수'); amt.autocomplete = 'off'; amt.value = f.amount || '';
      var pv = el('p', 'say', ''); pv.id = 'c-pv';
      var nb = btn('다음 →', 'main', function () { if (!nb.disabled) next(); }, 'c-next');
      var bal = null;
      function upd() {
        var v = digits(amt.value); if (amt.value !== v) amt.value = v;
        f.amount = v; saveDrafts();
        var n = parseInt(v || '0', 10);
        pv.className = 'say';
        if (!n) { pv.textContent = '숫자를 써 주세요. (예: 10)'; nb.disabled = true; return; }
        if (bal === null) { pv.textContent = '지금 코인을 확인하고 있어요…'; nb.disabled = true; return; }
        if (!giving && n > bal) { pv.className = 'say warn'; pv.textContent = '⚠️ 지금 뺄 수 있는 코인은 ' + bal + '개까지예요.'; nb.disabled = true; return; }
        pv.textContent = '지금 ' + bal + '개 → ' + (giving ? bal + n : bal - n) + '개';
        nb.disabled = false;
      }
      amt.addEventListener('input', upd);
      amt.addEventListener('keydown', function (e) { if (e.key === 'Enter' && !nb.disabled) next(); });
      var quick = el('div', 'row');
      [5, 10, 20, 50].forEach(function (q) { quick.appendChild(btn(q + '개', 'small', function () { amt.value = String(q); upd(); amt.focus(); })); });
      add(screen, amt, quick, pv, nb);
      api('POST', '/api/admin/coins/deduct/preview', { items: [{ student_id: f.student.id, amount: 1 }], kind: f.kind }).then(function (d) {
        var r = (d.rows || [])[0];
        bal = r ? r.balance : (f.student.coins_balance || 0);
        f.balance = bal; saveDrafts(); upd();
      });
      upd();
      setTimeout(function () { amt.focus(); }, 0);
    } else if (f.step === 4) {
      var giving4 = f.mode === 'give';
      add(screen, el('h2', '', '4. 왜 ' + (giving4 ? '주나요?' : '빼나요?')));
      var box = el('div', 'row'); add(screen, box);
      var other = el('input', 'big-in'); other.id = 'c-other'; other.maxLength = 30; other.placeholder = '이유를 직접 써 주세요';
      other.setAttribute('aria-label', '이유 직접 쓰기');
      var nb4 = btn('다음 →', 'main', function () {
        if (f.reasonOther) f.reason = other.value.trim();
        if (!f.reason) { say('이유를 골라 주세요.', true); return; }
        next();
      }, 'c-next');
      function pick(r, isOther) {
        var b = btn(isOther ? '✏️ 기타 (직접 쓰기)' : r, '', function () {
          f.reasonOther = !!isOther; f.reason = isOther ? other.value.trim() : r; saveDrafts(); show('coins');
        });
        b.setAttribute('aria-pressed', (isOther ? !!f.reasonOther : (!f.reasonOther && f.reason === r)) ? 'true' : 'false');
        box.appendChild(b);
      }
      var url = giving4 ? '/api/admin/activities' : '/api/admin/coins/deduct/config';
      api('GET', url).then(function (d) {
        var list = giving4 ? (cfg.give_reasons || []).concat((d.activities || []).map(function (a) { return a.name; }).filter(Boolean)) : (d.reasons || []);
        list = list.filter(function (r, i) { return list.indexOf(r) === i; });
        list.filter(function (r) { return r !== '기타'; }).slice(0, 8).forEach(function (r) { pick(r, false); });
        pick('', true);
        if (f.reasonOther) {
          other.value = f.reason || '';
          other.addEventListener('input', function () { f.reason = other.value.trim(); saveDrafts(); });
          add(screen, other);
          setTimeout(function () { other.focus(); }, 0);
        }
        add(screen, el('div', 'row'), nb4);
      });
    } else if (f.step === 5) {
      var n5 = parseInt(f.amount, 10), b5 = f.balance || 0, give5 = f.mode === 'give';
      var sentence = give5
        ? sName + ' 학생에게 코인 ' + n5 + '개를 줍니다. ' + b5 + '개 → ' + (b5 + n5) + '개'
        : sName + ' 학생의 코인 ' + n5 + '개를 뺍니다. ' + b5 + '개 → ' + (b5 - n5) + '개 (' + KIND_WORDS[f.kind] + ')';
      var s5 = el('p', 'say', sentence); s5.id = 'c-sentence';
      add(screen, el('h2', '', '5. 맞는지 확인해 주세요'), s5, el('p', '', '이유: ' + f.reason),
        add(el('div', 'row'), btn(give5 ? '✅ 네, 줍니다' : '✅ 네, 뺍니다', 'main', doCoins, 'c-yes'),
          btn('✏️ 숫자 고치기', '', function () { f.step = 3; saveDrafts(); show('coins'); }, 'c-fix')));
    } else {
      add(screen, el('p', 'done-big', '✅ 완료했어요'), el('p', 'say', f.doneText || ''));
      var u = (store('easy_undo') || [])[0];
      var row = el('div', 'row');
      if (u && u.flow === f.req) row.appendChild(undoBtn(u, function () { drafts.coin = { step: 1, kind: 'deduct' }; saveDrafts(); home(); }));
      add(row, btn('🪙 다른 학생에게 하기', 'main', function () { drafts.coin = { step: 1, kind: 'deduct' }; saveDrafts(); show('coins'); }, 'c-again'),
        btn('🏠 처음 화면으로', '', home));
      add(screen, row);
      stepsEl.hidden = true;
    }
    function doCoins() {
      var n = parseInt(f.amount, 10);
      f.req = f.req || rid(); saveDrafts();
      var req = f.mode === 'give'
        ? api('POST', '/api/admin/awards', { student_ids: [f.student.id], coins: n, stars: 0, activity: f.reason, memo: '', request_key: f.req })
        : api('POST', '/api/admin/coins/deduct', { student_id: f.student.id, amount: n, kind: f.kind, reason: f.reason, request_id: f.req });
      req.then(function (d) {
        if (!d.ok) { say(friendly(d), true); return; }
        var lid = f.mode === 'give' ? (d.ledger_ids || {})[f.student.id] : ((d.done || [])[0] || {}).ledger_id;
        var after = f.mode === 'give' ? (f.balance || 0) + n : (((d.done || [])[0] || {}).after);
        f.doneText = f.student.name + ' 학생 코인: 이제 ' + after + '개';
        if (lid) pushUndo({ kind: f.mode === 'give' ? 'award' : 'deduct', id: lid, flow: f.req,
          label: f.student.name + ' 학생 코인 ' + (f.mode === 'give' ? '+' : '-') + n + '개',
          undo_text: f.student.name + ' 학생에게 한 코인 ' + (f.mode === 'give' ? '주기' : '빼기') + ' ' + n + '개를 되돌립니다.',
          undo_done: f.student.name + ' 학생의 코인이 원래대로 돌아갔어요.' });
        studentsCache = null;
        f.step = 6; f.amount = ''; f.reason = ''; f.reasonOther = false;
        saveDrafts(); show('coins');
        f.req = null; saveDrafts();
      });
    }
  };

  /* ---- 공지 올리기 (1 쓰기 → 2 미리 보기 → 3 올리기) ---- */
  SCREENS.notice = function (p, top) {
    var n = drafts.notice || (drafts.notice = { step: 1, text: '' });
    top.params.onBack = function () { if (n.step === 2) { n.step = 1; saveDrafts(); show('notice'); return true; } return false; };
    setTitle('📢 공지 올리기');
    var max = 60;
    var live = el('div', 'panel soft'); live.id = 'n-live';
    function loadLive() {
      api('GET', '/api/admin/announce').then(function (d) {
        max = d.max || max;
        live.textContent = '';
        add(live, el('h3', '', '지금 올라가 있는 공지'));
        var l = d.live || [];
        if (!l.length) { live.appendChild(el('p', '', '지금 올라가 있는 공지가 없어요.')); return; }
        l.forEach(function (a) {
          add(live, add(el('div', 'list-row'), el('span', 'tx', '📢 ' + a.text),
            btn('⬇ 내리기', 'danger', function () {
              ask('이 공지를 내립니다: "' + a.text + '"', '네, 내립니다', function () {
                api('POST', '/api/admin/announce/clear', { id: a.id }).then(function (x) {
                  if (!x.ok) { say(friendly(x), true); return; }
                  say('✅ 공지를 내렸어요.'); loadLive();
                });
              }, true);
            })));
        });
      });
    }
    if (n.step <= 3) setSteps(['내용 쓰기', '미리 보기', '올리기'], n.step);
    if (n.step === 1) {
      add(screen, live); loadLive();
      add(screen, el('h2', '', '1. 무엇을 알릴까요?'));
      var quick = el('div', 'row');
      var ta = el('textarea', 'big-in'); ta.id = 'n-text'; ta.setAttribute('aria-label', '공지 내용'); ta.value = n.text || '';
      var cnt = el('p', 'count', ''); cnt.id = 'n-count';
      var nb = btn('다음: 미리 보기 →', 'main', function () {
        if (!ta.value.trim()) { say('알릴 내용을 써 주세요.', true); return; }
        n.step = 2; saveDrafts(); show('notice');
      }, 'n-next');
      function upd() {
        if (ta.value.length > max) ta.value = ta.value.slice(0, max);
        n.text = ta.value; saveDrafts();
        cnt.textContent = ta.value.length + ' / ' + max + '자';
      }
      ta.addEventListener('input', upd);
      (cfg.quick_notices || []).forEach(function (q) { quick.appendChild(btn(q, '', function () { ta.value = q; upd(); ta.focus(); })); });
      if (cfg.quick_notices && cfg.quick_notices.length) add(screen, el('p', 'hint', '자주 쓰는 공지를 누르면 아래 칸에 들어가요.'), quick);
      add(screen, ta, cnt, nb);
      api('GET', '/api/admin/announce').then(function (d) { max = d.max || max; ta.maxLength = max; upd(); });
      upd();
      setTimeout(function () { ta.focus(); }, 0);
    } else if (n.step === 2) {
      var pv = el('div', 'preview', '📢 ' + n.text); pv.id = 'n-preview';
      add(screen, el('h2', '', '2. 이렇게 보여요'), el('p', '', '학생 휴대폰과 큰 화면 위쪽에 이렇게 나와요.'), pv,
        add(el('div', 'row'), btn('📢 올리기', 'main', function () {
          api('POST', '/api/admin/announce', { text: n.text, target: 'all', duration: 0 }).then(function (d) {
            if (!d.ok) { say(friendly(d), true); return; }
            var a = d.announcement || {};
            pushUndo({ kind: 'notice', id: a.id, label: '공지 "' + n.text + '"', undo_text: '방금 올린 공지 "' + n.text + '"를 내립니다.', undo_done: '공지를 내렸어요.' });
            n.step = 3; n.sent = n.text; n.text = ''; saveDrafts(); show('notice');
          });
        }, 'n-send'), btn('✏️ 고치기', '', function () { n.step = 1; saveDrafts(); show('notice'); }, 'n-fix')));
    } else {
      add(screen, el('p', 'done-big', '✅ 완료했어요'), el('p', 'say', '공지를 올렸어요: "' + (n.sent || '') + '"'));
      var u = (store('easy_undo') || [])[0];
      var row = el('div', 'row');
      if (u && u.kind === 'notice') row.appendChild(undoBtn(u, function () { show('notice'); }));
      add(row, btn('📢 새 공지 쓰기', 'main', function () { n.step = 1; saveDrafts(); show('notice'); }, 'n-again'), btn('🏠 처음 화면으로', '', home));
      add(screen, row, live); loadLive();
      n.step = 1; saveDrafts();
      setSteps(['내용 쓰기', '미리 보기', '올리기'], 3);
    }
  };

  /* ---- 보드게임 결과 · 줄 보기 ---- */
  var STATE_WORDS = { free: '비어 있음', gather: '사람 모으는 중', playing: '경기 중', result_wait: '결과 기다림', cleanup: '정리 중', paused: '잠시 멈춤' };
  SCREENS.stations = function () {
    setTitle('🎲 보드게임 결과 · 줄 보기');
    var wrap = el('div', 'cards'); wrap.id = 'g-cards';
    add(screen, wrap);
    function load() {
      if (!dlg.hidden) return;
      api('GET', '/api/admin/stations').then(function (d) {
        wrap.textContent = '';
        var list = (d.stations || []).filter(function (s) { return s.active && !s.archived; });
        if (!list.length) { wrap.appendChild(el('p', '', '아직 보드게임 테이블이 없어요.')); return; }
        list.forEach(function (s) {
          var st = s.state || {};
          var card = el('div', 'card'); card.setAttribute('data-station', s.id);
          add(card, el('div', 'nm', (s.emoji || '🎲') + ' ' + s.name),
            el('p', 'state', (st.emoji || '') + ' ' + (STATE_WORDS[st.key] || st.label || '')),
            el('p', 'meta', '줄 서 있는 학생 ' + (s.queue || []).length + '명'));
          if (s.auto_match) {   // v4.10.0 승·패 고르기·최근 기록 고치기는 게임별 관리자 화면에서
            add(card, btn('🏆 관리자 화면 열기', 'main wide', function () { location.href = '/manage/' + s.id ; }));
            wrap.appendChild(card);
            return;
          }
          (s.matches || []).filter(function (m) { return m.status === 'playing' || m.status === 'result_wait'; }).forEach(function (m) {
            var names = (m.participants_full || []).filter(function (x) { return x.status === 'arrived'; }).map(function (x) { return x.name; }).join(', ');
            add(card, el('p', 'hint', (s.sets > 1 ? m.set_no + '번 자리 · ' : '') + (names || '')),
              btn('📝 결과 넣기', 'main wide', function () { openResult(s, m); }));
          });
          wrap.appendChild(card);
        });
      });
    }
    function openResult(s, m) {
      openDlg(function (box) {
        add(box, el('h2', '', '📝 ' + s.name + ' 결과 넣기'));
        var holder = el('div', 'res-box'); holder.id = 'res-box';
        add(box, holder, add(el('div', 'row'), btn('닫기', '', function () { closeDlg(); load(); }, 'res-close')));
        window.XS.result(holder, { mid: m.id, onSaved: function () { setTimeout(function () { closeDlg(); say('✅ 결과를 저장했어요.'); load(); }, 900); },
          onClose: function () { closeDlg(); load(); } });
      }, true);
    }
    load(); every(10, load);
  };

  /* ---- 산타 마켓 ---- */
  // v4.9.0 상품·가격: 가격 바꾸기, 품절, 상품 추가(이름·가격·사진). 재고·1인 제한·카테고리는 전문가 모드.
  function marketItems() {
    var p = el('div', 'panel'); p.id = 'm-items';
    var list = el('div', ''), ready = el('div', ''); ready.id = 'm-ready';
    add(p, el('h3', '', '🏷 상품과 가격'), el('p', 'hint', '여기서 정한 가격이 두 키오스크에 똑같이 나와요.'), list, ready,
      add(el('div', 'row'), btn('➕ 상품 추가', '', addItem, 'm-add')));
    function done(d, text) { if (!d.ok) { say(friendly(d), true); return false; } say(text); draw(d.items || [], d.presets || []); return true; }
    function picture(it) {
      var pic = el(it.image ? 'img' : 'span', it.image ? '' : 'noimg', it.image ? null : '🍪');
      if (it.image) { pic.src = it.image; pic.alt = ''; }
      return pic;
    }
    function priceInput(name, value) {
      var pr = el('input', 'm-price'); pr.type = 'text'; pr.inputMode = 'numeric'; pr.maxLength = 6; pr.value = value;
      pr.setAttribute('aria-label', name + ' 가격');
      return pr;
    }
    function drawReady(presets) {   // 준비된 그림: 가격을 넣어 추가해야 팔기 시작
      ready.textContent = '';
      ready.hidden = !presets.length;
      if (!presets.length) return;
      add(ready, el('h3', '', '🖼 준비된 상품'), el('p', 'hint', '가격을 쓰고 [팔기 시작]을 누르면 키오스크에 나와요.'));
      presets.forEach(function (x) {
        var pr = priceInput(x.name, ''); pr.placeholder = '가격';
        var row = add(el('div', 'list-row m-item'), picture(x), el('span', 'tx', x.name), pr, el('span', '', '코인'),
          btn('팔기 시작', 'main', function () {
            if (!+digits(pr.value)) { say(x.name + ' 가격을 숫자로 써 주세요.', true); return; }
            api('POST', '/api/admin/market/items', { name: x.name, price: digits(pr.value), on_sale: true, preset: x.key })
              .then(function (d) { done(d, '✅ ' + x.name + '을(를) ' + digits(pr.value) + '코인에 팔기 시작했어요.'); });
          }));
        row.setAttribute('data-preset', x.key);
        ready.appendChild(row);
      });
    }
    function draw(items, presets) {
      // 다른 상품에 쓰던 가격이 다시 그릴 때 지워지지 않게 잠깐 보관
      var typed = {};
      Array.prototype.forEach.call(p.querySelectorAll('[data-preset]'), function (r) { typed[r.getAttribute('data-preset')] = r.querySelector('input').value; });
      drawReady(presets);
      Array.prototype.forEach.call(p.querySelectorAll('[data-preset]'), function (r) { r.querySelector('input').value = typed[r.getAttribute('data-preset')] || ''; });
      list.textContent = '';
      items = items.filter(function (x) { return !x.archived; });
      if (!items.length) list.appendChild(el('p', '', '아직 파는 상품이 없어요. 아래에서 골라 주세요.'));
      items.forEach(function (it) {
        var pr = priceInput(it.name, it.price);
        var row = add(el('div', 'list-row m-item'), picture(it),
          el('span', 'tx', it.name + (!it.on_sale ? ' (판매 안 함)' : it.sold_out ? ' (품절)' : '')), pr, el('span', '', '코인'),
          btn('가격 저장', '', function () {
            api('POST', '/api/admin/market/items/' + it.id, { price: digits(pr.value) }).then(function (d) { done(d, '✅ ' + it.name + ' 가격을 ' + digits(pr.value) + '코인으로 바꿨어요.'); });
          }),
          btn(it.manual_sold_out ? '다시 판매' : '품절', '', function () {
            api('POST', '/api/admin/market/items/' + it.id, { sold_out: !it.manual_sold_out }).then(function (d) { done(d, it.manual_sold_out ? '✅ 다시 팔아요.' : '✅ 품절로 바꿨어요.'); });
          }));
        row.setAttribute('data-item', String(it.id));
        list.appendChild(row);
      });
    }
    function addItem() {
      openDlg(function (box) {
        function field(id, label, type) {
          var i = el('input', 'big-in'); i.id = id; i.type = type;
          add(box, add(el('label', ''), el('b', '', label), i));
          return i;
        }
        add(box, el('h2', '', '➕ 상품 추가'));
        var n = field('m-new-name', '상품 이름', 'text'); n.maxLength = 30;
        var c = field('m-new-price', '가격(코인)', 'text'); c.inputMode = 'numeric'; c.maxLength = 6;
        var f = field('m-new-file', '그림 (안 넣어도 돼요)', 'file'); f.accept = 'image/png,image/jpeg,image/webp';
        var bad = el('p', 'warn', ''); bad.setAttribute('role', 'alert');
        var save = btn('저장', 'main', function () {
          var fd = new FormData();
          fd.append('name', n.value.trim()); fd.append('price', digits(c.value)); fd.append('on_sale', '1');
          if (f.files[0]) fd.append('file', f.files[0]);
          save.disabled = true;
          fetch('/api/admin/market/items', { method: 'POST', credentials: 'same-origin', headers: { 'X-CG': '1' }, body: fd })
            .then(function (r) { return r.json(); }).catch(function () { return { ok: false }; }).then(function (d) {
              save.disabled = false;
              if (!d.ok) { bad.textContent = '⚠️ ' + friendly(d); return; }
              closeDlg(); done(d, '✅ ' + n.value.trim() + ' 상품을 추가했어요.');
            });
        }, 'm-new-save');
        add(box, bad, add(el('div', 'row'), save, btn('취소', '', closeDlg)));
      });
    }
    api('GET', '/api/admin/market').then(function (d) { if (d.ok) draw(d.items || [], d.presets || []); });
    return p;
  }
  SCREENS.market = function () {
    setTitle('🎅 산타 마켓');
    var box = el('div', ''); add(screen, box);
    api('GET', '/api/admin/market/dashboard').then(function (d) {
      box.appendChild(window.XKioskPanel.build({ api: api, ask: ask, fail: function (x) { say(friendly(x), true); } }));   // v4.9.0
      if (!d.enabled) { box.appendChild(el('p', 'say', '지금은 산타 마켓이 꺼져 있어요. 키오스크를 열면 저절로 켜져요.')); }
      else box.appendChild(el('p', 'say', '오늘 결제 ' + d.today_payments + '건 · 코인 ' + d.today_coins + '개'));
      add(box, marketItems());
      var lp = add(el('div', 'panel'), el('h3', '', '최근 결제 · 환불'));
      lp.id = 'm-recent';
      add(box, lp);
      function loadOrders() {
        api('GET', '/api/admin/market/orders').then(function (o) {
          Array.prototype.slice.call(lp.querySelectorAll('.list-row, p')).forEach(function (x) { x.remove(); });
          var rows = (o.orders || []).slice(0, 10);
          if (!rows.length) { lp.appendChild(el('p', '', '아직 결제가 없어요.')); return; }
          rows.forEach(function (r) {
            var row = add(el('div', 'list-row'), el('span', 'tx', hhmm(r.created_at) + ' · ' + r.order_no + ' · ' + r.name + ' · ' + (r.items_text || r.memo || '') + ' · 코인 ' + r.total + '개'),
              el('b', r.status === 'done' ? 'good' : 'warn', r.status === 'done' ? '✔ 결제됨' : '↩ 환불됨'));
            if (r.status === 'done') row.appendChild(btn('↩ 환불하기', '', function () {
              ask(r.name + ' 학생의 ' + r.order_no + ' 결제를 환불합니다. 코인 ' + r.total + '개가 학생에게 돌아가요.', '네, 환불합니다', function () {
                api('POST', '/api/admin/market/orders/' + r.id + '/refund', {}).then(function (x) {
                  if (!x.ok) { say(friendly(x), true); return; }
                  say('✅ 환불했어요. 코인 ' + r.total + '개가 ' + r.name + ' 학생에게 돌아갔어요.'); loadOrders();
                });
              }, true);
            }));
            lp.appendChild(row);
          });
        });
      }
      loadOrders(); every(20, loadOrders);
    });
  };

  /* ---- 🎅 산타 출동 (v4.5.0) — 시간 → 몇 배 → 시작. 진행 중이면 [지금 끝내기]·[N분 연장] ---- */
  var SN = { off: 0, d: null };
  function mmss(sec) { sec = Math.max(0, Math.ceil(sec)); var m = Math.floor(sec / 60), x = sec % 60; return m + '분 ' + (x < 10 ? '0' : '') + x + '초'; }
  function santaLoad() {
    return api('GET', '/api/admin/santa').then(function (d) {
      if (d.ok) { SN.d = d; SN.off = (+d.state.server_now || Date.now() / 1000) - Date.now() / 1000; }
      return d;
    });
  }
  function santaLeft() { var r = SN.d && SN.d.current; return r ? r.end_at - (Date.now() / 1000 + SN.off) : 0; }
  function santaHomeBtn() {
    var b = btn('', 'santa-big', function () { go('santa'); }, 'santa-btn');
    var nm = el('span', 'nm', '🎅 산타 출동!'), sub = el('span', 'sub', '정해진 시간 동안 게임 코인을 더 줘요');
    add(b, nm, sub);
    function draw() {
      var left = santaLeft();
      if (left > 0) {
        b.classList.add('on');
        nm.textContent = '🎅 산타 출동 중 · 코인 ' + SN.d.current.mult_text + '배';
        sub.textContent = mmss(left) + ' 남음 · 눌러서 끝내기나 연장';
      } else {
        b.classList.remove('on');
        nm.textContent = '🎅 산타 출동!';
        sub.textContent = '정해진 시간 동안 게임 코인을 더 줘요';
      }
    }
    santaLoad().then(draw);
    every(1, draw); every(15, function () { santaLoad().then(draw); });
    return b;
  }
  SCREENS.santa = function (p, top) {
    setTitle('🎅 산타 출동');
    var box = el('div', ''); add(screen, box);
    var st = top.params;
    st.step = st.step || 1;
    st.onBack = function () { if (st.step > 1 && !santaLeft()) { st.step -= 1; draw(); return true; } return false; };
    function draw() {
      box.textContent = '';
      var d = SN.d;
      if (!d) { box.appendChild(el('p', 'say', '불러오는 중이에요…')); return; }
      var s = d.settings;
      if (santaLeft() > 0) { running(); return; }
      if (st.min === undefined) st.min = s.default_min;
      if (st.mult === undefined) st.mult = s.default_mult;
      setSteps(['시간 고르기', '몇 배로 할까요', '시작하기'], st.step);
      if (st.step === 1) {
        box.appendChild(el('p', 'say', '몇 분 동안 산타가 출동할까요?'));
        var row = el('div', 'row choice');
        s.durations.forEach(function (m) {
          var b = btn(m + '분', '', function () { st.min = m; st.step = 2; draw(); }, 'sm-' + m);
          b.setAttribute('aria-pressed', st.min === m ? 'true' : 'false');
          row.appendChild(b);
        });
        box.appendChild(row);
        var inp = el('input', 'big-in amount'); inp.id = 'sm-custom'; inp.inputMode = 'numeric'; inp.setAttribute('aria-label', '직접 입력(1~60분)');
        inp.placeholder = '1~60';
        var er = el('p', 'warn', ''); er.setAttribute('role', 'alert');
        add(box, el('p', '', '다른 시간은 직접 입력(1~60분):'), add(el('div', 'row'), inp,
          btn('이 시간으로', 'main', function () {
            var v = +digits(inp.value);
            if (!(v >= 1 && v <= 60)) { er.textContent = '1부터 60까지 숫자로 써 주세요.'; return; }
            st.min = v; st.step = 2; draw();
          }, 'sm-custom-go')), er);
      } else if (st.step === 2) {
        box.appendChild(el('p', 'say', st.min + '분 동안 코인을 몇 배로 줄까요?'));
        var row2 = el('div', 'row choice');
        s.multipliers.forEach(function (m) {
          var t = (Math.round(m * 10) / 10) + '배';
          var b = btn(t, '', function () { st.mult = m; st.step = 3; draw(); }, 'sx-' + String(m).replace('.', '_'));
          b.setAttribute('aria-pressed', st.mult === m ? 'true' : 'false');
          row2.appendChild(b);
        });
        box.appendChild(row2);
      } else {
        var mt = (Math.round(st.mult * 10) / 10);
        var names = [];
        Object.keys(s.targets).forEach(function (k) { if (s.targets[k]) names.push(s.target_labels[k]); });
        add(box, el('p', 'say big-say', '지금부터 ' + st.min + '분 동안 게임 코인 ' + mt + '배! 시작할까요?'),
          el('p', 'hint', '더 주는 곳: ' + names.join(', ') + '. 선생님이 주는 코인과 산타 마켓은 그대로예요.'),
          d.rehearsal ? el('p', 'warn', '🧪 지금은 연습 중이라 연습 기록으로 남아요.') : null,
          add(el('div', 'row'), btn('🎅 시작', 'main', function () {
            api('POST', '/api/admin/santa/start', { minutes: st.min, mult: st.mult }).then(function (x) {
              if (!x.ok) { say(friendly(x), true); return; }
              st.step = 1;
              santaLoad().then(function () { draw(); say('🎅 산타가 출동했어요! 학생 휴대폰에 알림이 갔어요.'); });
            });
          }, 'santa-go'), btn('아니요, 그만둘래요', '', home, 'santa-no')));
      }
    }
    function running() {
      setSteps(['시간 고르기', '몇 배로 할까요', '시작하기'], 3);
      stepsEl.hidden = true;
      var r = SN.d.current, s = SN.d.settings;
      var big = el('div', 'santa-count'); big.id = 'santa-left';
      add(box, el('p', 'say', '🎅 산타 출동 중이에요 · 코인 ' + r.mult_text + '배'), big,
        add(el('div', 'row'), btn('⏹ 지금 끝내기', 'danger', function () {
          ask('산타 출동을 지금 끝낼까요? 끝나면 코인은 다시 원래대로 줘요.', '네, 지금 끝냅니다', function () {
            api('POST', '/api/admin/santa/end', { id: r.id }).then(function (x) {
              if (!x.ok) { say(friendly(x), true); return; }
              santaLoad().then(function () { draw(); say('🎅 산타 출동을 끝냈어요.'); });
            });
          }, true);
        }, 'santa-end'), btn('➕ ' + s.extend_min + '분 연장', 'main', function () {
          api('POST', '/api/admin/santa/extend', { id: r.id }).then(function (x) {
            if (!x.ok) { say(friendly(x), true); return; }
            santaLoad().then(function () { draw(); say('➕ ' + s.extend_min + '분 늘렸어요.'); });
          });
        }, 'santa-extend')));
      function tick() { var l = santaLeft(); big.textContent = l > 0 ? mmss(l) + ' 남음' : '끝났어요'; if (l <= 0) santaLoad().then(draw); }
      tick();
    }
    santaLoad().then(draw);
    every(1, function () { var b = document.getElementById('santa-left'); if (b) { var l = santaLeft(); b.textContent = l > 0 ? mmss(l) + ' 남음' : '끝났어요'; } });
    every(15, function () { santaLoad().then(function () { if (!document.getElementById('dlg') || document.getElementById('dlg').hidden) draw(); }); });
  };

  /* ---- 오늘 현황 ---- */
  /* ---- v4.10.8 선생님이 확인하는 미션(코스튬 등) ---- */
  SCREENS.missions = function () {
    setTitle('🎖️ 미션 포인트 주기');
    add(screen, window.XMissionPanel.build({ api: api, fail: function (d) { say(friendly(d), true); } }));
  };

  SCREENS.status = function () {
    setTitle('📊 오늘 현황');
    var grid = el('div', 'stat-cards'); grid.id = 's-cards'; add(screen, grid);
    function card(n, label, sub) { return add(el('div', 'stat'), el('div', 'n', n), el('div', 'l', label), sub ? el('div', 'hint', sub) : null); }
    function load() {
      api('GET', '/api/admin/easy/status').then(function (d) {
        if (!d.ok) return;
        grid.textContent = '';
        add(grid, card(d.students + '명', '👦 참가 학생', '지금 접속 ' + d.online + '명'), card(d.missions_done + '개', '✅ 끝낸 미션'),
          card(d.coins_given + '개', '🪙 오늘 준 코인'), card(d.matches_live + '개', '🎲 진행 중 경기'),
          d.market_on ? card(d.market_payments + '건', '🎅 오늘 산타 마켓 결제') : null);
        if (d.santa) grid.appendChild(card(d.santa.count + '번', '🎅 오늘 산타 출동', '보너스 ' + d.santa.bonus + '코인'));
      });
    }
    load(); every(15, load);
  };

  /* ---------------- 로그아웃·자동 로그아웃 ---------------- */
  function logout() {
    api('POST', '/api/admin/logout', {}).then(function () { location.href = '/admin'; });
  }
  var lastAct = Date.now();
  ['pointerdown', 'keydown'].forEach(function (ev) { document.addEventListener(ev, function () { lastAct = Date.now(); }, true); });
  setInterval(function () { if (Date.now() - lastAct > cfg.logout_min * 60000) logout(); }, 30000);

  /* ---------------- 시작 ---------------- */
  E.say = say; E.speak = speak;
  api('GET', '/api/admin/easy/config').then(function (d) {
    if (d.ok) cfg = d;
    api('GET', '/api/admin/coins/deduct/config').then(function (x) { if (x.undo_sec) UNDO_SEC = x.undo_sec; });
    home();
    if (location.hash === '#expert') { history.replaceState(null, '', location.pathname); expert(); }
  });
})();
