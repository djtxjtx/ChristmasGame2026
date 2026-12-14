/// 크리스마스 다른 그림 찾기 — 게임 규칙 (장면 생성·배치·터치 판정·힌트·점수).
///
/// legacy games/spot_diff/game.js 의 mulberry32 시드 장면 생성(generate), 그림 배치(layout), onDown·onHint·tick·
/// currentScore 를 줄 단위로 옮겼다. 같은 시드면 legacy 와 같은 장면·같은 다른 곳이 나온다.
/// 점수 = 700×(찾은 수/전체) + (모두 찾으면) 300×(남은 시간/제한 시간) − 틀린 터치×감점 − 힌트×감점 (0~1000)
library;

import 'dart:math' as math;

import 'js.dart';

/// mulberry32 (legacy game.js 와 같은 수열). dart2js(웹)에서도 32bit 곱이 정확하도록 16bit 로 나눠 곱한다.
class Mulberry32 {
  Mulberry32(int seed) : _a = seed & 0xffffffff;
  int _a;

  static int imul(int a, int b) {
    final ah = (a >> 16) & 0xffff, al = a & 0xffff;
    final bh = (b >> 16) & 0xffff, bl = b & 0xffff;
    return ((al * bl) + ((((ah * bl + al * bh) & 0xffff) << 16) & 0xffffffff)) & 0xffffffff;
  }

  double next() {
    _a = (_a + 0x6D2B79F5) & 0xffffffff;
    final a = _a;
    var t = imul(a ^ (a >> 15), 1 | a);
    t = ((t + imul(t ^ (t >> 7), 61 | t)) & 0xffffffff) ^ t;
    return ((t ^ (t >> 14)) & 0xffffffff) / 4294967296;
  }
}

const _orn = ['#e53935', '#ffd54f', '#42a5f5', '#ab47bc', '#eceff1', '#ff8a65'];
const _gift = ['#e53935', '#1e88e5', '#43a047', '#8e24aa', '#fb8c00', '#f06292'];
const _house = ['#b5651d', '#c0392b', '#6d8fb3', '#8d6e63'];
const _hat = ['#212121', '#c62828', '#1565c0', '#2e7d32'];
const _praise = ['찾았어요! ✨', '잘했어요! 🎄', '정답! ⭐'];

/// 그림 속 물건 하나 (정규화 좌표: x 는 가로, y 는 세로 기준 0..1, 크기 r 은 가로 기준).
class SpotObj {
  SpotObj(this.kind, this.x, this.y, this.r, this.mode, this.small, {this.color, this.alt, this.lit = false, this.s = 0, this.ribbon});
  final String kind, mode; // mode: remove | color | lit
  final double x, y, r, s;
  final bool small, lit;
  final String? color, alt, ribbon;
  bool isDiff = false;
}

class SpotScene {
  late bool houseLeft;
  late double hx, tx;
  late String houseColor, roof;
  final List<List<double>> flakes = [];
  late ({double x, double yb, double ym, double yh, double rb, double rm, double rh}) snowman;
}

class SpotDiffItem {
  SpotDiffItem(this.x, this.y, this.r, this.kind);
  final double x, y, r;
  final String kind;
  bool found = false;
  double t0 = 0;
}

class SpotPic {
  SpotPic(this.x, this.y, this.w, this.h);
  final double x, y, w, h;
  bool contains(double px, double py) => px >= x && px <= x + w && py >= y && py <= y + h;
}

class SpotMark {
  SpotMark(this.nx, this.ny, this.pic, this.t0);
  final double nx, ny, t0;
  final int pic;
}

class SpotLogic {
  SpotLogic({required Map<String, dynamic> settings, required this.big, required int seed, required this.random, this.onFound, this.onWrong})
      : _rng = Mulberry32(seed) {
    final s = settings;
    time = jsMax(5, jsOr(sNum(s, 'time_limit'), 90));
    n = jsMax(1, jsMin(8, jsOr(sNum(s, 'diff_count'), 5))).toInt();
    penalty = jsOr(sNum(s, 'wrong_penalty'), 0);
    final hintOn = s['hint_on'] == null ? 1 : (jsOr(sNum(s, 'hint_on'), 0) != 0 ? 1 : 0);
    hintMax = hintOn == 1 ? jsMax(0, jsOr(sNum(s, 'hint_count'), 0)).toInt() : 0;
    hintCost = jsOr(sNum(s, 'hint_cost'), 0);
    hintDelay = s['hint_delay'] != null ? jsMax(0, sNum(s, 'hint_delay')) : 20;
    objMax = math.max(4, jsRound(jsOr(sNum(s, 'objects'), 99)));
    objScale = jsMax(0.8, jsMin(1.6, jsOr(sNum(s, 'obj_scale'), 1)));
    smallDiffs = jsOr(sNum(s, 'small_diffs'), 0) != 0;
    hitMin = big ? 32 : 26;
    barH = big ? 84 : 60;
    _generate();
    message = '다른 곳 $n개를 찾아요!';
  }

