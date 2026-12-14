/// 산타의 선물 받기 (catch_gifts) — legacy games/catch_gifts/game.js 의 Flutter 판.
///
/// 화면을 누른 채 좌우로 끌어 산타 썰매를 움직이고 떨어지는 선물을 받는다. 검은 석탄은 피한다.
/// 점수: 선물 10점, 6번째 선물마다 황금 선물 30점, 석탄 −15점(0 미만 없음) + 하트 1개 감소.
/// 규칙 계산은 [CatchLogic] (lib/src/logic.dart) 에 있고 legacy 와 같은 결과를 내는지 테스트로 확인한다.
library;

import 'dart:math' as math;

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';

import 'src/emoji_sprites.dart';
import 'src/logic.dart';

/// 프레임워크가 부르는 진입점.
MiniGame createGame() => CatchGiftsGame();

class _Fx {
  _Fx(this.x, this.y, this.color, {this.text, this.vx = 0, this.vy = 0});
  double x, y, t = 0, vx, vy;
  final Color color;
  final String? text;
  bool get particle => text == null;
}

class _Flake {
  _Flake(this.x, this.y, this.r, this.v);
  double x, y;
  final double r, v;
}

class CatchGiftsGame extends MiniGame {
  late GameContext ctx;
  late CatchLogic logic;
  late EmojiSprites sprites;

  /// 그림 전용 난수 (배경 별·눈송이·파티클). 규칙 난수(ctx.random)와 따로 둔다.
  late math.Random fxRandom;
  final List<_Fx> _fx = [];
  final List<_Flake> _flakes = [];
  final List<Offset> stars = [];
  void Function()? _stopLoop, _offResize;
  bool _pointerOk = false;
  int _hudScore = -1, _hudLives = -1, _lastHudT = -1;

  @override
  Future<void> load(GameContext ctx) async {
    this.ctx = ctx;
    fxRandom = math.Random(ctx.random.seed ^ 0x5bd1e995);
    logic = CatchLogic(
      settings: ctx.settings,
      random: ctx.random.next,
      onCatch: (x, y, pts, gold) {
        _addFx(x, y, '+$pts', gold ? const Color(0xFFFFD54A) : const Color(0xFF7DFFB0));
        ctx.vibrate(10);
        ctx.sound.play(gold ? Sfx.combo : Sfx.good);
      },
      onHit: (x, y) {
        _addFx(x, y, '-${CatchLogic.hitPts}', const Color(0xFFFF6B6B));
        ctx.vibrate(60);
        ctx.sound.play(Sfx.bad);
      },
    );
    sprites = EmojiSprites(ctx.asset('emoji/'));
    sprites.load(const ['🎅', '👆', '⚫']);
    _resize(ctx.size);
    _offResize = ctx.onResize(_resize);
    ctx.hud(score: 0, time: logic.time, text: logic.hearts);
    // 자동 테스트: 가장 먼저 내려올 선물 쪽(석탄이 바로 위에 있으면 비켜서) 화면을 누른다.
    ctx.setDebugTargets(_botTarget);
  }

  void _resize(Size s) {
    if (s.width <= 0 || s.height <= 0) return;
    final first = logic.w == 0;
    logic.resize(s.width, s.height);
    stars
      ..clear()
      ..addAll([for (var i = 0; i < 30; i++) Offset(fxRandom.nextDouble(), fxRandom.nextDouble() * 0.6)]);
    if (first || _flakes.isEmpty) {
      _flakes.clear();
      final n = ctx.lowFx ? 12 : 36;
      for (var k = 0; k < n; k++) {
        _flakes.add(_Flake(fxRandom.nextDouble() * s.width, fxRandom.nextDouble() * s.height, fxRandom.nextDouble() * 2 + 1,
            15 + fxRandom.nextDouble() * 30));
      }
    }
  }

  List<Offset> _botTarget() {
    if (logic.w == 0 || logic.ended) return const [];
    final line = logic.catchTop;
    final goods = logic.items.where((it) => it.good && it.y < line && it.y > logic.h * 0.1).toList()
      ..sort((a, b) => b.y.compareTo(a.y));
    if (goods.isEmpty) return const [];
    var tx = goods.first.x;
    for (final b in logic.items.where((it) => !it.good && it.y < line + 10 && it.y > line - logic.h * 0.35)) {
      if ((b.x - tx).abs() < logic.santaSize * 0.6) tx = b.x + (tx >= b.x ? 1 : -1) * logic.santaSize * 0.75;
    }
    return [Offset(tx.clamp(4, logic.w - 4), logic.h * 0.55)];
  }

