/* v4.2 산타 마켓 공통(키오스크·관리 화면): X-CG 요청, 요소 만들기, 숫자패드. 화면 출력은 textContent 만 쓴다. */
(function () {
  'use strict';
  var MK = window.MK = {};
  MK.api = function (method, url, body) {
    var init = { method: method, credentials: 'same-origin', headers: { 'X-CG': '1' }, cache: 'no-store' };
    if (body !== undefined) { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(body); }
    return fetch(url, init).then(function (r) {
      return r.json().catch(function () { return {}; }).then(function (d) {
        d._status = r.status;
        if (!r.ok && d.ok === undefined) d.ok = false;
        return d;
      });
    });
  };
  MK.el = function (tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined && text !== null) e.textContent = String(text);
    return e;
  };
  MK.btn = function (cls, text, fn) {
    var b = MK.el('button', cls, text);
    b.type = 'button';
    if (fn) b.addEventListener('click', fn);
    return b;
  };
  MK.$ = function (id) { return document.getElementById(id); };
  MK.uid = function () {
    var a = '';
    try { var u = new Uint8Array(12); (window.crypto || window.msCrypto).getRandomValues(u); for (var i = 0; i < u.length; i++) a += ('0' + u[i].toString(16)).slice(-2); }
    catch (e) { a = Date.now().toString(16) + Math.random().toString(16).slice(2, 14); }
    return 'r' + a;
  };
  MK.toast = function (msg, ms) {
    var t = document.getElementById('mk-toast');
    if (!t) { t = MK.el('div', 'mk-toast'); t.id = 'mk-toast'; t.setAttribute('role', 'status'); document.body.appendChild(t); }
    t.textContent = msg; t.classList.add('show');
    clearTimeout(t._h); t._h = setTimeout(function () { t.classList.remove('show'); }, ms || 2800);
  };
  /* 숫자패드: opts {min, max, mask(●로 가림), okText, clearText, onDone(값, 알림함수), onChange(값), auto(최대 길이 되면 바로 확인)} */
  MK.numpad = function (box, opts) {
    var v = '', root = MK.el('div', 'mk-pad');
    var dots = MK.el('div', 'mk-pad-dots'); dots.setAttribute('aria-live', 'polite');
    var msg = MK.el('div', 'mk-pad-msg');
    var grid = MK.el('div', 'mk-pad-grid');
    function paint() {
      dots.textContent = '';
      if (opts.mask) {
        var n = Math.max(opts.min || 4, v.length);
        for (var i = 0; i < n; i++) dots.appendChild(MK.el('span', 'mk-dot' + (i < v.length ? ' on' : ''), i < v.length ? '●' : '○'));
      } else dots.textContent = v || '0';
      if (opts.onChange) opts.onChange(v);
    }
    function go() {
      if (v.length < (opts.min || 1)) return;
      var p = v;
      if (opts.mask) { v = ''; paint(); }
      opts.onDone(p, function (t) { msg.textContent = t || ''; });
    }
    ['1', '2', '3', '4', '5', '6', '7', '8', '9', 'C', '0', 'OK'].forEach(function (k) {
      var label = k === 'C' ? (opts.clearText || '⌫') : k === 'OK' ? (opts.okText || '확인') : k;
      var b = MK.btn('mk-pad-k' + (k === 'OK' ? ' ok' : k === 'C' ? ' del' : ''), label, function () {
        msg.textContent = '';
        if (k === 'C') v = v.slice(0, -1);
        else if (k === 'OK') { go(); return; }
        else if (v.length < (opts.max || 8)) { v = (v === '0' && !opts.mask && (opts.min || 1) === 1) ? k : v + k; }
        paint();
        if (opts.auto && v.length === opts.max) go();
      });
      b.setAttribute('data-k', k);
      grid.appendChild(b);
    });
    root.appendChild(dots); root.appendChild(msg); root.appendChild(grid);
    box.appendChild(root);
    paint();
    return {
      el: root, say: function (t) { msg.textContent = t || ''; },
      set: function (x) { v = String(x || ''); paint(); }, get: function () { return v; },
      setOk: function (t) { grid.querySelector('[data-k="OK"]').textContent = t; }
    };
  };
})();
