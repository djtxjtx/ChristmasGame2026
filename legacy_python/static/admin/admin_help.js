/* v3.4 도움말 번역(러시아어·중국어 간체) — 관리자 [네트워크·설정] > "도움말 번역" 패널.
   항목마다 한국어 / Русский / 中文 을 나란히 고치고 저장한다(각 200자 이내). [기본 번역으로 되돌리기] 지원.
   admin.js 의 settings() 가 XAdminHelp.settingsPanel(box) 를 부른다. 자체 도우미만 쓰며, 입력값은 textContent·value 로만 다룬다. */
(function () {
  'use strict';
  function h(tag, attrs) {
    var e = document.createElement(tag);
    attrs = attrs || {};
    Object.keys(attrs).forEach(function (k) {
      var v = attrs[k];
      if (v === null || v === undefined || v === false) return;
      if (k === 'cls') e.className = v;
      else if (k.slice(0, 2) === 'on') e.addEventListener(k.slice(2), v);
      else if (k === 'value') e.value = v;
      else e.setAttribute(k, v === true ? '' : v);
    });
    for (var i = 2; i < arguments.length; i++) add(e, arguments[i]);
    return e;
  }
  function add(e, c) {
    if (c === null || c === undefined || c === false) return;
    if (Array.isArray(c)) { c.forEach(function (x) { add(e, x); }); return; }
    e.appendChild(typeof c === 'string' || typeof c === 'number' ? document.createTextNode(String(c)) : c);
  }
  function api(method, url, body) {
    var init = { method: method, credentials: 'same-origin', headers: { 'X-CG': '1' } };
    if (body !== undefined) { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(body); }
    return fetch(url, init).then(function (r) { return r.json().catch(function () { return { ok: false, error: '응답 오류 (' + r.status + ')' }; }); });
  }
  function toast(msg) {
    var t = document.getElementById('toast');
    if (!t) { alert(msg); return; }
    t.textContent = msg; t.classList.add('show');
    clearTimeout(t._h); t._h = setTimeout(function () { t.classList.remove('show'); }, 3200);
  }
  var LANGS = [['ko', '한국어'], ['ru', 'Русский'], ['zh', '中文']];

  function settingsPanel(box) {
    var panel = h('div', { cls: 'panel', id: 'help-texts-panel' });
    box.appendChild(panel);
    var max = 200, inputs = {};
    function field(it, lg) {
      var ta = h('textarea', { rows: 4, maxlength: max, lang: lg === 'zh' ? 'zh-CN' : lg, 'data-key': it.key, 'data-lang': lg, style: 'width:100%;box-sizing:border-box' });
      ta.value = it[lg] || '';
      var cnt = h('span', { cls: 'counter' });
      function upd() { var n = max - ta.value.length; cnt.textContent = '남은 글자 ' + n + ' / ' + max; cnt.classList.toggle('over', n < 0); }
      ta.addEventListener('input', upd); upd();
      inputs[it.key + '|' + lg] = ta;
      var name = LANGS.filter(function (x) { return x[0] === lg; })[0][1];
      var empty = lg !== 'ko' && !(it[lg] || '').trim();
      return h('label', { style: 'display:block;min-width:0' }, h('b', {}, name), empty ? h('span', { cls: 'small muted' }, ' (비어 있음 → 학생에게 한국어로 보임)') : null, ta, cnt);
    }
    function render(d) {
      panel.textContent = '';
      max = d.max || 200; inputs = {};
      add(panel, [
        h('h3', {}, '🌐 도움말 번역 (Русский · 中文)'),
        h('div', { cls: 'note red' }, '⚠️ 원어민 교사 검수 필요 — 러시아어·중국어 기본 번역은 자동으로 준비한 초안입니다. 행사 전에 원어민 선생님께 확인받아 고쳐 주세요.'),
        h('p', { cls: 'small muted' }, '학생 화면의 메뉴·버튼·게임은 한국어 그대로이고, [?] 도움말·그림 카드 번역 줄·설명 듣기만 학생이 고른 언어로 바뀝니다. 번역 칸을 비우면 그 항목은 한국어로 보입니다. 각 칸 ' + max + '자 이내, 글자는 그대로(HTML 해석 없이) 보입니다. 게임별 그림 카드 번역은 [게임 관리] > 게임 수정 > 그림 설명 카드 에서 고칩니다.')
      ]);
      (d.items || []).forEach(function (it) {
        var grid = h('div', { style: 'display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr));gap:10px' }, LANGS.map(function (l) { return field(it, l[0]); }));
        var reset = it.custom ? h('button', { type: 'button', onclick: function () {
          if (!confirm('\'' + it.label + '\' 항목을 기본 번역으로 되돌릴까요?')) return;
          api('POST', '/api/admin/help_texts', { reset: true, key: it.key }).then(function (r) { if (r.ok) { toast(r.message); render(r); } else alert(r.error || '실패했습니다.'); });
        } }, '이 항목 기본 번역으로') : null;
        add(panel, h('div', { cls: 'help-text-item', 'data-key': it.key, style: 'border-top:1px solid #e3e7ee;padding:8px 0' },
          h('div', { cls: 'row' }, h('b', {}, (it.icon || '') + ' ' + it.label), h('code', { cls: 'small muted' }, it.key), it.custom ? h('span', { cls: 'tag warn' }, '관리자 수정값') : null, reset),
          grid));
      });
      add(panel, h('div', { cls: 'row', style: 'margin-top:10px' },
        h('button', { cls: 'primary', id: 'help-texts-save', type: 'button', onclick: save }, '도움말 번역 저장'),
        h('button', { type: 'button', id: 'help-texts-reset', onclick: function () {
          if (!confirm('모든 도움말 번역을 기본 번역으로 되돌릴까요? (관리자가 고친 내용이 지워집니다)')) return;
          api('POST', '/api/admin/help_texts', { reset: true }).then(function (r) { if (r.ok) { toast(r.message); render(r); } else alert(r.error || '실패했습니다.'); });
        } }, '기본 번역으로 되돌리기')));
    }
    function save() {
      var items = {};
      Object.keys(inputs).forEach(function (k) {
        var p = k.split('|');
        items[p[0]] = items[p[0]] || {};
        items[p[0]][p[1]] = inputs[k].value;
      });
      api('POST', '/api/admin/help_texts', { items: items }).then(function (r) {
        if (r.ok) { toast(r.message || '저장했습니다.'); render(r); } else alert(r.error || '실패했습니다.');
      });
    }
    api('GET', '/api/admin/help_texts').then(function (d) { if (d.ok) render(d); else panel.textContent = d.error || '도움말 번역을 불러오지 못했습니다.'; });
    return panel;
  }
  window.XAdminHelp = { settingsPanel: settingsPanel };
})();
