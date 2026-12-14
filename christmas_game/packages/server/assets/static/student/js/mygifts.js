/* v3.6 선물 상점 [내 선물]: 승인된 선물은 큰 카드(사진·이름·5자리 수령 번호·QR·"선생님께 이 화면을 보여주세요").
   선생님이 수령 처리하면 다음 새로 고침(10초마다)에 "받았어요 ✅" 로 바뀐다. 교환 신청 마감 안내도 여기서 표시.
   출력은 textContent 만 사용. */
(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  var el = XC.el;
  var lastSig = '';

  function photo(g) {
    var box = el('div', 'mg-img');
    if (g.image) {
      var im = new Image(); im.alt = g.name; im.src = g.image;
      im.onerror = function () { im.remove(); box.textContent = '🎁'; };
      box.appendChild(im);
    } else box.textContent = '🎁';
    return box;
  }
  function card(g) {
    var c = el('div', 'mg-card mg-' + g.status);
    c.setAttribute('data-order', String(g.id));
    var top = el('div', 'mg-top');
    top.appendChild(photo(g));
    var nm = el('div', 'mg-name', g.name + (g.qty > 1 ? ' × ' + g.qty : ''));
    top.appendChild(nm);
    c.appendChild(top);
    if (g.status === 'approved') {
      c.appendChild(el('div', 'mg-label', '수령 번호'));
      var code = el('div', 'mg-code', g.code || '-'); code.setAttribute('aria-label', '수령 번호 ' + (g.code || ''));
      c.appendChild(code);
      var qr = new Image(); qr.className = 'mg-qr'; qr.alt = '수령 번호 QR'; qr.width = 200; qr.height = 200;
      qr.src = '/api/shop/pickup_qr/' + g.id + '.png?c=' + encodeURIComponent(g.code || '');
      c.appendChild(qr);
      c.appendChild(el('div', 'mg-show', '선생님께 이 화면을 보여주세요'));
    } else if (g.status === 'delivered') {
      c.appendChild(el('div', 'mg-done', '받았어요 ✅'));
      if (g.delivered_hhmm) c.appendChild(el('div', 'muted', g.delivered_hhmm + '에 받았어요'));
    } else if (g.status === 'pending') {
      c.appendChild(el('div', 'mg-wait', '선생님 승인을 기다리고 있어요 (코인 예약됨)'));
    } else if (g.status === 'rejected') {
      c.appendChild(el('div', 'mg-no', '교환이 거절됐어요. 코인은 차감되지 않았어요.'));
      if (g.reason) c.appendChild(el('div', 'mg-reason', '사유: ' + g.reason));
    }
    return c;
  }
  function render(d) {
    var closed = $('shop-closed');
    closed.hidden = d.shop_open !== false;
    closed.textContent = d.shop_open === false ? '🔒 ' + (d.shop_closed_msg || '교환 신청이 마감되었어요') + ' (이미 승인된 선물은 받을 수 있어요)' : '';
    var sig = JSON.stringify(d.gifts);
    if (sig === lastSig) return;        // 바뀐 것이 없으면 다시 그리지 않음(QR 깜빡임 방지)
    lastSig = sig;
    var box = $('mygifts-list'); box.textContent = '';
    $('mygifts').hidden = !d.gifts.length;
    d.gifts.forEach(function (g) { box.appendChild(card(g)); });
  }
  function load() {
    return XC.api('GET', '/api/shop/mygifts').then(function (d) { if (d && d.ok) render(d); }).catch(function () { });
  }
  load();
  setInterval(function () { if (!document.hidden) load(); }, 10000);
  document.addEventListener('visibilitychange', function () { if (!document.hidden) load(); });
  window.XMyGifts = { reload: load };
})();
