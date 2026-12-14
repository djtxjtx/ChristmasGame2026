/// 산타의 눈길 달리기 (legacy games/santa_run 을 Flutter 로 옮김) — 가로 스크롤 러너.
///
/// 규칙·물리·점수·결과 키는 [SantaSim] (legacy 와 같음). 그림은 legacy canvas 그림을 CustomPainter 로 옮겼다
/// (이모지·글꼴 그림 없음). 화면 위쪽을 톡 → 점프, 오른쪽 아래 [⬇ 슬라이딩] 버튼을 꾹 → 몸 낮추기.
library;

import 'dart:math' as math;

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';

import 'src/emoji_text.dart';
import 'src/santa_sim.dart';
import 'src/web_bridge.dart';

/// 프레임워크가 부르는 진입점.
MiniGame createGame() => SantaRunGame();

class SantaRunGame extends MiniGame {
  late GameContext ctx;
  late SantaSim sim;
  void Function()? _stopLoop;
  double _hudAcc = 1;
  int _lastHudLives = -1;
  int? _slidePointer;
  final GlobalKey _btnKey = GlobalKey();
  final GlobalKey _rootKey = GlobalKey();

  // 화면 배치 (legacy layout)
  double scale = 30, groundY = 0, W = 0, H = 0;

  @override
  Future<void> load(GameContext ctx) async {
    this.ctx = ctx;
    sim = SantaSim(
      settings: ctx.settings,
      rnd: ctx.random.next,
      now: () => ctx.elapsed,
      big: ctx.bigTouch,
      lowFx: ctx.lowFx,
      isPaused: () => ctx.isPaused,
      onVibrate: ctx.vibrate,
    );
    sim.init();
    ctx.hud(score: 0, time: sim.timeLimit, text: sim.livesText);
    // 자동 테스트: 눈더미가 알맞게 다가오면 점프 지점 하나 (슬라이딩은 봇이 버튼을 꾹 누른다)
    ctx.setDebugTargets(() {
      if (sim.over || !sim.onGround || sim.slideHeld) return const [];
      for (final o in sim.obstacles) {
        final a = o.x - SantaSim.santaX - sim.dist;
        // 눈더미 꼭대기를 넘는 동안의 가운데에 눈더미 한가운데가 오도록 (legacy 봇과 같은 계산)
        final tc = sim.jumpV / sim.grav + 0.05;
        if (o.type == 'drift' && !o.hit && a + o.w > 0 && a <= sim.speed * tc - o.w / 2) return [Offset(W * 0.45, groundY * 0.3)];
      }
      return const [];
    });
    exposeDebug('__santaDebug', _debugJson);
  }

  String _debugJson() {
    final ro = _btnKey.currentContext?.findRenderObject() as RenderBox?;
    final b = ro != null && ro.attached ? ro.localToGlobal(Offset.zero) & ro.size : Rect.zero;
    final root = _rootKey.currentContext?.findRenderObject() as RenderBox?;
    final r = root != null && root.attached ? root.localToGlobal(Offset.zero) & root.size : Rect.zero;
    final obs = sim.obstacles.map((o) => '{"type":"${o.type}","x":${o.x - sim.dist},"w":${o.w}}').join(',');
    return '{"hitLog":${sim.hitLog.map((e) => '"$e"').toList()},"lives0":${sim.lives0},"big":${sim.big},"float":${sim.float ? 1 : 0},'
        '"grav":${sim.grav},"jumpV":${sim.jumpV},"warn":${sim.warn ? 1 : 0},"v0":${sim.v0},"vmax":${sim.vmax},"hits":${sim.hits},'
        '"warnBranch":${sim.warnBranch},"over":${sim.over},"dist":${sim.dist},"santaX":${SantaSim.santaX},"y":${sim.y},'
        '"onGround":${sim.onGround},"slideHeld":${sim.slideHeld},"sliding":${sim.sliding},"speed":${sim.speed},"lives":${sim.lives},'
        '"obstacles":[$obs],"btn":[${b.left},${b.top},${b.width},${b.height}],"root":[${r.left},${r.top},${r.width},${r.height}],"groundY":$groundY}';
  }

