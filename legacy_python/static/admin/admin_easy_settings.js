/* v4.4.0 전문가 모드의 [쉬운 관리 모드] 설정 탭 — 시작 모드, 처음 화면 버튼 순서(▲/▼)·보이기,
   자주 쓰는 공지, 코인 주는 이유, 자동 로그아웃 시간, 사용 안내 담당자. 화면 출력은 textContent 만 쓴다. */
(function () {
  'use strict';
  function el(tag, attrs, text) {
    var e = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (k) {
      if (k === 'cls') e.className = attrs[k]; else if (k.slice(0, 2) === 'on') e.addEventListener(k.slice(2), attrs[k]); else e.setAttribute(k, attrs[k]);
    });
    if (text !== undefined) e.textContent = text;
    return e;
  }
  function api(method, url, body) {
    var init = { method: method, credentials: 'same-origin', headers: { 'X-CG': '1' } };
    if (body !== undefined) { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(body); }
    return fetch(url, init).then(function (r) { return r.json().catch(function () { return { ok: false, error: '응답 오류' }; }); });
  }

  // 머리줄: [🙂 쉬운 관리 모드로] 링크
  var hdr = document.querySelector('header');
  var logout = document.getElementById('logout');
  if (hdr && logout) {
    var a = el('a', { href: '/admin/easy', id: 'to-easy', cls: 'btn ghost' }, '🙂 쉬운 관리 모드로');
    hdr.insertBefore(a, logout);
  }

  window.XEasySettings = {
    tab: function (main) {
      var box = el('div', { cls: 'panel', id: 'easy-set' });
      main.appendChild(box);
      api('GET', '/api/admin/easy/config').then(function (d) { render(box, d); });
    }
  };

  function render(box, d) {
    box.textContent = '';
    box.appendChild(el('h3', {}, '🙂 쉬운 관리 모드 설정'));
    box.appendChild(el('p', { cls: 'small muted' }, '쉬운 관리 모드(/admin/easy)는 큰 글씨·큰 버튼 화면입니다. 여기의 설정만 바꾸고, 실제 기능은 이 관리자 화면과 같습니다.'));
    // 시작 모드
    var mode = el('div', { cls: 'row' });
    mode.appendChild(el('b', {}, '로그인하면 처음 열 화면: '));
    [['easy', '쉬운 관리 모드 (기본)'], ['expert', '전문가 모드 (이 화면)']].forEach(function (m) {
      var lab = el('label', {});
      var r = el('input', { type: 'radio', name: 'easy-start', value: m[0] });
      r.checked = d.start_mode === m[0];
      lab.appendChild(r); lab.appendChild(document.createTextNode(' ' + m[1] + '  '));
      mode.appendChild(lab);
    });
    box.appendChild(mode);
    // 타일 순서·보이기
    box.appendChild(el('h4', {}, '처음 화면 버튼 (순서·보이기)'));
    var tiles = d.tiles.map(function (t) { return { key: t.key, visible: t.visible, label: t.emoji + ' ' + t.name }; });
    var tl = el('ol', { id: 'easy-tiles' });
    function drawTiles() {
      tl.textContent = '';
      tiles.forEach(function (t, i) {
        var li = el('li', { 'data-key': t.key });
        var cb = el('input', { type: 'checkbox' }); cb.checked = t.visible;
        cb.addEventListener('change', function () { t.visible = cb.checked; });
        var lab = el('label', {}); lab.appendChild(cb); lab.appendChild(document.createTextNode(' ' + t.label + ' 보이기 '));
        li.appendChild(lab);
        li.appendChild(el('button', { type: 'button', cls: 'up', onclick: function () { if (i > 0) { tiles.splice(i - 1, 0, tiles.splice(i, 1)[0]); drawTiles(); } } }, '▲ 위로'));
        li.appendChild(el('button', { type: 'button', cls: 'down', onclick: function () { if (i < tiles.length - 1) { tiles.splice(i + 1, 0, tiles.splice(i, 1)[0]); drawTiles(); } } }, '▼ 아래로'));
        tl.appendChild(li);
      });
    }
    drawTiles();
    box.appendChild(tl);
    function area(id, label, list) {
      box.appendChild(el('h4', {}, label));
      var t = el('textarea', { id: id, rows: '4', style: 'width:100%;max-width:640px' });
      t.value = (list || []).join('\n');
      box.appendChild(t);
      return t;
    }
    var quick = area('easy-quick', '자주 쓰는 공지 (한 줄에 하나, 8개까지)', d.quick_notices);
    var give = area('easy-give', '코인 주는 이유 버튼 (한 줄에 하나, 8개까지 · [코인·별 지급]의 현실 활동 이름도 함께 나옵니다)', d.give_reasons);
    var row = el('div', { cls: 'row' });
    var lo = el('input', { type: 'number', id: 'easy-logout', min: '10', max: '720', style: 'width:100px' }); lo.value = d.logout_min;
    var cn = el('input', { type: 'text', id: 'easy-cname', maxlength: '30', placeholder: '담당자 이름' }); cn.value = d.contact_name;
    var cp = el('input', { type: 'text', id: 'easy-cphone', maxlength: '30', placeholder: '연락처' }); cp.value = d.contact_phone;
    row.appendChild(el('span', {}, '자동 로그아웃(분, 쉬운 관리 모드): ')); row.appendChild(lo);
    row.appendChild(el('span', {}, ' 사용 안내 인쇄물 담당자: ')); row.appendChild(cn); row.appendChild(cp);
    box.appendChild(row);
    var msg = el('p', { id: 'easy-msg', role: 'status' });
    var save = el('button', { type: 'button', id: 'easy-save', onclick: function () {
      var sm = box.querySelector('input[name=easy-start]:checked');
      var lines = function (t) { return t.value.split('\n').map(function (x) { return x.trim(); }).filter(Boolean); };
      api('POST', '/api/admin/easy/config', { start_mode: sm ? sm.value : 'easy', tiles: tiles.map(function (t) { return { key: t.key, visible: t.visible }; }),
        quick_notices: lines(quick), give_reasons: lines(give), logout_min: lo.value, contact_name: cn.value, contact_phone: cp.value }).then(function (x) {
        msg.textContent = x.ok ? '✅ ' + x.message : '⚠️ ' + (x.error || '저장하지 못했습니다.');
        if (x.ok) render(box, x);
        box.querySelector('#easy-msg').textContent = msg.textContent;
      });
    } }, '저장');
    var r2 = el('div', { cls: 'row' });
    r2.appendChild(save);
    r2.appendChild(el('a', { cls: 'btn', href: '/admin/easy/print', target: '_blank' }, '🖨 사용 안내(A4) 미리 보기'));
    r2.appendChild(el('a', { cls: 'btn', href: '/admin/easy' }, '🙂 쉬운 관리 모드 열기'));
    box.appendChild(r2);
    box.appendChild(msg);
  }
})();
