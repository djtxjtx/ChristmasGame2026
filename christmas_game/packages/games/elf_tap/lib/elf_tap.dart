/// 장난꾸러기 요정 잡기 (elf_tap) — legacy games/elf_tap/game.js 의 Flutter 판.
///
/// hole_cols × hole_rows 고정 눈 구멍 칸에서 잠깐 나타나는 요정을 눌러 잡는다(칸 안 어디를 눌러도 됨).
/// 잠자는 산타(🎅💤)는 누르면 감점. 규칙·점수는 [ElfLogic] (lib/src/logic.dart) — legacy 와 같은 계산.
library;

import 'dart:math' as math;

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';

import 'src/emoji_sprites.dart';
import 'src/logic.dart';

MiniGame createGame() => ElfTapGame();

class _Fx {
  _Fx(this.x, this.y, this.color, {this.text, this.vx = 0, this.vy = 0});
  double x, y, t = 0;
  final double vx, vy;
  final Color color;
  final String? text;
}

class ElfTapGame extends MiniGame {
  late GameContext ctx;
  late ElfLogic logic;
  late EmojiSprites sprites;
  late math.Random _fxRandom;
  final List<_Fx> _fx = [];
  final List<Offset> _stars = [];
  void Function()? _stopLoop, _offResize;
  int _lastT = -1;
  String _hudKey = '';

  @override
  Future<void> load(GameContext ctx) async {
    this.ctx = ctx;
    _fxRandom = math.Random(ctx.random.seed ^ 0x5bd1e995);
    logic = ElfLogic(
      settings: ctx.settings,
      random: ctx.random.next,
      onHit: (t, pts) {
        if (pts > 0) {
          _addFx(t.x, t.y, '+$pts', const Color(0xFFFFE66B));
          ctx.vibrate(15);
          ctx.sound.play(Sfx.good);
        } else {
          _addFx(t.x, t.y, '$pts', const Color(0xFFFF6B6B));
          ctx.vibrate(80);
          ctx.sound.play(Sfx.bad);
        }
      },
    );
    sprites = EmojiSprites(ctx.asset('emoji/'));
    sprites.load(const ['🧝', '🎅', '💤', '🎄']);
    _resize(ctx.size);
    _offResize = ctx.onResize(_resize);
    ctx.hud(score: 0, time: logic.time, text: '🧝 0');
    // 자동 테스트: 나온 지 0.15초 지난 요정의 중심 (산타는 누르지 않는다).
    ctx.setDebugTargets(() => [
          for (final t in logic.targets)
            if (t.type == 'elf' && ctx.elapsed - t.born > 0.15) Offset(t.x, t.y),
        ]);
  }

  void _resize(Size s) {
    if (s.width <= 0 || s.height <= 0) return;
    logic.resize(s.width, s.height);
    _stars
      ..clear()
      ..addAll([for (var i = 0; i < 40; i++) Offset(_fxRandom.nextDouble(), _fxRandom.nextDouble())]);
  }

  void _addFx(double x, double y, String text, Color color) {
    _fx.add(_Fx(x, y, color, text: text));
    if (ctx.lowFx) return;
    for (var i = 0; i < 8; i++) {
      final a = _fxRandom.nextDouble() * 6.28, s = 60 + _fxRandom.nextDouble() * 120;
      _fx.add(_Fx(x, y, color, vx: math.cos(a) * s, vy: math.sin(a) * s));
    }
  }

  @override
  void start() {
    _stopLoop = ctx.loop(_update);
  }

  void _update(double dt) {
    final el = ctx.elapsed;
    final done = logic.update(dt, el);
    for (var j = _fx.length - 1; j >= 0; j--) {
      final f = _fx[j];
      f.t += dt;
      if (f.text == null) {
        f.x += f.vx * dt;
        f.y += f.vy * dt;
        if (f.t > 0.45) _fx.removeAt(j);
      } else if (f.t > 0.7) {
        _fx.removeAt(j);
      }
    }
    _hud();
    final left = logic.time - el;
    final lt = math.max(0.0, left).ceil();
    if (lt != _lastT) {
      _lastT = lt;
      ctx.hud(time: left);
    }
    if (done) {
      final r = logic.result();
      ctx.finish(r['score']!, {for (final k in ['caught', 'missed', 'wrong', 'avg_reaction_ms']) k: r[k]!});
    }
  }

  void _hud() {
    final k = '${logic.score}|${logic.caught}';
    if (k != _hudKey) {
      _hudKey = k;
      ctx.hud(score: logic.score, text: '🧝 ${logic.caught}');
    }
  }

  void _down(Offset p) {
    if (logic.ended || ctx.isPaused) return;
    logic.tap(p.dx, p.dy, ctx.elapsed);
    _hud();
  }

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
    logic.targets.clear();
    _fx.clear();
  }

  @override
  Widget build(BuildContext context) {
    final font = DefaultTextStyle.of(context).style;
    return GameTouchArea(
      enabled: () => ctx.isPlaying,
      allowMultiTouch: true, // legacy: 모든 손가락의 pointerdown 을 받는다
      onDown: _down,
      child: CustomPaint(painter: _ElfPainter(this, font), size: Size.infinite),
    );
  }
}

class _ElfPainter extends CustomPainter {
  _ElfPainter(this.g, this.font) : super(repaint: g.ctx.frame);
  final ElfTapGame g;
  final TextStyle font;

