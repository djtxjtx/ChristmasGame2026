/// 모든 미니게임이 구현하는 인터페이스 (legacy XmasGame.define 의 {load,start,pause,resume,end,destroy} + 화면).
library;

import 'package:flutter/widgets.dart';

import 'context.dart';

/// 미니게임 하나.
///
/// 호출 순서 (프레임워크가 부름):
/// `load(ctx)` → (카운트다운) → `start()` → [`pause()` ↔ `resume()`]* → `end()` → (서버 제출) → `destroy()`
///
/// 게임이 끝나면 게임이 직접 `ctx.finish(score, {...})` 를 부른다. 그러면 프레임워크가
/// `end()` → 결과 제출(중복 방지·재전송) → 결과 화면 → `destroy()` 를 처리한다.
///
/// 하지 말 것: 로그인·코인·서버 통신·결과 화면·일시정지 화면을 직접 만들기, `Timer`/`Future.delayed`/
/// `DateTime.now()` 로 게임 시간 재기(→ `ctx.loop`·`ctx.after`·`ctx.elapsed` 사용), 외부 URL·글꼴.
abstract class MiniGame {
  /// 준비 (그림 계산·자원 준비). [ctx] 를 보관해 두고 쓴다. 이 단계에서는 시계가 멈춰 있다.
  Future<void> load(GameContext ctx);

  /// 실제 시작. 보통 여기서 `ctx.loop(...)` 를 등록한다.
  void start();

  /// 일시정지 (ctx.loop·ctx.after·ctx.elapsed 는 프레임워크가 자동으로 멈춘다).
  /// 게임이 따로 가진 자원(애니메이션 컨트롤러 등)이 있으면 여기서 멈춘다.
  void pause() {}

  void resume() {}

  /// 진행 중단 (여러 번 불려도 안전해야 한다).
  void end();

  /// 모든 자원 정리 (컨트롤러·리스너 해제). 결과 화면으로 넘어가기 전에 불린다.
  void destroy() {}

  /// 게임 화면. 게임 영역 전체 크기로 그려진다 (`ctx.size`).
  /// 기본 권장: `CustomPaint(painter: MyPainter(repaint: ctx.frame))` + `GameTouchArea`.
  Widget build(BuildContext context);
}
