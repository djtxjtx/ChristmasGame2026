/// 크리스마스 보석 팡 — 판·규칙·점수·입력 처리 (화면과 분리된 순수 로직).
///
/// legacy games/jewel_pop/game.js 를 한 줄씩 옮겼다. 같은 난수 열·같은 시각·같은 터치 좌표면 legacy 와
/// 같은 결과가 나온다 (test/equivalence_test.dart 가 legacy JS 실행 결과와 비교).
///
/// 점수: 한 번 터질 때 (터진 장식 수 × 10 × 연쇄 단계(최대 4)), 이동 1번당 최대 120점.
/// 제한 시간이 끝나면 종료(마지막 이동의 연쇄는 끝까지 터진 뒤 종료).
/// hint=1 이면 5초 동안 손을 대지 않을 때 바꿀 수 있는 두 장식이 깜빡깜빡.
library;

import 'rng.dart';

class Piece {
  Piece(this.t, this.x, this.y);
  int t;
  double x, y, vy = 0, s = 1;
  bool clearing = false;
}

class Floater {
  Floater(this.x, this.y, this.text);
  final double x, y;
  double t = 0;
  final String text;
}

class Spark {
  Spark(this.x, this.y, this.vx, this.vy, this.c);
  double x, y, vx, vy, t = 0;
  final int c;
}

class _Ptr {
  _Ptr(this.id, this.x, this.y, this.cell);
  final int id;
  final double x, y;
  final int cell;
  bool done = false;
}

/// parseInt + 범위 (legacy clampInt)
int _clampInt(Object? v, int lo, int hi, int d) {
  int? n;
  if (v is num) n = v.isFinite ? v.truncate() : null;
  n ??= d;
  return n < lo ? lo : (n > hi ? hi : n);
}

class JewelSim {
  JewelSim({
    required Map<String, dynamic> settings,
    required this.rnd,
    required this.now,
    required int levelNum,
    this.lowFx = false,
    this.isPaused,
    this.onHud,
    this.onVibrate,
    this.onComplete,
  }) {
    n = _clampInt(settings['grid_size'], 6, 8, 7);
    k = _clampInt(settings['kinds'], 4, 6, 5);
    timeLimit = _clampInt(settings['time_limit'], 20, 300, 60);
    hint = _clampInt(settings['hint'], 0, 1, levelNum <= 2 ? 1 : 0) == 1;
  }

  static const swapT = 0.16, clearT = 0.22, fallV0 = 5.0, fallA = 60.0, shuffleT = 0.5;
  static const pts = 10, maxLv = 4, moveCap = 120;
  static const hintSec = 5.0, blinkHz = 2.5;

  final Rnd rnd;
  final double Function() now;
  final bool lowFx;
  final bool Function()? isPaused;
  final void Function()? onHud;
  final void Function(int ms)? onVibrate;
  final void Function()? onComplete;

  late final int n, k, timeLimit;
  late final bool hint;

  /// 칸 크기(px) — 화면이 정한다 (밀기 판정 cs*0.35, 터치 위치 → 칸).
  double cs = 40;

  List<Piece?> grid = [];
  String phase = 'idle';
  double phaseT = 0;
  int swapA = -1, swapB = -1, level = 0, moveGained = 0;
  int score = 0, moves = 0, bestCombo = 0, pieces = 0;
  int selected = -1;
  bool timeUp = false, ended = false;
  final List<Floater> floaters = [];
  final List<Spark> sparks = [];
  double hintT = 0, hintStart = 0;
  List<int>? hintMove;
  String msg = '', comboText = '';
  double msgT = 0, comboAt = -1;
  _Ptr? _ptr;
  bool initialMatch = false;
  int initialMoves = 0;

  bool get _paused => isPaused?.call() ?? false;
  bool get pointerDown => _ptr != null;

  int _rnd(int m) => rndInt(rnd, m);
  int idx(int r, int c) => r * n + c;

  // ---------------- 판 로직 ----------------
  int _typeAt(List<int> t, int r, int c) => (r < 0 || c < 0 || r >= n || c >= n) ? -1 : t[idx(r, c)];

  bool runAt(List<int> types, int r, int c) {
    final t = types[idx(r, c)];
    if (t < 0) return false;
    var a = 1;
    for (var i = c - 1; _typeAt(types, r, i) == t; i--) {
      a++;
    }
    for (var i = c + 1; _typeAt(types, r, i) == t; i++) {
      a++;
    }
    if (a >= 3) return true;
    a = 1;
    for (var i = r - 1; _typeAt(types, i, c) == t; i--) {
      a++;
    }
    for (var i = r + 1; _typeAt(types, i, c) == t; i++) {
      a++;
    }
    return a >= 3;
  }

  List<int> types() => [for (final p in grid) p?.t ?? -1];

