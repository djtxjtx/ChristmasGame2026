/// 크리스마스 기억 카드 (memory_cards) — legacy games/memory_cards/game.js 의 Flutter 판.
///
/// 처음에 모든 카드를 peek_sec 초 보여 준 뒤 두 장씩 뒤집어 같은 그림의 짝을 맞춘다.
/// 점수·도움(pair_hint)·틀린 카드 보여 주는 시간은 [MemoryLogic] (lib/src/logic.dart) — legacy 와 같은 계산.
library;

import 'dart:math' as math;

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';

import 'src/emoji_sprites.dart';
import 'src/logic.dart';

MiniGame createGame() => MemoryCardsGame();

class MemoryCardsGame extends MiniGame {
  late GameContext ctx;
  late MemoryLogic logic;
  late EmojiSprites sprites;
  void Function()? _stopLoop;
  MemoryLayout? _layout;
  Size _layoutSize = Size.zero;

  /// 카드마다 뒤집힘 정도 (0 = 뒷면, 1 = 앞면) — 그림 전용 (legacy CSS transition .28s).
  late List<double> _flip;
  int _lastT = -1;
  String _hudText = '';

  @override
  Future<void> load(GameContext ctx) async {
    this.ctx = ctx;
    logic = MemoryLogic(
      settings: ctx.settings,
      levelNum: ctx.levelNum,
      big: ctx.bigTouch,
      random: ctx.random.next,
      onMatch: () {
        ctx.vibrate(20);
        ctx.sound.play(Sfx.good);
      },
      onMiss: () {
        ctx.vibrate(40);
        ctx.sound.play(Sfx.bad);
      },
    );
    _flip = [for (final c in logic.cards) c.open ? 1.0 : 0.0];
    sprites = EmojiSprites(ctx.asset('emoji/'));
    sprites.load([...memorySymbols, '👀', '🎉']);
    _hud();
    ctx.hud(score: 0, time: logic.time);
    // 자동 테스트: 짝을 아는 봇 (열린 첫 카드가 있으면 그 짝, 없으면 아직 안 맞춘 카드).
    ctx.setDebugTargets(() {
      if (logic.phase != 'play' || logic.ended) return const [];
      // 사람 속도 흉내: 0.45초에 한 번만 누른다 (서버 최소 시간 = 짝 수 × 0.8초).
      if (ctx.elapsed - _lastTapAt < 0.45) return const [];
      final l = layoutFor(ctx.size);
      int? pick;
      final f = logic.first;
      if (f != null && logic.second == null) {
        pick = logic.cards.indexWhere((c) => !identical(c, f) && !c.done && c.sym == f.sym);
      } else {
        pick = logic.cards.indexWhere((c) => !c.done);
      }
      if (pick < 0) return const [];
      final r = l.rects[pick];
      return [Offset(r.x + l.cardW / 2, r.y + l.cardH / 2)];
    });
  }

  void _hud() {
    final t = '짝 ${logic.matched}/${logic.pairs}';
    if (t != _hudText) {
      _hudText = t;
      ctx.hud(score: logic.score, text: t);
    }
  }

  MemoryLayout layoutFor(Size s) {
    if (_layout == null || s != _layoutSize) {
      _layout = logic.layout(s.width, s.height);
      _layoutSize = s;
    }
    return _layout!;
  }

  @override
  void start() {
    _stopLoop = ctx.loop(_update);
  }

  void _update(double dt) {
    final el = ctx.elapsed;
    final done = logic.update(el);
    final speed = ctx.lowFx ? 1000.0 : dt / 0.28;
    for (var i = 0; i < _flip.length; i++) {
      final c = logic.cards[i];
      final target = (c.open || c.done) ? 1.0 : 0.0;
      final f = _flip[i];
      _flip[i] = f < target ? math.min(target, f + speed) : math.max(target, f - speed);
    }
    final lt = math.max(0.0, logic.time - el).ceil();
    if (lt != _lastT) {
      _lastT = lt;
      ctx.hud(time: logic.hudTime(el));
    }
    if (done) {
      final r = logic.result();
      ctx.finish(r['score']!, {'matched': r['matched']!, 'misses': r['misses']!});
    }
  }

  double _lastTapAt = -1;

  void _down(Offset p) {
    if (logic.ended || ctx.isPaused) return;
    final l = layoutFor(ctx.size);
    for (var i = 0; i < l.rects.length; i++) {
      final r = l.rects[i];
      if (p.dx >= r.x && p.dx < r.x + l.cardW && p.dy >= r.y && p.dy < r.y + l.cardH) {
        _lastTapAt = ctx.elapsed;
        logic.tapCard(i, ctx.elapsed);
        ctx.hud(score: logic.score);
        _hud();
        return;
      }
    }
  }

