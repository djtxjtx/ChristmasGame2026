/* v3.7 선생님 휴대폰: 🙋 도움 요청 띠 (열린 요청 수·목록, [가는 중]·[해결]). 관리자 세션 필요.
   선생님 휴대폰 화면이 보일 때만 10초마다 확인한다(학생 화면에는 새 조회를 만들지 않음). 글자는 textContent 로만. */
(function () {
  'use strict';
  var el = XC.el;
  var app = document.getElementById('app');
  if (!app) return;
  var box = el('div', 'wrap t-help');
  box.id = 't-help';
  box.hidden = true;
  box.style.cssText = 'padding-top:8px;padding-bottom:0';
  var top = app.querySelector('.t-top');
  app.insertBefore(box, top ? top.nextSibling : app.firstChild);
  var open = false;

  function api(method, url, body) {
    var init = { method: method, credentials: 'same-origin', headers: { 'X-CG': '1' } };
    if (body !== undefined) { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(body); }
    return fetch(url, init).then(function (r) { return r.json().catch(function () { return { ok: false }; }); });
  }
  function hhmm(t) { var d = new Date(t * 1000); return ('0' + d.getHours()).slice(-2) + ':' + ('0' + d.getMinutes()).slice(-2); }
  function btn(text, fn, primary) {
    var b = el('button', 'btn ' + (primary ? 'btn-primary' : 'btn-ghost'), text);
    b.type = 'button'; b.style.cssText = 'min-height:44px;padding:0 12px;font-size:.9rem'; b.onclick = fn; return b;
  }
  function draw(d) {
    box.textContent = '';
    var list = (d && d.open) || [];
    box.hidden = !list.length;
    if (!list.length) return;
    var card = el('div', 'card');
    card.style.cssText = 'border:2px solid #e5533d;background:#fff7f5';
    var head = el('button', '', '🙋 도움 요청 ' + list.length + '건 ' + (open ? '▲' : '▼'));
    head.type = 'button';
    head.style.cssText = 'width:100%;min-height:44px;border:0;background:none;font-weight:900;font-size:1.05rem;text-align:left;color:#7a1d0e';
    head.onclick = function () { open = !open; draw(d); };
    card.appendChild(head);
    if (open) {
      list.forEach(function (r) {
        var row = el('div', '');
        row.style.cssText = 'border-top:1px solid #f0c9c1;padding:8px 0;overflow-wrap:anywhere';
        row.appendChild(el('b', '', r.name + ' ' + r.grade + ' · ' + r.reason_label + (r.status === 'going' ? ' · 🏃 가는 중' : '')));
        row.appendChild(el('div', 'muted', (r.tag_code ? '📍 ' + (r.tag_location || r.tag_name || r.tag_code) + ' (' + hhmm(r.tag_at) + ')' : '최근 태그 기록 없음') + ' · ' + r.screen_label + ' · ' + hhmm(r.created_at)));
        var acts = el('div', 'btn-row');
        if (r.status !== 'going') acts.appendChild(btn('가는 중', function () { api('POST', '/api/admin/helpreq/' + r.id, { action: 'going' }).then(load); }));
        acts.appendChild(btn('해결', function () { api('POST', '/api/admin/helpreq/' + r.id, { action: 'resolve' }).then(load); }, true));
        row.appendChild(acts);
        card.appendChild(row);
      });
    }
    box.appendChild(card);
  }
  function load() {
    if (app.hidden || document.hidden) return;
    api('GET', '/api/admin/helpreq?brief=1').then(function (d) { if (d && d.ok) draw(d); }).catch(function () { });
  }
  setInterval(load, 10000);
  document.addEventListener('visibilitychange', load);
  new MutationObserver(load).observe(app, { attributes: true, attributeFilter: ['hidden'] });
  load();
})();
