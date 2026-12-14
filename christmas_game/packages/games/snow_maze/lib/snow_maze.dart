/// 눈꽃 미로 탈출 (snow_maze) — legacy games/snow_maze/game.js 의 Flutter 판.
///
/// 매번 새로 만들어지는 미로에서 열쇠를 모두 찾고 선물을 모아 출구로 탈출한다.
/// 이동: 미로를 스와이프(갈림길까지 쭉) + 아래 방향 버튼(한 칸, 꾹 누르면 반복).
/// 규칙·점수는 [MazeLogic] (lib/src/logic.dart) — legacy 와 같은 계산.
library;

import 'dart:math' as math;

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';

import 'src/emoji_sprites.dart';
import 'src/logic.dart';

MiniGame createGame() => SnowMazeGame();

class _Flake {
  _Flake(this.x, this.y, this.v, this.r);
  double x, y;
  final double v, r;
}

class SnowMazeGame extends MiniGame {
  late GameContext ctx;
  late MazeLogic logic;
  late EmojiSprites sprites;
  late math.Random _fxRandom;
  final List<_Flake> _flakes = [];
  void Function()? _stopLoop, _offResize;
  MazeLayout? _lay;
  Path? _walls;
  bool _downInMaze = false;
  String _hudKey = '';
  int _lastT = -1;

  /// 버튼 순서 (legacy: 왼쪽·위·아래·오른쪽)
  static const padDirs = ['left', 'up', 'down', 'right'];

  @override
  Future<void> load(GameContext ctx) async {
    this.ctx = ctx;
    _fxRandom = math.Random(ctx.random.seed ^ 0x5bd1e995);
    logic = MazeLogic(
      settings: ctx.settings,
      big: ctx.bigTouch,
      random: ctx.random.next,
      onBump: () => ctx.vibrate(15),
      onItem: (it) {
        ctx.vibrate(it == 'key' ? 40 : 25);
        ctx.sound.play(it == 'key' ? Sfx.combo : Sfx.good);
      },
      onEscape: () {
        ctx.vibrate(80);
        ctx.sound.play(Sfx.win);
      },
    );
    sprites = EmojiSprites(ctx.asset('emoji/'));
    sprites.load(const ['🔑', '🎁', '🚪', '🔒', '⛄', '🎉', '👆', '✨']);
    _resize(ctx.size);
    _offResize = ctx.onResize(_resize);
    ctx.hud(score: 0, time: logic.time);
    _updateHud();
    ctx.setDebugTargets(_botTargets);
  }

  MazeLayout get lay => _lay ?? logic.layout(ctx.width, ctx.height);

  void _resize(Size s) {
    if (s.width <= 0 || s.height <= 0) return;
    final l = _lay = logic.layout(s.width, s.height);
    final p = Path();
    final c = l.cell;
    for (var y = 0; y < logic.rows; y++) {
      for (var x = 0; x < logic.cols; x++) {
        final o = logic.open[logic.idx(x, y)], X = l.ox + x * c, Y = l.oy + y * c;
        if (o & 1 == 0) _seg(p, X, Y, X + c, Y);
        if (o & 8 == 0) _seg(p, X, Y, X, Y + c);
        if (x == logic.cols - 1 && o & 2 == 0) _seg(p, X + c, Y, X + c, Y + c);
        if (y == logic.rows - 1 && o & 4 == 0) _seg(p, X, Y + c, X + c, Y + c);
      }
    }
    _walls = p;
    _flakes.clear();
    final nf = ctx.lowFx ? 0 : 24;
    for (var i = 0; i < nf; i++) {
      _flakes.add(_Flake(_fxRandom.nextDouble() * s.width, _fxRandom.nextDouble() * l.areaH, 10 + _fxRandom.nextDouble() * 20,
          1 + _fxRandom.nextDouble() * 1.5));
    }
  }

  static void _seg(Path p, double x1, double y1, double x2, double y2) => p
    ..moveTo(x1, y1)
    ..lineTo(x2, y2);

  /// 방향 버튼 영역 (legacy .sm-pad: 아래 padH, 버튼 4개 flex, 간격 8px, 안쪽 여백 8px·좌우 10px(큰 터치 8px)).
  List<Rect> buttonRects() {
    final l = lay;
    final side = ctx.bigTouch ? 8.0 : 10.0, gap = 8.0;
    final bw = (l.w - side * 2 - gap * 3) / 4;
    final top = l.areaH + 8, bh = l.padH - 16;
    return [for (var i = 0; i < 4; i++) Rect.fromLTWH(side + i * (bw + gap), top, bw, bh)];
  }

