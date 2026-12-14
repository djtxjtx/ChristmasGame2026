/* v4.5.0 🎅 산타 출동 — 큰 화면(/board) 표시.
 * - 랭킹 위 얇은 카운트다운 띠 + 현황 자리에 큰 카운트다운과 산타 애니메이션.
 * - 관리자 설정 "산타 출동 표시"(santa_board_show, 기본 켬)가 꺼져 있으면 아무것도 보이지 않는다(v4.3.3 공지 끄기와 별개).
 * - 서버 시각(server_now)과 이 컴퓨터 시각 차이를 맞춰서 센다(v4.1.8 방식). 글은 textContent 로만. */
(function () {
  'use strict';
  var body = document.body;
  if (body.getAttribute('data-board') !== '1' || !window.fetch) return;
  var wrap = document.querySelector('.wrap'), title = document.getElementById('title');
  var S = { run: null, off: 0, show: true, strip: null, big: null };
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = String(text); return e; }
  function mmss(sec) { sec = Math.max(0, Math.ceil(sec)); var m = Math.floor(sec / 60), s = sec % 60; return m + ':' + (s < 10 ? '0' : '') + s; }
  function mount() {
    if (S.strip) return;
    S.strip = el('div', 'sb-strip'); S.strip.id = 'sb-strip'; S.strip.setAttribute('role', 'status');
    S.big = el('div', 'card sb-big'); S.big.id = 'sb-big';
    var ani = el('div', 'sb-ani'); ani.setAttribute('aria-hidden', 'true');
    ani.appendChild(el('span', 'sb-sleigh', '🛷🎅'));
    S.big.appendChild(ani);
    S.big.appendChild(el('div', 'sb-title'));
    S.big.appendChild(el('div', 'sb-count'));
    S.big.appendChild(el('div', 'sb-sub'));
    if (title && title.parentNode) title.parentNode.insertBefore(S.strip, title.nextSibling);
    var bs = document.getElementById('board-stations');
    if (bs && bs.parentNode) bs.parentNode.insertBefore(S.big, bs); else if (wrap) wrap.appendChild(S.big);
  }
  function unmount() {
    [S.strip, S.big].forEach(function (x) { if (x && x.parentNode) x.parentNode.removeChild(x); });
    S.strip = S.big = null;
  }
  function draw() {
    var r = S.run, left = r ? r.end_at - (Date.now() / 1000 + S.off) : 0;
    if (!r || !S.show || left <= 0) { unmount(); return; }
    mount();
    var warn = left <= 60, mt = r.mult_text || r.mult;
    S.strip.classList.toggle('warn', warn); S.big.classList.toggle('warn', warn);
    S.strip.textContent = '🎅 코인 ' + mt + '배 · ' + mmss(left) + ' 남음';
    S.big.children[1].textContent = '🎅 산타 출동! 코인 ' + mt + '배';
    S.big.children[2].textContent = mmss(left);
    S.big.children[3].textContent = warn ? '1분 남았어요!' : '미니게임·현장 게임으로 코인을 모아요';
  }
  function load() {
    if (document.hidden) return;
    fetch('/api/santa/state', { cache: 'no-store', credentials: 'same-origin' }).then(function (r) { return r.json(); }).then(function (d) {
      if (!d || !d.ok) return;
      S.off = (+d.server_now || Date.now() / 1000) - Date.now() / 1000;
      S.show = d.board_show !== false;
      S.run = d.active && d.run ? d.run : null;
      draw();
    }).catch(function () { /* 다음에 다시 */ });
  }
  var st = el('style');
  st.textContent = '.sb-strip{margin:0 auto 8px;max-width:100%;box-sizing:border-box;padding:6px 14px;border-radius:999px;background:#1d6b3a;color:#fff;' +
    'font-weight:800;text-align:center;overflow-wrap:anywhere}.sb-strip.warn,.sb-big.warn{background:#c0392b;color:#fff}' +
    '.sb-big{background:#8b1020;color:#fff;text-align:center;overflow:hidden;position:relative}' +
    '.sb-title{font-size:clamp(1.4rem,3vw,3rem);font-weight:900;overflow-wrap:anywhere}' +
    '.sb-count{font-size:clamp(3rem,9vw,8rem);font-weight:900;line-height:1.05;font-variant-numeric:tabular-nums}' +
    '.sb-sub{font-size:clamp(1rem,2vw,2rem);font-weight:700}' +
    '.sb-ani{height:clamp(48px,7vw,110px);position:relative;overflow:hidden}' +
    '.sb-sleigh{position:absolute;top:0;left:0;font-size:clamp(2.4rem,6vw,6rem);white-space:nowrap;animation:sb-fly 8s linear infinite}' +
    '@keyframes sb-fly{0%{transform:translateX(-30%)}100%{transform:translateX(110vw)}}' +
    '@media (prefers-reduced-motion:reduce){.sb-sleigh{animation:none;left:50%;transform:translateX(-50%)}}';
  document.head.appendChild(st);
  load();
  setInterval(load, 5000);
  setInterval(draw, 1000);
  window.XSantaBoard = { state: S, load: load };
})();
