/* 회원가입·로그인. 가입 항목은 이름(아이디)·학년·비밀번호 3가지뿐. */
(function () {
  'use strict';
  var isJoin = location.pathname === '/join';
  var next = XC.qs('next');
  if (next && !/^\/[A-Za-z0-9_\-\/?=&.]*$/.test(next)) next = null; // 외부 주소로 이동 방지
  var $ = function (id) { return document.getElementById(id); };
  var grade = null;
  XC.api('GET', '/api/config').then(function (c) {
    document.querySelectorAll('[data-event-name]').forEach(function (e) { if (c.event_name) e.textContent = c.event_name; });
    var pn = $('privacy-note');   // v4.7.0 개인정보 안내(관리자 설정 문구, textContent 로만)
    if (pn && c.privacy_notice) { pn.textContent = '🔒 ' + c.privacy_notice; pn.hidden = false; }
    if (isJoin) {
      if (!c.allow_signup) { $('err').textContent = '지금은 회원가입을 받지 않아요. 선생님께 말씀해 주세요.'; $('go').disabled = true; }
      var box = $('grades');
      box.className = 'grade-rows';
      // 학년: 큰 버튼 3줄 (초등 / 중등 / 고등) — 선택 상자 아님
      (c.grade_groups || [{ name: '', grades: c.grades || [] }]).forEach(function (grp) {
        var row = XC.el('div', 'grade-row');
        row.appendChild(XC.el('span', 'grade-row-name', grp.name));
        var btns = XC.el('div', 'grade-row-btns n' + grp.grades.length);
        grp.grades.forEach(function (g) {
          var b = XC.el('button', '', g.slice(1)); b.type = 'button'; b.setAttribute('role', 'radio'); b.setAttribute('aria-checked', 'false');
          b.setAttribute('aria-label', grp.name + ' ' + g.slice(1) + '학년'); b.setAttribute('data-grade', g);
          b.onclick = function () {
            grade = g;
            Array.prototype.forEach.call(box.querySelectorAll('button'), function (x) { var on = x === b; x.classList.toggle('on', on); x.setAttribute('aria-checked', on ? 'true' : 'false'); });
          };
          btns.appendChild(b);
        });
        row.appendChild(btns);
        box.appendChild(row);
      });
    }
  });
  if (!isJoin && next) { $('next-note').hidden = false; $('join-link').href = '/join?next=' + encodeURIComponent(next); }
  var nameInp = $('name');
  // 한글 입력: 조합 중에는 검사하지 않고, 조합이 끝난 뒤 공백만 제거
  nameInp.addEventListener('compositionend', function () { nameInp.value = nameInp.value.replace(/\s+/g, ''); });
  $('pin').addEventListener('input', function (e) { var v = e.target.value.replace(/[^0-9]/g, ''); if (v !== e.target.value) e.target.value = v; });
  $('f').addEventListener('submit', function (e) {
    e.preventDefault();
    var name = (nameInp.value || '').normalize('NFC').replace(/\s+/g, '');
    var pin = $('pin').value.trim();
    $('err').textContent = '';
    if (!/^[가-힣]{2,10}$/.test(name)) { $('err').textContent = '이름은 한글 2~10자로 입력해 주세요.'; return; }
    if (isJoin && !grade) { $('err').textContent = '학년을 선택해 주세요.'; return; }
    if (!/^[0-9]{4,8}$/.test(pin)) { $('err').textContent = '비밀번호는 숫자 4~8자리예요.'; return; }
    $('go').disabled = true;
    XC.api('POST', isJoin ? '/api/signup' : '/api/login', isJoin ? { name: name, grade: grade, pin: pin } : { name: name, pin: pin })
      .then(function (d) {
        if (d.ok) {
          var go = function () { location.replace(next || (isJoin ? '/map?welcome=1' : '/map')); };
          if (window.XH && XH.afterLogin) XH.afterLogin().then(go, go); else go();   // v3.4 도움말 언어: 기기 ↔ 계정 동기화
          return;
        }
        $('err').textContent = d.error || '다시 시도해 주세요.'; $('go').disabled = false;
      }).catch(function () { $('err').textContent = '서버에 연결할 수 없어요. ' + (XC.cloud ? '인터넷 연결을' : '학원 Wi-Fi를') + ' 확인해 주세요.'; $('go').disabled = false; });
  });
  if (isJoin && document.getElementById('nfc-guide')) document.getElementById('nfc-guide').appendChild(XC.nfcGuideCard());
  XC.loadPromo();
})();
