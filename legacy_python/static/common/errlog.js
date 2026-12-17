/* v4.8.1 화면 오류 처리 — 모든 화면에 서버가 붙인다(app/server.py page()).
 * 학생·선생님에게는 쉬운 말 띠만 보인다: "잠시 문제가 생겼어요. 다시 해 주세요 [다시 하기]" (영어 오류·코드는 보이지 않음)
 * 실제 오류 내용(화면 주소·메시지·위치)은 서버로 보내 관리자 [오류 기록]과 서버 로그에 남긴다. 기기·브라우저는 서버가 판단한다.
 * 개인정보: 주소의 ?뒤·#뒤는 보내지 않는다. 글자는 textContent 로만 넣는다. */
(function () {
  'use strict';
  if (window.__cgErrlog) return;
  window.__cgErrlog = true;
  var sent = {}, count = 0, MAX = 5;
  // 사용자가 거절하거나 브라우저가 막은 것(소리 자동 재생·화면 켜짐 유지 등)은 오류가 아니다
  var BENIGN = /ResizeObserver loop|NotAllowedError|AbortError|play\(\) request was interrupted|The play\(\) request|Script error\.?$/i;

  var NETWORK = /Failed to fetch|Load failed|NetworkError|network error/i;   // 연결 끊김: 서버로 보낼 수 없으니 띠만 보인다
  function report(message, detail) {
    message = String(message || '').slice(0, 300);
    if (!message || BENIGN.test(message)) return false;
    if (NETWORK.test(message)) return true;
    if (sent[message] || count >= MAX) return true;
    sent[message] = 1; count++;
    try {
      var body = JSON.stringify({ page: location.pathname, message: message, detail: String(detail || '').slice(0, 1500) });
      fetch('/api/client-error', { method: 'POST', credentials: 'same-origin', keepalive: true,
        headers: { 'Content-Type': 'application/json', 'X-CG': '1' }, body: body }).catch(function () {});
    } catch (e) { /* 보고 실패는 무시 */ }
    return true;
  }

  var bar = null;
  function showBar() {
    if (bar || !document.body) return;
    bar = document.createElement('div');
    bar.id = 'cg-err-bar';
    bar.setAttribute('role', 'alert');
    bar.style.cssText = 'position:fixed;left:8px;right:8px;bottom:calc(8px + env(safe-area-inset-bottom,0px));z-index:2147483000;' +
      'display:flex;flex-wrap:wrap;align-items:center;gap:10px;padding:12px 14px;border-radius:14px;background:#2b2140;color:#fff;' +
      'font:700 18px/1.4 system-ui,"Apple SD Gothic Neo","Malgun Gothic",sans-serif;box-shadow:0 6px 20px rgba(0,0,0,.35);box-sizing:border-box;max-width:calc(100% - 16px)';
    var t = document.createElement('span');
    t.style.cssText = 'flex:1 1 180px;min-width:0;word-break:keep-all;overflow-wrap:anywhere';
    t.textContent = '잠시 문제가 생겼어요. 다시 해 주세요';
    var again = document.createElement('button');
    again.type = 'button'; again.id = 'cg-err-again';
    again.textContent = '다시 하기';
    again.style.cssText = 'flex:0 0 auto;min-height:72px;min-width:120px;padding:0 18px;border:0;border-radius:12px;background:#2fb36a;color:#fff;font:800 20px system-ui,sans-serif';
    again.onclick = function () { location.reload(); };
    var close = document.createElement('button');
    close.type = 'button'; close.id = 'cg-err-close';
    close.setAttribute('aria-label', '닫기');
    close.textContent = '✕';
    close.style.cssText = 'flex:0 0 auto;min-height:72px;min-width:72px;border:2px solid rgba(255,255,255,.5);border-radius:12px;background:transparent;color:#fff;font:800 22px system-ui,sans-serif';
    close.onclick = function () { if (bar && bar.parentNode) bar.parentNode.removeChild(bar); };
    bar.appendChild(t); bar.appendChild(again); bar.appendChild(close);
    document.body.appendChild(bar);
  }

  window.addEventListener('error', function (e) {
    if (!e || e.target && e.target !== window && e.target.tagName) return;   // 이미지·스크립트 파일 못 읽음은 각 화면이 대신 처리
    var src = e.filename || '';
    if (src && src.indexOf(location.origin) !== 0) return;   // 다른 곳(브라우저 확장 등)에서 난 오류
    var where = src ? src.replace(location.origin, '') + ':' + (e.lineno || 0) + ':' + (e.colno || 0) : '';
    var stack = e.error && e.error.stack ? String(e.error.stack).split('\n').slice(0, 4).join(' | ') : '';
    if (report(e.message, [where, stack].filter(Boolean).join(' | '))) showBar();
  });
  window.addEventListener('unhandledrejection', function (e) {
    var r = e && e.reason;
    var msg = r && (r.name ? r.name + ': ' : '') + (r && r.message ? r.message : String(r));
    if (r && r.name && BENIGN.test(r.name)) return;
    if (report(msg, r && r.stack ? String(r.stack).split('\n').slice(0, 4).join(' | ') : '')) showBar();
  });
  // 다른 스크립트가 직접 알릴 때: window.CGReportError('메시지', '자세히', 띠보이기)
  window.CGReportError = function (message, detail, show) { if (report(message, detail) && show) showBar(); };
})();
