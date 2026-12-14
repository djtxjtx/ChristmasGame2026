/// 크리스마스 다른 그림 찾기 (spot_diff) — legacy games/spot_diff/game.js 의 Flutter 판.
///
/// 두 그림은 시드 기반으로 매번 새로 그린다. 다른 곳 좌표는 그림 기준 0..1 정규화 좌표 → 크기·회전이 바뀌어도 판정이 정확하다.
/// 장면 생성·판정·힌트·점수는 [SpotLogic] (lib/src/logic.dart) — legacy 와 같은 계산.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';

import 'src/emoji_sprites.dart';
import 'src/logic.dart';

MiniGame createGame() => SpotDiffGame();

class SpotDiffGame extends MiniGame {
  late GameContext ctx;
  late SpotLogic logic;
  late EmojiSprites sprites;
  void Function()? _stopLoop, _offResize;
  final List<ui.Picture?> _pictures = [null, null];
  Size _laidOut = Size.zero;
  double _hintReadyAt = -1;
  int _lastT = -1, _hudScore = -1;
  double _lastBotFound = 0;

  @override
  Future<void> load(GameContext ctx) async {
    this.ctx = ctx;
    logic = SpotLogic(
      settings: ctx.settings,
      big: ctx.bigTouch,
      seed: ctx.random.nextInt(0x7fffffff),
      random: ctx.random.next,
      onFound: () {
        ctx.vibrate(25);
        ctx.sound.play(Sfx.good);
      },
      onWrong: () {
        ctx.vibrate(40);
        ctx.sound.play(Sfx.bad);
      },
    );
    sprites = EmojiSprites(ctx.asset('emoji/'));
    sprites.load(const ['✨', '🎄', '⭐', '🎉', '💡']);
    _layout(ctx.size);
    _offResize = ctx.onResize(_layout);
    ctx.hud(score: 0, time: logic.time, text: '');
    // 자동 테스트: 못 찾은 다른 곳 하나 (위 그림). 사람처럼 1.4초에 하나씩 (min_duration_sec 검증 = 다른 곳 × 1.2초).
    ctx.setDebugTargets(() {
      if (logic.allFound || logic.ended || logic.pics.isEmpty) return const [];
      final el = ctx.elapsed;
      if (el - _lastBotFound < 1.4) return const [];
      for (final d in logic.diffs) {
        if (!d.found) {
          final p = logic.pics[0];
          return [Offset(p.x + d.x * p.w, p.y + d.y * p.h)];
        }
      }
      return const [];
    });
  }

  void _layout(Size s) {
    if (s.width <= 0 || s.height <= 0 || s == _laidOut) return;
    _laidOut = s;
    logic.layout(s.width, s.height);
    if (logic.pics.isEmpty) return;
    for (var i = 0; i < 2; i++) {
      final p = logic.pics[i];
      final rec = ui.PictureRecorder();
      SceneDrawer(Canvas(rec), p.w, p.h, logic, i == logic.diffCopy).draw();
      _pictures[i]?.dispose();
      _pictures[i] = rec.endRecording();
    }
  }

  /// 힌트 버튼 자리 (legacy .sd-hint: 아래 막대 오른쪽, 높이 48px·큰 터치 68px).
  Rect hintRect(TextStyle font) {
    final s = ctx.size;
    final big = ctx.bigTouch;
    final h = big ? 68.0 : 48.0;
    final w = math.max(big ? 120.0 : 96.0, sprites.measure(_hintLabel, font.copyWith(fontSize: big ? 18 : 16, fontWeight: FontWeight.bold)) + 28);
    final barTop = s.height - logic.barH;
    return Rect.fromLTWH(s.width - 10 - w, barTop + (logic.barH - h) / 2, w, h);
  }

  String get _hintLabel => '💡 힌트 ${logic.hintMax - logic.hintsUsed}';

  @override
  void start() {
    _stopLoop = ctx.loop(_update);
  }

