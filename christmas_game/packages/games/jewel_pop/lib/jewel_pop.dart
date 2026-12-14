/// 크리스마스 보석 팡 (legacy games/jewel_pop 을 Flutter 로 옮김) — 3개 맞추기 퍼즐.
///
/// 규칙·점수·결과 키는 [JewelSim] (legacy 와 같음). 판은 CustomPainter 로 그리고(장식 6종은 legacy canvas
/// 그림을 Path 로 옮김, 이모지·글꼴 없음), 터치는 Pointer 이벤트(Listener)로 받아 legacy 와 같이
/// '누른 채 옆으로 밀기' 또는 '한 번 누르고 옆 칸 누르기'로 자리를 바꾼다. 두 번째 손가락은 무시.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';

import 'src/emoji_text.dart';
import 'src/jewel_sim.dart';
import 'src/web_bridge.dart';

/// 프레임워크가 부르는 진입점.
MiniGame createGame() => JewelPopGame();

class JewelPopGame extends MiniGame {
  late GameContext ctx;
  late JewelSim sim;
  void Function()? _stopLoop;
  final GlobalKey _boardKey = GlobalKey();
  final GlobalKey _rootKey = GlobalKey();
  final Set<int> _down = {};

  @override
  Future<void> load(GameContext ctx) async {
    this.ctx = ctx;
    sim = JewelSim(
      settings: ctx.settings,
      rnd: ctx.random.next,
      now: () => ctx.elapsed,
      levelNum: ctx.levelNum,
      lowFx: ctx.lowFx,
      isPaused: () => ctx.isPaused,
      onHud: () => ctx.hud(score: sim.score),
      onVibrate: ctx.vibrate,
      onComplete: () => ctx.finish(sim.score, sim.result()..remove('score')),
    );
    sim.newBoard();
    ctx.hud(score: 0, time: sim.timeLimit.toDouble());
    // 자동 테스트: 가장 많이 터지는 이동의 두 칸 (한 번 누르고 옆 칸 누르기)
    ctx.setDebugTargets(() {
      if (sim.phase != 'idle' || sim.timeUp || sim.selected >= 0) return const [];
      final mv = sim.movesWithCount()..sort((a, b) => b.$3 - a.$3);
      if (mv.isEmpty) return const [];
      final o = _boardOrigin(_rootKey);
      if (o == null) return const [];
      return [for (final c in [mv.first.$1, mv.first.$2]) o + _cellCenter(c)];
    });
    exposeDebug('__jewel_popDebug', _debugJson);
  }

  Offset _cellCenter(int c) => Offset((c % sim.n + 0.5) * sim.cs, (c ~/ sim.n + 0.5) * sim.cs);

  Offset? _boardOrigin(GlobalKey? root) {
    final ro = _boardKey.currentContext?.findRenderObject() as RenderBox?;
    if (ro == null || !ro.attached) return null;
    return ro.localToGlobal(Offset.zero, ancestor: root?.currentContext?.findRenderObject());
  }

  String _debugJson() {
    final o = _boardOrigin(null) ?? Offset.zero;
    final mv = sim.movesWithCount().map((m) => '{"a":${m.$1},"b":${m.$2},"n":${m.$3}}').join(',');
    return '{"phase":"${sim.phase}","geom":{"left":${o.dx},"top":${o.dy},"cs":${sim.cs},"n":${sim.n}},"moves":[$mv],'
        '"state":{"score":${sim.score},"moves":${sim.moves},"bestCombo":${sim.bestCombo},"timeUp":${sim.timeUp}},'
        '"hint":{"enabled":${sim.hint},"cells":${sim.hintMove},"on":${sim.blinkOn},"idle":${sim.hintT},"after":${JewelSim.hintSec}},'
        '"initial":{"matches":${sim.initialMatch},"movesAvail":${sim.initialMoves}},"selected":${sim.selected}}';
  }

  @override
  void start() {
    _stopLoop = ctx.loop((dt) {
      sim.step(dt);
      if (!sim.ended) ctx.hud(time: math.max(0, sim.timeLeft));
    });
  }

  @override
  void pause() {
    sim.dropPointer();
    _down.clear();
  }

  @override
  void resume() {
    sim.dropPointer();
    _down.clear();
  }

