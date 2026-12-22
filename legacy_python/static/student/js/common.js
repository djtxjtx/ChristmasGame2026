/* 학생용 공통 스크립트: API 호출, 홍보 슬롯 렌더링, 미전송 결과 재전송, 화면 높이 보정.
 * 이 파일에는 특정 게임·협찬사 정보가 들어가지 않는다. 모든 내용은 서버 데이터에서 온다. */
(function () {
  'use strict';
  var XC = window.XC = {};
  XC.cloud = document.documentElement.getAttribute('data-cloud') === 'on';   /* v4.8.3 인터넷 사이트 방식: 아무 Wi-Fi·모바일 데이터로 됨 */

  /* 모바일 주소창 높이 변화 대응: 실제 보이는 높이를 --vh 로 제공 */
  function setVh() {
    var h = (window.visualViewport && window.visualViewport.height) || window.innerHeight;
    document.documentElement.style.setProperty('--app-h', h + 'px');
  }
  setVh();
  /* v4.8.0 픽셀 테마: 저사양 모드면 눈 내리기·캐릭터 움직임을 멈춘다(pixel.css 의 html.px-lowfx) */
  try { if (localStorage.getItem('xmas_lowfx') === '1') document.documentElement.classList.add('px-lowfx'); } catch (e) { /* 저장 불가 환경 */ }
  window.addEventListener('resize', setVh);
  if (window.visualViewport) window.visualViewport.addEventListener('resize', setVh);

  XC.api = function (method, url, body, opts) {
    opts = opts || {};
    var init = { method: method, credentials: 'same-origin', headers: {} };
    if (body !== undefined) {
      init.headers['Content-Type'] = 'application/json';
      init.body = JSON.stringify(body);
    }
    if (opts.keepalive) init.keepalive = true;
    return fetch(url, init).then(function (r) {
      return r.json().catch(function () { return {}; }).then(function (data) {
        data._status = r.status;
        if (!r.ok && data.ok === undefined) data.ok = false;
        return data;
      });
    });
  };

  /* v4.1.10 선물 상점 켬/끔: 서버가 모든 화면에 붙이는 플래그 하나(<html data-shop>)만 본다. */
  XC.shopOn = document.documentElement.getAttribute('data-shop') !== 'off';
  /* 화면에 보일 코인: 상점 켬 = 사용 가능 코인, 끔 = 누적 코인(랭킹 점수). long=true 면 "60 코인 · 랭킹에 반영돼요" (문구는 서버 데이터) */
  XC.coinText = function (me, long) {
    if (!me) return '-';
    var v = me.coins_shown !== undefined ? me.coins_shown : me.coins_available;
    return String(v) + (long && me.coin_suffix ? me.coin_suffix : '');
  };

  /* 안내 화면(message.html): data-auto-go 초 뒤 버튼 주소로 자동 이동(v4.1.10 상점 끔 안내 → 미션 지도) */
  (function () {
    var sec = +(document.body && document.body.getAttribute('data-auto-go')) || 0, a = document.getElementById('msg-link');
    if (sec > 0 && a) setTimeout(function () { location.href = a.getAttribute('href'); }, sec * 1000);
  })();

  XC.qs = function (name) {
    var m = new RegExp('[?&]' + name + '=([^&]*)').exec(location.search);
    return m ? decodeURIComponent(m[1].replace(/\+/g, ' ')) : null;
  };

  XC.el = function (tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined && text !== null) e.textContent = String(text);
    return e;
  };

  XC.toast = function (msg, ms) {
    var t = document.getElementById('xc-toast');
    if (!t) { t = XC.el('div', 'toast'); t.id = 'xc-toast'; t.setAttribute('role', 'status'); document.body.appendChild(t); }
    t.textContent = msg;
    t.classList.add('show');
    clearTimeout(t._h);
    t._h = setTimeout(function () { t.classList.remove('show'); }, ms || 2600);
  };

  /* ---------- 미전송 게임 결과 재전송 (네트워크 끊김 대비) ---------- */
  var QKEY = 'xmas_pending_results';
  function loadQ() { try { return JSON.parse(localStorage.getItem(QKEY) || '[]'); } catch (e) { return []; } }
  function saveQ(q) { try { localStorage.setItem(QKEY, JSON.stringify(q)); } catch (e) { /* 저장 불가 환경 */ } }
  XC.queueResult = function (item) { var q = loadQ().filter(function (x) { return x.session_id !== item.session_id; }); q.push(item); saveQ(q); };
  XC.dequeueResult = function (sid) { saveQ(loadQ().filter(function (x) { return x.session_id !== sid; })); };
  XC.flushResults = function () {
    var q = loadQ();
    if (!q.length) return Promise.resolve([]);
    return Promise.all(q.map(function (item) {
      return XC.api('POST', '/api/session/submit', item).then(function (res) {
        // 서버가 응답했다면(성공/이미 처리/거부) 큐에서 제거. 중복 지급은 서버가 submit_key 로 막는다.
        if (res._status && res._status < 500) XC.dequeueResult(item.session_id);
        return res;
      }).catch(function () { return null; });
    }));
  };
  window.addEventListener('online', function () { XC.flushResults(); });

  /* ---------- 홍보 슬롯 ----------
   * <div class="promo-slot" data-slot="map_banner"></div> 처럼 고정 크기 상자를 두면
   * 서버 설정(/api/promo)에 따라 채우거나 숨긴다. 텍스트는 textContent 로만 넣는다(HTML 해석 안 함). */
  var rotators = [];
  XC.loadPromo = function (root) {
    root = root || document;
    var nodes = Array.prototype.slice.call(root.querySelectorAll('.promo-slot[data-slot]'));
    if (!nodes.length) return Promise.resolve();
    var keys = nodes.map(function (n) { return n.getAttribute('data-slot'); });
    return XC.api('GET', '/api/promo?slots=' + encodeURIComponent(keys.join(',')) + (window.XC_PROMO_NOCOUNT ? '&nocount=1' : '')).then(function (data) {
      rotators.forEach(clearInterval); rotators = [];
      nodes.forEach(function (n) { renderSlot(n, (data.slots || {})[n.getAttribute('data-slot')]); });
    }).catch(function () { nodes.forEach(function (n) { n.hidden = true; }); });
  };

  function renderSlot(node, slot) {
    node.textContent = '';
    if (!slot || slot.mode === 'hidden' || !slot.items || !slot.items.length) { node.hidden = true; return; }
    node.hidden = false;
    node.setAttribute('data-mode', slot.mode);
    var label = XC.el('span', 'promo-label', slot.label || '');
    if (slot.label) node.appendChild(label);
    var track = XC.el('div', 'promo-track');
    node.appendChild(track);
    var pages = [];
    var per = Math.max(1, slot.per_page || 1);
    for (var i = 0; i < slot.items.length; i += per) pages.push(slot.items.slice(i, i + per));
    pages.forEach(function (page, idx) {
      var p = XC.el('div', 'promo-page' + (idx === 0 ? ' on' : '') + (page.length > 1 ? ' multi' : ''));
      page.forEach(function (it) { p.appendChild(promoItem(it)); });
      track.appendChild(p);
    });
    if (pages.length > 1 && slot.rotate_sec > 0) {
      var cur = 0;
      rotators.push(setInterval(function () {
        if (document.hidden) return;
        var ps = track.children; ps[cur].classList.remove('on'); cur = (cur + 1) % ps.length; ps[cur].classList.add('on');
      }, slot.rotate_sec * 1000));
    }
    // 홍보 영역을 눌러도 페이지 이동/게임 중단이 일어나지 않도록 한다.
    node.addEventListener('click', function (e) { e.preventDefault(); e.stopPropagation(); }, true);
  }

  function promoItem(it) {
    var box = XC.el('div', 'promo-item');
    if (it.logo) {
      var img = new Image();
      img.alt = it.alt || it.name || '';
      img.decoding = 'async';
      img.loading = 'lazy';
      img.className = 'promo-logo';
      img.onerror = function () { // 깨진 이미지 아이콘 대신 대체 텍스트를 글자로 표시
        var t = XC.el('span', 'promo-alt', it.alt || it.name || '');
        if (img.parentNode) img.parentNode.replaceChild(t, img);
        if (!t.textContent) t.hidden = true;
      };
      img.src = it.logo;
      box.appendChild(img);
    }
    var txt = it.text || '';
    var name = it.show_name ? (it.name || '') : '';
    if (name) box.appendChild(XC.el('span', 'promo-name', name));
    if (txt) box.appendChild(XC.el('span', 'promo-text', txt));
    if (!box.childNodes.length) box.hidden = true;
    return box;
  }

  /* 학생 상태(코인·승인 알림) 주기적 확인. 페이지가 보일 때만 요청하여 배터리·트래픽 절약 */
  XC.pollStatus = function (cb, sec) {
    var timer = null;
    function tick() {
      if (document.hidden) return;
      XC.api('GET', '/api/me/status').then(cb).catch(function () {});
    }
    tick();
    timer = setInterval(tick, (sec || 10) * 1000);
    document.addEventListener('visibilitychange', function () { if (!document.hidden) tick(); });
    return function () { clearInterval(timer); };
  };


  /* 알림(교환 승인·거절, 선생님 코인·별 지급) 표시 후 확인 처리 */
  var noticeShown = {};
  XC.showNotices = function (box, list) {
    var ids = [], aids = [];
    (list || []).forEach(function (n) {
      var key = (n.type || 'order') + n.id;
      if (noticeShown[key]) return; noticeShown[key] = 1;
      var cls = 'ok', text;
      if (n.type === 'award') {
        var parts = [];
        if (n.coins) parts.push('코인 ' + (n.coins > 0 ? '+' : '') + n.coins);
        if (n.stars) parts.push('별 ' + (n.stars > 0 ? '+' : '') + n.stars);
        var give = (n.coins || 0) >= 0 && (n.stars || 0) >= 0;
        if (n.kind === 'duel') {
          text = n.coins > 0 ? '⚔️ 코인 대결 승리! 코인 +' + n.coins + (n.memo ? ' (' + n.memo + ')' : '')
                             : '코인 대결에서 졌어요. 코인 ' + n.coins + (n.memo ? ' (' + n.memo + ')' : '') + ' 다음엔 이길 수 있어요!';
          give = n.coins > 0;
        } else
        text = (give ? '🎅 선생님 선물! \'' + n.activity + '\' 활동 보상 ' : '선생님이 \'' + n.activity + '\' 활동 기록을 조정했어요: ') + parts.join(' · ') + (n.memo ? ' (' + n.memo + ')' : '');
        if (!give) cls = '';
        aids.push(n.id);
      } else {
        cls = n.status === 'approved' ? 'ok' : 'no';
        text = n.status === 'approved' ? '🎁 \'' + n.product + '\' 교환이 승인됐어요! 선생님께 선물을 받으세요.' : '\'' + n.product + '\' 교환이 거절됐어요. 코인은 차감되지 않았어요.' + (n.reason ? ' (' + n.reason + ')' : '');
        ids.push(n.id);
      }
      box.appendChild(XC.el('div', 'notice ' + cls, text));
      if (n.type === 'award') XC.toast(text, 4000);
    });
    if (ids.length || aids.length) XC.api('POST', '/api/notifications/seen', { ids: ids, award_ids: aids });
  };

  /* ---------- NFC 켜는 법 안내 ----------
   * 웹페이지는 휴대폰 NFC 를 직접 켤 수 없다(삼성·아이폰 모두 보안상 불가). 기종을 알아내 맞춤 안내를 보여 준다. */
  XC.device = function () {
    var ua = navigator.userAgent || '';
    if (/iPhone|iPod/.test(ua)) return 'iphone';
    if (/iPad/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1)) return 'ipad';
    if (/SamsungBrowser|SM-[A-Z0-9]|Samsung/i.test(ua)) return 'samsung';
    if (/Android/i.test(ua)) return 'android';
    return 'other';
  };
  XC.nfcGuideCard = function (opts) {
    opts = opts || {};
    var dev = XC.device();
    var card = XC.el('div', 'card nfc-guide');
    card.appendChild(XC.el('h2', '', '📱 NFC 를 켜 주세요'));
    card.appendChild(XC.el('p', 'muted', '학원 곳곳의 미션 카드에 휴대폰을 대려면 NFC 가 켜져 있어야 해요. 휴대폰 보안 때문에 이 화면이 대신 켜 줄 수는 없어요. 아래 순서대로 직접 켜 주세요!'));
    var tabs = XC.el('div', 'nfc-tabs');
    var body = XC.el('div', 'nfc-body');
    var kinds = [['samsung', '삼성 갤럭시'], ['android', '다른 안드로이드'], ['iphone', '아이폰']];
    var cur = dev === 'samsung' || dev === 'android' || dev === 'iphone' ? dev : (dev === 'ipad' ? 'iphone' : 'samsung');
    function steps(list) { var ol = XC.el('ol', 'nfc-steps'); list.forEach(function (t) { ol.appendChild(XC.el('li', '', t)); }); return ol; }
    function draw() {
      Array.prototype.forEach.call(tabs.children, function (b) { b.classList.toggle('on', b.getAttribute('data-k') === cur); });
      body.textContent = '';
      if (cur === 'samsung') {
        body.appendChild(XC.el('div', 'nfc-pic', '⬇️ 화면 맨 위를 아래로 두 번 쓸어내려요 → [ N  NFC ] 아이콘이 파랗게!'));
        body.appendChild(steps(['화면 맨 위에서 손가락으로 아래로 두 번 쓸어내려요(빠른 설정판).',
          '"NFC" 아이콘을 찾아 눌러서 파란색(켜짐)으로 만들어요. 안 보이면 옆으로 넘겨 보세요.',
          '아이콘이 없으면: 설정 → 연결 → "NFC 및 비접촉 결제" → 켜기.',
          '카드는 휴대폰 뒷면 가운데(카메라 아래쪽)에 대요. 화면이 켜져 있고 잠금이 풀려 있어야 해요.']));
      } else if (cur === 'android') {
        body.appendChild(steps(['화면 맨 위를 아래로 쓸어내려 빠른 설정에서 "NFC" 를 켜요.',
          '없으면: 설정 → "연결된 기기" 또는 "연결" → 연결 환경설정 → NFC → 켜기.',
          '카드는 휴대폰 뒷면에 대요. 화면이 켜져 있고 잠금이 풀려 있어야 해요.']));
      } else {
        body.appendChild(XC.el('div', 'nfc-pic', '🍎 아이폰 XS 이후는 NFC 가 항상 켜져 있어요!'));
        body.appendChild(steps(['화면을 켜고 잠금을 풀어요.',
          '휴대폰 윗부분(카메라 쪽 위 가장자리)을 카드에 가까이 대요.',
          '화면 위에 알림이 뜨면 그 알림을 꼭 눌러야 미션이 열려요!',
          '아이폰 7·8·X: 제어 센터에 "NFC 태그 리더"를 추가해서 켠 다음 카드에 대요(설정 → 제어 센터).',
          '그래도 안 되면 카드 옆 QR코드를 카메라로 찍어도 돼요.']));
      }
      if ((cur === 'samsung' || cur === 'android') && (dev === 'samsung' || dev === 'android')) {
        var a = XC.el('a', 'btn btn-green btn-block', '⚙️ NFC 설정 바로 열기');
        a.href = 'intent:#Intent;action=android.settings.NFC_SETTINGS;end';
        a.addEventListener('click', function () { setTimeout(function () { if (!document.hidden) XC.toast('설정 화면이 열리지 않으면 위 순서대로 직접 켜 주세요.', 3500); }, 1200); });
        body.appendChild(a);
        body.appendChild(XC.el('p', 'muted small-note', '휴대폰·브라우저에 따라 버튼이 동작하지 않을 수 있어요. 그럴 땐 위 순서대로 켜 주세요.'));
      }
    }
    kinds.forEach(function (k) {
      var b = XC.el('button', '', k[1]); b.type = 'button'; b.setAttribute('data-k', k[0]);
      b.onclick = function () { cur = k[0]; draw(); };
      tabs.appendChild(b);
    });
    card.appendChild(tabs); card.appendChild(body); draw();
    var wifi = XC.el('details', 'nfc-wifi');
    wifi.appendChild(XC.el('summary', '', XC.cloud ? '📶 미션이 안 열리면?' : '📶 미션이 안 열리면? (모바일 데이터 쓰는 친구)'));
    (XC.cloud ? [['아무 Wi-Fi나 모바일 데이터(LTE·5G)로 다 돼요. 다른 사이트가 열리는지 먼저 확인해요.'],
     ['그래도 안 열리면 카드 옆 QR코드를 카메라로 찍거나 선생님께 말씀해 주세요.']] :
    [['모바일 데이터(LTE·5G)로는 미션이 열리지 않아요. 꼭 학원 Wi-Fi 에 연결해요. 입구의 Wi-Fi QR을 카메라로 찍으면 바로 연결돼요.'],
     ['"인터넷에 연결되어 있지 않음" 알림이 뜨면 "연결 유지"를 눌러요.'],
     ['삼성: 설정 → 연결 → Wi-Fi → ⋮ → 인텔리전트 Wi-Fi(고급) → "모바일 데이터로 전환" 끄기. 또는 행사 동안 모바일 데이터 끄기.'],
     ['아이폰: 설정 → 셀룰러 → 맨 아래 "Wi-Fi 지원" 끄기. 또는 행사 동안 셀룰러 데이터 끄기.']]).forEach(function (t) { wifi.appendChild(XC.el('p', 'muted', t[0])); });
    card.appendChild(wifi);
    if (opts.onDone) {
      var done = XC.el('button', 'btn btn-primary btn-block', '✅ NFC 켰어요');
      done.type = 'button'; done.style.marginTop = '10px'; done.onclick = opts.onDone;
      card.appendChild(done);
    }
    return card;
  };
  XC.showNfcGuide = function () {
    var ov = XC.el('div', 'nfc-overlay');
    var inner = XC.el('div', 'wrap');
    inner.appendChild(XC.nfcGuideCard({ onDone: function () { ov.remove(); try { localStorage.setItem('xmas_nfc_ok', '1'); } catch (e) { } } }));
    ov.appendChild(inner);
    ov.addEventListener('click', function (e) { if (e.target === ov) ov.remove(); });
    document.body.appendChild(ov);
  };

  XC.flushResults();
})();
