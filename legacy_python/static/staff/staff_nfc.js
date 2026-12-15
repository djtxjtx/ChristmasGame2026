/* v4.6.4 NFC 등록 담당 화면(/staff 안) — v3.8 등록 도우미 기능을 담당 선생님 화면에서 쓴다(app/nfc_staff.py).
 * 원칙(v4.6.1): 큰 글자·큰 버튼, 아래 큰 버튼 하나 = 지금 할 일, 쉬운 말.
 * - 준비(행사 전): 맨 위 "확인 완료 18 / 27", 태그 카드(아직 안 함 → 썼음 → 고장 → 확인 완료), 아래 [다음 태그: …].
 *   한 태그 = 한 화면에 한 단계: ① 주소 복사(NFC Tools 그림) ② [태그에 다 썼어요] ③ 찍어서 확인 ④ 설치 장소(+ 사진 선택) ⑤ 다음 태그.
 * - "확인 완료"는 이 휴대폰으로 태그를 실제로 찍어 서버에 /t/<코드> 접속이 들어온 때만 된다(서버가 기록).
 * v4.6.5 두 가지 방식 자동 선택:
 *  A 바로 쓰기 — 'NDEFReader' in window && isSecureContext(안드로이드 크롬, 한 번 설정 뒤): [📲 태그 쓰기] → 태그에 대면
 *    먼저 읽기(같은 주소 = 이미 등록, 다른 주소 = 덮어쓸까요?) → URL 레코드 1개 쓰기 → 다시 읽어 주소가 같을 때만 서버에 확인 기록.
 *    Web NFC 는 이 NFC 등록 담당 화면에서만 쓴다(학생 화면은 쓰지 않음, CLAUDE.md 예외).
 *  B 앱 방식 — 그 밖의 휴대폰: 한 화면(태그 이름·[주소 복사]·NFC Tools 그림 한 줄) → 쓰고 그 태그를 찍기만 하면 확인 완료.
 * - 행사 중(행사 시작 뒤 자동): 맨 위 "문제 있는 태그 N개", 문제 태그 → [찍어서 확인] [새 태그로 바꾸기] [잠시 끄기].
 * 글자는 모두 textContent 로만(innerHTML 없음). 그림은 CSS 로 그린 휴대폰(외부 이미지 없음). */