  void _addFx(double x, double y, String text, Color color) {
    _fx.add(_Fx(x, y, color, text: text));
    if (ctx.lowFx) return;
    for (var i = 0; i < 6; i++) {
      _fx.add(_Fx(x, y, color, vx: (fxRandom.nextDouble() - 0.5) * 160, vy: -fxRandom.nextDouble() * 160));
    }
  }

  @override
  void start() {
    _stopLoop = ctx.loop(_update);
  }

  void _update(double dt) {
    final done = logic.update(dt, ctx.elapsed);
    for (var j = _fx.length - 1; j >= 0; j--) {
      final f = _fx[j];
      f.t += dt;
      if (f.particle) {
        f.x += f.vx * dt;
        f.y += f.vy * dt;
        f.vy += 400 * dt;
        if (f.t > 0.5) _fx.removeAt(j);
      } else {
        f.y -= 50 * dt;
        if (f.t > 0.8) _fx.removeAt(j);
      }
    }
    for (final s in _flakes) {
      s.y += s.v * dt;
      if (s.y > logic.h) {
        s.y = -4;
        s.x = fxRandom.nextDouble() * logic.w;
      }
    }
    final left = logic.time - ctx.elapsed;
    final lt = math.max(0.0, left).ceil();
    if (lt != _lastHudT) {
      _lastHudT = lt;
      ctx.hud(time: left);
    }
    if (logic.score != _hudScore || logic.lives != _hudLives) {
      _hudScore = logic.score;
      _hudLives = logic.lives;
      ctx.hud(score: logic.score, text: logic.hearts);
    }
    if (done) {
      final r = logic.result();
      ctx.finish(r['score']!, {'caught': r['caught']!, 'hits': r['hits']!});
    }
  }

  void _down(Offset p) {
    if (ctx.isPaused) return;
    _pointerOk = true;
    logic.pointerDown(p.dx);
  }

  void _move(Offset p, Offset _) {
    if (!_pointerOk || ctx.isPaused) return;
    logic.pointerMove(p.dx);
  }

  @override
  void pause() => _pointerOk = false; // legacy: pause → pid = null (잡고 있던 손가락은 놓은 것으로)

  @override
  void end() {
    logic.ended = true;
    _stopLoop?.call();
    _stopLoop = null;
  }

  @override
  void destroy() {
    _offResize?.call();
    _offResize = null;
    logic.items.clear();
    _fx.clear();
    _flakes.clear();
  }

  @override
  Widget build(BuildContext context) {
    final font = DefaultTextStyle.of(context).style;
    return GameTouchArea(
      enabled: () => ctx.isPlaying,
      onDown: _down,
      onMove: _move,
      onUp: (_) => _pointerOk = false,
      child: CustomPaint(painter: _CatchPainter(this, font), size: Size.infinite),
    );
  }
}

class _CatchPainter extends CustomPainter {
  _CatchPainter(this.g, this.font) : super(repaint: g.ctx.frame);
  final CatchGiftsGame g;
  final TextStyle font;