  void _update(double dt) {
    final el = ctx.elapsed;
    final wasReady = logic.hintReady;
    final done = logic.update(el);
    if (!wasReady && logic.hintReady) _hintReadyAt = el;
    final shown = logic.hudTime(el);
    final sec = math.max(0.0, shown).ceil();
    if (sec != _lastT) {
      _lastT = sec;
      ctx.hud(time: shown);
    }
    if (logic.score != _hudScore) {
      _hudScore = logic.score;
      ctx.hud(score: logic.score);
    }
    if (done) {
      final r = logic.result();
      ctx.finish(r['score']!, {'found': r['found']!, 'wrong': r['wrong']!, 'hints': r['hints']!});
    }
  }

  TextStyle _font = const TextStyle();

  void _down(Offset p) {
    if (logic.ended || ctx.isPaused) return;
    final el = ctx.elapsed;
    if (logic.hintVisible && hintRect(_font).contains(p)) {
      logic.useHint(el);
      return;
    }
    if (p.dy >= ctx.height - logic.barH) return;
    final before = logic.found;
    logic.tap(p.dx, p.dy, el);
    if (logic.found > before) _lastBotFound = el;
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
    for (final p in _pictures) {
      p?.dispose();
    }
    _pictures.fillRange(0, 2, null);
  }

  @override
  Widget build(BuildContext context) {
    _font = DefaultTextStyle.of(context).style;
    return GameTouchArea(
      enabled: () => ctx.isPlaying,
      onDown: _down,
      child: CustomPaint(painter: _SpotPainter(this, _font), size: Size.infinite),
    );
  }
}

Color _hex(String s) => Color(0xFF000000 | int.parse(s.substring(1), radix: 16));

/// legacy drawScene(c, W, H, withDiff) 를 Flutter Canvas 로.
class SceneDrawer {
  SceneDrawer(this.c, this.w, this.h, this.logic, this.withDiff);
  final Canvas c;
  final double w, h;
  final SpotLogic logic;
  final bool withDiff;

  double X(double v) => v * w;
  double Y(double v) => v * h;
  double L(double v) => v * w;
  Paint fill(Object col) => Paint()..color = col is String ? _hex(col) : col as Color;