  static const aspect = 4 / 3, ys = aspect, hintGlow = 1.0, wrongLock = 0.7;

  final bool big;
  final Mulberry32 _rng;

  /// 힌트 위치 고르기용 난수 (legacy Math.random). 게임에서는 ctx.random.next.
  final double Function() random;
  final void Function()? onFound, onWrong;

  late final double time, penalty, hintCost, hintDelay, objScale, hitMin, barH;
  late int n;
  late final int hintMax, objMax;
  late final bool smallDiffs;

  final scene = SpotScene();
  List<SpotObj> objs = [];
  List<SpotDiffItem> diffs = [];
  int diffCopy = 1;

  List<SpotPic> pics = const [];
  double cw = 0, ch = 0;
  int found = 0, wrong = 0, hintsUsed = 0;
  double finishLeft = 0, lockUntil = 0, completeAt = -1, msgUntil = 0;
  bool allFound = false, ended = false, hintReady = false;
  final List<SpotMark> marks = [];
  ({int idx, double until})? hint;
  String message = '';

  // ---------------- 장면 생성 ----------------
  double _rr(double a, double b) => a + _rng.next() * (b - a);
  T _pick<T>(List<T> arr) => arr[(_rng.next() * arr.length).floor()];
  String _pickOther(List<String> arr, String v) => _pick(arr.where((x) => x != v).toList());

  void _add(SpotObj o) => objs.add(o);