  @override
  void start() {
    _stopLoop = ctx.loop((dt) {
      final done = sim.tick(dt);
      final left = sim.timeLeft;
      _hudAcc += dt;
      if (_hudAcc >= 0.25 || sim.lives != _lastHudLives) {
        _hudAcc = 0;
        _lastHudLives = sim.lives;
        ctx.hud(score: sim.score, time: math.max(0, left), text: sim.livesText);
      }
      if (done) {
        ctx.hud(score: sim.score, time: math.max(0, left));
        ctx.finish(sim.score, sim.result()..remove('score'));
      }
    });
  }

  @override
  void pause() {
    _slidePointer = null;
    sim.pause();
  }

  @override
  void end() {
    sim.end();
    _stopLoop?.call();
    _stopLoop = null;
  }

  @override
  void destroy() => removeDebug('__santaDebug');

  void _layout(Size s) {
    if (s.width < 10 || s.height < 10) return;
    W = s.width;
    H = s.height;
    scale = math.min(W / SantaSim.viewM, H / 8);
    // 달리기 띠: 화면 위쪽~가운데. 바닥선 아래는 눈밭 + 슬라이딩 버튼 자리
    groundY = math.min(H - 110, math.max(scale * 4.2, H * 0.56)).roundToDouble();
    sim.scale = scale;
  }

  @override
  Widget build(BuildContext context) {
    final big = ctx.bigTouch;
    return LayoutBuilder(builder: (context, cons) {
      _layout(cons.biggest);
      return Stack(key: _rootKey, children: [
        // 화면 어디든(버튼 빼고) 누르면 점프 — legacy 처럼 손가락마다
        Positioned.fill(
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (_) {
              if (ctx.isPlaying) sim.tapJump();
            },
            child: CustomPaint(painter: _SantaPainter(this), size: Size.infinite),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(child: ListenableBuilder(listenable: ctx.frame, builder: (context, _) => _overlayText())),
        ),
        Positioned(
          right: 14,
          bottom: 16,
          child: Semantics(
            button: true,
            label: '슬라이딩',
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) {
                if (_slidePointer != null || !ctx.isPlaying) return;
                _slidePointer = e.pointer;
                sim.slideDown();
              },
              onPointerUp: (e) => _slideUp(e.pointer),
              onPointerCancel: (e) => _slideUp(e.pointer),
              child: ListenableBuilder(listenable: ctx.frame, builder: (context, _) => _slideButton(big)),
            ),
          ),
        ),
      ]);
    });
  }

  void _slideUp(int pointer) {
    if (pointer != _slidePointer) return;
    _slidePointer = null;
    sim.slideUp();
  }

  Widget _slideButton(bool big) {
    final on = _slidePointer != null && sim.slideHeld;
    final warn = sim.warn && sim.warnBranch && !on;
    // 미리 알림: 0.45초마다 파랑 ↔ 주황 (legacy g-santa-run-warn)
    final w = warn ? 0.5 - 0.5 * math.cos(ctx.elapsed * math.pi / 0.45) : 0.0;
    final bg = on ? const Color(0xFFFFB300) : Color.lerp(const Color(0xD91E88E5), const Color(0xFFFF7043), w)!;
    return Transform.translate(
      offset: Offset(0, on ? 3 : 0),
      child: Transform.scale(
        scale: 1 + 0.06 * w,
        child: Container(
          key: _btnKey,
          constraints: BoxConstraints(minWidth: big ? 128 : 112, minHeight: big ? 80 : 72),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: bg,
            border: Border.all(color: const Color(0xFFFFFFFF), width: 3),
            borderRadius: BorderRadius.circular(big ? 40 : 36),
            boxShadow: [BoxShadow(color: const Color(0x59000000), offset: Offset(0, on ? 1 : 4))],
          ),
          alignment: Alignment.center,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            CustomPaint(size: Size.square(big ? 20 : 18), painter: _DownArrow(on ? const Color(0xFF3A2A00) : const Color(0xFFFFFFFF))),
            const SizedBox(width: 6),
            Text('슬라이딩',
                style: TextStyle(fontSize: big ? 22 : 20, fontWeight: FontWeight.w800, color: on ? const Color(0xFF3A2A00) : const Color(0xFFFFFFFF))),
          ]),
        ),
      ),
    );
  }

  /// 처음 안내·끝 글자 (legacy 는 canvas 글자, 여기는 위젯 — 🎉 그림)
  Widget _overlayText() {
    final children = <Widget>[];
    if (sim.tutorial > 0) {
      final bw = math.min(W - 24, 300.0);
      children.add(Positioned(
        left: (W - bw) / 2,
        top: groundY * 0.18,
        width: bw,
        height: 64,
        child: Opacity(
          opacity: math.min(1, math.max(0, sim.tutorial)),
          child: Container(
            color: const Color(0x73000000),
            alignment: Alignment.center,
            child: const Text('화면을 톡! → 점프\n슬라이딩 버튼 꾹! → 몸 낮추기',
                textAlign: TextAlign.center, style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFFFFFFFF), height: 1.35)),
          ),
        ),
      ));
    }
    if (sim.over) {
      children.add(Positioned(
        left: 0,
        right: 0,
        top: groundY * 0.35,
        height: 56,
        child: Container(
          color: const Color(0x66000000),
          alignment: Alignment.center,
          child: EmojiText(sim.lives <= 0 ? '쿵! 다음엔 더 멀리!' : '도착! 잘 달렸어요! 🎉',
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Color(0xFFFFFFFF))),
        ),
      ));
    }
    return Stack(children: children);
  }
}