  void draw() {
    final sc = logic.scene;
    final all = Rect.fromLTWH(0, 0, w, h);
    c.save();
    c.clipRect(all);
    c.drawRect(
        all,
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, h * 0.65), const [Color(0xFF0B1D3F), Color(0xFF2D4F86)]));
    c.drawPath(
        Path()
          ..moveTo(0, Y(0.7))
          ..quadraticBezierTo(X(0.3), Y(0.62), X(0.55), Y(0.69))
          ..quadraticBezierTo(X(0.8), Y(0.75), w, Y(0.68))
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close(),
        fill('#e8f1fb'));
    c.drawOval(Rect.fromCenter(center: Offset(X(0.5), Y(0.97)), width: X(0.6) * 2, height: Y(0.06) * 2), fill('#cddff2'));
    final fp = fill(const Color(0xBFFFFFFF));
    for (final f in sc.flakes) {
      c.drawCircle(Offset(X(f[0]), Y(f[1] * 0.6)), L(f[2]), fp);
    }
    final hx = sc.hx;
    c.drawRect(Rect.fromLTWH(X(hx), Y(0.4), L(0.3), Y(0.33)), fill(sc.houseColor));
    for (final o in logic.objs) {
      if (o.kind == 'chimney') _obj(o);
    }
    c.drawPath(
        Path()
          ..moveTo(X(hx - 0.03), Y(0.41))
          ..lineTo(X(hx + 0.15), Y(0.24))
          ..lineTo(X(hx + 0.33), Y(0.41))
          ..close(),
        fill(sc.roof));
    c.drawPath(
        Path()
          ..moveTo(X(hx - 0.03), Y(0.41))
          ..lineTo(X(hx + 0.15), Y(0.24))
          ..lineTo(X(hx + 0.33), Y(0.41))
          ..lineTo(X(hx + 0.31), Y(0.425))
          ..lineTo(X(hx + 0.15), Y(0.27))
          ..lineTo(X(hx - 0.01), Y(0.425))
          ..close(),
        fill('#ffffff'));
    c.drawRect(Rect.fromLTWH(X(hx + 0.115), Y(0.56), L(0.07), Y(0.17)), fill('#4e342e'));
    c.drawCircle(Offset(X(hx + 0.172), Y(0.66)), L(0.006), fill('#ffd54f'));
    final tx = sc.tx;
    c.drawRect(Rect.fromLTWH(X(tx - 0.02), Y(0.72), L(0.04), Y(0.08)), fill('#5d4037'));
    const layers = [
      [0.18, 0.4, 0.09],
      [0.3, 0.55, 0.125],
      [0.42, 0.73, 0.16],
    ];
    for (final (i, ly) in layers.indexed) {
      c.drawPath(
          Path()
            ..moveTo(X(tx), Y(ly[0]))
            ..lineTo(X(tx + ly[2]), Y(ly[1]))
            ..lineTo(X(tx - ly[2]), Y(ly[1]))
            ..close(),
          fill(i.isOdd ? '#1b7a3a' : '#228b45'));
    }
    final sm = sc.snowman;
    final body = fill('#fafafa');
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1, L(0.003))
      ..color = _hex('#b0bec5');
    for (final p in [
      [sm.yb, sm.rb],
      [sm.ym, sm.rm],
      [sm.yh, sm.rh],
    ]) {
      c.drawCircle(Offset(X(sm.x), Y(p[0])), L(p[1]), body);
      c.drawCircle(Offset(X(sm.x), Y(p[0])), L(p[1]), edge);
    }
    final eye = fill('#212121');
    c.drawCircle(Offset(X(sm.x - 0.011), Y(sm.yh - 0.012)), L(0.005), eye);
    c.drawCircle(Offset(X(sm.x + 0.011), Y(sm.yh - 0.012)), L(0.005), eye);
    final arm = Paint()
      ..strokeWidth = math.max(1.5, L(0.006))
      ..color = _hex('#5d4037');
    c.drawLine(Offset(X(sm.x - sm.rm * 0.9), Y(sm.ym)), Offset(X(sm.x - sm.rm * 1.9), Y(sm.ym - 0.06)), arm);
    c.drawLine(Offset(X(sm.x + sm.rm * 0.9), Y(sm.ym)), Offset(X(sm.x + sm.rm * 1.9), Y(sm.ym - 0.07)), arm);
    for (final o in logic.objs) {
      if (o.kind != 'chimney') _obj(o);
    }
    c.restore();
  }

  void _obj(SpotObj o) {
    final d = withDiff && o.isDiff;
    if (d && o.mode == 'remove') return;
    final col = d && o.mode == 'color' ? o.alt : o.color;
    final x = X(o.x), y = Y(o.y);
    c.save();
    final s = logic.objScale;
    if (s != 1) {
      c.translate(x, y);
      c.scale(s, s);
      c.translate(-x, -y);
    }
    _inner(o, d, col, x, y);
    c.restore();
  }

  Path _star(double x, double y, double r, int n) {
    final p = Path();
    for (var i = 0; i < n * 2; i++) {
      final a = -math.pi / 2 + i * math.pi / n, rad = i.isOdd ? r * 0.45 : r;
      final pt = Offset(x + math.cos(a) * rad, y + math.sin(a) * rad);
      i == 0 ? p.moveTo(pt.dx, pt.dy) : p.lineTo(pt.dx, pt.dy);
    }
    return p..close();
  }

  void _inner(SpotObj o, bool d, String? col, double x, double y) {
    switch (o.kind) {
      case 'moon':
        c.drawCircle(Offset(x, y), L(0.04), fill(col!));
        c.drawCircle(Offset(x + L(0.018), y - L(0.01)), L(0.034), fill('#16305c'));
      case 'star':
        c.drawPath(_star(x, y, L(0.016), 5), fill(col!));
      case 'window':
        final lit = d ? !o.lit : o.lit;
        c.drawRect(Rect.fromLTWH(x - L(0.04), y - Y(0.05), L(0.08), Y(0.1)), fill('#ffffff'));
        c.drawRect(Rect.fromLTWH(x - L(0.033), y - Y(0.042), L(0.066), Y(0.084)), fill(lit ? '#ffd54f' : '#263238'));
        c.drawRect(Rect.fromLTWH(x - L(0.003), y - Y(0.042), L(0.006), Y(0.084)), fill('#ffffff'));
        c.drawRect(Rect.fromLTWH(x - L(0.033), y - L(0.003), L(0.066), L(0.006)), fill('#ffffff'));
      case 'wreath':
        c.drawCircle(
            Offset(x, y),
            L(0.02),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = L(0.01)
              ..color = _hex('#2e7d32'));
        c.drawCircle(Offset(x, y + L(0.02)), L(0.008), fill('#e53935'));
      case 'chimney':
        c.drawRect(Rect.fromLTWH(x - L(0.025), y - Y(0.06), L(0.05), Y(0.12)), fill(col!));
        c.drawRect(Rect.fromLTWH(x - L(0.03), y - Y(0.07), L(0.06), Y(0.025)), fill('#ffffff'));
      case 'treestar':
        c.drawPath(_star(x, y, L(0.035), 5), fill(col!));
      case 'orn':
        c.drawCircle(Offset(x, y), L(0.016), fill(col!));
        c.drawCircle(Offset(x - L(0.005), y - L(0.005)), L(0.005), fill(const Color(0x99FFFFFF)));
      case 'gift':
        final s = L(o.s);
        c.drawRect(Rect.fromLTWH(x - s / 2, y - s / 2, s, s), fill(col!));
        final rb = fill(o.ribbon!);
        c.drawRect(Rect.fromLTWH(x - s * 0.08, y - s / 2, s * 0.16, s), rb);
        c.drawRect(Rect.fromLTWH(x - s / 2, y - s * 0.08, s, s * 0.16), rb);
        c.drawOval(Rect.fromCenter(center: Offset(x - s * 0.15, y - s * 0.58), width: s * 0.3, height: s * 0.18), rb);
        c.drawOval(Rect.fromCenter(center: Offset(x + s * 0.15, y - s * 0.58), width: s * 0.3, height: s * 0.18), rb);
      case 'hat':
        c.drawRect(Rect.fromLTWH(x - L(0.03), y + L(0.012), L(0.06), L(0.01)), fill(col!));
        c.drawRect(Rect.fromLTWH(x - L(0.02), y - L(0.022), L(0.04), L(0.036)), fill(col));
      case 'nose':
        c.drawPath(
            Path()
              ..moveTo(x - L(0.008), y - L(0.006))
              ..lineTo(x + L(0.025), y)
              ..lineTo(x - L(0.008), y + L(0.006))
              ..close(),
            fill('#ff7043'));
      case 'scarf':
        c.drawRect(Rect.fromLTWH(x - L(0.04), y - L(0.009), L(0.08), L(0.018)), fill(col!));
        c.drawRect(Rect.fromLTWH(x + L(0.012), y, L(0.016), L(0.045)), fill(col));
      case 'btn':
        c.drawCircle(Offset(x, y), L(0.008), fill('#263238'));
      case 'cane':
        final r = L(0.012);
        final path = Path()
          ..moveTo(x + r, y + Y(0.07))
          ..lineTo(x + r, y - Y(0.02))
          ..arcTo(Rect.fromCircle(center: Offset(x, y - Y(0.02)), radius: r), 0, -math.pi, false);
        c.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeWidth = L(0.014)
              ..color = _hex('#ffffff'));
        final red = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = L(0.007)
          ..color = _hex('#e53935');
        final dash = L(0.01);
        for (final m in path.computeMetrics()) {
          for (var t = 0.0; t < m.length; t += dash * 2) {
            c.drawPath(m.extractPath(t, math.min(m.length, t + dash)), red);
          }
        }
    }
  }
}