  /// 자동 테스트: 다음 목표(가까운 선물 → 열쇠 → 출구)로 가는 방향 버튼.
  List<Offset> _botTargets() {
    if (logic.moving || logic.escaped || logic.ended) return const [];
    final cur = logic.idx(logic.px, logic.py);
    final n = logic.cols * logic.rows;
    final prev = List<int>.filled(n, -2)..[cur] = -1;
    final q = [cur];
    for (var h = 0; h < q.length; h++) {
      final c = q[h];
      for (final d in mazeDirs.values) {
        if (logic.open[c] & d[2] != 0) {
          final nn = c + d[0] + d[1] * logic.cols;
          if (prev[nn] == -2) {
            prev[nn] = c;
            q.add(nn);
          }
        }
      }
    }
    List<int> pathTo(int g) => [for (var c = g; c != -1; c = prev[c]) c].reversed.toList();
    int? goal;
    final gifts = logic.items.entries.where((e) => e.value == 'gift').map((e) => (e.key, pathTo(e.key).length)).where((e) => e.$2 <= 5).toList()
      ..sort((a, b) => a.$2 - b.$2);
    if (gifts.isNotEmpty) {
      goal = gifts.first.$1;
    } else if (!logic.hasKey) {
      final keys = logic.items.entries.where((e) => e.value == 'key').map((e) => (e.key, pathTo(e.key).length)).toList()
        ..sort((a, b) => a.$2 - b.$2);
      goal = keys.isEmpty ? null : keys.first.$1;
    }
    goal ??= logic.exitCell;
    final p = pathTo(goal);
    if (p.length < 2) return const [];
    final dx = p[1] % logic.cols - p[0] % logic.cols, dy = p[1] ~/ logic.cols - p[0] ~/ logic.cols;
    final dir = mazeDirs.entries.firstWhere((e) => e.value[0] == dx && e.value[1] == dy).key;
    return [buttonRects()[padDirs.indexOf(dir)].center];
  }

  void _updateHud() {
    final t = logic.hudText;
    if (t != _hudKey) {
      _hudKey = t;
      ctx.hud(score: logic.score, text: t);
    }
  }

  @override
  void start() {
    _stopLoop = ctx.loop(_update);
  }

  void _update(double dt) {
    final el = ctx.elapsed;
    final done = logic.update(dt, el);
    _updateHud();
    final h = lay.areaH;
    for (final f in _flakes) {
      f.y += f.v * dt;
      if (f.y > h) {
        f.y = -3;
        f.x = _fxRandom.nextDouble() * lay.w;
      }
    }
    final shown = logic.escaped ? logic.timeLeft : logic.time - el;
    final lt = math.max(0.0, shown).ceil();
    if (lt != _lastT) {
      _lastT = lt;
      ctx.hud(time: shown);
    }
    if (done) {
      final r = logic.result();
      ctx.finish(r['score']!, {for (final k in ['gifts', 'keys', 'has_key', 'escaped', 'time_left']) k: r[k]!});
    }
  }

  void _down(Offset p) {
    if (ctx.isPaused || logic.ended) return;
    _downInMaze = p.dy < lay.areaH;
    if (_downInMaze) return;
    final rs = buttonRects();
    for (var i = 0; i < 4; i++) {
      // 버튼 사이 틈을 눌러도 가까운 버튼으로 (터치 영역 넓히기)
      if (rs[i].inflate(4).contains(p)) {
        logic.buttonDown(padDirs[i], 1, ctx.elapsed);
        return;
      }
    }
  }

  void _up(Offset p) => logic.buttonUp(1);

  void _swipe(SwipeDir d) {
    if (!_downInMaze || ctx.isPaused) return;
    logic.swipe(d.name, ctx.elapsed);
  }

  @override
  void pause() => logic.buttonUp();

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
    _flakes.clear();
  }

  @override
  Widget build(BuildContext context) {
    final font = DefaultTextStyle.of(context).style;
    return GameTouchArea(
      enabled: () => ctx.isPlaying,
      minSwipe: 20,
      onDown: _down,
      onUp: _up,
      onSwipe: _swipe,
      child: CustomPaint(painter: _MazePainter(this, font), size: Size.infinite),
    );
  }
}

class _MazePainter extends CustomPainter {
  _MazePainter(this.g, this.font) : super(repaint: g.ctx.frame);
  final SnowMazeGame g;
  final TextStyle font;

