/* v4.6.4 NFC 등록 담당 화면(/staff 안) — v3.8 등록 도우미 기능을 담당 선생님 화면에서 쓴다(app/nfc_staff.py).
 * 원칙(v4.6.1): 큰 글자·큰 버튼, 아래 큰 버튼 하나 = 지금 할 일, 쉬운 말.
 * - 준비(행사 전): 맨 위 "확인 완료 18 / 27", 태그 카드(아직 안 함 → 썼음 → 고장 → 확인 완료), 아래 [다음 태그: …].
 *   한 태그 = 한 화면에 한 단계: ① 주소 복사(NFC Tools 그림) ② [태그에 다 썼어요] ③ 찍어서 확인 ④ 설치 장소(+ 사진 선택) ⑤ 다음 태그.
 * - "확인 완료"는 이 휴대폰으로 태그를 실제로 찍어 서버에 /t/<코드> 접속이 들어온 때만 된다(서버가 기록). Web NFC 는 쓰지 않는다.
 * - 행사 중(행사 시작 뒤 자동): 맨 위 "문제 있는 태그 N개", 문제 태그 → [찍어서 확인] [새 태그로 바꾸기] [잠시 끄기].
 * 글자는 모두 textContent 로만(innerHTML 없음). 그림은 CSS 로 그린 휴대폰(외부 이미지 없음). */
