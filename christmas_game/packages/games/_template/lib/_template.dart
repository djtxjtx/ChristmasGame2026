/// 샘플 게임 (템플릿) — 새 미니게임은 이 패키지를 복사해서 만든다.
///
/// legacy games/_template/game.js 를 그대로 옮겼다: 화면에 나타나는 별을 눌러 점수를 얻는다.
/// 점수 규칙·결과 키(score, taps)·설정 키(time_limit, spawn_sec, star1~3)가 legacy 와 같다.
///
/// ┌ 규칙 ───────────────────────────────────────────────────────────────┐
/// │ 1. 로그인·코인·세션·결과 화면·일시정지 화면은 만들지 않는다 (프레임워크가 한다). │
/// │ 2. ctx 가 주는 기능만 쓴다. 시간은 ctx.loop / ctx.after / ctx.elapsed 로만 잰다.  │
/// │    (Timer·Future.delayed·DateTime.now 금지 → 일시정지·백그라운드에서도 정확)      │
/// │ 3. 끝나면 ctx.finish(score, {...}) — 키는 manifest.json result_schema 와 똑같이.  │
/// │ 4. 외부 URL·글꼴·이미지 주소 금지. 그림은 CustomPainter 로 그리거나 assets/ 에.    │
/// │ 5. lv1·보조 모드(ctx.bigTouch)에서는 터치 대상 64px 이상 (ctx.minTouch).         │
/// │ 6. 다른 게임·공통 코드(packages/game_kit)를 고치지 않는다.                        │
/// └─────────────────────────────────────────────────────────────────────┘
///
/// 이 파일의 공개 API 는 [createGame] 하나뿐이다. 코드 생성기(tool/gen_game_registry.dart)가
/// `import 'package:cg_game_<모듈>/<모듈>.dart' deferred as ...` 로 불러 `createGame` 을 부른다.
library;

import 'dart:math' as math;

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';

/// 프레임워크가 부르는 진입점. 이름을 바꾸지 않는다.
MiniGame createGame() => TemplateGame();

/// 화면에 떠 있는 별 하나.
class TemplateStar {
  TemplateStar(this.fx, this.fy, this.born);

  /// 게임 영역 안 위치 (0~1 비율). 화면 크기가 바뀌어도 같은 자리에 있도록 비율로 둔다.
  final double fx, fy;

  /// 나타난 시각 (ctx.elapsed 기준, 일시정지 시간 제외).
  final double born;
}

class TemplateGame extends MiniGame {
  late GameContext ctx;

  // ---- 설정값 (서버가 단계·보조/도전 모드까지 적용해 준 값. manifest settings_schema 의 키) ----
  late double timeLimit; // 제한 시간(초)
  late double spawnSec; // 별이 나오는 간격(초)

  // ---- 게임 상태 ----
  final List<TemplateStar> stars = [];
  int score = 0;
  int taps = 0;
  double spawnAcc = 0;
  bool ended = false;
  void Function()? stopLoop;

  /// legacy: 별 버튼 64×64px, 1.5초 뒤 사라짐.
  static const starSize = 64.0;
  static const starLife = 1.5;

  // =====================================================================
  // 1) load — 준비. 시계는 아직 멈춰 있다. (legacy load: DOM 만들기 + HUD 초기값)
  // =====================================================================
  @override
  Future<void> load(GameContext ctx) async {
    this.ctx = ctx;
    timeLimit = ctx.setting('time_limit', 20);
    spawnSec = ctx.setting('spawn_sec', 1.0);
    ctx.hud(score: 0, time: timeLimit);
    // 자동 테스트(하네스·Playwright)가 누를 위치: 지금 떠 있는 별의 중심.
    ctx.setDebugTargets(() => [for (final s in stars) _center(s)]);
  }

  // =====================================================================
  // 2) start — 실제 시작. ctx.loop 는 일시정지 중 자동으로 멈춘다.
  // =====================================================================
  @override
  void start() {
    stopLoop = ctx.loop((dt) {
      // 별 생성 (legacy 와 같은 누적 방식)
      spawnAcc += dt;
      if (spawnAcc >= spawnSec) {
        spawnAcc = 0;
        _spawn();
      }
      // 1.5초 지난 별은 사라진다 (게임 시간 기준 → 일시정지 동안은 그대로)
      final now = ctx.elapsed;
      stars.removeWhere((s) => now - s.born >= starLife);
      // 남은 시간
      final left = timeLimit - now;
      ctx.hud(time: left);
      if (left <= 0) ctx.finish(score, {'taps': taps}); // 끝 → 프레임워크가 제출·결과 화면
    });
  }