  @override
  void paint(Canvas canvas, Size size) {
    final logic = g.logic;
    final l = g.lay;
    final el = g.ctx.elapsed;
    final c = l.cell, cols = logic.cols, rows = logic.rows;
    final area = Rect.fromLTWH(0, 0, size.width, l.areaH);
    canvas.drawRect(
        area,
        Paint()
          ..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF16325C), Color(0xFF2B5A8C)])
              .createShader(area));
    canvas.drawRect(Rect.fromLTWH(l.ox, l.oy, c * cols, c * rows), Paint()..color = const Color(0xFFDCEEFF));
    canvas.drawRect(Rect.fromLTWH(l.ox + 2, l.oy + 2, c - 4, c - 4), Paint()..color = const Color(0x5950C878));
    if (g._walls != null) {
      canvas.drawPath(
          g._walls!,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = math.max(2, (c * 0.14).roundToDouble())
            ..color = const Color(0xFF2F6FB3));
    }
    Offset center(int cell) => Offset(l.ox + (cell % cols + 0.5) * c, l.oy + (cell ~/ cols + 0.5) * c);
    final bob = math.sin(el * 4) * c * 0.04;
    final hp = logic.hintPath;
    if (hp != null && el < logic.hintUntil) {
      final pulse = 0.55 + 0.45 * math.sin(el * 8);
      final dot = Paint()..color = Color.fromRGBO(255, 200, 40, pulse);
      for (var i = 1; i < hp.length; i++) {
        canvas.drawCircle(center(hp[i]), math.max(3, c * 0.12), dot);
      }
    }
    for (final e in logic.items.entries) {
      final p = center(e.key);
      if (e.value == 'key') {
        if (!g.ctx.lowFx) canvas.drawCircle(p, c * 0.45, Paint()..color = const Color(0x59FFD740));
        g.sprites.draw(canvas, '🔑', p + Offset(0, bob), c * 0.7);
      } else {
        g.sprites.draw(canvas, '🎁', p + Offset(0, bob), c * 0.68);
      }
    }
    final ex = center(logic.exitCell);
    canvas.drawRect(Rect.fromCenter(center: ex, width: c - 4, height: c - 4),
        Paint()..color = logic.hasKey ? const Color(0x8C50DC78) : const Color(0x59E65050));
    g.sprites.draw(canvas, logic.hasKey ? '🚪' : '🔒', ex, c * 0.68);
    final t = math.min(1.0, logic.moveT);
    final cx = logic.fromX + (logic.px - logic.fromX) * t, cy = logic.fromY + (logic.py - logic.fromY) * t;
    g.sprites.draw(canvas, '⛄', Offset(l.ox + (cx + 0.5) * c, l.oy + (cy + 0.5) * c), c * 0.8);
    final fp = Paint()..color = const Color(0xCCFFFFFF);
    for (final f in g._flakes) {
      canvas.drawRect(Rect.fromLTWH(f.x, f.y, f.r, f.r), fp);
    }
    String? msg;
    double fs = 18, bh = 34;
    if (el < logic.msgUntil && logic.msgText.isNotEmpty) {
      msg = logic.msgText;
    } else if (el < 4) {
      msg = '👆 미로를 쓱 밀거나 아래 버튼을 눌러요';
      fs = 16;
      bh = 30;
    }
    if (msg != null) {
      final st = font.copyWith(fontSize: fs, fontWeight: FontWeight.bold, color: const Color(0xFFFFFFFF));
      final tw = math.min(size.width - 8, g.sprites.measure(msg, st) + 24);
      canvas.drawRect(Rect.fromLTWH((size.width - tw) / 2, 8, tw, bh), Paint()..color = const Color(0x99000000));
      g.sprites.drawText(canvas, msg, Offset(size.width / 2, 8 + bh / 2), st);
    }
    // 방향 버튼 판
    canvas.drawRect(Rect.fromLTWH(0, l.areaH, size.width, l.padH), Paint()..color = const Color(0xD9081428));
    final rs = g.buttonRects();
    final held = logic.heldDir;
    for (var i = 0; i < 4; i++) {
      final on = held == SnowMazeGame.padDirs[i];
      final r = rs[i];
      final rr = RRect.fromRectAndRadius(r, Radius.circular(g.ctx.bigTouch ? 16 : 14));
      if (!on) canvas.drawRRect(rr.shift(const Offset(0, 4)), Paint()..color = const Color(0xFF6D93BF));
      final face = on ? rr.shift(const Offset(0, 3)) : rr;
      canvas.drawRRect(
          face,
          Paint()
            ..shader = LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: on ? const [Color(0xFFD9EBFF), Color(0xFFA9C8EC)] : const [Color(0xFFF4F9FF), Color(0xFFC9DEF5)])
                .createShader(r));
      _arrow(canvas, face.center, (g.ctx.bigTouch ? 32 : 26) * 0.42, SnowMazeGame.padDirs[i]);
    }
  }

  void _arrow(Canvas c, Offset o, double s, String dir) {
    final a = switch (dir) { 'up' => -math.pi / 2, 'down' => math.pi / 2, 'left' => math.pi, _ => 0.0 };
    final p = Path();
    for (var i = 0; i < 3; i++) {
      final t = a + i * 2 * math.pi / 3;
      final pt = o + Offset(math.cos(t), math.sin(t)) * s;
      i == 0 ? p.moveTo(pt.dx, pt.dy) : p.lineTo(pt.dx, pt.dy);
    }
    c.drawPath(p..close(), Paint()..color = const Color(0xFF1D4F8A));
  }

  @override
  bool shouldRepaint(_MazePainter old) => old.g != g;
}
