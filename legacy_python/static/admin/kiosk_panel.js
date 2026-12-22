/* v4.9.0 관리자로 들어온 이 기기(아이패드)를 키오스크로 열기 — 쉬운 모드·전문가 모드 공용.
 * XKioskPanel.build({api(method,url,body)→Promise, ask(문구, 확인 글자, 할 일), fail(응답)}) → 붙일 요소.
 * 학생용은 여는 순간 이 기기의 관리자 로그인이 끝난다(서버가 처리). 출력은 textContent 만. */
(function () {
  'use strict';
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text) e.textContent = text; return e; }
  function build(o) {
    var box = el('div', 'panel kp'); box.id = 'kiosk-panel';
    box.appendChild(el('h3', '', '📱 이 기기를 키오스크로 쓰기'));
    box.appendChild(el('p', 'kp-note', '아이패드에서 관리자로 들어온 뒤 아래 버튼을 누르면 바로 키오스크가 열려요.'));
    var cards = el('div', 'kp-cards');
    function open(screen) {
      Array.prototype.forEach.call(cards.children, function (b) { b.disabled = true; });
      function back() { Array.prototype.forEach.call(cards.children, function (b) { b.disabled = false; }); }
      o.api('POST', '/api/admin/market/open_here', { screen: screen }).then(function (d) {
        if (d && d.ok) { location.href = d.url; return; }
        back(); o.fail(d || {});
      }).catch(function () { back(); o.fail({}); });
    }
    function card(id, img, name, text, fn) {
      var b = el('button', 'kp-card'); b.type = 'button'; b.id = id;
      var i = el('img'); i.src = '/static/common/pixel/img/' + img; i.alt = '';
      b.appendChild(i); b.appendChild(el('b', '', name)); b.appendChild(el('span', '', text));
      b.addEventListener('click', fn);
      cards.appendChild(b);
    }
    card('open-kiosk', 'booth.png', '학생용 키오스크', '학생이 아이디와 비밀번호를 넣고 직접 사요.', function () {
      o.ask('이 기기를 학생용 키오스크로 바꿀까요? 학생이 관리자 화면에 들어가지 못하게 이 기기에서는 관리자 로그인이 끝나요. 다시 관리자로 쓰려면 /admin 에서 로그인하세요.',
        '네, 학생용으로 열기', function () { open('kiosk'); });
    });
    card('open-staff', 'char_santa.png', '선생님용 키오스크', '선생님이 학생 아이디를 찾아 코인을 빼요.', function () { open('staff'); });
    box.appendChild(cards);
    return box;
  }
  window.XKioskPanel = { build: build };
})();