  @override
  void paint(Canvas canvas, Size size) {
    final l = g.logic;
    final w = size.width, h = size.height;
    final rect = Offset.zero & size;
    canvas.drawRect(
        rect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF0B1A3A), Color(0xFF1C3B6E), Color(0xFF2D5590)],
            stops: [0, 0.7, 1],
          ).createShader(rect));
    final white = Paint()..color = const Color(0xD9FFFFFF);
    for (final s in g.stars) {
      canvas.drawCircle(Offset(s.dx * w, s.dy * h), 1.0, white);
    }
    // 눈 언덕
    final hill = Path()
      ..moveTo(0, h)
      ..lineTo(0, h - 26)
      ..quadraticBezierTo(w * 0.3, h - 46, w * 0.55, h - 28)
      ..quadraticBezierTo(w * 0.8, h - 14, w, h - 34)
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(hill, Paint()..color = const Color(0xFFEEF5FF));
    final flakeP = Paint()..color = const Color(0xCCFFFFFF);
    for (final s in g._flakes) {
      canvas.drawRect(Rect.fromLTWH(s.x, s.y, s.r, s.r), flakeP);
    }
    for (final it in l.items) {
      _drawItem(canvas, it);
    }
    _drawSanta(canvas, l, h);
    for (final f in g._fx) {
      if (f.particle) {
        canvas.drawRect(Rect.fromCenter(center: Offset(f.x, f.y), width: 4, height: 4),
            Paint()..color = f.color.withValues(alpha: math.max(0, 1 - f.t / 0.5)));
      } else {
        g.sprites.drawText(canvas, f.text!, Offset(f.x, f.y),
            font.copyWith(fontSize: 22, fontWeight: FontWeight.bold, color: f.color),
            stroke: const Color(0x99000000), opacity: math.max(0, 1 - f.t / 0.8));
      }
    }
    final el = g.ctx.elapsed;
    if (el < 3) {
      final a = math.min(1.0, 3 - el);
      final st = font.copyWith(fontSize: g.ctx.bigTouch ? 20 : 18, fontWeight: FontWeight.bold, color: const Color(0xFFFFFFFF));
      g.sprites.drawText(canvas, '👆 좌우로 밀어서 받아요', Offset(w / 2, h * 0.4), st, opacity: a);
      g.sprites.drawText(canvas, '⚫ 검은 돌은 피해요', Offset(w / 2, h * 0.4 + 28), st, opacity: a);
    }
    if (l.flash > 0) {
      canvas.drawRect(rect, Paint()..color = Color.fromRGBO(255, 40, 40, (l.flash * 0.8).clamp(0.0, 1.0)));
    }
  }

  void _drawItem(Canvas c, CatchItem it) {
    final r = it.r;
    c.save();
    c.translate(it.x, it.y);
    if (it.type == 'coal') {
      c.rotate(it.rot);
      final p = Path()
        ..moveTo(-r * 0.8, -r * 0.2)
        ..lineTo(-r * 0.3, -r * 0.75)
        ..lineTo(r * 0.5, -r * 0.6)
        ..lineTo(r * 0.8, r * 0.1)
        ..lineTo(r * 0.3, r * 0.75)
        ..lineTo(-r * 0.6, r * 0.6)
        ..close();
      c.drawPath(p, Paint()..color = const Color(0xFF1B1B1F));
      c.drawPath(
          p,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = const Color(0xFF55555E));
      c.drawCircle(Offset(-r * 0.1, -r * 0.05), r * 0.12, Paint()..color = const Color(0xFFFF5A3C));
    } else {
      final gold = it.type == 'gold';
      final body = Rect.fromLTWH(-r * 0.75, -r * 0.55, r * 1.5, r * 1.3);
      if (gold && !g.ctx.lowFx) {
        c.drawRect(body.inflate(4), Paint()
          ..color = const Color(0xAAFFE36B)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
      }
      c.drawRect(body, Paint()..color = gold ? const Color(0xFFF4C430) : const Color(0xFFE23B4B));
      final rib = Paint()..color = gold ? const Color(0xFFFFF3B0) : const Color(0xFF2ECC71);
      c.drawRect(Rect.fromLTWH(-r * 0.14, -r * 0.55, r * 0.28, r * 1.3), rib);
      c.drawRect(Rect.fromLTWH(-r * 0.75, -r * 0.05, r * 1.5, r * 0.24), rib);
      for (final s in [-1.0, 1.0]) {
        c.save();
        c.translate(s * r * 0.28, -r * 0.68);
        c.rotate(s * 0.4);
        c.drawOval(Rect.fromCenter(center: Offset.zero, width: r * 0.56, height: r * 0.34), rib);
        c.restore();
      }
      if (gold) _star(c, Offset(0, r * 0.35), r * 0.3, Paint()..color = const Color(0xFFFFFFFF));
    }
    c.restore();
  }

  void _star(Canvas c, Offset o, double r, Paint p) {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final rad = i.isEven ? r : r * 0.45;
      final a = -math.pi / 2 + i * math.pi / 5;
      final pt = o + Offset(math.cos(a) * rad, math.sin(a) * rad);
      i == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
    }
    c.drawPath(path..close(), p);
  }

  void _drawSanta(Canvas c, CatchLogic l, double h) {
    final s = l.santaSize, x = l.santaX, y = h - s * 0.75, hw = l.sledHalf;
    final sled = Path()
      ..moveTo(x - hw, y - s * 0.3)
      ..lineTo(x + hw, y - s * 0.3)
      ..lineTo(x + hw * 0.92, y + s * 0.1)
      ..lineTo(x - hw * 0.92, y + s * 0.1)
      ..close();
    c.drawPath(sled, Paint()..color = const Color(0xFFC0392B));
    final runner = Path()
      ..moveTo(x - hw * 0.95, y + s * 0.2)
      ..lineTo(x + hw * 0.95, y + s * 0.2)
      ..quadraticBezierTo(x + hw * 1.12, y + s * 0.2, x + hw * 1.05, y + s * 0.02);
    c.drawPath(
        runner,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..color = const Color(0xFFF4C430));
    c.drawOval(Rect.fromCenter(center: Offset(x, y - s * 0.38), width: hw * 2, height: s * 0.32), Paint()..color = const Color(0xFF8B5A2B));
    c.drawRect(Rect.fromLTWH(x - hw, y - s * 0.38, hw * 2, s * 0.12), Paint()..color = const Color(0xFFA86D35));
    g.sprites.draw(c, '🎅', Offset(x, y + s * 0.05), s * 0.85);
  }

  @override
  bool shouldRepaint(_CatchPainter old) => old.g != g;
}