  @override
  void paint(Canvas canvas, Size size) {
    final l = g.logic;
    final w = size.width, h = size.height;
    final el = g.ctx.elapsed;
    final rect = Offset.zero & size;
    canvas.drawRect(
        rect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF2A1A4A), Color(0xFF24406E), Color(0xFF3D6AA0)],
            stops: [0, 0.6, 1],
          ).createShader(rect));
    final sp = Paint()..color = const Color(0xCCFFFFFF);
    for (final s in g._stars) {
      canvas.drawCircle(Offset(s.dx * w, s.dy * h), 0.9, sp);
    }
    final hill = Path()
      ..moveTo(0, h)
      ..lineTo(0, h * 0.9)
      ..quadraticBezierTo(w * 0.35, h * 0.82, w * 0.6, h * 0.9)
      ..quadraticBezierTo(w * 0.85, h * 0.96, w, h * 0.88)
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(hill, Paint()..color = const Color(0xE6EBF5FF));
    final tree = math.min(w, h) * 0.12;
    g.sprites.draw(canvas, '🎄', Offset(w * 0.12, h * 0.92 - tree / 2), tree, opacity: 0.5);
    g.sprites.draw(canvas, '🎄', Offset(w * 0.88, h * 0.9 - tree / 2), tree, opacity: 0.5);
    for (final hole in l.holes) {
      _mound(canvas, hole);
    }
    final sx = l.shake > 0 && !g.ctx.lowFx ? math.sin(el * 90) * 5 * l.shake / 0.3 : 0.0;
    canvas.save();
    canvas.translate(sx, 0);
    for (final t in l.targets) {
      _target(canvas, t, el);
    }
    final lip = Paint()..color = const Color(0xFFEEF6FF);
    for (final t in l.targets) {
      final h2 = l.holes[t.hole];
      final r = Rect.fromCenter(center: Offset(h2.hx, h2.hy + h2.ry * 0.25), width: h2.rx * 1.9, height: h2.ry * 1.4);
      canvas.drawArc(r, 0, math.pi, true, lip);
    }
    for (final f in g._fx) {
      if (f.text == null) {
        canvas.drawRect(Rect.fromCenter(center: Offset(f.x, f.y), width: 4, height: 4),
            Paint()..color = f.color.withValues(alpha: math.max(0, 1 - f.t / 0.45)));
      } else {
        g.sprites.drawText(canvas, f.text!, Offset(f.x, f.y - f.t * 50), font.copyWith(fontSize: 24, fontWeight: FontWeight.bold, color: f.color),
            stroke: const Color(0x99000000), opacity: math.max(0, 1 - f.t / 0.7));
      }
    }
    canvas.restore();
    if (el < 2.5) {
      final a = math.min(1.0, 2.5 - el);
      final st = font.copyWith(fontSize: 18, fontWeight: FontWeight.bold, color: const Color(0xFFFFFFFF));
      g.sprites.drawText(canvas, '🧝 요정을 톡 눌러요', Offset(w / 2, h * 0.45), st, opacity: a);
      if (l.decoy > 0) g.sprites.drawText(canvas, '🎅💤 산타는 누르지 마요', Offset(w / 2, h * 0.45 + 28), st, opacity: a);
    }
    if (l.shake > 0) canvas.drawRect(rect, Paint()..color = Color.fromRGBO(255, 60, 60, (l.shake * 0.6).clamp(0.0, 1.0)));
  }

  void _mound(Canvas c, ElfHole h1) {
    final top = Rect.fromCenter(center: Offset(h1.hx, h1.hy + h1.ry * 0.5), width: h1.rx * 2.24, height: h1.ry * 3.4);
    c.drawArc(top, math.pi, math.pi, true, Paint()..color = const Color(0xFFEEF6FF));
    final under = Rect.fromCenter(center: Offset(h1.hx, h1.hy + h1.ry * 0.5), width: h1.rx * 2.24, height: h1.ry);
    c.drawArc(under, 0, math.pi, true, Paint()..color = const Color(0x8CA0BEE6));
    final mouth = Rect.fromCenter(center: Offset(h1.hx, h1.hy), width: h1.rx * 1.6, height: h1.ry * 1.5);
    c.drawOval(mouth, Paint()..color = const Color(0xFF1A2540));
    c.drawOval(
        mouth,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = const Color(0xFFFFFFFF));
  }

  void _target(Canvas c, ElfTarget t, double el) {
    final age = el - t.born, p = math.min(1.0, age / 0.15);
    var scale = p < 1 ? 0.3 + 0.7 * p + math.sin(p * 3.14) * 0.15 : 1.0;
    final remain = math.max(0.0, 1 - age / t.life);
    if (age > t.life - 0.15) scale *= math.max(0.0, (t.life - age) / 0.15);
    final r = t.r * scale;
    final hh = g.logic.holes[t.hole];
    c.save();
    c.translate(t.x, t.y + (1 - math.min(1.0, scale)) * (hh.hy - hh.y));
    final elf = t.type == 'elf';
    c.drawCircle(Offset.zero, r * 1.05, Paint()..color = elf ? const Color(0x4078FFA0) : const Color(0x40FF7878));
    if (r > 0) {
      c.drawArc(
          Rect.fromCircle(center: Offset.zero, radius: r * 1.05),
          -math.pi / 2,
          remain * 2 * math.pi,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..color = elf ? const Color(0xFF7DFFB0) : const Color(0xFFFF9F9F));
    }
    g.sprites.draw(c, elf ? '🧝' : '🎅', Offset(0, r * 0.08), r * 1.5);
    if (!elf) g.sprites.draw(c, '💤', Offset(r * 0.7, -r * 0.75), r * 0.7);
    c.restore();
  }

  @override
  bool shouldRepaint(_ElfPainter old) => old.g != g;
}