(function () {
  'use strict';
  function K() { return window.__staffKit; }
  var N = { data: null, code: null, step: 0, view: null, key: '', seenScan: 0, mode: null };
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
    var list = el('div', { cls: 'nfc-list', id: 'nfc-list' });
    d.tags.forEach(function (t) { list.appendChild(tagCard(t)); });
    if (!d.tags.length) list.appendChild(el('p', { cls: 'box', text: '등록할 태그가 없어요. 관리자 PC 에서 태그를 만들어 주세요.' }));
    app.appendChild(list);
    app.appendChild(btn('기타 ▾', '', K().otherSheet, { id: 'btn-other' }));
    var first = eventMode() && d.problems[0];
    if (first) K().setBottom('', btn('문제 태그: ' + (first.code || '확인하기'), 'go huge', function () { openProblem(first); }, { id: 'btn-now' }));
    else if (d.next) K().setBottom('', btn('다음 태그: ' + title(tagByCode(d.next)), 'go huge', function () { startTag(d.next); }, { id: 'btn-now' }));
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
    if (t.state === 'todo') { startTag(code); return; }
    if (t.state === 'written') { N.code = code; stepScan(); return; }
    tagActions(t, null);
  }

  /* ---------------- 태그 하나: ① 주소 복사 ---------------- */
  function startTag(code) {
    N.code = code;
    K().api('/api/staff/nfc/expect', { code: code });
    stepCopy();
  }
  function frame(step) {
    var S = K().S;
    S.screen = 'nfc-step'; N.view = 'step'; N.step = step;
    K().clear(K().app);
    K().push('nfc-step');
    var t = tagByCode(N.code);
    K().app.appendChild(el('p', { cls: 'nfc-steps', text: ['', '① 주소 복사', '② 썼다고 표시', '③ 찍어서 확인', '④ 설치 장소', '⑤ 완료'][step] + ' · ' + step + '/5' }));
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
  function stepCopy() {
    var t = frame(1), app = K().app;
    if (!t) { show(); return; }
    app.appendChild(el('p', { cls: 'say', text: '이 주소를 태그에 써요' }));
    app.appendChild(el('p', { cls: 'nfc-url', id: 'nfc-url', text: t.url }));
    var msg = el('p', { cls: 'say', id: 'nfc-copy-msg', role: 'status', text: '' });
    app.appendChild(btn('📋 주소 복사', 'primary huge', function () {
      copyText(t.url).then(function (ok) {
        window.__nfcCopied = t.url;
        msg.textContent = ok ? '✅ 복사했어요. NFC Tools 앱에 붙여 넣으세요' : '주소를 길게 눌러 복사해 주세요';
        K().vibrate(40);
      });
    }, { id: 'nfc-copy' }));
    app.appendChild(msg);
    app.appendChild(el('p', { cls: 'say', text: 'NFC Tools 앱을 열어 이 주소를 태그에 쓰세요' }));
    app.appendChild(appPics());
    K().setBottom('다 쓰고 이 화면으로 돌아오면', btn('✍ 태그에 다 썼어요', 'go huge', function (b) {
      K().busy(b, '저장하는 중…');
      K().api('/api/staff/nfc/written', { code: t.code }).then(function (d) {
        K().unbusy(b);
        if (!d.ok) { K().say(d.error || '안 됐어요. 다시 눌러 주세요.'); return; }
        load().then(function () { stepScan(); });
      });
    }, { id: 'btn-now' }));
  }
  function appPics() {   // NFC Tools 사용 그림 3장 × (안드로이드 · 아이폰)
    var pic = K().pic;
    return el('div', { cls: 'pics', id: 'nfc-pics' }, [
      el('h2', { text: '🤖 안드로이드' }),
      pic(['s', '', ''], '① NFC Tools 앱 → [쓰기] → [레코드 추가]'),
      pic(['', 's', ''], '② [URL / URI] → 복사한 주소 붙여넣기 → [확인]'),
      pic(['', '', 'g'], '③ [쓰기] 누르고 휴대폰 뒷면을 태그에 대기'),
      el('h2', { text: '🍎 아이폰' }),
      pic(['s', '', ''], '① NFC Tools 앱 → [Write] → [Add a record]'),
      pic(['', 's', ''], '② [URL / URI] → 붙여넣기 → [OK]'),
      pic(['', '', 'g'], '③ [Write] 누르고 휴대폰 윗부분을 태그에 대기')
    ]);
  }

  /* ---------------- ③ 찍어서 확인 ---------------- */
  function stepScan() {
    var t = frame(3), app = K().app;
    if (!t) { show(); return; }
    K().api('/api/staff/nfc/expect', { code: t.code });
    app.appendChild(el('p', { cls: 'nfc-big', id: 'nfc-scan-now', text: '이제 휴대폰으로 그 태그를 찍어 주세요' }));
    app.appendChild(el('div', { cls: 'pics' }, [K().pic(['', '', 'g'], '휴대폰 뒷면을 태그에 대면 이 화면이 다시 열리고 "✅ 확인 완료"가 나와요')]));
    app.appendChild(el('p', { cls: 'small-note', text: '찍어야만 확인 완료가 돼요. QR 로 열면 확인이 되지 않아요.' }));
    app.appendChild(btn('↩ 주소 다시 복사하기', '', function () { stepCopy(); }));
    K().setBottom('태그를 찍기를 기다리는 중…', null);
  }
  function wrongScan(sc) {
    frame(3);
    var app = K().app;
    K().vibrate([300, 100, 300]);
    app.appendChild(el('p', { cls: 'nfc-big bad', id: 'nfc-wrong', role: 'alert', text: sc.text }));
    app.appendChild(el('p', { cls: 'say', text: '찍은 태그에는 ' + sc.code + ' 주소가 들어 있어요. 이 태그(' + (N.code || '') + ')의 주소를 다시 써 주세요.' }));
    K().setBottom('', btn('↩ 다시 하기', 'go huge', function () { stepCopy(); }, { id: 'btn-now' }));
  }

  /* ---------------- ④ 설치 장소 ---------------- */
  function stepPlace(fresh) {
    load().then(function () {
      var t = frame(4), app = K().app;
      if (!t) { show(); return; }
      if (fresh) app.appendChild(el('p', { cls: 'done', id: 'nfc-ok', role: 'status', text: '✅ 확인 완료' }));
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
      K().setBottom('', btn('완료 · 다음 태그', 'go huge', function () { stepDone(); }, { id: 'btn-now' }));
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
  function stepDone() {
    load().then(function (d) {
      if (!d) return;
      if (eventMode() || !d.next) { render(); return; }
      startTag(d.next);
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
    app.appendChild(btn('📲 찍어서 확인', 'go huge', function () { N.code = t.code; stepScan(); }, { id: 'nfc-act-scan' }));
    app.appendChild(btn('🔁 새 태그로 바꾸기', 'primary', function () {
      K().sheet([el('p', { cls: 'say', text: t.code + ' 주소를 새 태그에 다시 써요. 다시 찍어서 확인할 때까지 "아직 안 함"이 돼요.' }),
        btn('네, 바꿀게요', 'go', function (b) {
          K().busy(b, '하는 중…');
          K().api('/api/staff/nfc/replace', { code: t.code }).then(function (d) {
            K().closeLayer();
            if (!d.ok) { K().say(d.error || '안 됐어요.'); return; }
            load().then(function () { N.code = t.code; stepCopy(); });
          });
        }, { id: 'nfc-replace-ok' }),
        btn('아니요', 'primary', K().closeLayer)]);
    }, { id: 'nfc-act-replace' }));
    app.appendChild(btn(t.nfc_off ? '▶ 다시 켜기' : '⏸ 잠시 끄기', 'stop', function () { offSheet(t); }, { id: 'nfc-act-off' }));
    app.appendChild(btn('📍 설치 장소 바꾸기', '', function () { N.code = t.code; stepPlace(false); }));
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
    return ['다음 태그 버튼을 누르고 주소 복사를 눌러요. NFC Tools 앱에서 그 주소를 태그에 써요.',
      '돌아와서 태그에 다 썼어요를 누르고, 휴대폰으로 그 태그를 찍어요. 확인 완료가 나와야 끝이에요.',
      '설치 장소를 고르고 다음 태그로 가요. 행사 중에는 문제 있는 태그만 보면 돼요.'];
  }

  window.XNfc = { show: show, poll: poll, openProblem: openProblem, otherItems: otherItems, help: help, _state: N };
})();
