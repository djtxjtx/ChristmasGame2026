/* 선물 상점: 신청 시 예약만, 교사 승인 시 실제 차감. 승인 결과는 주기적으로 확인해 표시. */
(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  var statusText = { pending: '승인 대기(코인 예약됨)', approved: '승인됨 - 선물을 받으세요', delivered: '수령 완료', rejected: '거절됨(차감 없음)', cancelled: '취소함' };
  function render(d) {
    $('coins').textContent = '🪙 ' + d.me.coins_available;
    $('avail').textContent = d.me.coins_available;
    $('reserved').textContent = d.me.coins_reserved;
    var box = $('products'); box.textContent = '';
    if (!d.products.length) box.appendChild(XC.el('div', 'card muted', '아직 준비된 선물이 없어요.'));
    d.products.forEach(function (p) {
      var c = XC.el('div', 'product');
      var img = XC.el('div', 'img');
      if (p.image) { var im = new Image(); im.alt = p.name; im.loading = 'lazy'; im.src = p.image; im.onerror = function () { im.remove(); img.textContent = '🎁'; }; img.appendChild(im); } else img.textContent = '🎁';
      c.appendChild(img);
      var b = XC.el('div', 'body');
      b.appendChild(XC.el('div', 'nm', p.name));
      if (p.badge) b.appendChild(XC.el('span', 'sponsor-badge', p.badge));
      if (p.description) b.appendChild(XC.el('div', 'muted', p.description));
      b.appendChild(XC.el('div', 'price', '🪙 ' + p.price));
      b.appendChild(XC.el('div', 'muted', '남은 수량 ' + p.available + (p.limit ? ' · 1인 ' + p.limit + '개' : '')));
      var btn = XC.el('button', 'btn btn-primary', '교환 신청'); btn.type = 'button';
      var limitHit = p.limit > 0 && p.mine >= p.limit;
      btn.disabled = p.available <= 0 || d.me.coins_available < p.price || limitHit || d.shop_open === false;
      if (d.shop_open === false) btn.textContent = '신청 마감';   // v3.6 [교환 신청 마감]
      else if (p.available <= 0) btn.textContent = '품절';
      else if (limitHit) btn.textContent = '교환 한도 도달';
      else if (d.me.coins_available < p.price) btn.textContent = '코인 부족';
      btn.onclick = function () {
        if (!confirm('\'' + p.name + '\'을(를) ' + p.price + '코인으로 교환 신청할까요?\n선생님이 승인하면 코인이 차감돼요.')) return;
        btn.disabled = true;
        XC.api('POST', '/api/shop/order', { product_id: p.id, qty: 1 }).then(function (r) { XC.toast(r.ok ? r.message : r.error); load(); });
      };
      b.appendChild(btn);
      c.appendChild(b);
      box.appendChild(c);
    });
    var ol = $('orders'); ol.textContent = '';
    if (!d.orders.length) ol.appendChild(XC.el('li', 'muted', '아직 신청한 선물이 없어요.'));
    d.orders.forEach(function (o) {
      var li = XC.el('li');
      li.appendChild(XC.el('b', '', o.name));
      li.appendChild(XC.el('span', '', '🪙' + (o.qty * o.price_each)));
      li.appendChild(XC.el('span', 'st-' + o.status, statusText[o.status] || o.status));
      if (o.status === 'pending') {
        var cb = XC.el('button', 'btn btn-ghost', '신청 취소'); cb.type = 'button'; cb.style.minHeight = '44px';
        cb.onclick = function () { XC.api('POST', '/api/shop/cancel', { order_id: o.id }).then(function () { load(); }); };
        li.appendChild(cb);
      }
      ol.appendChild(li);
    });
    XC.showNotices($('notices'), d.notifications);
  }
  function load() {
    return XC.api('GET', '/api/shop').then(function (d) {
      if (d.login_required) { location.href = '/login?next=/shop'; return; }
      if (d.ok) render(d);
    }).catch(function () { XC.toast('서버에 연결할 수 없어요.'); });
  }
  load(); XC.loadPromo();
  setInterval(function () { if (!document.hidden) load(); }, 10000);
  document.addEventListener('visibilitychange', function () { if (!document.hidden) load(); });
})();