  void _generate() {
    objs = [];
    final houseLeft = _rng.next() < 0.5;
    final hx = houseLeft ? _rr(0.05, 0.09) : _rr(0.61, 0.65);
    final tx = houseLeft ? _rr(0.74, 0.78) : _rr(0.22, 0.26);
    scene
      ..houseLeft = houseLeft
      ..hx = hx
      ..tx = tx
      ..houseColor = _pick(_house)
      ..roof = _pick(const ['#5d4037', '#37474f', '#7b1f1f']);
    for (var i = 0; i < 28; i++) {
      final a = _rng.next(), b = _rng.next(), c = _rr(0.003, 0.008);
      scene.flakes.add([a, b, c]);
    }
    _add(SpotObj('moon', houseLeft ? hx + _rr(0.05, 0.2) : hx + _rr(0.05, 0.25), 0.1, 0.045, 'remove', false, color: '#fff3b0'));
    var tries = 0, stars = 0;
    while (stars < 6 && tries++ < 200) {
      final sx = _rr(0.05, 0.95), sy = _rr(0.04, 0.22);
      var ok = true;
      for (final o in objs) {
        if (jsHypot(o.x - sx, (o.y - sy) / ys) < 0.1) ok = false;
      }
      if ((sx - tx).abs() < 0.09) ok = false;
      if (!ok) continue;
      _add(SpotObj('star', sx, sy, 0.022, 'remove', true, color: '#fff59d'));
      stars++;
    }
    _add(SpotObj('window', hx + 0.068, 0.495, 0.045, 'lit', false, lit: true));
    _add(SpotObj('window', hx + 0.232, 0.495, 0.045, 'lit', false, lit: true));
    _add(SpotObj('wreath', hx + 0.15, 0.6, 0.032, 'remove', false));
    _add(SpotObj('chimney', hx + (_rng.next() < 0.5 ? 0.07 : 0.23), 0.3, 0.035, 'color', false, color: '#8d4a3a', alt: '#455a64'));
    _add(SpotObj('treestar', tx, 0.155, 0.04, 'color', false, color: '#ffd600', alt: '#e53935'));
    const ornSpots = [
      [0.0, 0.3], [-0.05, 0.42], [0.06, 0.45], [-0.09, 0.6], [0.03, 0.62], [0.1, 0.68], //
    ];
    for (final p in ornSpots) {
      final c = _pick(_orn);
      final x = tx + p[0] + _rr(-0.012, 0.012);
      final y = p[1] + _rr(-0.015, 0.015);
      _add(SpotObj('orn', x, y, 0.022, 'color', true, color: c, alt: _pickOther(_orn, c)));
    }
    for (final (k, off) in [-0.1, 0.1].indexed) {
      final c = _pick(_gift);
      final x = tx + off + _rr(-0.01, 0.01);
      final y = 0.855 + k * 0.025;
      final s = _rr(0.07, 0.085);
      final alt = _pickOther(_gift, c);
      final ribbon = _pick(const ['#ffd54f', '#ffffff', '#c62828']);
      _add(SpotObj('gift', x, y, 0.045, 'color', false, s: s, color: c, alt: alt, ribbon: ribbon));
    }
    final smx = 0.5 + _rr(-0.03, 0.03), base = 0.9;
    const rb = 0.065, rm = 0.047, rh = 0.034;
    final yb = base - rb * ys, ym = yb - (rb + rm * 0.8) * ys, yh = ym - (rm + rh * 0.8) * ys;
    final hatC = _pick(_hat);
    scene.snowman = (x: smx, yb: yb, ym: ym, yh: yh, rb: rb, rm: rm, rh: rh);
    _add(SpotObj('hat', smx, yh - rh * 1.4 * ys, 0.04, 'color', false, color: hatC, alt: _pickOther(_hat, hatC)));
    _add(SpotObj('nose', smx + 0.012, yh + 0.004, 0.02, 'remove', true));
    final scC = _pick(const ['#e53935', '#1e88e5', '#43a047']);
    _add(SpotObj('scarf', smx, ym - rm * 0.75 * ys, 0.04, 'color', false,
        color: scC, alt: _pickOther(const ['#e53935', '#1e88e5', '#43a047', '#fdd835'], scC)));
    _add(SpotObj('btn', smx, ym + rm * 0.25 * ys, 0.015, 'remove', true));
    _add(SpotObj('btn', smx, yb - rb * 0.2 * ys, 0.015, 'remove', true));
    final cx = houseLeft ? _rr(0.39, 0.41) : _rr(0.59, 0.61);
    _add(SpotObj('cane', cx, 0.83, 0.04, 'remove', false));

    // 물건 수 줄이기(저학년): 큰 물건을 먼저 남기고 나머지는 그리지 않는다
    if (objs.length > objMax) {
      final bigO = objs.where((o) => !o.small).toList(), sm = objs.where((o) => o.small).toList();
      List<SpotObj> shuf(List<SpotObj> arr) {
        for (var a = arr.length - 1; a > 0; a--) {
          final b = (_rng.next() * (a + 1)).floor();
          final t = arr[a];
          arr[a] = arr[b];
          arr[b] = t;
        }
        return arr;
      }

      final order = smallDiffs ? shuf(objs.toList()) : [...shuf(bigO), ...shuf(sm)];
      final keep = order.sublist(0, objMax).toSet();
      objs = objs.where(keep.contains).toList();
    }
    // 다른 곳 고르기: 서로 충분히 떨어진 것들
    var cands = objs.where((o) => smallDiffs ? true : !o.small).toList();
    var minD = 0.14;
    var chosen = <SpotObj>[];
    for (var attempt = 0; attempt < 60 && chosen.length < n; attempt++) {
      final pool = cands.toList();
      for (var a = pool.length - 1; a > 0; a--) {
        final b = (_rng.next() * (a + 1)).floor();
        final t = pool[a];
        pool[a] = pool[b];
        pool[b] = t;
      }
      chosen = [];
      for (final o in pool) {
        if (chosen.length >= n) continue;
        var far = true;
        for (final q in chosen) {
          if (jsHypot(q.x - o.x, (q.y - o.y) / ys) < minD) {
            far = false;
            break;
          }
        }
        if (far) chosen.add(o);
      }
      if (chosen.length < n && attempt % 10 == 9) {
        minD -= 0.015;
        if (minD < 0.08) cands = objs;
      }
    }
    n = chosen.length;
    diffs = [
      for (final o in chosen) SpotDiffItem(o.x, o.y, jsMax(o.r * objScale, 0.055), o.kind),
    ];
    for (final o in chosen) {
      o.isDiff = true;
    }
    diffCopy = _rng.next() < 0.5 ? 0 : 1;
  }

  // ---------------- 배치 ----------------
  /// legacy layout(): 게임 영역 [w]×[h] (아래 막대 barH 제외) 에서 두 그림 자리.
  void layout(double w, double h) {
    final W = w, H = h - barH;
    if (W < 10 || H < 10) return;
    cw = W;
    ch = H;
    const pad = 8.0, gap = 8.0;
    final stackW = jsMin(W - 2 * pad, ((H - 2 * pad - gap) / 2) * aspect);
    final sideW = jsMin((W - 2 * pad - gap) / 2, (H - 2 * pad) * aspect);
    final side = sideW > stackW * 1.05;
    if (side) {
      final pw = sideW.floorToDouble(), ph = (pw / aspect).floorToDouble();
      final x0 = jsRound((W - (pw * 2 + gap)) / 2).toDouble(), y0 = jsRound((H - ph) / 2).toDouble();
      pics = [SpotPic(x0, y0, pw, ph), SpotPic(x0 + pw + gap, y0, pw, ph)];
    } else {
      final pw = stackW.floorToDouble(), ph = (pw / aspect).floorToDouble();
      final x1 = jsRound((W - pw) / 2).toDouble(), y1 = jsRound((H - (ph * 2 + gap)) / 2).toDouble();
      pics = [SpotPic(x1, y1, pw, ph), SpotPic(x1, y1 + ph + gap, pw, ph)];
    }
  }