  @override
  void end() {
    logic.ended = true;
    _stopLoop?.call();
    _stopLoop = null;
  }

  @override
  Widget build(BuildContext context) {
    final font = DefaultTextStyle.of(context).style;
    return GameTouchArea(
      enabled: () => ctx.isPlaying,
      onDown: _down,
      child: CustomPaint(painter: _MemoryPainter(this, font), size: Size.infinite),
    );
  }
}

class _MemoryPainter extends CustomPainter {
  _MemoryPainter(this.g, this.font) : super(repaint: g.ctx.frame);
  final MemoryCardsGame g;
  final TextStyle font;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
        rect,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(0, -0.6),
            radius: 1.1,
            colors: [Color(0xFF1F5A3D), Color(0xFF0D2A1D)],
            stops: [0, 0.75],
          ).createShader(rect));
    final l = g.layoutFor(size);
    final logic = g.logic;
    final el = g.ctx.elapsed;
    final radius = Radius.circular(g.ctx.bigTouch ? 14 : 10);
    final fs = math.min(l.cardW, l.cardH) * 0.58;
    for (var i = 0; i < logic.cards.length; i++) {
      final c = logic.cards[i];
      final r = l.rects[i];
      final p = g._flip[i];
      final sx = math.cos(p * math.pi).abs();
      final cx = r.x + l.cardW / 2, cy = r.y + l.cardH / 2;
      canvas.save();
      canvas.translate(cx, cy);
      canvas.scale(math.max(0.02, sx), 1);
      final card = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: l.cardW, height: l.cardH), radius);
      canvas.drawRRect(card.shift(const Offset(0, 3)), Paint()..color = const Color(0x59000000));
      if (p < 0.5) {
        // 뒷면: 빨간 줄무늬 + 금색 테두리 + ❄
        canvas.save();
        canvas.clipRRect(card);
        canvas.drawRect(card.outerRect, Paint()..color = const Color(0xFFC62F3D));
        final stripe = Paint()
          ..color = const Color(0xFFD94452)
          ..strokeWidth = 8 / math.sqrt2 * 1.4;
        for (var d = -l.cardH; d < l.cardW + l.cardH; d += 16) {
          canvas.drawLine(Offset(-l.cardW / 2 + d, l.cardH / 2), Offset(-l.cardW / 2 + d + l.cardH, -l.cardH / 2), stripe);
        }
        canvas.restore();
        final hintOn = c.hint;
        if (hintOn) {
          final pulse = g.ctx.lowFx ? 1.0 : 0.5 + 0.5 * math.sin(el * math.pi / 0.4);
          canvas.drawRRect(
              card.inflate(2 + 4 * pulse),
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 4
                ..color = Color.fromRGBO(255, 243, 107, 0.5 + 0.45 * pulse));
        }
        canvas.drawRRect(
            card.deflate(1.5),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3
              ..color = hintOn ? const Color(0xFFFFF36B) : const Color(0xFFF3D27A));
        _snowflake(canvas, fs * 0.3);
      } else {
        canvas.drawRRect(card, Paint()..color = Color(memoryColors[c.sym]));
        if (c.done) {
          canvas.drawRRect(
              card.inflate(1.5),
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 3
                ..color = const Color(0x9949D17D));
        }
        canvas.drawRRect(
            card.deflate(1.5),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3
              ..color = c.done ? const Color(0xFF49D17D) : (c.bad ? const Color(0xFFFF5A5A) : const Color(0xFFFFFFFF)));
        g.sprites.draw(canvas, memorySymbols[c.sym], Offset.zero, fs);
      }
      canvas.restore();
    }
    final msgSize = g.ctx.bigTouch ? 19.0 : 16.0;
    g.sprites.drawText(canvas, logic.message, Offset(size.width / 2, size.height - 6 - msgSize * 0.7),
        font.copyWith(fontSize: msgSize, fontWeight: FontWeight.bold, color: const Color(0xFFFFFFFF), shadows: const [
          Shadow(color: Color(0x99000000), offset: Offset(0, 1), blurRadius: 2),
        ]));
  }

  void _snowflake(Canvas c, double r) {
    final p = Paint()
      ..color = const Color(0xD9FFFFFF)
      ..strokeWidth = math.max(1.5, r * 0.16)
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 6; i++) {
      final a = i * math.pi / 3;
      final d = Offset(math.cos(a), math.sin(a));
      c.drawLine(Offset.zero, d * r, p);
      final m = d * (r * 0.6);
      for (final s in [-1.0, 1.0]) {
        final b = a + s * math.pi / 4;
        c.drawLine(m, m + Offset(math.cos(b), math.sin(b)) * (r * 0.3), p);
      }
    }
  }

  @override
  bool shouldRepaint(_MemoryPainter old) => old.g != g;
}