  @override
  void end() {
    sim.end();
    _stopLoop?.call();
    _stopLoop = null;
  }

  @override
  void destroy() => removeDebug('__jewel_popDebug');

  @override
  Widget build(BuildContext context) {
    final big = ctx.bigTouch;
    return Container(
      key: _rootKey,
      decoration: const BoxDecoration(
        gradient: RadialGradient(center: Alignment(0, -0.6), radius: 0.9, colors: [Color(0xFF1B4D7A), Color(0xFF07182E)]),
      ),
      padding: EdgeInsets.only(top: big ? 4 : 6, bottom: big ? 6 : 8),
      child: Column(children: [
        SizedBox(
          height: 40,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: ListenableBuilder(listenable: ctx.frame, builder: (context, _) => _info()),
          ),
        ),
        Expanded(
          child: LayoutBuilder(builder: (context, cons) {
            // legacy layout(): 판을 화면 너비 가득 (320px 에서 6칸 53px · 7칸 45px · 8칸 40px), 큰 터치는 최대 80px
            final n = sim.n;
            var cs = [cons.maxWidth / n, cons.maxHeight / n, big ? 80.0 : 64.0].reduce(math.min).floorToDouble();
            cs = math.max(36, cs);
            sim.cs = cs;
            final px = cs * n;
            return Center(
              child: Listener(
                key: _boardKey,
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) {
                  if (!ctx.isPlaying) return;
                  final primary = _down.isEmpty;
                  _down.add(e.pointer);
                  sim.down(e.pointer, e.localPosition.dx, e.localPosition.dy, primary: primary);
                },
                onPointerMove: (e) {
                  if (ctx.isPlaying) sim.move(e.pointer, e.localPosition.dx, e.localPosition.dy);
                },
                onPointerUp: (e) {
                  _down.remove(e.pointer);
                  sim.up(e.pointer);
                },
                onPointerCancel: (e) {
                  _down.remove(e.pointer);
                  sim.up(e.pointer, cancel: true);
                },
                child: Container(
                  width: px,
                  height: px,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(big ? 8 : 12),
                    boxShadow: const [BoxShadow(color: Color(0x73000000), blurRadius: 24, offset: Offset(0, 6))],
                  ),
                  child: CustomPaint(painter: _BoardPainter(this), size: Size(px, px)),
                ),
              ),
            );
          }),
        ),
      ]),
    );
  }

  Widget _info() {
    final t = ctx.elapsed;
    final bump = sim.comboText.isNotEmpty && t - sim.comboAt < 0.3 ? 1.6 - 0.6 * ((t - sim.comboAt) / 0.3) : 1.0;
    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(color: const Color(0x1FFFFFFF), borderRadius: BorderRadius.circular(20)),
        child: EmojiText('🔄 ${sim.moves}번', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFFFFFFFF))),
      ),
      Transform.scale(
        scale: bump,
        child: Text(sim.comboText,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w900,
              color: Color(0xFFFFE066),
              shadows: [Shadow(color: Color(0xFFA3471A), offset: Offset(0, 2))],
            )),
      ),
    ]);
  }
}

// ======================================================================
// 그리기
// ======================================================================

final Map<int, ui.Picture> _pieceCache = {};

/// 장식 하나 (0~1 단위 좌표, legacy drawPiece 를 그대로 옮김)
ui.Picture _piecePicture(int t) => _pieceCache[t] ??= () {
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      c.translate(0.06, 0.06);
      c.scale(0.88, 0.88);
      _drawPiece(c, t);
      return rec.endRecording();
    }();

Paint _fill(Color c) => Paint()..color = c;
Paint _stroke(Color c, double w) => Paint()
  ..color = c
  ..style = PaintingStyle.stroke
  ..strokeWidth = w
  ..strokeJoin = StrokeJoin.round
  ..strokeCap = StrokeCap.round;

Shader _radial(double x0, double y0, double r0, double x1, double y1, double r1, List<Color> colors, List<double> stops) =>
    ui.Gradient.radial(Offset(x1, y1), r1, colors, stops, TileMode.clamp, null, Offset(x0, y0), r0);