class _DownArrow extends CustomPainter {
  _DownArrow(this.color);
  final Color color;
  @override
  void paint(Canvas c, Size s) {
    final w = s.width, h = s.height;
    c.drawPath(
        Path()
          ..moveTo(w * 0.35, 0)
          ..lineTo(w * 0.65, 0)
          ..lineTo(w * 0.65, h * 0.5)
          ..lineTo(w * 0.95, h * 0.5)
          ..lineTo(w * 0.5, h)
          ..lineTo(w * 0.05, h * 0.5)
          ..lineTo(w * 0.35, h * 0.5)
          ..close(),
        Paint()..color = color);
  }

  @override
  bool shouldRepaint(_DownArrow old) => old.color != color;
}

Paint _p(Color c) => Paint()..color = c;

class _SantaPainter extends CustomPainter {
  _SantaPainter(this.g) : super(repaint: g.ctx.frame);
  final SantaRunGame g;

  double sx(double wx) => (wx - g.sim.dist) * g.scale;
  double sy(double h) => g.groundY - h * g.scale;

  @override
  void paint(Canvas canvas, Size size) {
    final sim = g.sim, W = g.W, H = g.H, groundY = g.groundY, m = g.scale;
    if (W < 10) return;
    // 하늘·달·먼 별·눈밭 (legacy bg 캔버스)
    canvas.drawRect(Rect.fromLTWH(0, 0, W, groundY + 2),
        Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF0A1A3A), Color(0xFF3A6AA8)])
            .createShader(Rect.fromLTWH(0, 0, W, groundY)));
    canvas.drawCircle(Offset(W * 0.8, groundY * 0.2), m * 0.7, _p(const Color(0xFFFFF6C2)));
    final star = _p(const Color(0xCCFFFFFF));
    for (var i = 0; i < 30; i++) {
      canvas.drawRect(Rect.fromLTWH((i * 97 % 101) / 101 * W, (i * 53 % 89) / 89 * groundY * 0.6, 2, 2), star);
    }
    canvas.drawRect(Rect.fromLTWH(0, groundY, W, H - groundY),
        Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFF4F8FF), Color(0xFFC9DCF2)])
            .createShader(Rect.fromLTWH(0, groundY, W, H - groundY)));
    final dent = _p(const Color.fromRGBO(60, 90, 140, 0.12));
    for (var k = 0; k < 6; k++) {
      canvas.drawOval(Rect.fromCenter(center: Offset(W * (k / 5), groundY + (H - groundY) * 0.55), width: W * 0.36, height: 20), dent);
    }
    if (!g.ctx.lowFx) {
      // 먼 언덕과 나무 (시차 스크롤)
      final hills = Path()..moveTo(0, groundY);
      final off = (sim.dist * 0.25 * m) % (W * 0.6);
      for (var hx = -off; hx < W + W * 0.6; hx += W * 0.6) {
        hills.quadraticBezierTo(hx + W * 0.3, groundY - m * 1.8, hx + W * 0.6, groundY);
      }
      hills
        ..lineTo(W, groundY)
        ..close();
      canvas.drawPath(hills, _p(const Color.fromRGBO(210, 228, 250, 0.55)));
      final tree = _p(const Color.fromRGBO(25, 80, 60, 0.55));
      final toff = (sim.dist * 0.5 * m) % (m * 3.2);
      for (var tx = -toff; tx < W + m * 3; tx += m * 3.2) {
        canvas.drawPath(
            Path()
              ..moveTo(tx, groundY - m * 2.2)
              ..lineTo(tx + m * 0.6, groundY)
              ..lineTo(tx - m * 0.6, groundY)
              ..close(),
            tree);
      }
      final fl = _p(const Color(0xCCFFFFFF));
      for (final f in sim.flakes) {
        canvas.drawRect(Rect.fromLTWH(f.x * W, f.y * H, f.s, f.s), fl);
      }
    }
    canvas.drawRect(Rect.fromLTWH(0, groundY - 2, W, 4), _p(const Color(0xFFFFFFFF)));
    // 장애물
    for (final o in sim.obstacles) {
      final x0 = sx(o.x), w = o.w * m;
      if (o.type == 'drift') {
        final p = Path()
          ..moveTo(x0 - m * 0.1, groundY)
          ..quadraticBezierTo(x0 + w * 0.1, sy(o.top * 1.15), x0 + w * 0.5, sy(o.top))
          ..quadraticBezierTo(x0 + w * 0.9, sy(o.top * 1.15), x0 + w + m * 0.1, groundY)
          ..close();
        canvas.drawPath(p, _p(const Color(0xFFFFFFFF)));
        canvas.drawPath(
            p,
            Paint()
              ..color = const Color(0xFF8FB3DB)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2);
        canvas.drawOval(Rect.fromCenter(center: Offset(x0 + w * 0.6, groundY - m * 0.15), width: w * 0.6, height: m * 0.2),
            _p(const Color.fromRGBO(120, 160, 210, 0.35)));
        final ahd = o.x - (sim.dist + SantaSim.santaX);
        if (sim.warn && !sim.over && ahd > 0 && ahd < sim.speed * 1.4) {
          // 점프 알림 화살표
          final ax = x0 + w / 2, ay = sy(o.top) - m * 0.9 - 4 * math.sin(sim.runT * 12);
          canvas.drawPath(
              Path()
                ..moveTo(ax, ay - m * 0.45)
                ..lineTo(ax + m * 0.32, ay)
                ..lineTo(ax + m * 0.12, ay)
                ..lineTo(ax + m * 0.12, ay + m * 0.3)
                ..lineTo(ax - m * 0.12, ay + m * 0.3)
                ..lineTo(ax - m * 0.12, ay)
                ..lineTo(ax - m * 0.32, ay)
                ..close(),
              _p(const Color(0xFFFFD23F)));
        }
      } else {
        // 위에서 내려온 낮은 나뭇가지
        final yb = sy(o.bottom);
        final wood = _p(const Color(0xFF5D4037));
        canvas.drawRect(Rect.fromLTWH(x0 + w - m * 0.25, 0, m * 0.3, yb), wood);
        canvas.drawRect(Rect.fromLTWH(x0 - m * 0.1, yb - m * 0.32, w + m * 0.2, m * 0.32), wood);
        for (var q = 0; q < 4; q++) {
          canvas.drawCircle(Offset(x0 + w * (q / 3), yb - m * 0.12), m * 0.24, _p(const Color(0xFF2E7D32)));
        }
        canvas.drawRect(Rect.fromLTWH(x0 - m * 0.1, yb - m * 0.42, w + m * 0.2, m * 0.12), _p(const Color(0xFFFFFFFF)));
        final ice = _p(const Color(0xFFD6ECFF));
        for (var ic = 0; ic < 4; ic++) {
          final ix = x0 + w * (0.12 + ic * 0.25);
          canvas.drawPath(
              Path()
                ..moveTo(ix - 3, yb)
                ..lineTo(ix + 3, yb)
                ..lineTo(ix, yb + m * 0.18)
                ..close(),
              ice);
        }
      }
    }
    // 선물
    for (final gf in sim.giftsArr) {
      final x = sx(gf.x), yy = sy(gf.h + 0.08 * math.sin(sim.runT * 5 + gf.ph)), s = m * 0.55;
      canvas.drawRect(Rect.fromLTWH(x - s / 2, yy - s / 2, s, s), _p(const Color(0xFFE53935)));
      final gold = _p(const Color(0xFFFFD54F));
      canvas.drawRect(Rect.fromLTWH(x - s * 0.1, yy - s / 2, s * 0.2, s), gold);
      canvas.drawRect(Rect.fromLTWH(x - s / 2, yy - s * 0.1, s, s * 0.2), gold);
      canvas.drawCircle(Offset(x - s * 0.15, yy - s * 0.6), s * 0.14, gold);
      canvas.drawCircle(Offset(x + s * 0.15, yy - s * 0.6), s * 0.14, gold);
    }
    // 산타 (무적 동안 깜빡)
    if (!(sim.invuln > 0 && (sim.invuln * 10).floor() % 2 == 0)) _drawSanta(canvas, sx(sim.dist + SantaSim.santaX), sy(sim.y), m);
    for (final p in sim.parts) {
      canvas.drawCircle(Offset(sx(p.x), sy(p.h)), m * 0.08, _p(Color.fromRGBO(255, 255, 255, math.max(0, math.min(1, p.life * 2)))));
    }
  }

  RRect _rr(double x, double y, double w, double h, double r) => RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r));

  void _drawSanta(Canvas c, double cx, double footY, double m) {
    final sim = g.sim;
    c.save();
    c.translate(cx, footY);
    final red = _p(const Color(0xFFC62828)), black = _p(const Color(0xFF212121)), skin = _p(const Color(0xFFFFE0C2)), white = _p(const Color(0xFFFFFFFF));
    if (sim.sliding) {
      // 몸을 낮춘 슬라이딩 자세
      c.drawRRect(_rr(-m * 0.55, -m * 0.6, m * 1.1, m * 0.5, m * 0.2), red);
      c.drawRect(Rect.fromLTWH(-m * 0.55, -m * 0.2, m * 0.95, m * 0.16), black);
      c.drawCircle(Offset(m * 0.48, -m * 0.5), m * 0.2, skin);
      c.drawArc(Rect.fromCircle(center: Offset(m * 0.5, -m * 0.36), radius: m * 0.18), 0, math.pi, true, white);
      c.drawPath(
          Path()
            ..moveTo(m * 0.3, -m * 0.6)
            ..lineTo(m * 0.66, -m * 0.62)
            ..lineTo(m * 0.1, -m * 0.75)
            ..close(),
          red);
      c.drawCircle(Offset(m * 0.1, -m * 0.75), m * 0.08, white);
      c.restore();
      return;
    }
    final run = sim.onGround ? math.sin(sim.legPhase) : 0.6;
    final leg = Paint()
      ..color = const Color(0xFF212121)
      ..strokeWidth = m * 0.16
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    c.drawLine(Offset(-m * 0.1, -m * 0.5), Offset(-m * 0.1 + run * m * 0.25, -m * 0.06), leg);
    c.drawLine(Offset(m * 0.12, -m * 0.5), Offset(m * 0.12 - run * m * 0.25, -m * 0.06), leg);
    c.drawRRect(_rr(-m * 0.38, -m * 1.15, m * 0.76, m * 0.72, m * 0.25), red);
    c.drawRect(Rect.fromLTWH(-m * 0.38, -m * 0.72, m * 0.76, m * 0.12), black);
    c.drawRect(Rect.fromLTWH(-m * 0.07, -m * 0.73, m * 0.14, m * 0.14), _p(const Color(0xFFFFD54F)));
    c.drawLine(
        Offset(m * 0.05, -m * 1.0),
        Offset(m * 0.05 - run * m * 0.3, -m * 0.72),
        Paint()
          ..color = const Color(0xFFC62828)
          ..strokeWidth = m * 0.14
          ..strokeCap = StrokeCap.round);
    c.drawCircle(Offset(m * 0.05, -m * 1.3), m * 0.22, skin);
    c.drawArc(Rect.fromCircle(center: Offset(m * 0.08, -m * 1.18), radius: m * 0.2), 0, math.pi, true, white);
    c.drawCircle(Offset(m * 0.14, -m * 1.35), m * 0.035, black);
    c.drawPath(
        Path()
          ..moveTo(-m * 0.2, -m * 1.45)
          ..lineTo(m * 0.27, -m * 1.45)
          ..lineTo(-m * 0.3, -m * 1.78)
          ..close(),
        red);
    c.drawRect(Rect.fromLTWH(-m * 0.22, -m * 1.5, m * 0.5, m * 0.1), white);
    c.drawCircle(Offset(-m * 0.3, -m * 1.78), m * 0.08, white);
    c.restore();
  }

  @override
  bool shouldRepaint(_SantaPainter old) => old.g != g;
}
