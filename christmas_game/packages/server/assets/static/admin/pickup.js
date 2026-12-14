/* v3.6 선물 수령 처리 — 관리자 [교환 승인 > 수령 처리] 와 단독 페이지(/admin/pickup, 선생님 휴대폰)에서 같이 쓴다.
   - 큰 입력 칸은 항상 포커스. 번호 입력(또는 USB 바코드·QR 스캐너: 키보드처럼 입력 후 Enter) → 학생 이름·학년·선물·수량 표시
   - [수령 완료] 한 번으로 처리. 조회된 상태에서 Enter(빈 칸) 또는 같은 번호를 한 번 더 찍어도 완료.
   - '빠른 연속 스캔'을 켜면 번호가 들어오는 즉시 수령 완료. 입력은 순서대로 줄을 세워 처리(빠른 연속 입력에도 빠짐 없음).
   - 웹캠(선택): getUserMedia + 오프라인 jsQR(static/vendor/jsqr, Apache-2.0). localhost 또는 HTTPS 에서만 동작.
   수령 처리는 코인·재고를 추가로 차감하지 않는다. 화면 출력은 textContent 만 사용. */
(function () {
  'use strict';
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text !== undefined && text !== null) e.textContent = text; return e; }
  function api(method, url, body) {
    var init = { method: method, credentials: 'same-origin', headers: { 'X-CG': '1' } };
    if (body !== undefined) { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(body); }
    return fetch(url, init).then(function (r) { return r.json().catch(function () { return { ok: false, error: '응답 오류 (' + r.status + ')' }; }); })
      .then(function (d) { if (d.admin_login) location.href = '/admin'; return d; })
      .catch(function () { return { ok: false, error: '서버에 연결할 수 없습니다.' }; });
  }
  var actx = null;
  function beep(ok) {
    try {
      if (!actx) actx = new (window.AudioContext || window.webkitAudioContext)();
      var o = actx.createOscillator(), g = actx.createGain();
      o.frequency.value = ok ? 1200 : 300; o.type = 'square';
      g.gain.setValueAtTime(0.12, actx.currentTime); g.gain.exponentialRampToValueAtTime(0.001, actx.currentTime + (ok ? 0.12 : 0.35));
      o.connect(g); g.connect(actx.destination); o.start(); o.stop(actx.currentTime + (ok ? 0.12 : 0.35));
    } catch (e) { }
  }
  function loadScript(src) {
    return new Promise(function (res, rej) { var s = document.createElement('script'); s.src = src; s.onload = res; s.onerror = rej; document.head.appendChild(s); });
  }

  function mount(box, opts) {
    opts = opts || {};
    var root = el('div', 'pk');
    root.appendChild(el('h3', null, '🎁 선물 수령 처리'));
    root.appendChild(el('p', 'pk-hint', '학생의 [내 선물] 화면에 있는 5자리 수령 번호를 입력하고 Enter 를 누르세요. USB 바코드·QR 스캐너도 그대로 쓸 수 있습니다. 수령 처리는 코인·재고를 더 차감하지 않습니다.'));
    var input = el('input', 'pk-input');
    input.id = 'pk-input'; input.type = 'text'; input.inputMode = 'numeric'; input.autocomplete = 'off'; input.maxLength = 12;
    input.setAttribute('autocapitalize', 'off'); input.setAttribute('spellcheck', 'false'); input.placeholder = '수령 번호 5자리';
    input.setAttribute('aria-label', '수령 번호');
    root.appendChild(input);
    var optsRow = el('div', 'pk-opts');
    var fast = el('input'); fast.type = 'checkbox'; fast.id = 'pk-fast';
    try { fast.checked = localStorage.getItem('xmas_pk_fast') === '1'; } catch (e) { }
    fast.onchange = function () { try { localStorage.setItem('xmas_pk_fast', fast.checked ? '1' : '0'); } catch (e) { } input.focus(); };
    var fl = el('label'); fl.appendChild(fast); fl.appendChild(document.createTextNode('빠른 연속 스캔: 번호가 들어오면 바로 수령 완료'));
    optsRow.appendChild(fl);
    var camBtn = el('button', null, '📷 웹캠으로 QR 읽기'); camBtn.type = 'button'; camBtn.id = 'pk-cam-btn';
    optsRow.appendChild(camBtn);
    root.appendChild(optsRow);
    var msg = el('div', 'pk-msg info', '번호를 기다리는 중…'); msg.id = 'pk-msg'; msg.setAttribute('role', 'status'); msg.setAttribute('aria-live', 'polite');
    root.appendChild(msg);
    var card = el('div', 'pk-card'); card.id = 'pk-card'; card.hidden = true;
    var who = el('div', 'pk-who'), what = el('div', 'pk-what');
    var done = el('button', 'pk-done primary', '✅ 수령 완료'); done.type = 'button'; done.id = 'pk-done';
    card.appendChild(who); card.appendChild(what); card.appendChild(done);
    card.appendChild(el('div', 'pk-hint', 'Enter 를 한 번 더 누르거나 같은 번호를 다시 찍어도 수령 완료됩니다.'));
    root.appendChild(card);
    var cam = el('div', 'pk-cam'); cam.hidden = true;
    var video = el('video'); video.setAttribute('playsinline', ''); video.muted = true;
    var camMsg = el('div', 'pk-hint');
    cam.appendChild(video); cam.appendChild(camMsg);
    root.appendChild(cam);
    root.appendChild(el('h4', null, '최근 처리'));
    var log = el('ul', 'pk-log'); log.id = 'pk-log';
    root.appendChild(log);
    box.appendChild(root);

    var pending = null;        // 조회됨, 아직 수령 완료 전 {code, order_id}
    var chain = Promise.resolve();
    function enqueue(fn) { chain = chain.then(fn).catch(function () { }); return chain; }
    function show(text, kind) { msg.className = 'pk-msg ' + kind; msg.textContent = text; }
    function addLog(text, ok) {
      var li = el('li', ok ? 'ok' : 'err', new Date().toLocaleTimeString('ko-KR', { hour: '2-digit', minute: '2-digit', second: '2-digit' }) + '  ' + text);
      log.insertBefore(li, log.firstChild);
      while (log.children.length > 15) log.removeChild(log.lastChild);
    }
    function showCard(info) {
      who.textContent = info.student + ' (' + info.grade + ')';
      what.textContent = info.product + ' × ' + info.qty + '  ·  번호 ' + (info.code || '');
      card.hidden = false;
    }
    function lookup(code) {
      return api('GET', '/api/admin/pickup/lookup?code=' + encodeURIComponent(code)).then(function (d) {
        if (d.ok) { pending = { code: d.info.code, order_id: d.info.order_id }; showCard(d.info); show('확인 후 [수령 완료]를 누르세요.', 'info'); beep(true); }
        else { pending = null; card.hidden = true; show(d.error || '조회 실패', 'err'); addLog(code + ' — ' + (d.error || '조회 실패'), false); beep(false); }
      });
    }
    function complete(code, orderId) {
      return api('POST', '/api/admin/pickup/complete', { code: code, order_id: orderId || null }).then(function (d) {
        pending = null;
        if (d.ok) { card.hidden = true; show('✅ ' + d.message, 'ok'); addLog(d.message, true); beep(true); if (opts.onChange) opts.onChange(d); }
        else { card.hidden = true; show(d.error || '처리 실패', 'err'); addLog(code + ' — ' + (d.error || '처리 실패'), false); beep(false); }
      });
    }
    function handle(v) {
      v = (v || '').trim();
      if (!v) return pending ? complete(pending.code, pending.order_id) : null;
      if (fast.checked && v.charAt(0) !== '#') return complete(v);
      if (pending && v.replace(/\D/g, '') === pending.code) return complete(pending.code, pending.order_id);
      return lookup(v);
    }
    function submit(v) { enqueue(function () { return handle(v); }); }
    input.addEventListener('keydown', function (e) {
      if (e.key === 'Enter') { e.preventDefault(); var v = input.value; input.value = ''; submit(v); }
    });
    done.addEventListener('click', function () { submit(''); input.focus(); });
    // 항상 입력 칸에 포커스(다른 입력 칸·버튼을 누른 직후는 제외)
    function refocus() {
      setTimeout(function () {
        if (!document.body.contains(input)) return;
        var a = document.activeElement;
        if (!a || a === document.body || a === done || a === card) input.focus();
      }, 50);
    }
    input.addEventListener('blur', refocus);
    root.addEventListener('click', function (e) { if (e.target.tagName !== 'INPUT' && e.target.tagName !== 'SELECT') input.focus(); });
    setTimeout(function () { input.focus(); }, 0);

    // ---------- 웹캠(선택)
    var stream = null, last = { code: '', at: 0 }, canvas = null;
    function stopCam() {
      if (stream) stream.getTracks().forEach(function (t) { t.stop(); });
      stream = null; cam.hidden = true; camBtn.textContent = '📷 웹캠으로 QR 읽기';
    }
    function camFail(text) { stopCam(); show(text, 'err'); addLog(text, false); input.focus(); }
    function scan() {
      if (!stream) return;
      if (!document.body.contains(video)) { stopCam(); return; }   // 다른 화면으로 이동하면 카메라 끄기
      if (video.readyState >= 2 && window.jsQR) {
        canvas = canvas || document.createElement('canvas');
        var w = video.videoWidth, hgt = video.videoHeight;
        if (w && hgt) {
          var s = Math.min(1, 640 / w); canvas.width = Math.round(w * s); canvas.height = Math.round(hgt * s);
          var cx = canvas.getContext('2d', { willReadFrequently: true });
          cx.drawImage(video, 0, 0, canvas.width, canvas.height);
          var img = cx.getImageData(0, 0, canvas.width, canvas.height);
          var r = window.jsQR(img.data, img.width, img.height, { inversionAttempts: 'dontInvert' });
          if (r && r.data) {
            var code = String(r.data).trim().slice(0, 12), now = Date.now();
            if (code !== last.code || now - last.at > 3000) { last = { code: code, at: now }; submit(code); }
          }
        }
      }
      setTimeout(scan, 200);
    }
    camBtn.addEventListener('click', function () {
      if (stream) { stopCam(); input.focus(); return; }
      if (!window.isSecureContext || !navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
        camFail('이 주소에서는 카메라를 쓸 수 없습니다(서버 컴퓨터의 http://localhost 또는 HTTPS 에서만 가능). 번호 입력으로 처리하세요.'); return;
      }
      camMsg.textContent = '카메라를 켜는 중…'; cam.hidden = false;
      (window.jsQR ? Promise.resolve() : loadScript('/static/vendor/jsqr/jsQR.js')).then(function () {
        return navigator.mediaDevices.getUserMedia({ video: { facingMode: 'environment' }, audio: false });
      }).then(function (s) {
        stream = s; video.srcObject = s; video.play().catch(function () { });
        camMsg.textContent = '학생 화면의 QR 을 카메라에 비추세요. 같은 번호는 3초 동안 한 번만 읽습니다.';
        camBtn.textContent = '📷 웹캠 끄기';
        scan(); input.focus();
      }).catch(function (e) {
        var denied = e && (e.name === 'NotAllowedError' || e.name === 'SecurityError');
        camFail(denied ? '카메라 권한이 거부되었습니다. 번호 입력으로 처리하세요.' : '카메라를 찾을 수 없거나 켤 수 없습니다. 번호 입력으로 처리하세요.');
      });
    });

    return { input: input, destroy: stopCam, submit: submit };
  }

  window.XPickup = { mount: mount };
})();
