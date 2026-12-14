/* v4.5.0 🧪 리허설 표시 띠 — 모든 화면(학생·현황판·랭킹·키오스크·산타 마켓·호출판·관리자) 공통.
 * 서버가 <html data-rehearsal="on|off"> 를 붙여 보내고, 켜져 있는 동안 화면 맨 위에 띠를 보인다.
 * 오래 켜 두는 화면(현황판·키오스크)을 위해 20초마다 /api/practice/state 로 다시 확인한다.
 * 문구는 서버 설정(practice_banner)에서 오며 textContent 로만 넣는다. 인쇄할 때는 숨긴다. */
(function () {
  'use strict';
  if (window.XRehearsal) return;
  var root = document.documentElement;
  var S = { on: root.getAttribute('data-rehearsal') === 'on', text: root.getAttribute('data-rehearsal-text') || '', bar: null };
  var st = document.createElement('style');
  st.textContent = '.xr-banner{position:fixed;left:0;right:0;top:0;z-index:4000;box-sizing:border-box;padding:4px 12px;' +
    'background:#5b2a86;color:#fff;font-weight:800;font-size:15px;line-height:20px;text-align:center;pointer-events:none;' +
    'overflow-wrap:anywhere;word-break:keep-all}' +
    'html.xr-on body{padding-top:28px}' +
    'body.easy .xr-banner{font-size:20px;line-height:26px}html.xr-on body.easy{padding-top:34px}' +
    '@media print{.xr-banner{display:none}html.xr-on body{padding-top:0}}';
  document.head.appendChild(st);

  function draw() {
    root.classList.toggle('xr-on', S.on);
    root.setAttribute('data-rehearsal', S.on ? 'on' : 'off');
    if (S.on) {
      if (!S.bar) {
        S.bar = document.createElement('div');
        S.bar.className = 'xr-banner';
        S.bar.id = 'xr-banner';
        S.bar.setAttribute('role', 'status');
        document.body.appendChild(S.bar);
      }
      S.bar.textContent = S.text;
    } else if (S.bar) {
      S.bar.parentNode.removeChild(S.bar);
      S.bar = null;
    }
  }
  function check() {
    if (document.hidden || !window.fetch) return;
    fetch('/api/practice/state', { credentials: 'same-origin', cache: 'no-store' })
      .then(function (r) { return r.json(); })
      .then(function (d) {
        if (!d || !d.ok) return;
        var on = !!d.on;
        if (d.banner) S.text = d.banner;
        if (on !== S.on) { S.on = on; draw(); }
      })
      .catch(function () { /* 네트워크 오류: 다음에 다시 */ });
  }
  function boot() { draw(); setInterval(check, 20000); }
  if (document.body) boot(); else document.addEventListener('DOMContentLoaded', boot);
  window.XRehearsal = { state: S, check: check };
})();