  double hitR(SpotDiffItem d, SpotPic p) => jsMax(hitMin, d.r * p.w);

  void _setMsg(String t, double now) {
    message = t;
    msgUntil = now + 1.6;
  }

  // ---------------- 입력 ----------------
  /// legacy onDown — 게임 영역 좌표.
  void tap(double x, double y, double now) {
    if (ended || allFound || pics.isEmpty) return;
    if (now < lockUntil) return;
    var pi = -1;
    for (var i = 0; i < 2; i++) {
      if (pics[i].contains(x, y)) pi = i;
    }
    if (pi < 0) return;
    final pp = pics[pi], nx = (x - pp.x) / pp.w, ny = (y - pp.y) / pp.h;
    var best = -1;
    var bestD = 1e9;
    for (var k = 0; k < diffs.length; k++) {
      final d = diffs[k];
      if (d.found) continue;
      final dist = jsHypot((nx - d.x) * pp.w, (ny - d.y) * pp.h);
      if (dist <= hitR(d, pp) && dist < bestD) {
        best = k;
        bestD = dist;
      }
    }
    if (best >= 0) {
      final d = diffs[best];
      d.found = true;
      d.t0 = now;
      found++;
      if (hint != null && hint!.idx == best) hint = null;
      onFound?.call();
      _setMsg(found < n ? _pick(_praise) : '모두 찾았어요! 🎉', now);
      if (found >= n) {
        allFound = true;
        finishLeft = jsMax(0, time - now);
        completeAt = now + 0.9;
      }
    } else {
      wrong++;
      lockUntil = now + wrongLock;
      marks.add(SpotMark(nx, ny, pi, now));
      onWrong?.call();
      _setMsg(penalty != 0 ? '앗, 거기는 같아요! −${_num(penalty)}' : '앗, 거기는 같아요!', now);
    }
  }

  static String _num(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  /// 힌트 버튼이 보이는가 (legacy hintBtn.hidden 의 반대).
  bool get hintVisible => hintMax > 0 && hintReady;

  /// 힌트 버튼을 누를 수 있는가 (legacy hintBtn.disabled 의 반대).
  bool get hintEnabled => hintMax - hintsUsed > 0 && !allFound;

  /// legacy onHint.
  void useHint(double now) {
    if (ended || allFound || hintsUsed >= hintMax) return;
    if (now < hintDelay) return;
    if (hint != null && now < hint!.until) return;
    final left = <int>[];
    for (var k = 0; k < diffs.length; k++) {
      if (!diffs[k].found) left.add(k);
    }
    if (left.isEmpty) return;
    hintsUsed++;
    hint = (idx: left[(random() * left.length).floor()], until: now + hintGlow);
    _setMsg('💡 반짝이는 곳을 잘 봐요!', now);
  }

  int get score {
    final s = 700 * found / n + (allFound ? 300 * finishLeft / time : 0) - wrong * penalty - hintsUsed * hintCost;
    return math.max(0, math.min(1000, jsRound(s)));
  }

  /// legacy tick(). 끝났으면 true.
  bool update(double now) {
    if (ended) return true;
    final left = time - now;
    if (msgUntil != 0 && now > msgUntil) {
      msgUntil = 0;
      message = '';
    }
    if (!hintReady && now >= hintDelay && !allFound) {
      hintReady = true;
      if (hintMax > 0 && hintsUsed < hintMax) _setMsg('💡 힌트를 쓸 수 있어요', now);
    }
    if (marks.isNotEmpty && now - marks.first.t0 > 0.65) marks.removeWhere((m) => now - m.t0 > 0.65);
    if (hint != null && now >= hint!.until) hint = null;
    if (completeAt >= 0 && now >= completeAt) {
      completeAt = -1;
      ended = true;
      return true;
    }
    if (!allFound && left <= 0) {
      _setMsg('시간이 끝났어요!', now);
      ended = true;
    }
    return ended;
  }

  /// HUD 남은 시간 (다 찾으면 그때 남은 시간에서 멈춤).
  double hudTime(double now) => allFound ? finishLeft : time - now;

  /// legacy submit().
  Map<String, int> result() => {'score': score, 'found': found, 'wrong': math.min(1000, wrong), 'hints': hintsUsed};
}
