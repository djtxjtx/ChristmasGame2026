/* v3.8 NFC 태그 등록 도우미 (휴대폰 한 대로 기록·확인·설치 장소 입력).
   - 관리자 컴퓨터의 등록 도우미 QR 로 연 휴대폰 1대만 쓸 수 있다(도우미 쿠키, 서버가 확인).
   - '확인됨'은 이 휴대폰으로 태그를 실제로 찍어 /t/<코드> 접속이 들어왔을 때만 서버가 기록한다.
     이 화면은 그 결과를 보여 줄 뿐 스스로 '확인됨'을 만들지 않는다.
   - 글자는 모두 textContent 로만 넣는다(innerHTML 사용 안 함). Web NFC 를 쓰지 않는다. */
(function () {
  'use strict';
  var CLOUD = document.documentElement.getAttribute('data-cloud') === 'on';   // v4.8.3 인터넷 사이트 방식
  var S = { data: null, view: 'list', open: null, filter: false, cont: false, first: true, sig: '', timer: null, ended: false };
  var main = document.getElementById('su-main');
  var prog = document.getElementById('su-prog');

  function ls(k, v) {
    try { if (v === undefined) return localStorage.getItem(k); localStorage.setItem(k, v); } catch (e) { }
    return null;
  }
  S.cont = ls('xmas_setup_cont') === '1';
  S.filter = ls('xmas_setup_filter') === '1';

  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined && text !== null) e.textContent = String(text);
    return e;
  }
  function btn(text, cls, fn) {
    var b = el('button', 'su-btn ' + (cls || ''), text);
    b.type = 'button';
    b.addEventListener('click', fn);
    return b;
  }
  function toast(msg) {
    var t = document.getElementById('su-toast');
    t.textContent = msg; t.classList.add('show');
    clearTimeout(t._h); t._h = setTimeout(function () { t.classList.remove('show'); }, 2600);
  }
  function api(method, url, body) {
    var init = { method: method, credentials: 'same-origin', headers: { 'X-CG': '1' } };
    if (body !== undefined) { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(body); }
    return fetch(url, init).then(function (r) {
      return r.json().catch(function () { return { ok: false, error: '응답 오류 (' + r.status + ')' }; });
    }, function () { return { ok: false, error: '서버에 연결할 수 없어요. ' + (CLOUD ? '인터넷' : '학원 Wi-Fi ') + '에 연결되어 있는지 확인하세요.', net: true }; });
  }
  function qs(k) { var m = new RegExp('[?&]' + k + '=([^&]*)').exec(location.search); return m ? decodeURIComponent(m[1]) : null; }
  function clearScanParam() { try { if (qs('scan')) history.replaceState(null, '', '/setup'); } catch (e) { } }

  /* ---------- 복사: Clipboard API → execCommand('copy') → "길게 눌러 복사" 안내 ---------- */
  function legacyCopy(inp) {
    try {
      inp.focus(); inp.select(); inp.setSelectionRange(0, inp.value.length);
      return !!document.execCommand('copy');
    } catch (e) { return false; }
  }
  function copyUrl(url, parts, silent) {
    function done(ok) {
      parts.fb.hidden = ok || !!silent;
      parts.btn.classList.toggle('su-pulse', !ok);
      if (ok) { toast('주소를 복사했어요'); parts.btn.textContent = '✅ 복사됨 — 다시 복사'; }
      else if (!silent) { try { parts.inp.focus(); parts.inp.select(); } catch (e) { } }
    }
    var cb = navigator.clipboard;
    if (cb && typeof cb.writeText === 'function') {
      var p;
      try { p = cb.writeText(url); } catch (e) { p = null; }
      if (p && typeof p.then === 'function') { p.then(function () { done(true); }, function () { done(legacyCopy(parts.inp)); }); return; }
    }
    done(legacyCopy(parts.inp));
  }

  /* ---------- 상태 불러오기 ---------- */
  function load() {
    return api('GET', '/api/setup/state').then(function (d) {
      if (!d.ok) {
        if (d.helper_expired || d.net === undefined) { S.data = null; renderNone(d.error); }
        else toast(d.error);
        return null;
      }
      S.data = d;
      return d;
    });
  }
  function sigOf(d) {
    return JSON.stringify([d.progress, d.scan && [d.scan.code, d.scan.verified, d.scan.at], d.expected,
      d.tags.map(function (t) { return t.code + t.status + t.location; })]);
  }
  function refresh(force) {
    return load().then(function (d) {
      if (!d) return;
      var sig = sigOf(d);
      if (!force && sig === S.sig) return;
      S.sig = sig;
      route();
    });
  }
  function route() {
    var d = S.data;
    setProgress(d.progress);
    if (d.scan) { S.view = 'scan'; renderScan(d.scan); return; }
    if (d.expected) { S.view = 'wait'; renderWait(d.expected); return; }
    S.view = 'list';
    renderList();
  }
  function setProgress(p) {
    if (!p) { prog.textContent = ''; return; }
    var pct = p.total ? Math.round(100 * p.verified / p.total) : 0;
    prog.textContent = p.total && p.verified === p.total ? '🎉 ' + p.total + '개 모두 확인됨 (100%)' : p.total + '개 중 ' + p.verified + '개 확인됨 (' + pct + '%)';
  }

  /* ---------- 도우미 연결 없음/만료 ---------- */
  function renderNone(msg) {
    stopPoll();
    main.textContent = '';
    prog.textContent = '';
    var c = el('section', 'su-card su-none');
    c.id = 'su-none';
    c.appendChild(el('h1', '', S.ended ? '등록 도우미를 끝냈어요' : '등록 도우미 연결이 없어요'));
    c.appendChild(el('p', 'su-small su-notice', S.ended ? '이 휴대폰은 이제 학생 휴대폰과 똑같이 동작해요.'
      : '도우미 연결이 만료되었거나(30분 동안 사용 없음) 관리자 컴퓨터에서 QR 을 새로 만들었어요. 이 휴대폰은 지금 학생 휴대폰과 똑같이 동작해요.'));
    var ol = el('ol', 'su-steps');
    ['관리자 컴퓨터 > NFC 태그 관리 > [📱 휴대폰으로 태그 등록하기]를 누르세요.', '화면의 큰 QR 을 이 휴대폰 카메라로 찍으세요.']
      .forEach(function (t) { ol.appendChild(el('li', '', t)); });
    c.appendChild(ol);
    if (msg && !S.ended) c.appendChild(el('p', 'su-small su-muted', msg));
    main.appendChild(c);
  }

  /* ---------- 목록 ---------- */
  function prepCards() {
    var wrap = el('div');
    var prep = el('section', 'su-card su-prep');
    prep.appendChild(el('h2', '', '🧰 준비 (처음 한 번)'));
    var ul = el('ul', 'su-list');
    ['휴대폰에 "NFC Tools" 앱 설치 — Android: Play 스토어 · iPhone: App Store 에서 검색',
      'Android: 설정 → 연결 → NFC 켜기 (iPhone 은 설정 필요 없음)',
      CLOUD ? '인터넷에 연결해 두세요 (아무 Wi-Fi 나 모바일 데이터)' : '이 휴대폰은 학원 Wi-Fi 에 연결해 두세요 (모바일 데이터 X)'].forEach(function (t) { ul.appendChild(el('li', '', t)); });
    prep.appendChild(ul);
    wrap.appendChild(prep);
    var pics = el('div', 'su-pics');
    [['①', '📋', '[복사] 누르기'], ['②', '📲', '앱에서 쓰기 → URL → 붙여넣기 → 쓰기'], ['③', '🏷️📱', '태그를 다시 찍어 확인']].forEach(function (p) {
      var c = el('div', 'su-pic');
      c.appendChild(el('span', 'su-pic-n', p[0]));
      c.appendChild(el('span', 'su-pic-i', p[1]));
      c.appendChild(el('span', 'su-pic-t', p[2]));
      pics.appendChild(c);
    });
    wrap.appendChild(pics);
    return wrap;
  }
  function chip(t) {
    return el('span', 'su-chip st-' + t.status, t.status === 'verified' ? '✅ 확인됨' : t.status === 'rewrite' ? '⚠️ 주소 변경으로 재기록 필요' : '미확인');
  }
  function pickFirst() {
    var tags = S.data.tags, i;
    for (i = 0; i < tags.length; i++) if (tags[i].status === 'unverified') return tags[i].code;
    for (i = 0; i < tags.length; i++) if (tags[i].status === 'rewrite') return tags[i].code;
    return null;
  }
  function nextAfter(code) {
    var tags = S.data.tags, idx = -1, i;
    for (i = 0; i < tags.length; i++) if (tags[i].code === code) idx = i;
    for (i = 1; i <= tags.length; i++) {
      var t = tags[(idx + i + tags.length) % tags.length];
      if (t.code !== code && t.status !== 'verified') return t.code;
    }
    return null;
  }
  function renderList(autoCopy) {
    main.textContent = '';
    var d = S.data;
    if (S.first) { S.open = pickFirst(); S.first = false; }
    main.appendChild(prepCards());

    var bar = el('div', 'su-bar');
    var cont = btn(S.cont ? '🔁 연속 모드 켜짐' : '🔁 연속 모드', 'su-toggle' + (S.cont ? ' on' : ''), function () {
      S.cont = !S.cont; ls('xmas_setup_cont', S.cont ? '1' : '0'); renderList();
    });
    cont.id = 'su-cont'; cont.setAttribute('aria-pressed', S.cont ? 'true' : 'false');
    var flt = btn(S.filter ? '⚠️ 재기록 필요만 보는 중' : '⚠️ 재기록 필요만 보기', 'su-toggle' + (S.filter ? ' on' : ''), function () {
      S.filter = !S.filter; ls('xmas_setup_filter', S.filter ? '1' : '0'); renderList();
    });
    flt.id = 'su-filter'; flt.setAttribute('aria-pressed', S.filter ? 'true' : 'false');
    bar.appendChild(cont); bar.appendChild(flt);
    main.appendChild(bar);
    if (S.cont) main.appendChild(el('p', 'su-small su-muted', '연속 모드: 장소를 저장하면 다음 미확인 태그가 열리고 주소가 미리 복사돼요(브라우저가 막으면 [URL 복사]가 깜빡여요).'));

    var list = el('div', 'su-tags');
    list.id = 'su-tags';
    var shown = d.tags.filter(function (t) { return !S.filter || t.status === 'rewrite'; });
    if (!shown.length) list.appendChild(el('p', 'su-card su-muted', S.filter ? '재기록이 필요한 태그가 없어요.' : '등록할 활성 태그가 없어요. 관리자 컴퓨터에서 태그를 먼저 추가하세요.'));
    var openParts = null;
    shown.forEach(function (t) {
      var card = el('section', 'su-tag' + (S.open === t.code ? ' open' : '') + ' st-' + t.status);
      card.setAttribute('data-code', t.code);
      var head = el('button', 'su-tag-head');
      head.type = 'button';
      head.setAttribute('aria-expanded', S.open === t.code ? 'true' : 'false');
      var top = el('span', 'su-tag-top');
      top.appendChild(el('b', 'su-code', t.code));
      top.appendChild(chip(t));
      head.appendChild(top);
      head.appendChild(el('span', 'su-tag-name', t.name + ' · ' + t.kind_label));
      head.appendChild(el('span', 'su-tag-link', '연결: ' + (t.linked || '-') + (t.location ? ' · 📍 ' + t.location : '')));
      head.addEventListener('click', function () { S.open = S.open === t.code ? null : t.code; renderList(); });
      card.appendChild(head);
      if (S.open === t.code) {
        var body = el('div', 'su-tag-body');
        if (t.status === 'rewrite') body.appendChild(el('p', 'su-warn', '이 태그에는 예전 주소(' + (t.verified_host || '') + ')가 써 있어요. 아래 새 주소로 다시 기록하세요.'));
        if (t.placement_note) body.appendChild(el('p', 'su-warn', '📍 붙이는 위치: ' + t.placement_note));   // v4.1.7 현장 게임 태그
        if (t.space_required) body.appendChild(el('p', 'su-small su-muted', '📏 필요한 공간: ' + t.space_required));
        var lab = el('label', 'su-small su-muted', '태그에 쓸 주소 (길게 누르면 선택돼요)');
        var inp = el('input', 'su-url');
        inp.type = 'text'; inp.readOnly = true; inp.value = t.url; inp.setAttribute('aria-label', t.code + ' 태그 주소');
        inp.id = 'su-url-' + t.code;
        lab.appendChild(inp);
        body.appendChild(lab);
        var fb = el('p', 'su-fallback', '주소를 길게 눌러 복사하세요');
        fb.hidden = true;
        var parts = { inp: inp, fb: fb, btn: null };
        parts.btn = btn('📋 URL 복사', 'su-primary su-copy', function () { copyUrl(t.url, parts, false); });
        body.appendChild(parts.btn);
        body.appendChild(fb);
        body.appendChild(el('p', 'su-flow', '복사 → NFC Tools 에서 쓰기 → 레코드 추가 → URL → 붙여넣기 → 쓰기 → 태그에 대기'));
        body.appendChild(btn('✍️ 기록했어요, 확인하기', 'su-go', function () {
          api('POST', '/api/setup/expect', { code: t.code }).then(function (r) { if (!r.ok) { toast(r.error); return; } refresh(true); });
        }));
        card.appendChild(body);
        openParts = { parts: parts, url: t.url, card: card };
      }
      list.appendChild(card);
    });
    main.appendChild(list);

    var foot = el('section', 'su-card su-foot');
    foot.appendChild(el('p', 'su-small su-muted', '이 휴대폰은 등록 도우미로 연결되어 있어서 태그를 찍으면 학생 게임 대신 "기록 확인" 화면이 나와요. 다 끝나면 아래 버튼을 누르세요. (30분 동안 쓰지 않으면 자동으로 끝나요)'));
    foot.appendChild(btn('등록 끝내기', 'su-ghost', function () {
      if (!confirm('등록 도우미를 끝낼까요? 이 휴대폰은 다시 학생 휴대폰처럼 동작해요.')) return;
      api('POST', '/api/setup/end', {}).then(function () { S.ended = true; renderNone(); });
    }));
    main.appendChild(foot);

    if (openParts) {
      if (autoCopy) {
        try { openParts.card.scrollIntoView({ block: 'center' }); } catch (e) { }
        copyUrl(openParts.url, openParts.parts, true);   // 막히면 [URL 복사] 버튼만 깜빡임
      }
    }
    startPoll(6000);
  }

  /* ---------- 태그에 대기 ---------- */
  function renderWait(code) {
    main.textContent = '';
    var t = S.data.tags.filter(function (x) { return x.code === code; })[0];
    var c = el('section', 'su-card su-wait');
    c.id = 'su-wait';
    c.appendChild(el('div', 'su-big-i', '📱🏷️'));
    c.appendChild(el('h1', '', '이제 방금 기록한 태그에 휴대폰을 대 주세요'));
    c.appendChild(el('p', 'su-wait-code', code));
    if (t) c.appendChild(el('p', 'su-muted', t.name + ' · ' + t.linked));
    var ul = el('ul', 'su-list su-small');
    ['Android: 휴대폰 뒷면 가운데를 태그에 대요.', 'iPhone: 윗부분을 대고, 위에 뜨는 알림 배너를 눌러요.', '새 창이 열리면서 "기록 확인" 화면이 나오면 성공이에요.']
      .forEach(function (x) { ul.appendChild(el('li', '', x)); });
    c.appendChild(ul);
    c.appendChild(btn('← 목록으로 (취소)', 'su-ghost', function () {
      api('POST', '/api/setup/expect', { code: '' }).then(function () { S.open = code; refresh(true); });
    }));
    main.appendChild(c);
    startPoll(2500);
  }

  /* ---------- 찍은 결과 ---------- */
  function renderScan(sc) {
    main.textContent = '';
    var c = el('section', 'su-card su-scan');
    c.id = 'su-scan';
    if (!sc.verified) {   // 기다리던 태그와 다른 태그
      c.classList.add('su-mismatch');
      c.appendChild(el('h1', 'su-q', '지금 찍은 태그는 ' + sc.code + ' 입니다. 이 태그로 확인할까요?'));
      c.appendChild(el('p', 'su-muted', sc.desc + (sc.expected ? ' — 기다리던 태그: ' + sc.expected : '')));
      var row = el('div', 'su-row');
      var yes = btn(sc.code + ' 확인', 'su-primary', function () {
        api('POST', '/api/setup/confirm_scan', { code: sc.code }).then(function (r) { if (!r.ok) { toast(r.error); return; } refresh(true); });
      });
      yes.id = 'su-confirm-other';
      var no = btn('취소', 'su-ghost', function () {
        api('POST', '/api/setup/cancel_scan', {}).then(function () { clearScanParam(); refresh(true); });
      });
      no.id = 'su-cancel-other';
      row.appendChild(yes); row.appendChild(no);
      c.appendChild(row);
      main.appendChild(c);
      startPoll(5000);
      return;
    }
    c.appendChild(el('h1', 'su-ok', '✅ ' + sc.code + ' 태그 기록 확인! (' + sc.desc + ')'));
    if (sc.address_changed) c.appendChild(el('p', 'su-warn', '⚠️ 이 태그에는 예전 주소(' + sc.host + ')가 써 있어요 — 주소 변경으로 재기록 필요. 목록에서 새 주소를 복사해 다시 기록하세요.'));
    c.appendChild(el('h2', '', '📍 설치 장소'));
    var inp = el('input', 'su-loc');
    inp.type = 'text'; inp.maxLength = 60; inp.value = sc.location || ''; inp.placeholder = '예: 2층 라운지 창문 옆';
    inp.id = 'su-loc'; inp.setAttribute('aria-label', '설치 장소');
    var chips = el('div', 'su-chips');
    (S.data.locations || []).forEach(function (l) {
      var b = btn(l, 'su-locbtn', function () { inp.value = l; Array.prototype.forEach.call(chips.children, function (x) { x.classList.toggle('on', x === b); }); });
      chips.appendChild(b);
    });
    c.appendChild(chips);
    c.appendChild(inp);
    var save = btn('💾 저장하고 다음 태그', 'su-primary su-save', function () {
      save.disabled = true;
      api('POST', '/api/setup/save', { code: sc.code, location: inp.value }).then(function (r) {
        save.disabled = false;
        if (!r.ok) { toast(r.error); return; }
        toast(sc.code + ' 저장했어요');
        clearScanParam();
        load().then(function (d) {
          if (!d) return;
          S.sig = sigOf(d);
          setProgress(d.progress);
          S.view = 'list';
          S.first = false;
          S.open = nextAfter(sc.code);
          renderList(S.cont);   // 연속 모드: 다음 미확인 카드 열고 주소 미리 복사
        });
      });
    });
    save.id = 'su-save';
    c.appendChild(save);
    c.appendChild(btn('장소 입력 없이 목록으로', 'su-ghost su-small', function () {
      api('POST', '/api/setup/cancel_scan', {}).then(function () { clearScanParam(); S.open = nextAfter(sc.code); S.first = false; refresh(true); });
    }));
    main.appendChild(c);
    stopPoll();   // 입력 중에는 다시 그리지 않는다
  }

  function stopPoll() { if (S.timer) { clearInterval(S.timer); S.timer = null; } }
  function startPoll(ms) {
    stopPoll();
    S.timer = setInterval(function () { if (!document.hidden) refresh(false); }, ms);
  }
  document.addEventListener('visibilitychange', function () { if (!document.hidden && S.view !== 'scan' && S.data) refresh(false); });

  window.XSetup = { copyUrl: copyUrl, state: S };   // 테스트용
  refresh(true);
})();