Path _star(double cx, double cy, double ro, double ri, int n) {
  final p = Path();
  for (var i = 0; i < n * 2; i++) {
    final r = i.isOdd ? ri : ro, a = -math.pi / 2 + i * math.pi / n;
    final o = Offset(cx + math.cos(a) * r, cy + math.sin(a) * r);
    i == 0 ? p.moveTo(o.dx, o.dy) : p.lineTo(o.dx, o.dy);
  }
  return p..close();
}

void _drawPiece(Canvas c, int t) {
  if (t == 0) {
    // 빨간 장식 공
    c.drawCircle(const Offset(0.5, 0.57), 0.35,
        Paint()..shader = _radial(0.4, 0.45, 0.05, 0.5, 0.56, 0.38, const [Color(0xFFFF8A8A), Color(0xFFE02A2A), Color(0xFF8E0D12)], const [0, 0.5, 1]));
    c.drawRect(const Rect.fromLTWH(0.41, 0.13, 0.18, 0.11), _fill(const Color(0xFFF2C94C)));
    c.drawCircle(const Offset(0.5, 0.1), 0.05, _stroke(const Color(0xFFF2C94C), 0.04));
    c.drawArc(Rect.fromCircle(center: const Offset(0.5, 0.57), radius: 0.24), 3.6, 0.8, false, _stroke(const Color(0xBFFFFFFF), 0.05));
  } else if (t == 1) {
    // 금색 종
    final p = Path()
      ..moveTo(0.5, 0.15)
      ..cubicTo(0.28, 0.15, 0.28, 0.4, 0.26, 0.6)
      ..quadraticBezierTo(0.22, 0.72, 0.12, 0.76)
      ..lineTo(0.88, 0.76)
      ..quadraticBezierTo(0.78, 0.72, 0.74, 0.6)
      ..cubicTo(0.72, 0.4, 0.72, 0.15, 0.5, 0.15);
    c.drawPath(
        p,
        Paint()
          ..shader = ui.Gradient.linear(const Offset(0.2, 0), const Offset(0.8, 0),
              const [Color(0xFFB8860B), Color(0xFFFFE27A), Color(0xFFC08A10)], const [0, 0.45, 1]));
    c.drawCircle(const Offset(0.5, 0.82), 0.07, _fill(const Color(0xFF8A5A00)));
    final leaf = _fill(const Color(0xFF2E9D4F));
    for (final (x, a) in [(0.4, -0.4), (0.6, 0.4)]) {
      c.save();
      c.translate(x, 0.13);
      c.rotate(a);
      c.drawOval(const Rect.fromLTRB(-0.1, -0.05, 0.1, 0.05), leaf);
      c.restore();
    }
  } else if (t == 2) {
    // 노란 별
    final s = _star(0.5, 0.53, 0.44, 0.19, 5);
    c.drawPath(s,
        Paint()..shader = _radial(0.5, 0.5, 0.05, 0.5, 0.52, 0.45, const [Color(0xFFFFFBE0), Color(0xFFFFD21F), Color(0xFFE08A00)], const [0, 0.6, 1]));
    c.drawPath(s, _stroke(const Color(0xFFA65F00), 0.03));
  } else if (t == 3) {
    // 초록 트리
    c.drawRect(const Rect.fromLTWH(0.44, 0.76, 0.12, 0.14), _fill(const Color(0xFF7A4A1E)));
    final g = _fill(const Color(0xFF1F9D48));
    const a = [(0.1, 0.52, 0.26), (0.18, 0.66, 0.24), (0.26, 0.8, 0.22)];
    const tops = [0.08, 0.24, 0.4];
    for (var i = 0; i < 3; i++) {
      final (_, y, w) = a[i];
      c.drawPath(
          Path()
            ..moveTo(0.5, tops[i])
            ..lineTo(0.5 + w + 0.04 * i, y + 0.02)
            ..lineTo(0.5 - w - 0.04 * i, y + 0.02)
            ..close(),
          g);
    }
    for (final o in const [Offset(0.42, 0.5), Offset(0.6, 0.66)]) {
      c.drawCircle(o, 0.035, _fill(const Color(0xFFFF4D4D)));
    }
    for (final o in const [Offset(0.55, 0.38), Offset(0.36, 0.72)]) {
      c.drawCircle(o, 0.035, _fill(const Color(0xFFFFE14D)));
    }
  } else if (t == 4) {
    // 파란 선물 상자
    c.drawRect(const Rect.fromLTWH(0.16, 0.32, 0.68, 0.56), _fill(const Color(0xFF2F6FE0)));
    c.drawRect(const Rect.fromLTWH(0.12, 0.26, 0.76, 0.14), _fill(const Color(0xFF4B8BFF)));
    c.drawRect(const Rect.fromLTWH(0.45, 0.26, 0.1, 0.62), _fill(const Color(0xFFFFD23F)));
    final rib = _stroke(const Color(0xFFFFD23F), 0.06);
    for (final (x, a) in [(0.38, 0.5), (0.62, -0.5)]) {
      c.save();
      c.translate(x, 0.19);
      c.rotate(a);
      c.drawOval(const Rect.fromLTRB(-0.11, -0.06, 0.11, 0.06), rib);
      c.restore();
    }
  } else {
    // 보라 눈송이
    c.drawCircle(const Offset(0.5, 0.5), 0.4,
        Paint()..shader = _radial(0.5, 0.5, 0.05, 0.5, 0.5, 0.42, const [Color(0xFFC7A4FF), Color(0xFF6A2FC9)], const [0, 1]));
    final w = _stroke(const Color(0xFFFFFFFF), 0.045);
    for (var i = 0; i < 6; i++) {
      final a = i * math.pi / 3, x = math.cos(a), y = math.sin(a);
      c.drawLine(const Offset(0.5, 0.5), Offset(0.5 + x * 0.3, 0.5 + y * 0.3), w);
      final bx = 0.5 + x * 0.19, by = 0.5 + y * 0.19;
      c.drawLine(Offset(bx, by), Offset(bx + math.cos(a + 0.8) * 0.08, by + math.sin(a + 0.8) * 0.08), w);
      c.drawLine(Offset(bx, by), Offset(bx + math.cos(a - 0.8) * 0.08, by + math.sin(a - 0.8) * 0.08), w);
    }
  }
}

