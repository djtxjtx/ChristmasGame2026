/* v3.7 숨은 보물 발견 화면: 내용은 서버가 채워 보낸다(HTML 이스케이프). 여기서는 새로 찾았을 때 축하 효과만. */
(function () {
  'use strict';
  var card = document.getElementById('tr-card');
  if (!card || card.getAttribute('data-state') !== 'new') return;
  var low = false;
  try { low = localStorage.getItem('xmas_lowfx') === '1'; } catch (e) { /* 저장 불가 환경 */ }
  if (low || (window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches)) return;
  var box = document.getElementById('tr-confetti');
  var colors = ['#c62828', '#1b7f4b', '#f2b632', '#ffffff', '#4aa3ff'];
  for (var i = 0; i < 36; i++) {
    var p = document.createElement('i');
    p.style.left = Math.round(Math.random() * 96) + '%';
    p.style.background = colors[i % colors.length];
    p.style.animationDelay = (Math.random() * 0.8).toFixed(2) + 's';
    box.appendChild(p);
  }
  setTimeout(function () { box.textContent = ''; }, 4000);
})();