(function () {
  'use strict';
  function K() { return window.__staffKit; }
  var N = { data: null, code: null, step: 0, view: null, key: '', seenScan: 0, mode: null, here: null, ac: null };
  try { N.seenScan = Number(sessionStorage.getItem('nfc_scan_seen') || 0); } catch (e) { /* 무시 */ }

  function el(t, a, k) { return K().el(t, a, k); }
  function btn(t, c, f, o) { return K().btn(t, c, f, o); }
  function tagByCode(code) { return ((N.data && N.data.tags) || []).filter(function (t) { return t.code === code; })[0] || null; }
  function title(t) { return t ? (t.code + ' ' + (t.linked && t.linked !== t.name && t.kind !== 'TREASURE' ? t.linked.replace(/^현장 게임: /, '') : (t.name || ''))).trim() : ''; }
  function eventMode() { return N.mode ? N.mode === 'event' : !!(N.data && N.data.event); }

  function load() {
    return K().api('/api/staff/nfc').then(function (d) {
      if (!d.ok) { K().say(d.error || '불러오지 못했어요.'); return null; }
      N.data = d;
      return d;
    });
  }

  /* ---------------- 시작 ---------------- */
  function show() {
    var S = K().S;
    stopReader();
    S.screen = 'nfc'; S.sid = null;
    K().setBottom('불러오는 중…');
    load().then(function (d) {
      if (!d) return;
      if (checkScan(d)) return;
      N.view = 'list'; render();
    });
  }
  function checkScan(d) {   // 태그를 찍어 /staff?scan=코드 로 돌아왔을 때
    var sc = d.scan;
    try { if (/[?&]scan=/.test(location.search)) history.replaceState(null, '', '/staff'); } catch (e) { /* 무시 */ }
    if (!sc || sc.at <= N.seenScan) return false;
    N.seenScan = sc.at;
    try { sessionStorage.setItem('nfc_scan_seen', String(sc.at)); } catch (e) { /* 무시 */ }
    if (sc.ok) {
      N.code = sc.code;
      K().play('ok'); K().vibrate([120, 60, 120]);
      stepPlace(true);
    } else {
      N.code = sc.expected || sc.code;
      wrongScan(sc);
    }
    return true;
  }
  function poll() {
    if (!N.view) return;
    load().then(function (d) {
      if (!d) return;
      if (checkScan(d)) return;
      if (N.view === 'list') {
        var key = JSON.stringify([d.progress, d.problems.map(function (p) { return p.key; }), d.tags.map(function (t) { return [t.code, t.state, t.location, t.nfc_off]; })]);
        if (key !== N.key) render();
      }
    });
  }

  /* ---------------- 목록(준비 / 행사 중) ---------------- */
  function render() {
    var d = N.data, app = K().app;
    N.view = 'list'; K().S.screen = 'nfc';
    N.key = JSON.stringify([d.progress, d.problems.map(function (p) { return p.key; }), d.tags.map(function (t) { return [t.code, t.state, t.location, t.nfc_off]; })]);
    K().clear(app);
    K().push('nfc');
    app.appendChild(el('h1', { text: '📡 NFC 태그' + (eventMode() ? ' · 행사 중' : ' · 준비') }));
    modeBox(app);
    var soundBox = el('div', { hidden: K().soundOk() }, [btn('🔔 알림 소리 켜기', 'primary', function () { K().unlockSound(); K().play('ok'); soundBox.hidden = true; })]);
    app.appendChild(soundBox);
    if (eventMode()) {
      app.appendChild(el('p', { cls: 'nfc-big' + (d.problem_count ? ' bad' : ' good'), id: 'nfc-problems',
        text: d.problem_count ? '문제 있는 태그 ' + d.problem_count + '개' : '✅ 문제 있는 태그 없음' }));
      d.problems.forEach(function (p) { app.appendChild(problemCard(p)); });
      app.appendChild(el('p', { cls: 'nfc-mid', id: 'nfc-progress', text: d.progress.text }));
    } else {
      app.appendChild(el('p', { cls: 'nfc-big', id: 'nfc-progress', text: d.progress.text }));
      if (d.problems.length) app.appendChild(el('p', { cls: 'nfc-mid bad', id: 'nfc-problems', text: '문제 있는 태그 ' + d.problem_count + '개' }));
      d.problems.filter(function (p) { return p.kind === 'help'; }).forEach(function (p) { app.appendChild(problemCard(p)); });
    }
    var tags = hereTags();
    if (!eventMode()) {
      if (N.here) {
        app.appendChild(el('p', { cls: 'nfc-mid', id: 'nfc-here-now', text: '📍 ' + N.here + ' 에 놓을 태그 ' + tags.length + '개' }));
        app.appendChild(btn('전체 태그 보기', '', function () { N.here = null; render(); }, { id: 'nfc-here-off' }));
      } else app.appendChild(btn('📍 여기서 쓰기', 'primary', hereSheet, { id: 'nfc-here' }));
    }
    var list = el('div', { cls: 'nfc-list', id: 'nfc-list' });
    tags.forEach(function (t) { list.appendChild(tagCard(t)); });
    if (!tags.length) list.appendChild(el('p', { cls: 'box', text: N.here ? '이 장소에 놓을 태그가 없어요.' : '등록할 태그가 없어요. 관리자 PC 에서 태그를 만들어 주세요.' }));
    app.appendChild(list);
    app.appendChild(btn('기타 ▾', '', K().otherSheet, { id: 'btn-other' }));
    var first = eventMode() && d.problems[0];
    if (first) K().setBottom('', btn('문제 태그: ' + (first.code || '확인하기'), 'go huge', function () { openProblem(first); }, { id: 'btn-now' }));
    else if (nextCode()) K().setBottom('', btn('다음 태그: ' + title(tagByCode(nextCode())), 'go huge', function () { startTag(nextCode()); }, { id: 'btn-now' }));
    else K().setBottom('✅ 모든 태그 확인 완료');
  }
  function tagCard(t) {
    var kids = [
      el('p', { cls: 'nm', text: title(t) }),
      el('p', { cls: 'nfc-st st-' + t.state, text: t.state_label + (t.nfc_off ? ' · 잠시 꺼짐' : '') + (t.rewrite ? ' · 주소가 바뀌어 다시 써야 해요' : '') }),
      el('p', { cls: 'small-note', text: t.location ? '📍 ' + t.location : '📍 설치 장소 없음' })
    ];
    var c = el('button', { type: 'button', cls: 'name-card nfc-card st-' + t.state, 'data-code': t.code, 'data-state': t.state }, kids);
    c.addEventListener('click', function () { K().vibrate(30); openTag(t.code); });
    return c;
  }
  function problemCard(p) {
    var c = el('button', { type: 'button', cls: 'name-card nfc-prob', 'data-key': p.key }, [
      el('p', { cls: 'nm', text: p.text }), el('p', { cls: 'small-note', text: p.sub || '' })]);
    c.addEventListener('click', function () { K().vibrate(30); openProblem(p); });
    return c;
  }
  function openTag(code) {
    var t = tagByCode(code);
    if (!t) return;
    if (t.state === 'todo' || t.state === 'written') { startTag(code); return; }
    tagActions(t, null);
  }

  /* ---------------- 태그 하나: ① 주소 복사 ---------------- */
  function startTag(code) {
    N.code = code;
    K().api('/api/staff/nfc/expect', { code: code });   // 앱 방식: 이 태그를 찍으면 바로 확인 완료
    if (detect().mode === 'A') stepWrite(); else stepCopy();
  }
  function frame(step) {
    var S = K().S;
    stopReader();
    S.screen = 'nfc-step'; N.view = 'step'; N.step = step;
    K().clear(K().app);
    K().push('nfc-step');
    var t = tagByCode(N.code);
    K().app.appendChild(el('p', { cls: 'nfc-steps', text: step === 2 ? '② 설치 장소 · 2/2' : (detect().mode === 'A' ? '① 태그 쓰기 · 1/2' : '① 주소 복사 → 쓰기 → 찍기 · 1/2') }));
    K().app.appendChild(el('h1', { id: 'nfc-tag-title', text: title(t) }));
    return t;
  }
  function copyText(text) {
    var done = function () { return true; };
    try {
      if (navigator.clipboard && window.isSecureContext) return navigator.clipboard.writeText(text).then(done, function () { return fallbackCopy(text); });
    } catch (e) { /* 아래 방법 */ }
    return Promise.resolve(fallbackCopy(text));
  }
  function fallbackCopy(text) {   // http(학원 Wi-Fi)에서는 clipboard API 가 막혀 있어 예전 방법을 쓴다
    var ta = document.createElement('textarea');
    ta.value = text; ta.setAttribute('readonly', ''); ta.style.position = 'fixed'; ta.style.top = '-1000px';
    document.body.appendChild(ta); ta.select();
    var ok = false;
    try { ok = document.execCommand('copy'); } catch (e) { ok = false; }
    document.body.removeChild(ta);
    window.__nfcCopied = text;   // 자동 테스트용(읽기만)
    return ok;
  }
  function stepCopy() {   // 앱 방식(B): 한 화면에 이름·[주소 복사]·그림 한 줄. [다 썼어요] 없이 찍기만 하면 확인 완료
    var t = frame(1), app = K().app;
    if (!t) { show(); return; }
    modeBox(app);
    app.appendChild(el('p', { cls: 'nfc-url', id: 'nfc-url', text: t.url }));
    var msg = el('p', { cls: 'say', id: 'nfc-copy-msg', role: 'status', text: '' });
    app.appendChild(msg);
    app.appendChild(strip());
    app.appendChild(el('p', { cls: 'nfc-big', id: 'nfc-scan-now', text: '다 쓰면 그 태그를 찍어 주세요. 바로 확인 완료돼요' }));
    app.appendChild(el('p', { cls: 'small-note', text: 'QR 로 열면 확인이 되지 않아요. 아이폰은 휴대폰 윗부분을 태그에 대요.' }));
    K().setBottom('', btn('📋 주소 복사', 'go huge', function () {
      copyText(t.url).then(function (ok) {
        window.__nfcCopied = t.url;
        msg.textContent = ok ? '✅ 복사했어요. NFC Tools 앱에 붙여 넣으세요' : '주소를 길게 눌러 복사해 주세요';
        K().vibrate(40);
      });
    }, { id: 'nfc-copy' }));
  }
  function strip() {   // "NFC Tools 앱 → 쓰기 → 레코드 추가 → URL → 붙여넣기 → 쓰기" 그림 한 줄
    var steps = ['📱 NFC Tools', '✍ 쓰기', '➕ 레코드 추가', '🔗 URL', '📋 붙여넣기', '📲 쓰기'];
    var row = el('div', { cls: 'nfc-strip', id: 'nfc-strip', 'aria-label': 'NFC Tools 앱 → 쓰기 → 레코드 추가 → URL → 붙여넣기 → 쓰기' });
    steps.forEach(function (x, i) {
      row.appendChild(el('span', { cls: 'nfc-strip-step', text: x }));
      if (i < steps.length - 1) row.appendChild(el('span', { cls: 'nfc-strip-arrow', 'aria-hidden': 'true', text: '→' }));
    });
    return row;
  }
  /* ---------------- ③ 찍어서 확인 ---------------- */
  function stepScan() {
    var t = frame(1), app = K().app;
    if (!t) { show(); return; }
    K().api('/api/staff/nfc/expect', { code: t.code });
    app.appendChild(el('p', { cls: 'nfc-big', id: 'nfc-scan-now', text: '이제 휴대폰으로 그 태그를 찍어 주세요' }));
    app.appendChild(el('div', { cls: 'pics' }, [K().pic(['', '', 'g'], '휴대폰 뒷면을 태그에 대면 이 화면이 다시 열리고 "✅ 확인 완료"가 나와요')]));
    app.appendChild(el('p', { cls: 'small-note', text: '찍어야만 확인 완료가 돼요. QR 로 열면 확인이 되지 않아요.' }));
    app.appendChild(btn('↩ 주소 다시 복사하기', '', function () { stepCopy(); }));
    K().setBottom('태그를 찍기를 기다리는 중…', null);
  }
  function wrongScan(sc) {
    frame(1);
    var app = K().app;
    K().vibrate([300, 100, 300]);
    app.appendChild(el('p', { cls: 'nfc-big bad', id: 'nfc-wrong', role: 'alert', text: sc.text }));
    app.appendChild(el('p', { cls: 'say', text: '찍은 태그에는 ' + sc.code + ' 주소가 들어 있어요. 이 태그(' + (N.code || '') + ')의 주소를 다시 써 주세요.' }));
    K().setBottom('', btn('↩ 다시 하기', 'go huge', function () { stepCopy(); }, { id: 'btn-now' }));
  }

  /* ---------------- ④ 설치 장소 ---------------- */
  function stepPlace(fresh, okText) {
    load().then(function () {
      var t = frame(2), app = K().app;
      if (!t) { show(); return; }
      if (fresh) app.appendChild(el('p', { cls: 'done', id: 'nfc-ok', role: 'status', text: okText || '✅ 확인 완료' }));
      app.appendChild(el('p', { cls: 'say', text: '어디에 붙였나요?' }));
      if (t.placement_note) app.appendChild(el('p', { cls: 'box soft', id: 'nfc-placement', text: '📌 ' + t.placement_note }));
      var now = el('p', { cls: 'say', id: 'nfc-loc-now', text: t.location ? '📍 ' + t.location : '' });
      app.appendChild(now);
      var chips = el('div', { cls: 'chips', id: 'nfc-places' });
      (N.data.locations || []).forEach(function (loc) {
        var c = el('button', { type: 'button', cls: 'chip' + (loc === t.location ? ' on' : ''), text: loc });
        c.addEventListener('click', function () { savePlace(t.code, loc, now, chips); });
        chips.appendChild(c);
      });
      app.appendChild(chips);
      var inp = el('input', { cls: 'search', id: 'nfc-loc-input', type: 'text', maxlength: '60', placeholder: '직접 입력', 'aria-label': '설치 장소 직접 입력' });
      app.appendChild(el('div', { cls: 'search-wrap' }, [inp, btn('직접 입력 저장', '', function () { if (inp.value.trim()) savePlace(t.code, inp.value.trim(), now, chips); }, { id: 'nfc-loc-save' })]));
      app.appendChild(photoBox(t));
      app.appendChild(btn('건너뛰기 (장소는 나중에)', '', function () { stepDone(); }, { id: 'nfc-skip' }));
      K().setBottom('', btn('다음 태그 ▶', 'go huge', function () { stepDone(); }, { id: 'btn-now' }));
    });
  }
  function savePlace(code, loc, now, chips) {
    K().api('/api/staff/nfc/place', { code: code, location: loc }).then(function (d) {
      if (!d.ok) { K().say(d.error || '저장하지 못했어요.'); return; }
      now.textContent = '📍 ' + d.location + ' — 저장했어요';
      Array.prototype.forEach.call(chips.children, function (c) { c.classList.toggle('on', c.textContent === d.location); });
      K().vibrate(40);
    });
  }
  function photoBox(t) {
    var msg = el('p', { cls: 'small-note', id: 'nfc-photo-msg', text: t.photo ? '사진이 있어요' : '사진은 찍지 않아도 돼요' });
    var file = el('input', { type: 'file', id: 'nfc-photo', accept: 'image/png,image/jpeg,image/webp', capture: 'environment', cls: 'nfc-file' });
    file.addEventListener('change', function () {
      var f = file.files && file.files[0];
      if (!f) return;
      msg.textContent = '올리는 중…';
      var fd = new FormData();
      fd.append('code', t.code); fd.append('file', f);
      fetch('/api/staff/nfc/photo', { method: 'POST', body: fd, credentials: 'same-origin', headers: { 'X-CG': '1' } })
        .then(function (r) { return r.json(); }, function () { return { ok: false, error: '연결이 끊겼어요.' }; })
        .then(function (d) { msg.textContent = d.ok ? '✅ 사진을 저장했어요' : (d.error || '올리지 못했어요.'); });
    });
    var lab = el('label', { cls: 'btn', 'for': 'nfc-photo', text: '📷 사진 찍기(선택)' });
    return el('div', { cls: 'box soft' }, [lab, file, msg]);
  }
  function stepDone() {   // 같은 휴대폰으로 이어서: 다음 태그 화면(앱 방식이면 주소가 준비됨)
    load().then(function (d) {
      if (!d) return;
      var nx = nextCode();
      if (eventMode() || !nx) { render(); return; }
      startTag(nx);
    });
  }

  /* ---------------- 확인 완료·고장 태그 / 문제 태그: 할 일 ---------------- */
  function openProblem(p) {
    load().then(function () {
      var t = p.code ? tagByCode(p.code) : null;
      if (!t) { helpOnly(p); return; }
      tagActions(t, p);
    });
  }
  function helpOnly(p) {
    var S = K().S, app = K().app;
    S.screen = 'nfc-step'; N.view = 'problem';
    K().clear(app); K().push('nfc-problem');
    app.appendChild(el('p', { cls: 'nfc-big bad', text: p.text }));
    app.appendChild(el('p', { cls: 'say', text: p.sub || '' }));
    app.appendChild(el('p', { text: '학생에게 가서 어느 태그인지 물어본 뒤 그 태그를 찍어서 확인해 주세요.' }));
    K().setBottom('', btn('✅ 해결했어요', 'go huge', function (b) {
      K().busy(b, '저장하는 중…');
      K().api('/api/staff/nfc/help/' + p.help_id + '/resolve', {}).then(function () { show(); });
    }, { id: 'btn-now' }));
  }
  function tagActions(t, p) {
    var S = K().S, app = K().app;
    S.screen = 'nfc-step'; N.view = 'problem'; N.code = t.code;
    K().clear(app); K().push('nfc-problem');
    if (p) app.appendChild(el('p', { cls: 'nfc-big bad', id: 'nfc-prob-text', text: p.text }));
    app.appendChild(el('h1', { id: 'nfc-tag-title', text: title(t) }));
    app.appendChild(el('p', { cls: 'nfc-st st-' + t.state, text: t.state_label + (t.nfc_off ? ' · 잠시 꺼짐' : '') }));
    app.appendChild(el('p', { cls: 'small-note', text: (t.location ? '📍 ' + t.location : '📍 설치 장소 없음') + (t.verified_staff ? ' · 확인: ' + t.verified_staff : '') }));
    if (p && p.sub) app.appendChild(el('p', { cls: 'say', text: p.sub }));
    app.appendChild(btn('📲 찍어서 확인', 'go huge', function () {
      N.code = t.code; K().api('/api/staff/nfc/expect', { code: t.code });
      if (detect().mode === 'A') stepWrite(); else stepScan();
    }, { id: 'nfc-act-scan' }));
    app.appendChild(btn('🔁 새 태그로 바꾸기', 'primary', function () {
      K().sheet([el('p', { cls: 'say', text: t.code + ' 주소를 새 태그에 다시 써요. 다시 찍어서 확인할 때까지 "아직 안 함"이 돼요.' }),
        btn('네, 바꿀게요', 'go', function (b) {
          K().busy(b, '하는 중…');
          K().api('/api/staff/nfc/replace', { code: t.code }).then(function (d) {
            K().closeLayer();
            if (!d.ok) { K().say(d.error || '안 됐어요.'); return; }
            load().then(function () { N.code = t.code; if (detect().mode === 'A') stepWrite(); else stepCopy(); });
          });
        }, { id: 'nfc-replace-ok' }),
        btn('아니요', 'primary', K().closeLayer)]);
    }, { id: 'nfc-act-replace' }));
    app.appendChild(btn(t.nfc_off ? '▶ 다시 켜기' : '⏸ 잠시 끄기', 'stop', function () { offSheet(t); }, { id: 'nfc-act-off' }));
    app.appendChild(btn('📍 설치 장소 바꾸기', '', function () { N.code = t.code; stepPlace(false); }));
    if (N.data.lock_enabled && t.state === 'done' && !t.locked && detect().canLock) app.appendChild(btn('🔒 태그 잠그기', 'stop', function () { lockSheet(t); }, { id: 'nfc-lock' }));
    if (t.locked) app.appendChild(el('p', { cls: 'small-note', id: 'nfc-locked', text: '🔒 잠긴 태그예요(다시 쓸 수 없어요)' }));
    if (!t.broken) app.appendChild(btn('⚠ 고장 표시', '', function () {
      K().sheet([el('p', { cls: 'say', text: t.code + ' 태그를 고장으로 표시할까요?' }),
        btn('네, 고장이에요', 'stop', function (b) {
          K().busy(b, '하는 중…');
          K().api('/api/staff/nfc/broken', { code: t.code, note: '' }).then(function () { K().closeLayer(); show(); });
        }, { id: 'nfc-broken-ok' }),
        btn('아니요', 'primary', K().closeLayer)]);
    }, { id: 'nfc-act-broken' }));
    if (p && p.kind === 'help') app.appendChild(btn('✅ 학생 요청 해결', '', function () {
      K().api('/api/staff/nfc/help/' + p.help_id + '/resolve', {}).then(function () { show(); });
    }));
    K().setBottom('', btn('← 태그 목록', 'primary', function () { show(); }, { id: 'btn-now' }));
  }
  function offSheet(t) {
    var off = !t.nfc_off;
    K().sheet([
      el('p', { cls: 'say', id: 'nfc-off-q', text: off ? t.code + ' 태그를 잠시 끌까요?' : t.code + ' 태그를 다시 켤까요?' }),
      el('p', { text: off ? '학생이 이 태그를 찍으면 "이 태그는 점검 중이에요. 근처 QR 을 찍어 주세요" 가 나와요. 인쇄된 QR 로는 그대로 열려요.'
        : '학생이 이 태그를 찍으면 다시 게임이 열려요.' }),
      btn(off ? '네, 잠시 끌게요' : '네, 다시 켤게요', 'stop', function (b) {
        K().busy(b, '하는 중…');
        K().api('/api/staff/nfc/off', { code: t.code, off: off, confirm: true }).then(function (d) {
          K().closeLayer();
          if (!d.ok) { K().say(d.error || '안 됐어요.'); return; }
          load().then(function () { tagActions(tagByCode(t.code), null); });
        });
      }, { id: 'nfc-off-ok' }),
      btn('아니요', 'primary', K().closeLayer)]);
  }

  /* ---------------- [기타 ▾] · 도움말 ---------------- */
  function otherItems(kids) {
    var S = K().S;
    if (S.screen.indexOf('nfc') !== 0) { kids.push(btn('📡 NFC 태그', '', function () { K().closeLayer(); show(); })); return; }
    kids.push(btn(eventMode() ? '준비 화면 보기' : '행사 중 화면 보기', '', function () {
      N.mode = eventMode() ? 'prep' : 'event'; K().closeLayer(); show();
    }, { id: 'nfc-mode' }));
  }
  function help() {
    if (detect().mode === 'A') return ['다음 태그 버튼을 누르고 태그 쓰기를 눌러요.',
      '휴대폰 뒷면을 태그에 2초 동안 대요. 써지고 다시 읽어서 맞으면 등록 완료가 나와요.',
      '설치 장소를 고르거나 건너뛰고 다음 태그로 가요. 행사 중에는 문제 있는 태그만 보면 돼요.'];
    return ['다음 태그 버튼을 누르고 주소 복사를 눌러요. NFC Tools 앱에서 그 주소를 태그에 써요.',
      '다 쓰면 휴대폰으로 그 태그를 찍어요. 확인 완료가 나와야 끝이에요.',
      '설치 장소를 고르거나 건너뛰고 다음 태그로 가요. 행사 중에는 문제 있는 태그만 보면 돼요.'];
  }

  /* ================================================================ v4.6.5 방식 판별 · 바로 쓰기(Web NFC) */
  function detect() {
    var ua = navigator.userAgent || '';
    var has = 'NDEFReader' in window, secure = !!window.isSecureContext;
    var mode = has && secure ? 'A' : 'B';
    return { mode: mode, hasReader: has, secure: secure,
      androidChrome: /Android/i.test(ua) && /Chrome\//.test(ua) && !/EdgA|SamsungBrowser|OPR|Firefox|FxiOS|; wv\)/i.test(ua),
      canLock: mode === 'A' && !!(window.NDEFReader && window.NDEFReader.prototype && window.NDEFReader.prototype.makeReadOnly) };
  }
  function modeBox(app) {   // B 방식인 안드로이드 크롬: 한 번만 설정하면 대기만 해도 등록
    var m = detect();
    if (N.data && N.data.cloud) return;   // v4.7.0 인터넷 사이트(https): 설정 없이 바로 쓰기 — chrome://flags 안내 없음
    if (m.mode === 'B' && m.androidChrome) {
      app.appendChild(el('div', { cls: 'box soft', id: 'nfc-setup-banner' }, [
        el('p', { cls: 'say', text: '한 번만 설정하면 태그에 대기만 해도 등록돼요' }),
        btn('설정 방법 보기', 'primary', setupGuide, { id: 'nfc-setup-open' })]));
    }
  }
  function nfcText(rec) {
    try {
      var d = rec.data;
      if (typeof d === 'string') return d;
      if (!d) return '';
      return new TextDecoder(rec.encoding || 'utf-8').decode(d.buffer ? new Uint8Array(d.buffer, d.byteOffset || 0, d.byteLength) : d);
    } catch (e) { return ''; }
  }
  function parseMsg(msg) {   // 태그에 든 첫 URL 레코드
    var recs = (msg && msg.records) || [];
    for (var i = 0; i < recs.length; i++) {
      if (recs[i].recordType === 'url' || recs[i].recordType === 'absolute-url') return { url: nfcText(recs[i]).trim(), count: recs.length };
    }
    return { url: '', count: recs.length };
  }
  function codeOfUrl(u) { var m = /\/t\/([A-Za-z0-9_-]+)/.exec(u || ''); return m ? m[1].toUpperCase() : ''; }
  function stopReader() { if (N.ac) { try { N.ac.abort(); } catch (e) { /* 무시 */ } N.ac = null; } }
  function readOnce() {   // 태그를 한 번 읽는다(새 NDEFReader + AbortController)
    stopReader();
    var ac = new AbortController(); N.ac = ac;
    return new Promise(function (resolve, reject) {
      var r = new window.NDEFReader();
      r.onreading = function (ev) { if (ac.signal.aborted) return; ac.abort(); resolve(Object.assign(parseMsg(ev.message), { serial: ev.serialNumber || '' })); };
      r.onreadingerror = function () { if (!ac.signal.aborted) { ac.abort(); reject({ name: 'ReadingError', message: 'reading error' }); } };
      r.scan({ signal: ac.signal }).catch(function (e) { if (!ac.signal.aborted || (e && e.name !== 'AbortError')) reject(e); });
    });
  }
  function classify(e) {   // 실패 → 쉬운 말 4가지(+허락)
    var name = (e && e.name) || '', msg = String((e && e.message) || '');
    if (name === 'AbortError') return 'abort';
    if (name === 'NotReadableError' || /nfc.*(disabled|off|not enabled|turned)/i.test(msg)) return 'off';
    if (/read.?only|not writ|locked|write.?protect/i.test(msg)) return 'locked';
    if (name === 'NotAllowedError' && /permission|denied|user/i.test(msg)) return 'perm';
    if (name === 'NotAllowedError') return 'locked';
    if (name === 'NotSupportedError' || /too (large|big|long)|capacity|size|not supported|unsupported|incompatible|not ndef|format/i.test(msg)) return 'unsupported';
    return 'short';
  }
  var FAIL = {
    'short': '태그에 2초 동안 대고 있어 주세요',
    'locked': '이 태그는 잠겨 있어요. 새 태그를 써 주세요',
    'unsupported': '이 태그는 쓸 수 없어요. NTAG215 태그를 써 주세요',
    'off': '휴대폰 설정에서 NFC 를 켜 주세요',
    'perm': 'NFC 사용 허락 창에서 [허용]을 눌러 주세요',
    'mismatch': '다시 읽은 주소가 달라요. 다시 해 주세요'
  };
  function stepWrite() {   // 바로 쓰기(A) 첫 화면: [📲 태그 쓰기]
    var t = frame(1), app = K().app;
    if (!t) { show(); return; }
    app.appendChild(el('p', { cls: 'say', id: 'nfc-write-ready', text: '태그 쓰기를 누르고 휴대폰 뒷면을 태그에 대요' }));
    if (t.location || t.planned_location) app.appendChild(el('p', { cls: 'small-note', text: '📍 ' + (t.location || t.planned_location) }));
    K().setBottom('', btn('📲 태그 쓰기', 'go huge', function () { webWrite(t, false); }, { id: 'nfc-write' }));
  }
  function waitScreen(t, text) {
    var app = K().app;
    frame(1);
    app.appendChild(el('p', { cls: 'nfc-big', id: 'nfc-wait', role: 'status', text: text || '휴대폰 뒷면을 태그에 대 주세요' }));
    app.appendChild(el('div', { cls: 'pics' }, [K().pic(['', 'g', ''], '휴대폰 뒷면 가운데를 태그에 대고 2초 기다려요')]));
    K().setBottom('태그를 기다리는 중…', btn('취소', 'primary', function () { stopReader(); stepWrite(); }, { id: 'nfc-cancel' }));
  }
  function webWrite(t, overwrite) {
    K().unlockSound();
    waitScreen(t);
    readOnce().then(function (first) {
      if (first.url === t.url) return finish(t, first.url, 'same');
      if ((first.url || first.count) && !overwrite) return askOverwrite(t, first);
      return writeAndCheck(t);
    }).catch(fail);
  }
  function writeAndCheck(t) {
    waitScreen(t, '쓰는 중이에요. 태그에서 떼지 마세요');
    stopReader();
    var ac = new AbortController(); N.ac = ac;
    return new window.NDEFReader().write({ records: [{ recordType: 'url', data: t.url }] }, { overwrite: true, signal: ac.signal }).then(function () {
      var w = document.getElementById('nfc-wait');
      if (w) w.textContent = '다시 읽어서 확인하는 중… 그대로 대고 있어 주세요';
      return readOnce();
    }).then(function (back) {
      if (back.url !== t.url) throw { name: 'Mismatch', kind: 'mismatch' };
      return finish(t, back.url, 'write');
    }).catch(fail);
  }
  function askOverwrite(t, first) {
    var app = K().app;
    frame(1);
    var other = codeOfUrl(first.url);
    app.appendChild(el('p', { cls: 'nfc-big bad', id: 'nfc-ow-q', role: 'alert',
      text: '이 태그에는 ' + (other || '다른 내용') + (other ? ' 가' : '이') + ' 들어 있어요. 덮어쓸까요?' }));
    if (first.url) app.appendChild(el('p', { cls: 'nfc-url', text: first.url }));
    app.appendChild(btn('취소', 'primary', function () { stepWrite(); }, { id: 'nfc-ow-cancel' }));
    K().setBottom('', btn('덮어쓰기', 'stop huge', function () { writeAndCheck(t); }, { id: 'nfc-overwrite' }));
  }
  function finish(t, url, how) {   // 다시 읽은 주소를 서버로 → 서버가 이 태그 주소와 같을 때만 확인 완료
    stopReader();
    return K().api('/api/staff/nfc/verify_write', { code: t.code, url: url, how: how }).then(function (d) {
      if (!d.ok) { fail({ kind: d.mismatch ? 'mismatch' : 'server', message: d.error }); return; }
      K().play('ok'); K().vibrate([120, 60, 120]);
      stepPlace(true, how === 'same' ? '이미 등록된 태그예요 ✅' : '✅ ' + t.code + ' 등록 완료');
    });
  }
  function fail(e) {
    stopReader();
    var kind = (e && e.kind) || classify(e);
    if (kind === 'abort') return;
    var app = K().app;
    frame(1);
    K().vibrate([300, 100, 300]);
    app.appendChild(el('p', { cls: 'nfc-big bad', id: 'nfc-fail', 'data-kind': kind, role: 'alert', text: FAIL[kind] || (e && e.message) || '다시 해 주세요' }));
    if (kind === 'off') app.appendChild(el('div', { cls: 'pics', id: 'nfc-off-pic' }, [K().pic(['s', 'g', ''], '설정 → 연결(연결된 기기) → NFC 켜기')]));
    K().setBottom('', btn('↩ 다시 하기', 'go huge', function () { webWrite(tagByCode(N.code), false); }, { id: 'btn-now' }));
  }
  function lockSheet(t) {   // [태그 잠그기] — 빨간 경고 + 두 번 확인 → 읽어서 주소가 맞을 때만 makeReadOnly
    K().sheet([el('p', { cls: 'nfc-big bad', id: 'nfc-lock-warn', text: '⚠ 한 번 잠그면 영원히 다시 쓸 수 없어요' }),
      el('p', { cls: 'say', text: '학원 주소(IP)가 바뀌면 새 태그를 사야 해요.' }),
      btn('잠글게요', 'stop', function () {
        K().sheet([el('p', { cls: 'nfc-big bad', id: 'nfc-lock-warn2', text: '정말 잠글까요? 다시는 바꿀 수 없어요' }),
          btn('네, 영원히 잠그기', 'stop', function () { K().closeLayer(); doLock(t); }, { id: 'nfc-lock-2' }),
          btn('아니요', 'primary', K().closeLayer, { id: 'nfc-lock-no2' })]);
      }, { id: 'nfc-lock-1' }),
      btn('아니요', 'primary', K().closeLayer, { id: 'nfc-lock-no' })]);
  }
  function doLock(t) {
    waitScreen(t, '잠글 태그에 휴대폰 뒷면을 대 주세요');
    readOnce().then(function (r) {
      if (r.url !== t.url) throw { kind: 'mismatch' };
      var ac = new AbortController(); N.ac = ac;
      return new window.NDEFReader().makeReadOnly({ signal: ac.signal }).then(function () {
        return K().api('/api/staff/nfc/lock', { code: t.code, url: r.url, confirm: 2 });
      });
    }).then(function (d) {
      stopReader();
      if (!d || !d.ok) { fail({ kind: 'server', message: d && d.error }); return; }
      K().play('ok');
      load().then(function () { tagActions(tagByCode(t.code), null); K().say('🔒 잠갔어요'); });
    }).catch(fail);
  }

  /* ---------------- 한 번만 하는 설정 안내(안드로이드 크롬) ---------------- */
  function setupGuide() {
    var S = K().S, app = K().app;
    stopReader();
    S.screen = 'nfc-step'; N.view = 'setup';
    K().clear(app); K().push('nfc-setup');
    app.appendChild(el('h1', { text: '바로 쓰기 설정 (한 번만)' }));
    app.appendChild(el('p', { cls: 'say', id: 'nfc-setup-note', text: '이 설정은 NFC 등록 담당 휴대폰 1대에만 해요. 학생 휴대폰에는 필요 없어요.' }));
    var host = (N.data && N.data.base_url) || location.origin;
    app.appendChild(el('p', { cls: 'small-note', text: '학원 주소' }));
    app.appendChild(el('p', { cls: 'nfc-url nfc-host', id: 'nfc-host', text: host }));
    var msg = el('p', { cls: 'say', id: 'nfc-host-msg', role: 'status', text: '' });
    app.appendChild(btn('📋 학원 주소 복사', 'primary', function () {
      copyText(host).then(function (ok) { window.__nfcCopied = host; msg.textContent = ok ? '✅ 복사했어요' : '주소를 길게 눌러 복사해 주세요'; });
    }, { id: 'nfc-host-copy' }));
    app.appendChild(msg);
    var pic = K().pic;
    app.appendChild(el('div', { cls: 'pics', id: 'nfc-setup-pics' }, [
      pic(['s', '', ''], '① 크롬 주소창에 chrome://flags 입력'),
      pic(['', 's', ''], '② "Insecure origins treated as secure" 검색'),
      pic(['', '', 's'], '③ 칸에 학원 주소 붙여넣기 → Enabled 로 바꾸기'),
      pic(['', '', 'g'], '④ 아래 [Relaunch] 누르기')]));
    var st = el('p', { cls: 'nfc-big', id: 'nfc-ready', role: 'status', text: '' });
    app.appendChild(st);
    function check() {
      if (N.view !== 'setup') return;
      var ok = detect().mode === 'A';
      st.textContent = ok ? '✅ 바로 쓰기 준비 완료' : '아직 설정 전이에요. 설정하고 이 화면으로 돌아오세요';
      st.className = 'nfc-big ' + (ok ? 'good' : '');
      if (ok && !N.readySaid) { N.readySaid = true; K().play('ok'); }
    }
    check();
    K().setBottom('', btn('← 태그 목록', 'primary huge', function () { N.view = null; show(); }, { id: 'btn-now' }));
  }
  function recheck() { if (N.view === 'setup') { var e = document.getElementById('nfc-ready'); if (e) { var ok = detect().mode === 'A'; e.textContent = ok ? '✅ 바로 쓰기 준비 완료' : '아직 설정 전이에요. 설정하고 이 화면으로 돌아오세요'; e.className = 'nfc-big ' + (ok ? 'good' : ''); } } }
  document.addEventListener('visibilitychange', function () { if (document.visibilityState === 'visible') recheck(); });
  window.addEventListener('focus', recheck);

  /* ---------------- 📍 여기서 쓰기 ---------------- */
  function hereTags() {
    var all = (N.data && N.data.tags) || [];
    if (!N.here || eventMode()) return all;
    return all.filter(function (t) { return t.planned_location === N.here; });
  }
  function nextCode() {
    var tags = hereTags();
    for (var i = 0; i < tags.length; i++) if (tags[i].state === 'todo') return tags[i].code;
    for (i = 0; i < tags.length; i++) if (tags[i].state === 'written') return tags[i].code;
    return N.here ? null : (N.data && N.data.next) || null;
  }
  function hereSheet() {
    var counts = {};
    ((N.data && N.data.tags) || []).forEach(function (t) { if (t.planned_location) counts[t.planned_location] = (counts[t.planned_location] || 0) + 1; });
    var places = ((N.data && N.data.locations) || []).filter(function (l) { return counts[l]; });
    var kids = [el('p', { cls: 'say', text: '지금 있는 장소를 골라 주세요' })];
    var chips = el('div', { cls: 'chips', id: 'nfc-here-places' });
    places.forEach(function (l) {
      var c = el('button', { type: 'button', cls: 'chip', text: l + ' (' + counts[l] + ')', 'data-place': l });
      c.addEventListener('click', function () { N.here = l; K().closeLayer(); render(); });
      chips.appendChild(c);
    });
    kids.push(places.length ? chips : el('p', { cls: 'box', text: '놓을 장소가 정해진 태그가 없어요. 관리자 PC 태그 표에서 "놓을 장소"를 적어 주세요.' }));
    kids.push(btn('닫기', 'primary', K().closeLayer));
    K().sheet(kids);
  }

  window.XNfc = { show: show, poll: poll, openProblem: openProblem, otherItems: otherItems, help: help, detect: detect,
    _classify: classify, _state: N };
})();
