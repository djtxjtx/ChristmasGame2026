/* v3.7 전체 공지 띠 + 🙋 선생님 도와주세요 (학생 휴대폰 · 교실 대형 화면).
 * - 새 주기 조회를 만들지 않는다: XC.api 응답에 서버가 덧붙인 "xnotice" 를 읽는다
 *   (지도 15초·상점 10초·랭킹 10초 주기 조회, 내 정보, 게임 소개·일시정지·결과, /board 5초·시상 화면 2초).
 * - 게임 조작 화면(#screen-stage)에는 아무것도 넣지 않는다. 게임 중 온 공지는 일시정지 화면·결과 화면에서 보인다.
 * - 공지·이유 글은 textContent 로만 넣는다(HTML 해석 안 함). 이유 이름 번역(ru·zh)은 서버 데이터(/api/help 의 ui_helpreq_*).
 * 이 파일에는 게임 이름·개수·학년대 이름·번역 문구가 없다. */
(function () {
  'use strict';
  var XC = window.XC;
  if (!XC || XC._noticeBar) return;
  XC._noticeBar = true;
  var $ = function (id) { return document.getElementById(id); };
  var body = document.body;
  var path = location.pathname;
  var isPlay = body.classList.contains('play-page');
  var isAwards = body.classList.contains('awards-page');
  var isBoard = isAwards || body.getAttribute('data-board') === '1';
  var page = isPlay ? 'play' : isBoard ? 'board' : path === '/map' ? 'map' : path === '/shop' ? 'shop' : path === '/me' ? 'me' : path === '/ranking' ? 'ranking' : 'other';
  var HELP_PAGES = { map: 1, shop: 1, play: 1 };   // 도와주세요 버튼: 지도·상점·게임 소개·결과·일시정지
  if (XC.qs('preview') === '1') HELP_PAGES = {};   // 관리자 테스트 플레이: 학생 세션 없음
  var CLOSED_KEY = 'xmas_ann_closed', VIB_KEY = 'xmas_ann_vib';
  var REASONS = [['tag', '📱', '태그가 안 돼요'], ['game', '🎮', '게임이 안 돼요'], ['login', '🔑', '로그인·비밀번호'], ['gift', '🎁', '선물 교환'], ['other', '💬', '기타']];
  var KO = { button: '선생님 도와주세요', sent: '선생님께 알렸어요. 지금 있는 곳에서 기다려 주세요', going: '선생님이 오고 있어요 🏃',
    title: '무엇을 도와줄까요?', close: '닫기', fail: '보내지 못했어요. Wi-Fi를 확인해 주세요.' };
  if (!XC.shopOn) REASONS = REASONS.filter(function (r) { return r[0] !== 'gift'; });   // v4.1.10 상점 끔: '선물 교환' 이유 없음
  var S = { ann: null, help: null, got: false };

  function ls(k, v) {
    try { if (v === undefined) return localStorage.getItem(k); localStorage.setItem(k, String(v)); } catch (e) { return null; }
    return null;
  }

  /* ---------- 기존 요청 응답에서 xnotice 읽기 (새 요청 없음) ---------- */
  var orig = XC.api;
  XC.api = function () {
    return orig.apply(XC, arguments).then(function (d) {
      try { if (d && d.xnotice) feed(d.xnotice); } catch (e) { console.error(e); }
      return d;
    });
  };
  function feed(x) {
    if (isBoard) { if (x.board) renderBoard(x.board, x.zone); return; }
    if (!('announce' in x)) return;
    S.ann = x.announce || null;
    S.help = x.help || null;
    S.got = true;
    render();
  }

  /* ---------- 번역(ru·zh): 고른 도움말 언어의 ui_helpreq_* (버튼을 누르거나 상태가 바뀔 때 한 번만 받음) ---------- */
  var tr = {}, trLoading = {};
  function lang() { return (window.XH && XH.lang && XH.lang()) || 'ko'; }
  function loadTr(cb) {
    var l = lang();
    if (l === 'ko' || tr[l]) { if (cb) cb(); return; }
    if (trLoading[l]) { trLoading[l].push(cb); return; }
    trLoading[l] = [cb];
    orig('GET', '/api/help?lang=' + encodeURIComponent(l) + '&keys=_').then(function (d) {
      tr[l] = (d && d.ui) || {};
    }).catch(function () { tr[l] = {}; }).then(function () {
      var cbs = trLoading[l] || []; delete trLoading[l];
      cbs.forEach(function (f) { try { if (f) f(); } catch (e) { console.error(e); } });
    });
  }
  function trText(key) {
    var l = lang(); if (l === 'ko') return '';
    var u = (tr[l] || {})['ui_helpreq_' + key];
    return u && !u.fallback && u.lang === l && u.text && u.text !== u.ko ? u.text : '';
  }
  function withSub(el, key, cls) {
    var t = trText(key);
    if (t) { var s = XC.el('span', cls || 'xn-sub', t); s.setAttribute('lang', lang() === 'zh' ? 'zh-CN' : lang()); el.appendChild(s); }
    return el;
  }
  if (window.XH && XH.onChange) XH.onChange(function () { loadTr(render); });

  /* ---------- 공지 띠 ---------- */
  function banner(where) {
    var b = XC.el('div', 'xn-banner');
    b.setAttribute('role', 'status');
    b.setAttribute('data-where', where);
    b.hidden = true;
    b.appendChild(XC.el('span', 'xn-ico', '📢'));
    b.appendChild(XC.el('span', 'xn-text'));
    var x = XC.el('button', 'xn-x', '✕'); x.type = 'button'; x.setAttribute('aria-label', '공지 닫기');
    x.onclick = function (e) { e.preventDefault(); e.stopPropagation(); if (S.ann) ls(CLOSED_KEY, S.ann.id); render(); };
    b.appendChild(x);
    return b;
  }
  var banners = [], helpBoxes = [];
  function mount() {
    if (isBoard) return;
    if (isPlay) {
      var intro = document.querySelector('#screen-intro .intro');
      if (intro) { var b1 = banner('intro'); intro.insertBefore(b1, intro.firstChild); banners.push(b1); }
      var res = document.querySelector('#screen-result .wrap');
      if (res) { var b2 = banner('result'); res.insertBefore(b2, res.firstChild); banners.push(b2); }
      var po = $('pause-overlay');
      if (po) { var b3 = banner('pause'); b3.classList.add('xn-in-overlay'); var h2 = $('pause-reason'); po.insertBefore(b3, h2 ? h2.nextSibling : po.firstChild); banners.push(b3); }
      // 도와주세요: 게임 소개(시작 버튼 아래), 결과(카드 버튼 아래), 일시정지(그만하기 아래)
      if (!HELP_PAGES.play) return;
      var more = $('intro-more');
      if (more) helpBoxes.push(helpBox('intro', more.parentNode, more));
      var rbtn = document.querySelector('#screen-result .card .btn-row');
      if (rbtn) helpBoxes.push(helpBox('result', rbtn.parentNode, rbtn.nextSibling));
      if (po) helpBoxes.push(helpBox('pause', po, null, true));
      return;
    }
    var wrap = document.querySelector('.wrap');
    if (!wrap) return;
    var top = wrap.querySelector(':scope > .topbar');
    var b = banner(page);
    b.classList.add('xn-sticky');
    wrap.insertBefore(b, top ? top.nextSibling : wrap.firstChild);
    banners.push(b);
    if (HELP_PAGES[page]) helpBoxes.push(helpBox(page, wrap, b.nextSibling));
  }

  function curAnn() {
    var a = S.ann;
    if (!a) return null;
    if (a.pinned === false && window.XNotify) return null;   // v4.1.9: 시간이 정해진 공지는 알림 상자(notify.js)로 한 번, 띠는 고정 공지만
    if (String(ls(CLOSED_KEY)) === String(a.id)) return null;
    return a;
  }
  function playing() { return body.classList.contains('in-game') && (!$('pause-overlay') || $('pause-overlay').hidden); }
  function render() {
    var a = curAnn();
    banners.forEach(function (b) {
      b.hidden = !a;
      b.classList.toggle('important', !!(a && a.important));
      b.querySelector('.xn-text').textContent = a ? a.text : '';
      if (a) b.setAttribute('data-id', a.id); else b.removeAttribute('data-id');
    });
    // 중요 공지: 지원하는 휴대폰만 짧게 진동(한 공지에 한 번, 게임 조작 중에는 안 함). 미지원이면 건너뜀.
    if (a && a.important && !playing() && String(ls(VIB_KEY)) !== String(a.id)) {
      ls(VIB_KEY, a.id);
      try { if (navigator.vibrate) navigator.vibrate([180, 90, 180]); } catch (e) { /* 미지원 */ }
      body.setAttribute('data-xn-vibrated', String(a.id));
    }
    helpBoxes.forEach(drawHelp);
  }

  /* ---------- 🙋 선생님 도와주세요 ---------- */
  function helpBox(where, parent, before, dark) {
    var box = XC.el('div', 'xn-help' + (dark ? ' dark' : ''));
    box.setAttribute('data-where', where);
    parent.insertBefore(box, before || null);
    drawHelp(box);
    return box;
  }
  function drawHelp(box) {
    box.textContent = '';
    var h = S.help;
    if (h && (h.status === 'open' || h.status === 'going')) {
      var going = h.status === 'going';
      var st = XC.el('div', 'xn-help-status ' + (going ? 'going' : 'open'));
      st.setAttribute('role', 'status');
      st.appendChild(XC.el('b', 'xn-help-msg', going ? KO.going : '🙋 ' + KO.sent));
      withSub(st, going ? 'going' : 'sent');
      box.appendChild(st);
      if (lang() !== 'ko' && !tr[lang()]) loadTr(render);
      return;
    }
    var b = XC.el('button', 'xn-help-btn');
    b.type = 'button';
    b.appendChild(XC.el('span', 'xn-help-label', '🙋 ' + KO.button));
    withSub(b, 'button');
    b.onclick = function (e) { e.preventDefault(); e.stopPropagation(); openSheet(); };
    box.appendChild(b);
  }

  function screenName() {
    if (!isPlay) return page;
    if ($('pause-overlay') && !$('pause-overlay').hidden) return 'pause';
    if ($('screen-result') && !$('screen-result').hidden) return 'result';
    return 'intro';
  }

  var sheet = null;
  function closeSheet() { if (sheet && sheet.parentNode) sheet.parentNode.removeChild(sheet); sheet = null; }
  function openSheet() {
    closeSheet();
    var back = XC.el('div', 'xn-sheet-back');
    var panel = XC.el('div', 'xn-sheet');
    panel.setAttribute('role', 'dialog'); panel.setAttribute('aria-modal', 'true'); panel.setAttribute('aria-label', KO.button);
    back.appendChild(panel);
    sheet = back;
    function draw() {
      panel.textContent = '';
      var head = XC.el('div', 'xn-sheet-head');
      head.appendChild(XC.el('h2', 'xn-sheet-title', '🙋 ' + KO.title));
      var x = XC.el('button', 'xn-sheet-x', '✕'); x.type = 'button'; x.setAttribute('aria-label', KO.close); x.onclick = closeSheet;
      head.appendChild(x);
      panel.appendChild(head);
      var list = XC.el('div', 'xn-reasons');
      REASONS.forEach(function (r) {
        var b = XC.el('button', 'xn-reason');
        b.type = 'button'; b.setAttribute('data-reason', r[0]);
        b.appendChild(XC.el('span', 'xn-reason-ico', r[1]));
        var t = XC.el('span', 'xn-reason-text');
        t.appendChild(XC.el('b', '', r[2]));
        withSub(t, r[0]);
        b.appendChild(t);
        b.onclick = function () { send(r[0], list); };
        list.appendChild(b);
      });
      panel.appendChild(list);
      var c = XC.el('button', 'btn btn-ghost btn-block xn-sheet-close', KO.close); c.type = 'button'; c.onclick = closeSheet;
      panel.appendChild(c);
    }
    draw();
    back.addEventListener('click', function (e) { if (e.target === back) closeSheet(); });
    document.body.appendChild(back);
    loadTr(function () { if (sheet === back) draw(); });
  }
  function send(reason, list) {
    Array.prototype.forEach.call(list.querySelectorAll('button'), function (b) { b.disabled = true; });
    orig('POST', '/api/help_request', { reason: reason, screen: screenName() }).then(function (d) {
      if (d.help) S.help = d.help;
      if (d.ok || d._status === 409) {
        closeSheet(); render();
        XC.toast(d.ok ? KO.sent : (d.error || KO.sent), 4000);
        return;
      }
      if (d.login_required) { XC.toast(d.error || '로그인이 필요해요.'); closeSheet(); return; }
      XC.toast(d.error || KO.fail, 4000);
      Array.prototype.forEach.call(list.querySelectorAll('button'), function (b) { b.disabled = false; });
    }).catch(function () {
      XC.toast(KO.fail, 4000);
      Array.prototype.forEach.call(list.querySelectorAll('button'), function (b) { b.disabled = false; });
    });
  }

  /* ---------- 교실 대형 화면(/board, /board?mode=awards): 같은 공지를 크게 ---------- */
  /* v4.3.3 공지 표시 위치: 서버가 zone 을 알려 줌 — top(랭킹판 맨 위) / other(현황판의 랭킹 외 영역 = 보드게임 현황 위).
     표시 위치가 꺼진 곳에는 서버가 강제 표시 공지만 보낸다(이 화면은 조건 없이 받은 것만 그린다). */
  var boardBoxes = {};
  function boardBox(zone) {
    zone = zone || 'top';
    if (boardBoxes[zone]) return boardBoxes[zone];
    var b = XC.el('div', 'xn-board' + (isAwards ? ' xn-board-fixed' : '') + (zone === 'other' ? ' xn-board-other' : ''));
    b.id = zone === 'top' ? 'xn-board' : 'xn-board-' + zone;
    b.setAttribute('role', 'status');
    b.setAttribute('data-zone', zone);
    b.hidden = true;
    var wrap = isAwards ? null : document.querySelector('.wrap');
    var bs = document.getElementById('board-stations');
    if (zone === 'other' && bs && bs.parentNode) bs.parentNode.insertBefore(b, bs);
    else if (wrap) wrap.insertBefore(b, wrap.firstChild); else body.appendChild(b);
    boardBoxes[zone] = b;
    return b;
  }
  function renderBoard(list, zone) {
    var box = boardBox(isAwards ? 'top' : zone);
    var sig = JSON.stringify(list || []);
    if (box._sig === sig) return;
    box._sig = sig;
    box.textContent = '';
    (list || []).forEach(function (a) {
      var row = XC.el('div', 'xn-board-item' + (a.important ? ' important' : ''));
      row.setAttribute('data-id', a.id);
      row.appendChild(XC.el('span', 'xn-board-ico', '📢'));
      row.appendChild(XC.el('span', 'xn-board-text', a.text));
      if (a.target !== 'all') row.appendChild(XC.el('span', 'xn-board-target', a.target_name));
      box.appendChild(row);
    });
    box.hidden = !(list && list.length);
  }

  mount();
  render();
  window.XNoticeBar = { state: S, render: render, board: function (list, zone) { if (isBoard) renderBoard(list, zone); } };
})();