  bool _swapWouldMatch(List<int> t, int a, int b) {
    if (t[a] == t[b]) return false;
    var tmp = t[a];
    t[a] = t[b];
    t[b] = tmp;
    final ok = runAt(t, a ~/ n, a % n) || runAt(t, b ~/ n, b % n);
    tmp = t[a];
    t[a] = t[b];
    t[b] = tmp;
    return ok;
  }

  List<List<int>> allMoves(List<int> t) {
    final list = <List<int>>[];
    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        final a = idx(r, c);
        if (c + 1 < n && _swapWouldMatch(t, a, a + 1)) list.add([a, a + 1]);
        if (r + 1 < n && _swapWouldMatch(t, a, a + n)) list.add([a, a + n]);
      }
    }
    return list;
  }

  bool hasAnyMatch(List<int> t) {
    for (var i = 0; i < n * n; i++) {
      if (runAt(t, i ~/ n, i % n)) return true;
    }
    return false;
  }

  List<int> _randomTypes() {
    final t = List<int>.filled(n * n, -1);
    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        int v;
        var guard = 0;
        do {
          v = _rnd(k);
          guard++;
        } while (guard < 50 &&
            ((c >= 2 && t[idx(r, c - 1)] == v && t[idx(r, c - 2)] == v) || (r >= 2 && t[idx(r - 1, c)] == v && t[idx(r - 2, c)] == v)));
        t[idx(r, c)] = v;
      }
    }
    return t;
  }

  /// 시작 판: 이미 맞춰진 줄이 없고, 바꿀 수 있는 곳이 적어도 1개
  List<int> _goodTypes() {
    for (var tries = 0; tries < 2000; tries++) {
      final t = _randomTypes();
      if (!hasAnyMatch(t) && allMoves(t).isNotEmpty) return t;
    }
    return _patternTypes();
  }

  List<int> _patternTypes() {
    final t = List<int>.filled(n * n, 0);
    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        t[idx(r, c)] = ((c + 2 * r) % k + k) % k;
      }
    }
    if (hasAnyMatch(t) || allMoves(t).isEmpty) {
      for (var r = 0; r < n; r++) {
        for (var c = 0; c < n; c++) {
          t[idx(r, c)] = ((c ~/ 2) + r) % 2 == 0 ? (c + r) % k : (c + r + 1) % k;
        }
      }
    }
    return t;
  }

  List<int> _shuffledTypes(List<int> t) {
    for (var tries = 0; tries < 200; tries++) {
      final u = List<int>.of(t);
      for (var i = u.length - 1; i > 0; i--) {
        final j = _rnd(i + 1);
        final x = u[i];
        u[i] = u[j];
        u[j] = x;
      }
      if (!hasAnyMatch(u) && allMoves(u).isNotEmpty) return u;
    }
    return _goodTypes();
  }

  /// legacy load(): 새 판
  void newBoard() {
    final t = _goodTypes();
    grid = [for (var i = 0; i < t.length; i++) Piece(t[i], (i % n).toDouble(), (i ~/ n).toDouble())];
    initialMatch = hasAnyMatch(types());
    initialMoves = allMoves(types()).length;
  }

  List<int>? _findMatches() {
    final t = types();
    final set = <int>[];
    for (var i = 0; i < n * n; i++) {
      if (t[i] >= 0 && runAt(t, i ~/ n, i % n)) set.add(i);
    }
    return set.isEmpty ? null : set;
  }

  // ---------------- 진행 ----------------
  void trySwap(int a, int b) {
    if (phase != 'idle' || timeUp || ended || _paused) return;
    if (a < 0 || b < 0 || a >= n * n || b >= n * n) return;
    final ra = a ~/ n, rb = b ~/ n;
    if ((ra - rb).abs() + (a % n - b % n).abs() != 1) return;
    selected = -1;
    final t = grid[a];
    grid[a] = grid[b];
    grid[b] = t;
    swapA = a;
    swapB = b;
    phase = 'swap';
    phaseT = 0;
    onVibrate?.call(10);
  }

  void _startClear(List<int> set) {
    var cnt = 0;
    double sx = 0, sy = 0;
    for (final k in set) {
      grid[k]!.clearing = true;
      cnt++;
      sx += k % n;
      sy += k ~/ n;
    }
    final raw = cnt * pts * (level < maxLv ? level : maxLv);
    final room = moveCap - moveGained;
    final add = raw < room ? (raw < 0 ? 0 : raw) : (room < 0 ? 0 : room);
    moveGained += add;
    score += add;
    pieces += cnt;
    if (level > bestCombo) bestCombo = level;
    onHud?.call();
    if (!lowFx || level > 1) floaters.add(Floater(sx / cnt + 0.5, sy / cnt + 0.5, '+$add${level > 1 ? '  $level콤보!' : ''}'));
    if (!lowFx) {
      for (final k in set) {
        for (var j = 0; j < 3; j++) {
          final vx = (rnd() - 0.5) * 6;
          final vy = (rnd() - 0.8) * 6;
          sparks.add(Spark(k % n + 0.5, (k ~/ n) + 0.5, vx, vy, grid[k]!.t));
        }
      }
    }
    if (level > 1) {
      comboText = '$level 콤보!';
      comboAt = now();
    }
    phase = 'clear';
    phaseT = 0;
    if (level > 1) onVibrate?.call(15);
  }

  void _collapse() {
    for (var c = 0; c < n; c++) {
      var write = n - 1;
      for (var r = n - 1; r >= 0; r--) {
        final p = grid[idx(r, c)];
        if (p != null && !p.clearing) {
          grid[idx(r, c)] = null;
          grid[idx(write, c)] = p;
          p.x = c.toDouble();
          write--;
        } else {
          grid[idx(r, c)] = null;
        }
      }
      final missing = write + 1;
      for (var r = write; r >= 0; r--) {
        grid[idx(r, c)] = Piece(_rnd(k), c.toDouble(), (r - missing).toDouble());
      }
    }
    for (var i = 0; i < n * n; i++) {
      grid[i]!.vy = grid[i]!.y < (i ~/ n) ? fallV0 : 0;
    }
    phase = 'fall';
    phaseT = 0;
  }

  void _settle() {
    phase = 'idle';
    comboText = '';
    if (timeUp) {
      _finish();
      return;
    }
    if (allMoves(types()).isEmpty) {
      final u = _shuffledTypes(types());
      for (var i = 0; i < grid.length; i++) {
        grid[i]!.t = u[i];
        grid[i]!.s = 0.2;
      }
      phase = 'shuffle';
      phaseT = 0;
      msg = '움직일 곳이 없어서 섞었어요!';
      msgT = 1.4;
    }
  }

  /// legacy step(dt) — 매 프레임.
  void step(double dt) {
    if (ended) return;
    final left = timeLimit - now();
    if (left <= 0 && !timeUp) {
      timeUp = true;
      selected = -1;
      if (phase == 'idle') {
        _finish();
        return;
      }
    }
    phaseT += dt;
    if (phase == 'swap' || phase == 'back') {
      final kk = phaseT / swapT < 1 ? phaseT / swapT : 1.0;
      final e = kk * kk * (3 - 2 * kk);
      final a = grid[swapA]!, b = grid[swapB]!;
      final ar = swapA ~/ n, ac = swapA % n, br = swapB ~/ n, bc = swapB % n;
      a.x = bc + (ac - bc) * e;
      a.y = br + (ar - br) * e;
      b.x = ac + (bc - ac) * e;
      b.y = ar + (br - ar) * e;
      if (kk >= 1) {
        if (phase == 'swap') {
          final m = _findMatches();
          if (m != null) {
            moves++;
            level = 1;
            moveGained = 0;
            _startClear(m);
          } else {
            final t = grid[swapA];
            grid[swapA] = grid[swapB];
            grid[swapB] = t;
            phase = 'back';
            phaseT = 0;
            onVibrate?.call(40);
          }
        } else {
          phase = 'idle';
          // [legacy 버그 수정] 되돌아가는 중(틀린 이동)에 시간이 끝나면 legacy 는 여기서 idle 로만 바뀌고
          // finish() 를 부르지 않아 게임이 영원히 끝나지 않았다(결과 제출 안 됨). → 바로 끝낸다.
          if (timeUp) _finish();
        }
      }
    } else if (phase == 'clear') {
      final s = 1 - phaseT / clearT > 0 ? 1 - phaseT / clearT : 0.0;
      for (var i = 0; i < n * n; i++) {
        if (grid[i] != null && grid[i]!.clearing) grid[i]!.s = s;
      }
      if (phaseT >= clearT) _collapse();
    } else if (phase == 'fall') {
      var moving = false;
      for (var i = 0; i < n * n; i++) {
        final p = grid[i]!;
        final row = i ~/ n;
        if (p.y < row) {
          p.vy += fallA * dt;
          p.y += p.vy * dt;
          if (p.y >= row) {
            p.y = row.toDouble();
            p.vy = 0;
          } else {
            moving = true;
          }
        }
      }
      if (!moving) {
        final m2 = _findMatches();
        if (m2 != null) {
          level++;
          _startClear(m2);
        } else {
          _settle();
        }
      }
    } else if (phase == 'shuffle') {
      for (var i = 0; i < n * n; i++) {
        final v = 0.2 + phaseT / shuffleT * 0.8;
        grid[i]!.s = v < 1 ? v : 1;
      }
      if (phaseT >= shuffleT) {
        for (var i = 0; i < n * n; i++) {
          grid[i]!.s = 1;
        }
        phase = 'idle';
        if (timeUp) _finish(); // [legacy 버그 수정] 섞는 중에 시간이 끝난 경우도 같은 멈춤
      }
    } else if (phase == 'idle') {
      hintT += dt;
      if (hint && hintT >= hintSec && hintMove == null && !timeUp && _ptr == null) {
        final hm = allMoves(types());
        hintMove = hm.isNotEmpty ? hm[_rnd(hm.length)] : null;
        hintStart = hintT;
      }
    }
    if (phase != 'idle') {
      hintT = 0;
      hintMove = null;
    }
    for (var i = floaters.length - 1; i >= 0; i--) {
      floaters[i].t += dt;
      if (floaters[i].t > 0.8) floaters.removeAt(i);
    }
    for (var i = sparks.length - 1; i >= 0; i--) {
      final sp = sparks[i];
      sp.t += dt;
      sp.vy += 12 * dt;
      sp.x += sp.vx * dt;
      sp.y += sp.vy * dt;
      if (sp.t > 0.5) sparks.removeAt(i);
    }
    if (msgT > 0) msgT -= dt;
  }

  void _finish() {
    if (ended) return;
    ended = true;
    onComplete?.call();
  }

  bool get blinkOn => hintMove != null && ((hintT - hintStart) * blinkHz * 2).floor() % 2 == 0;

  double get timeLeft => timeLimit - now();

  // ---------------- 터치 입력 (판 왼쪽 위 기준 px) ----------------
  int cellAt(double x, double y) {
    final c = (x / cs).floor(), row = (y / cs).floor();
    if (c < 0 || row < 0 || c >= n || row >= n) return -1;
    return idx(row, c);
  }

  /// [primary]: 다른 손가락이 눌려 있지 않은 첫 손가락 (legacy e.isPrimary)
  void down(int id, double x, double y, {bool primary = true}) {
    if (_ptr != null && !primary) return; // 두 번째 손가락은 무시
    _ptr = null;
    if (ended || _paused) return;
    hintT = 0;
    hintMove = null;
    final cell = cellAt(x, y);
    if (cell < 0) return;
    _ptr = _Ptr(id, x, y, cell);
  }

  void move(int id, double x, double y) {
    final p = _ptr;
    if (p == null || id != p.id) return;
    if (p.done) return;
    final dx = x - p.x, dy = y - p.y;
    if ((dx.abs() > dy.abs() ? dx.abs() : dy.abs()) < cs * 0.35) return;
    p.done = true;
    final r = p.cell ~/ n, c = p.cell % n;
    var tr = r, tc = c;
    if (dx.abs() > dy.abs()) {
      tc += dx > 0 ? 1 : -1;
    } else {
      tr += dy > 0 ? 1 : -1;
    }
    if (tr < 0 || tc < 0 || tr >= n || tc >= n) return;
    trySwap(p.cell, idx(tr, tc));
  }

  /// [cancel]: pointercancel (legacy onUp 의 e.type !== 'pointerup')
  void up(int id, {bool cancel = false}) {
    final p = _ptr;
    if (p == null || id != p.id) return;
    _ptr = null;
    if (p.done || cancel || phase != 'idle' || timeUp || ended || _paused) return;
    final cell = p.cell;
    if (selected >= 0 && selected != cell) {
      final sr = selected ~/ n, sc = selected % n, r = cell ~/ n, c = cell % n;
      if ((sr - r).abs() + (sc - c).abs() == 1) {
        trySwap(selected, cell);
        return;
      }
    }
    selected = selected == cell ? -1 : cell;
  }

  /// legacy pause()/resume(): 누르고 있던 손가락 기록 버림
  void dropPointer() => _ptr = null;

  void end() => ended = true;

  /// legacy submit()
  Map<String, int> result() => {
        'score': score < 0 ? 0 : score,
        'moves': moves < 1000 ? moves : 1000,
        'best_combo': bestCombo < 60 ? bestCombo : 60,
        'pieces': pieces < 30000 ? pieces : 30000,
      };

  /// 자동 테스트용: 가능한 이동과 바로 터지는 장식 수 (legacy __jewel_popDebug.moves)
  List<(int, int, int)> movesWithCount() {
    final t = types();
    return [
      for (final m in allMoves(t))
        () {
          final u = List<int>.of(t);
          final x = u[m[0]];
          u[m[0]] = u[m[1]];
          u[m[1]] = x;
          var c = 0;
          for (var i = 0; i < n * n; i++) {
            if (runAt(u, i ~/ n, i % n)) c++;
          }
          return (m[0], m[1], c);
        }(),
    ];
  }
}
