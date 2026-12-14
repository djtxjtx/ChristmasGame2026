/* 샘플 게임 (템플릿). 새 게임은 이 폴더를 복사하여 만든다.
 * 규칙: 로그인/코인/세션/결과 화면은 직접 만들지 않는다. ctx 가 제공하는 기능만 쓴다.
 * 필수 반환 메서드: load, start, pause, resume, end, submit, destroy */
XmasGame.define(function (ctx) {
  'use strict';
  var S = ctx.settings;              // 관리자 화면에서 정한 현재 난이도의 설정값
  var wrap, score = 0, taps = 0, spawnAcc = 0, stopLoop = null, ended = false;

  function spawn() {
    var b = document.createElement('button');
    b.className = 'tstar'; b.type = 'button'; b.textContent = '⭐'; b.setAttribute('aria-label', '별');
    b.style.left = (10 + Math.random() * 80) + '%';
    b.style.top = (12 + Math.random() * 76) + '%';
    b.addEventListener('pointerdown', function (e) {
      e.preventDefault();
      if (ended || ctx.isPaused()) return;
      score++; taps++; ctx.vibrate(15); b.remove(); ctx.hud({ score: score });
    });
    wrap.appendChild(b);
    setTimeout(function () { b.remove(); }, 1500);
  }

  return {
    load: function () {                       // DOM·리소스 준비 (Promise 반환 가능)
      wrap = document.createElement('div');
      wrap.className = 'g-template';
      ctx.root.appendChild(wrap);
      ctx.hud({ score: 0, time: S.time_limit });
    },
    start: function () {                      // 실제 시작
      stopLoop = ctx.loop(function (dt) {     // ctx.loop 는 일시정지 중 자동으로 멈춘다
        spawnAcc += dt;
        if (spawnAcc >= S.spawn_sec) { spawnAcc = 0; spawn(); }
        var left = S.time_limit - ctx.elapsed();
        ctx.hud({ time: left });
        if (left <= 0) ctx.complete();        // 끝나면 프레임워크에 알림
      });
    },
    pause: function () { /* 소리·타이머 등 모듈 자체 자원이 있으면 멈춘다 */ },
    resume: function () { },
    end: function () { ended = true; if (stopLoop) stopLoop(); },
    submit: function () { return { score: score, taps: taps }; },  // manifest.result_schema 에 맞는 값
    destroy: function () { if (wrap) wrap.remove(); wrap = null; }
  };
});