class _SpotPainter extends CustomPainter {
  _SpotPainter(this.g, this.font) : super(repaint: g.ctx.frame);
  final SpotDiffGame g;
  final TextStyle font;

  @override
  void paint(Canvas canvas, Size size) {
    g._layout(size);
    final l = g.logic;
    final now = g.ctx.elapsed;
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF0D2244));
    if (l.pics.isEmpty) return;
    for (var i = 0; i < 2; i++) {
      final p = l.pics[i];
      final pic = g._pictures[i];
      if (pic != null) {
        canvas.save();
        canvas.translate(p.x, p.y);
        canvas.drawPicture(pic);
        canvas.restore();
      }
      canvas.drawRect(
          Rect.fromLTWH(p.x - 1, p.y - 1, p.w + 2, p.h + 2),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = const Color(0xFFFFFFFF));
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(p.x, p.y, p.w, p.h));
      for (final d in l.diffs) {
        if (!d.found) continue;
        final k = math.min(1.0, (now - d.t0) / 0.35), r = math.max(20, d.r * p.w) * (0.6 + 0.4 * k);
        canvas.drawCircle(
            Offset(p.x + d.x * p.w, p.y + d.y * p.h),
            r,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.5
              ..color = const Color(0xFF00E676));
      }
      final h = l.hint;
      if (h != null && now < h.until) {
        final hd = l.diffs[h.idx], ph = 0.5 + 0.5 * math.sin(now * 12);
        final c = Offset(p.x + hd.x * p.w, p.y + hd.y * p.h), hr = l.hitR(hd, p) * (1 + 0.15 * ph);
        canvas.drawCircle(c, hr, Paint()..color = Color.fromRGBO(255, 230, 0, 0.22 + 0.2 * ph));
        canvas.drawCircle(
            c,
            hr,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 5
              ..color = Color.fromRGBO(255, 214, 0, 0.6 + 0.4 * ph));
      }
      canvas.restore();
    }
    for (final m in l.marks) {
      final p = l.pics[m.pic], a = 1 - (now - m.t0) / 0.6;
      if (a <= 0) continue;
      final x = p.x + m.nx * p.w, y = p.y + m.ny * p.h;
      const s = 12.0;
      final pen = Paint()
        ..strokeWidth = 4
        ..color = Color.fromRGBO(255, 60, 60, a.clamp(0.0, 1.0));
      canvas.drawLine(Offset(x - s, y - s), Offset(x + s, y + s), pen);
      canvas.drawLine(Offset(x + s, y - s), Offset(x - s, y + s), pen);
    }
    _bar(canvas, size, now);
  }

  void _bar(Canvas canvas, Size size, double now) {
    final l = g.logic;
    final big = g.ctx.bigTouch;
    final top = size.height - l.barH;
    canvas.drawRect(Rect.fromLTWH(0, top, size.width, l.barH), Paint()..color = const Color(0x59000000));
    final cy = top + l.barH / 2;
    final foundSt = font.copyWith(fontSize: big ? 20 : 18, fontWeight: FontWeight.w700, color: const Color(0xFFFFFFFF));
    final foundTxt = '찾음 ${l.found} / ${l.n}';
    final fw = g.sprites.measure(foundTxt, foundSt);
    g.sprites.drawText(canvas, foundTxt, Offset(10 + fw / 2, cy), foundSt);
    double right = size.width - 10;
    if (l.hintVisible) {
      final r = g.hintRect(font);
      right = r.left - 8;
      final age = g._hintReadyAt >= 0 ? now - g._hintReadyAt : 9.0;
      final pop = age < 1.0 && !g.ctx.lowFx ? 1 + 0.15 * math.sin((age % 0.5) / 0.5 * math.pi) : 1.0;
      canvas.save();
      canvas.translate(r.center.dx, r.center.dy);
      canvas.scale(pop);
      final rr = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: r.width, height: r.height), Radius.circular(r.height / 2));
      final on = l.hintEnabled;
      canvas.drawRRect(rr, Paint()..color = on ? const Color(0xFFFFD23F) : const Color(0xFF6C7488));
      g.sprites.drawText(canvas, g._hintLabel, Offset.zero,
          font.copyWith(fontSize: big ? 18 : 16, fontWeight: FontWeight.w700, color: on ? const Color(0xFF3A2A00) : const Color(0xFFCCCCDD)));
      canvas.restore();
    }
    if (l.message.isNotEmpty) {
      final left = 10 + fw + 8;
      final st = font.copyWith(fontSize: 15, color: const Color(0xFFFFE27A));
      final avail = right - left;
      if (avail > 20) {
        var msg = l.message;
        while (msg.isNotEmpty && g.sprites.measure(msg, st) > avail) {
          msg = msg.characters.skipLast(2).toString();
          msg = '$msg…';
          if (msg.length <= 2) break;
        }
        canvas.save();
        canvas.clipRect(Rect.fromLTWH(left, top, avail, l.barH));
        g.sprites.drawText(canvas, msg, Offset(left + avail / 2, cy), st);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_SpotPainter old) => old.g != g;
}