const _sparkColors = [Color(0xFFFF6B6B), Color(0xFFFFD36B), Color(0xFFFFF27A), Color(0xFF6BE38F), Color(0xFF7FB2FF), Color(0xFFD0B0FF)];

class _BoardPainter extends CustomPainter {
  _BoardPainter(this.g) : super(repaint: g.ctx.frame);
  final JewelPopGame g;

  void _piece(Canvas canvas, int t, double x, double y, double size) {
    canvas.save();
    canvas.translate(x, y);
    canvas.scale(size);
    canvas.drawPicture(_piecePicture(t));
    canvas.restore();
  }

  RRect _rr(double x, double y, double w, double h, double r) => RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r));

  void _text(Canvas canvas, String s, Offset c, double size, {Color color = const Color(0xFFFFF6B0), bool outline = true, double alpha = 1}) {
    final style = TextStyle(fontSize: size, fontWeight: FontWeight.bold, color: color.withValues(alpha: alpha));
    if (outline) {
      final tp = TextPainter(
        text: TextSpan(
            text: s,
            style: style.copyWith(
                color: null,
                foreground: Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 4
                  ..color = Color.fromRGBO(0, 0, 0, 0.6 * alpha))),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
    }
    final tp = TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr)..layout();
    tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final sim = g.sim, n = sim.n, cs = sim.cs, boardPx = cs * n;
    // 판 배경 (칸 체크무늬)
    canvas.drawRRect(_rr(0, 0, boardPx, boardPx, 12), _fill(const Color.fromRGBO(10, 30, 60, 0.85)));
    final light = _fill(const Color.fromRGBO(255, 255, 255, 0.13)), dark = _fill(const Color.fromRGBO(255, 255, 255, 0.07));
    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        canvas.drawRRect(_rr(c * cs + 2, r * cs + 2, cs - 4, cs - 4, 7), (r + c).isOdd ? dark : light);
      }
    }
    final sel = sim.selected;
    if (sel >= 0) canvas.drawRRect(_rr((sel % n) * cs + 1, (sel ~/ n) * cs + 1, cs - 2, cs - 2, 8), _fill(const Color.fromRGBO(255, 240, 150, 0.45)));
    canvas.save();
    canvas.clipRRect(_rr(0, 0, boardPx, boardPx, 12));
    for (var i = 0; i < n * n; i++) {
      final p = sim.grid[i];
      if (p == null || p.s <= 0.01) continue;
      var sz = cs * p.s, x = p.x * cs + (cs - sz) / 2, y = p.y * cs + (cs - sz) / 2;
      if (i == sel && sim.phase == 'idle') {
        sz *= 1.06;
        x -= cs * 0.03;
        y -= cs * 0.03;
      }
      _piece(canvas, p.t, x, y, sz);
    }
    if (!g.ctx.lowFx) {
      for (final sp in sim.sparks) {
        canvas.drawRect(Rect.fromLTWH(sp.x * cs - 3, sp.y * cs - 3, 6, 6),
            _fill(_sparkColors[sp.c].withValues(alpha: math.max(0, 1 - sp.t / 0.5))));
      }
    }
    canvas.restore();
    for (final f in sim.floaters) {
      final a = math.max(0.0, 1 - f.t / 0.8);
      _text(canvas, f.text, Offset(math.min(boardPx - 50, math.max(50, f.x * cs)), f.y * cs - f.t * cs), (cs * 0.45).roundToDouble(), alpha: a);
    }
    if (sim.msgT > 0 && sim.msg.isNotEmpty) {
      canvas.drawRect(Rect.fromLTWH(0, boardPx / 2 - 24, boardPx, 48), _fill(const Color.fromRGBO(0, 0, 0, 0.6)));
      _text(canvas, sim.msg, Offset(boardPx / 2, boardPx / 2), 18, color: const Color(0xFFFFFFFF), outline: false);
    }
    final mv = sim.hintMove;
    if (mv != null && sim.phase == 'idle' && !sim.timeUp && sim.blinkOn) {
      // 5초 동안 멈춰 있으면 바꿀 두 장식이 깜빡깜빡
      final ar = mv[0] ~/ n, ac = mv[0] % n, br = mv[1] ~/ n, bc = mv[1] % n;
      final x0 = math.min(ac, bc) * cs, y0 = math.min(ar, br) * cs, w0 = ((ac - bc).abs() + 1) * cs, h0 = ((ar - br).abs() + 1) * cs;
      for (final k in mv) {
        canvas.drawRRect(_rr((k % n) * cs + 2, (k ~/ n) * cs + 2, cs - 4, cs - 4, 9), _fill(const Color.fromRGBO(255, 236, 120, 0.38)));
      }
      canvas.drawRRect(_rr(x0 + 2, y0 + 2, w0 - 4, h0 - 4, 10), _stroke(const Color(0xFFFFF36B), math.max(4, cs * 0.09)));
      for (final k in mv) {
        final p = sim.grid[k];
        if (p != null) _piece(canvas, p.t, (k % n) * cs - cs * 0.05, (k ~/ n) * cs - cs * 0.05, cs * 1.1);
      }
      _arrow(canvas, Offset(x0 + w0 / 2, y0 + h0 / 2), cs * 0.25, ar == br);
    }
  }

  /// ↔ / ↕ 화살표 (글꼴 없이)
  void _arrow(Canvas canvas, Offset c, double r, bool horizontal) {
    final p = Path()
      ..moveTo(-r, 0)
      ..lineTo(-r * 0.45, -r * 0.45)
      ..lineTo(-r * 0.45, -r * 0.15)
      ..lineTo(r * 0.45, -r * 0.15)
      ..lineTo(r * 0.45, -r * 0.45)
      ..lineTo(r, 0)
      ..lineTo(r * 0.45, r * 0.45)
      ..lineTo(r * 0.45, r * 0.15)
      ..lineTo(-r * 0.45, r * 0.15)
      ..lineTo(-r * 0.45, r * 0.45)
      ..close();
    canvas.save();
    canvas.translate(c.dx, c.dy);
    if (!horizontal) canvas.rotate(math.pi / 2);
    canvas.drawPath(p, _stroke(const Color.fromRGBO(0, 0, 0, 0.7), 3));
    canvas.drawPath(p, _fill(const Color(0xFFFFFFFF)));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BoardPainter old) => old.g != g;
}
