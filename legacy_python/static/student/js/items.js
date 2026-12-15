/* v4.8.0 협찬 아이템 — 학생 화면 공통 (지도·게임 결과·아이템 가방).
   - 새 아이템 획득 팝업(NEW ITEM!): 협찬사 로고·아이템 그림·등급. 지도에서는 아직 안 본 아이템을, 게임 결과에서는 방금 얻은 아이템을 보여 준다.
   - 아이템 가방(/bag): 가진 아이템 칸 + 아이템 도감 + 자세히 보기·사용하기.
   글자는 모두 textContent 로만 넣는다(관리자 입력 텍스트). */
(function () {
  'use strict';
  var el = function (tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
  var $ = function (id) { return document.getElementById(id); };

  function art(it, big) {
    var box = el('div', 'it-art' + (big ? ' big' : ''));
    if (it.image) {
      var im = new Image(); im.alt = ''; im.src = it.image; im.decoding = 'async';
      im.onerror = function () { im.remove(); box.textContent = it.emoji || '🎁'; };
      box.appendChild(im);
    } else box.textContent = it.emoji || '🎁';
    return box;
  }
  function sponsorTag(sp, cls) {
    var t = el('div', 'it-sponsor' + (cls ? ' ' + cls : ''));
    if (!sp) { t.hidden = true; return t; }
    t.appendChild(el('span', 'it-sp-label', 'presented by'));
    if (sp.logo) {
      var im = new Image(); im.alt = sp.name || ''; im.src = sp.logo; im.className = 'it-sp-logo';
      im.onerror = function () { im.replaceWith(el('b', 'it-sp-name', sp.name || '')); };
      t.appendChild(im);
    } else t.appendChild(el('b', 'it-sp-name', sp.name || ''));
    return t;
  }
  function rarity(it) { return el('span', 'it-rarity r-' + (it.rarity || 'rare'), it.rarity_label || ''); }

  /* ---------- 새 아이템 획득 팝업 ---------- */
  var queue = [], showing = false;
  function showDrop(it, opts) {
    queue.push({ it: it, opts: opts || {} });
    if (!showing) next();
  }
  function next() {
    var q = queue.shift();
    if (!q) { showing = false; return; }
    showing = true;
    var it = q.it;
    var ov = el('div', 'it-drop r-' + (it.rarity || 'rare'));
    ov.setAttribute('role', 'dialog'); ov.setAttribute('aria-modal', 'true'); ov.setAttribute('aria-label', '새 아이템 획득');
    var box = el('div', 'it-drop-box');
    box.appendChild(el('div', 'it-drop-rays'));
    box.appendChild(el('div', 'it-drop-title', 'NEW ITEM!'));
    box.appendChild(el('div', 'it-drop-sub', '아이템을 얻었어요!'));
    var a = art(it, true); box.appendChild(a);
    box.appendChild(rarity(it));
    box.appendChild(el('div', 'it-drop-name', it.name));
    if (it.description) box.appendChild(el('p', 'it-drop-desc', it.description));
    box.appendChild(sponsorTag(it.sponsor, 'big'));
    var row = el('div', 'btn-row');
    var go = el('a', 'btn btn-green', '🎒 가방 보기'); go.href = '/bag';
    var close = el('button', 'btn btn-ghost', '닫기'); close.type = 'button';
    close.onclick = function () { ov.remove(); next(); };
    row.appendChild(go); row.appendChild(close);
    box.appendChild(row);
    ov.appendChild(box);
    document.body.appendChild(ov);
    if (it.owned_id) XC.api('POST', '/api/items/seen', { ids: [it.owned_id] }).catch(function () { });
    try { close.focus(); } catch (e) { /* 무시 */ }
  }

  /* ---------- 지도: 아직 안 본 아이템 팝업 + 가방 버튼 ---------- */
  function initMap() {
    XC.api('GET', '/api/items').then(function (d) {
      if (!d || !d.ok) return;
      var nav = $('nav-bag');
      if (nav) {
        nav.hidden = !d.enabled;
        var have = (d.owned || []).filter(function (x) { return !x.used_at; }).length;
        var b = $('nav-bag-n'); if (b) { b.textContent = have ? String(have) : ''; b.hidden = !have; }
      }
      (d.unseen || []).slice(0, 3).forEach(function (it) { showDrop(it); });
      if ((d.unseen || []).length > 3) XC.api('POST', '/api/items/seen', {}).catch(function () { });
    }).catch(function () { });
  }

  /* ---------- 게임 결과: 방금 얻은 아이템 ---------- */
  document.addEventListener('xmas:result', function (e) {
    var d = e.detail || {};
    var it = d.result && d.result.item;
    if (!it) return;
    var box = $('res-item');
    if (!box) {
      box = el('div', 'notice res-item'); box.id = 'res-item';
      var ref = $('res-next-box'); if (ref && ref.parentNode) ref.parentNode.insertBefore(box, ref);
    }
    box.textContent = '';
    box.appendChild(art(it));
    var t = el('div', 'res-item-t');
    t.appendChild(el('b', null, '🎁 아이템 획득! ' + it.name));
    t.appendChild(sponsorTag(it.sponsor));
    box.appendChild(t);
    box.hidden = false;
    setTimeout(function () { showDrop(it); }, 900);
  });

  /* ---------- 아이템 가방 ---------- */
  function fmtTime(t) { var d = new Date(t * 1000); return d.toLocaleString('ko-KR', { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' }); }

  function sheet(it) {
    var ov = el('div', 'it-sheet-wrap'); ov.setAttribute('role', 'dialog'); ov.setAttribute('aria-modal', 'true');
    var s = el('div', 'it-sheet r-' + (it.rarity || 'rare'));
    var x = el('button', 'it-x', '✕'); x.type = 'button'; x.setAttribute('aria-label', '닫기'); x.onclick = function () { ov.remove(); };
    s.appendChild(x);
    s.appendChild(art(it, true));
    s.appendChild(rarity(it));
    s.appendChild(el('h2', 'it-name', it.name));
    s.appendChild(sponsorTag(it.sponsor, 'big'));
    if (it.sponsor && it.sponsor.text) s.appendChild(el('p', 'it-sp-text', it.sponsor.text));
    if (it.description) s.appendChild(el('p', 'it-desc', it.description));
    if (it.use_text) { var u = el('div', 'notice'); u.textContent = '🎫 사용 방법: ' + it.use_text; s.appendChild(u); }
    var act = el('div', 'it-act');
    s.appendChild(act);
    function usedView(r) {
      act.textContent = '';
      var v = el('div', 'it-used');
      v.appendChild(el('div', 'it-used-t', '✅ 사용 완료'));
      v.appendChild(el('div', 'it-used-lbl', '사용 번호'));
      v.appendChild(el('div', 'it-used-code', r.use_code || '-'));
      v.appendChild(el('div', 'it-used-time', fmtTime(r.used_at)));
      v.appendChild(el('div', 'muted', '이 화면을 선생님·부스 담당자께 보여 주세요'));
      act.appendChild(v);
    }
    if (it.owned_id) {
      if (it.used_at) usedView(it);
      else if (it.usable) {
        var b = el('button', 'btn btn-primary btn-block', '✨ 사용하기'); b.type = 'button';
        b.onclick = function () {
          act.textContent = '';
          act.appendChild(el('p', 'it-confirm', '정말 사용할까요? 한 번 쓰면 다시 쓸 수 없어요. 선생님·부스 앞에서 눌러 주세요.'));
          var row = el('div', 'btn-row');
          var yes = el('button', 'btn btn-primary', '네, 사용할래요'); yes.type = 'button';
          var no = el('button', 'btn btn-ghost', '아니요'); no.type = 'button';
          no.onclick = function () { ov.remove(); sheet(it); };
          yes.onclick = function () {
            yes.disabled = true;
            XC.api('POST', '/api/items/' + it.owned_id + '/use', {}).then(function (r) {
              if (!r.ok) { yes.disabled = false; XC.toast ? XC.toast(r.error || '사용하지 못했어요') : alert(r.error || '사용하지 못했어요'); return; }
              it.used_at = r.used_at; it.use_code = r.use_code; usedView(it); loadBag();
            });
          };
          row.appendChild(yes); row.appendChild(no); act.appendChild(row);
        };
        act.appendChild(b);
      } else act.appendChild(el('p', 'muted', '💎 모으기 아이템이에요. 가방에 간직해요!'));
    } else {
      act.appendChild(el('p', 'it-locked-how', '🔒 아직 얻지 못했어요. ' + (it.how || '')));
    }
    ov.appendChild(s);
    ov.addEventListener('click', function (e) { if (e.target === ov) ov.remove(); });
    document.body.appendChild(ov);
  }

  function slot(it, owned) {
    var c = el('button', 'it-slot r-' + (it.rarity || 'rare') + (owned ? '' : ' locked') + (it.used_at ? ' used' : ''));
    c.type = 'button';
    c.appendChild(art(it));
    c.appendChild(el('span', 'it-slot-name', owned ? it.name : '???'));
    if (it.used_at) c.appendChild(el('span', 'it-slot-used', '사용함'));
    if (it.sponsor && it.sponsor.logo) {
      var lg = new Image(); lg.src = it.sponsor.logo; lg.alt = it.sponsor.name || ''; lg.className = 'it-slot-logo';
      lg.onerror = function () { lg.remove(); };
      c.appendChild(lg);
    }
    c.setAttribute('aria-label', (owned ? it.name : '아직 못 얻은 아이템') + (it.sponsor ? ' · ' + it.sponsor.name : ''));
    c.onclick = function () { sheet(it); };
    return c;
  }

  function loadBag() {
    return XC.api('GET', '/api/items').then(function (d) {
      if (!d || !d.ok) return;
      var inv = $('bag-inv'); inv.textContent = '';
      var owned = d.owned || [];
      owned.forEach(function (it) { inv.appendChild(slot(it, true)); });
      var empty = Math.max(0, (Math.ceil(Math.max(owned.length, 1) / 4) * 4) - owned.length);
      if (owned.length < 8) empty = 8 - owned.length;
      for (var i = 0; i < empty; i++) inv.appendChild(el('div', 'it-slot empty'));
      $('bag-count').textContent = owned.length + '개';
      $('bag-empty').hidden = owned.length > 0;
      var book = $('bag-book'); book.textContent = '';
      var books = d.book || [];
      books.forEach(function (it) { book.appendChild(slot(it, it.owned)); });
      $('book-sec').hidden = !books.length;
      var got = books.filter(function (x) { return x.owned; }).length;
      $('book-count').textContent = got + ' / ' + books.length;
      $('book-bar').style.width = (books.length ? Math.round(got * 100 / books.length) : 0) + '%';
      if ((d.unseen || []).length) XC.api('POST', '/api/items/seen', {}).catch(function () { });
    }).catch(function () { });
  }

  window.XItems = { showDrop: showDrop, initMap: initMap, loadBag: loadBag };
  if (document.body.getAttribute('data-place') === 'map') initMap();
  if (document.body.getAttribute('data-place') === 'bag') { loadBag(); XC.loadPromo(); }
})();
