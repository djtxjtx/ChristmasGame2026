/* v4.2.0 마켓 안내(SHOP 태그): 내 코인 + 메뉴 읽기 전용. 주문 버튼 없음(주문은 카운터 키오스크·관리 화면). textContent 만 쓴다. */
(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  var el = XC.el;
  function load() {
    XC.api('GET', '/api/market/info').then(function (d) {
      if (d.login_required) { location.href = '/login?next=/market'; return; }
      if (!d.ok) { XC.toast(d.error || '불러오지 못했어요.'); return; }
      $('mk-title').textContent = d.name;
      $('mk-coins').textContent = '🪙 ' + d.coins;
      $('mk-closed').hidden = !!d.open;
      var box = $('mk-menu'); box.textContent = '';
      var byCat = {};
      (d.items || []).forEach(function (it) { (byCat[it.category_id] = byCat[it.category_id] || []).push(it); });
      (d.categories || []).forEach(function (c) {
        var items = byCat[c.id] || [];
        if (!items.length) return;
        var card = el('div', 'card mk-cat');
        if (c.name) card.appendChild(el('h2', '', c.name));
        items.forEach(function (it) {
          var row = el('div', 'mk-item' + (it.sold_out ? ' soldout' : ''));
          if (it.image) { var img = new Image(); img.src = it.image; img.alt = ''; img.className = 'mk-img'; img.loading = 'lazy'; row.appendChild(img); }
          else row.appendChild(el('span', 'mk-img mk-noimg', '🍪'));
          var info = el('div', 'mk-info');
          info.appendChild(el('b', '', it.name));
          if (it.allergy) info.appendChild(el('small', 'mk-allergy', '⚠️ ' + it.allergy));
          if (it.per_limit) info.appendChild(el('small', 'muted', '1인 ' + it.per_limit + '개까지'));
          row.appendChild(info);
          row.appendChild(el('span', 'mk-price', it.sold_out ? '품절' : '🪙 ' + it.price));
          card.appendChild(row);
        });
        box.appendChild(card);
      });
      $('mk-empty').hidden = !!(d.items || []).length;
    }).catch(function () { XC.toast('서버에 연결할 수 없어요. Wi-Fi를 확인해 주세요.'); });
  }
  load();
  setInterval(function () { if (!document.hidden) load(); }, 15000);
})();
