/// 장난꾸러기 요정 잡기 — 게임 규칙 (그림·Flutter 와 무관한 순수 계산).
///
/// legacy games/elf_tap/game.js 의 구멍 배치(layoutHoles)·나오는 순서(nextType 주머니)·spawn·터치 판정(onDown)·
/// update()·결과를 줄 단위로 옮겼다.
/// 점수: 요정 하나 = 10 + round(10 × (1 − 반응시간/보이는시간)) (최대 20점), 산타를 누르면 −20점 (0점 미만 없음).
library;

import 'dart:math' as math;

import 'js.dart';

class ElfHole {
  ElfHole(this.x, this.y, this.hx, this.hy, this.rx, this.ry, this.er, this.cx, this.cy, this.cw, this.ch);

  /// 요정이 서는 자리(x, y), 구멍 입구 중심(hx, hy), 구멍 반지름, 요정 반지름(er), 칸(cx, cy, cw, ch).
  final double x, y, hx, hy, rx, ry, er, cx, cy, cw, ch;
}

class ElfTarget {
  ElfTarget(this.type, this.x, this.y, this.r, this.hole, this.born, this.life);
  final String type; // elf | santa
  double x, y, r;
  final int hole;
  final double born, life;
}

class ElfLogic {
  ElfLogic({required Map<String, dynamic> settings, required this.random, this.onHit}) {
    final s = settings;
    time = jsOr(sNum(s, 'time_limit'), 30);
    spawnSec = jsMax(0.4, jsOr(sNum(s, 'spawn_sec'), 1));
    show = jsMax(0.6, jsOr(sNum(s, 'show_sec'), 1.5));
    decoy = jsMin(0.5, jsMax(0, !s.containsKey('decoy_ratio') ? 0.2 : jsOr(sNum(s, 'decoy_ratio'), 0)));
    final hc = sInt(s, 'hole_cols'), hr = sInt(s, 'hole_rows'), mx = sInt(s, 'max_at_once');
    cols = math.max(2, math.min(4, hc == 0 ? 3 : hc));
    rows = math.max(2, math.min(5, hr == 0 ? 3 : hr));
    maxAtOnce = math.max(1, math.min(2, mx == 0 ? 1 : mx));
  }

  static const basePts = 10, bonusPts = 10, decoyPts = 20;
  static const minHitR = 32.0;

  final double Function() random;

  /// 눌렀을 때 (대상, 점수 변화) — 그림 효과·진동용.
  final void Function(ElfTarget t, int pts)? onHit;

  late final double time, spawnSec, show, decoy;
  late final int cols, rows, maxAtOnce;

  double w = 0, h = 0, size = 40;
  final List<ElfHole> holes = [];
  final List<ElfTarget> targets = [];
  final List<String> _bag = [];
  double spawnAcc = 0, rtSum = 0, shake = 0;
  int lastHole = -1, score = 0, caught = 0, missed = 0, wrong = 0, maxElves = 0;
  bool ended = false;

  /// legacy resize() (그림 전용 배경 제외).
  void resize(double width, double height) {
    if (width <= 0 || height <= 0) return;
    w = width;
    h = height;
    size = jsMax(30, jsMin(46, w * 0.11));
    _layoutHoles();
    for (final t in targets) {
      final h0 = holes[t.hole];
      t
        ..x = h0.x
        ..y = h0.y
        ..r = h0.er;
    }
  }

  void _layoutHoles() {
    holes.clear();
    const top = 8.0;
    final bottom = jsMax(10, h * 0.04), cw = w / cols, ch = (h - top - bottom) / rows;
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final rx = jsMin(jsMin(cw * 0.42, ch * 0.5), 90), ry = jsMax(16, rx * 0.36);
        final x = (c + 0.5) * cw, y = top + (r + 0.66) * ch;
        holes.add(ElfHole(x, y - rx * 0.55, x, y, rx, ry, jsMin(jsMin(rx * 0.8, ch * 0.34), 62), c * cw, top + r * ch, cw, ch));
      }
    }
  }

  String _nextType() {
    if (_bag.isEmpty) {
      final nd = jsRound(10 * decoy);
      for (var i = 0; i < 10; i++) {
        _bag.add(i < nd ? 'santa' : 'elf');
      }
      for (var k = _bag.length - 1; k > 0; k--) {
        final j = (random() * (k + 1)).floor();
        final t = _bag[k];
        _bag[k] = _bag[j];
        _bag[j] = t;
      }
    }
    return _bag.removeLast();
  }

  void _spawn(double el) {
    final freeH = <int>[];
    for (var hi = 0; hi < holes.length; hi++) {
      var used = false;
      for (final t in targets) {
        if (t.hole == hi) used = true;
      }
      if (!used && (hi != lastHole || holes.length < 3)) freeH.add(hi);
    }
    if (freeH.isEmpty) return;
    final hp = freeH[(random() * freeH.length).floor()];
    final hh = holes[hp];
    final tp = _nextType();
    lastHole = hp;
    targets.add(ElfTarget(tp, hh.x, hh.y, hh.er, hp, el, tp == 'santa' ? show * 1.4 : show));
    var ne = 0;
    for (final q in targets) {
      if (q.type == 'elf') ne++;
    }
    maxElves = math.max(maxElves, ne);
  }

  /// legacy onDown — 게임 영역 좌표 (x, y). 칸 안 어디를 눌러도 그 칸의 요정을 잡는다.
  void tap(double x, double y, double el) {
    if (ended) return;
    var best = -1;
    var bd = 1e9;
    for (var i = 0; i < targets.length; i++) {
      final t = targets[i];
      var d = jsHypot(t.x - x, t.y - y);
      final hitR = jsMax(minHitR, t.r * 1.15);
      final hb = holes[t.hole];
      if (x >= hb.cx && x < hb.cx + hb.cw && y >= hb.cy && y < hb.cy + hb.ch) d = jsMin(d, hitR);
      if (d <= hitR && d < bd) {
        bd = d;
        best = i;
      }
    }
    if (best < 0) return;
    final hit = targets.removeAt(best);
    if (hit.type == 'elf') {
      final rt = jsMax(0, el - hit.born);
      final pts = basePts + jsRound(bonusPts * jsMax(0, 1 - rt / show));
      score += pts;
      caught++;
      rtSum += rt;
      onHit?.call(hit, pts);
    } else {
      score = math.max(0, score - decoyPts);
      wrong++;
      shake = 0.3;
      onHit?.call(hit, -decoyPts);
    }
  }

  /// 한 프레임 (legacy update). 끝났으면 true.
  bool update(double dt, double el) {
    if (ended || w == 0) return ended;
    final left = time - el;
    spawnAcc += dt;
    if (spawnAcc >= spawnSec && left > 0.4) {
      if (targets.length >= maxAtOnce) {
        spawnAcc = jsMin(spawnAcc, spawnSec - 0.25);
      } else {
        spawnAcc -= spawnSec;
        _spawn(el);
      }
    }
    for (var i = targets.length - 1; i >= 0; i--) {
      final t = targets[i];
      if (el - t.born >= t.life) {
        targets.removeAt(i);
        if (t.type == 'elf') missed++;
      }
    }
    if (shake > 0) shake = jsMax(0, shake - dt);
    if (left <= 0) ended = true;
    return ended;
  }

  /// legacy submit().
  Map<String, int> result() => {
        'score': math.max(0, score),
        'caught': caught,
        'missed': missed,
        'wrong': wrong,
        'avg_reaction_ms': caught > 0 ? math.min(4000, jsRound(rtSum / caught * 1000)) : 0,
      };
}