  void _spawn() {
    // legacy: left 10~90%, top 12~88%. 난수는 ctx.random (세션마다 다른 시드).
    stars.add(TemplateStar(0.10 + ctx.random.next() * 0.80, 0.12 + ctx.random.next() * 0.76, ctx.elapsed));
  }

  Offset _center(TemplateStar s) => Offset(s.fx * ctx.width, s.fy * ctx.height);

  /// 별 누르기. 위에 그려진(나중에 나온) 별부터 확인.
  void _onDown(Offset p) {
    if (ended || ctx.isPaused) return;
    final half = math.max(starSize, ctx.minTouch) / 2; // 터치 영역 64px 이상
    for (var i = stars.length - 1; i >= 0; i--) {
      final c = _center(stars[i]);
      if ((p.dx - c.dx).abs() <= half && (p.dy - c.dy).abs() <= half) {
        score++;
        taps++;
        ctx.vibrate(15);
        ctx.sound.play(Sfx.tap);
        stars.removeAt(i);
        ctx.hud(score: score);
        return;
      }
    }
  }

  // =====================================================================
  // 3) pause / resume — 게임이 따로 가진 자원(애니메이션 컨트롤러 등)이 있을 때만.
  //    ctx.loop·ctx.after·ctx.elapsed 는 프레임워크가 알아서 멈춘다.
  // =====================================================================
  @override
  void pause() {}

  @override
  void resume() {}

  // =====================================================================
  // 4) end — 진행 중단 (여러 번 불려도 안전하게).
  // =====================================================================
  @override
  void end() {
    ended = true;
    stopLoop?.call();
    stopLoop = null;
  }

  // =====================================================================
  // 5) destroy — 정리. (CustomPainter 만 쓰면 정리할 것이 거의 없다)
  // =====================================================================
  @override
  void destroy() => stars.clear();

  // =====================================================================
  // 6) build — 게임 화면. CustomPaint(repaint: ctx.frame) 이면 플레이 중 매 프레임 다시 그린다.
  // =====================================================================
  @override
  Widget build(BuildContext context) {
    return GameTouchArea(
      enabled: () => ctx.isPlaying,
      allowMultiTouch: true, // legacy: 별마다 따로 눌림 (여러 손가락 가능)
      onDown: _onDown,
      child: CustomPaint(painter: _TemplatePainter(this), size: Size.infinite),
    );
  }
}

class _TemplatePainter extends CustomPainter {
  _TemplatePainter(this.g) : super(repaint: g.ctx.frame);
  final TemplateGame g;

  static final Path _unitStar = _makeStar();

  /// 반지름 1 짜리 별 모양 (이모지·글꼴 없이 그린다 → 인터넷 없는 행사장에서도 같은 모양).
  static Path _makeStar() {
    final p = Path();
    for (var i = 0; i < 10; i++) {
      final r = i.isEven ? 1.0 : 0.45;
      final a = -math.pi / 2 + i * math.pi / 5;
      final o = Offset(math.cos(a) * r, math.sin(a) * r);
      i == 0 ? p.moveTo(o.dx, o.dy) : p.lineTo(o.dx, o.dy);
    }
    return p..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    // 배경 (legacy: radial-gradient(circle at 50% 30%, #1d3f73, #0b1830))
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -0.4),
          radius: 1.2,
          colors: [Color(0xFF1D3F73), Color(0xFF0B1830)],
        ).createShader(rect),
    );
    final now = g.ctx.elapsed;
    final fill = Paint()..color = const Color(0xFFFFD34D);
    final edge = Paint()
      ..color = const Color(0xFFFFF3B0)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.08;
    final glow = Paint()
      ..color = const Color(0x55FFD34D)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);
    for (final s in g.stars) {
      // 나타날 때 0.25초 동안 커진다 (legacy g-template-pop)
      final t = ((now - s.born) / 0.25).clamp(0.0, 1.0);
      final scale = 0.2 + 0.8 * t;
      final c = Offset(s.fx * size.width, s.fy * size.height);
      final r = TemplateGame.starSize / 2 * 0.72 * scale;
      if (!g.ctx.lowFx) canvas.drawCircle(c, r * 1.1, glow); // 저사양 모드에서는 빛 번짐 생략
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.scale(r);
      canvas.drawPath(_unitStar, fill);
      canvas.drawPath(_unitStar, edge);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_TemplatePainter old) => old.g != g;
}
