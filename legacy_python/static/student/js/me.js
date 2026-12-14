/* 내 정보(v3.4): 이름·학년·코인·별 + 도움말 언어 선택 + 로그아웃. */
(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  XC.api('GET', '/api/me/status').then(function (d) {
    if (d.login_required) { location.href = '/login?next=/me'; return; }
    if (!d.ok) return;
    $('me-name').textContent = d.me.name;
    $('me-grade').textContent = d.me.grade || '-';
    $('me-coins').textContent = '🪙 ' + XC.coinText(d.me, true);   // v4.1.10 상점 끔: "🪙 60 코인 · 랭킹에 반영돼요"
    $('me-stars').textContent = '⭐ ' + d.me.stars;
  }).catch(function () { XC.toast('서버에 연결할 수 없어요. Wi-Fi를 확인해 주세요.'); });
  $('me-market-note').hidden = !$('me-market-note').textContent;
  /* v4.2.0~v4.2.2 마켓 주문 내역: 번호 · 품목 · 사용 코인 · 상태(완료/환불). 휴대폰에서는 주문하지 않는다. */
  XC.api('GET', '/api/market/me').then(function (d) {
    if (!d.ok || (!d.enabled && !(d.orders || []).length)) return;
    $('me-market').hidden = false;
    $('me-market-title').textContent = '🧾 ' + d.name + ' 주문 내역';
    var box = $('me-market-list'); box.textContent = '';
    if (!(d.orders || []).length) { box.appendChild(XC.el('p', 'muted', '아직 주문한 적이 없어요. 카운터에서 주문하세요.')); return; }
    d.orders.forEach(function (o) {
      var r = XC.el('div', 'mk-o');
      r.appendChild(XC.el('span', 'no', '#' + o.order_no));
      r.appendChild(XC.el('span', 'it', o.items_text || '-'));
      r.appendChild(XC.el('b', '', '🪙 ' + o.total));
      r.appendChild(XC.el('span', 'st ' + o.status, o.status_label));
      box.appendChild(r);
    });
  }).catch(function () {});
  /* v4.3.1 코인 내역: 최근 50건(관리자 차감·되돌리기 포함), 글자는 textContent 로만 */
  XC.api('GET', '/api/me/ledger').then(function (d) {
    if (!d.ok || !(d.ledger || []).length) return;
    $('me-ledger').hidden = false;
    var box = $('me-ledger-list'); box.textContent = '';
    d.ledger.forEach(function (x) {
      var r = XC.el('div', 'mk-o led-row' + (x.coins < 0 ? ' minus' : ''));
      r.appendChild(XC.el('span', 'it', x.what + (x.cancelled ? ' (되돌림)' : '')));
      r.appendChild(XC.el('b', '', (x.coins > 0 ? '+' : '') + x.coins));
      box.appendChild(r);
    });
  }).catch(function () {});
  $('logout').onclick = function () { if (confirm('로그아웃할까요?')) XC.api('POST', '/api/logout', {}).then(function () { location.href = '/login'; }); };
})();
