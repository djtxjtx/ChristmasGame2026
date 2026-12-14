/// 눈꽃 미로 탈출 — 게임 규칙 (그림·Flutter 와 무관한 순수 계산).
///
/// legacy games/snow_maze/game.js 의 미로 만들기(generate·bfs·build), 이동(tryStep·arrive·스와이프 미끄러짐·버튼 꾹 누르기),
/// 길 안내(pathToNext), 점수를 줄 단위로 옮겼다.
/// 점수 = 선물 × 50 + 찾은 열쇠 × 50 + (탈출 시 300 + 남은 시간(초, 내림) × 3).
library;

import 'dart:math' as math;

import 'js.dart';

/// 방향: dx, dy, 내 쪽 비트, 반대쪽 비트 (legacy DIRS)
const mazeDirs = <String, List<int>>{
  'up': [0, -1, 1, 4],
  'right': [1, 0, 2, 8],
  'down': [0, 1, 4, 1],
  'left': [-1, 0, 8, 2],
};
const mazeDirList = ['up', 'right', 'down', 'left'];

class _Held {
  _Held(this.dir, this.pid, this.next);
  final String dir;
  final int pid;
  double next;
}

/// 화면 배치 (legacy resize()).
class MazeLayout {
  MazeLayout(this.w, this.h, this.padH, this.cell, this.ox, this.oy);
  final double w, h, padH, cell, ox, oy;
  double get areaH => h - padH;
}

class MazeLogic {
  MazeLogic({required Map<String, dynamic> settings, required this.big, required this.random, this.onBump, this.onItem, this.onEscape}) {
    final s = settings;
    final c = sInt(s, 'maze_cols'), r = sInt(s, 'maze_rows'), k = sInt(s, 'keys');
    cols = math.max(5, math.min(13, c == 0 ? 7 : c));
    rows = math.max(5, math.min(17, r == 0 ? 9 : r));
    numGifts = math.max(0, math.min(6, sInt(s, 'gifts')));
    time = jsOr(sNum(s, 'time_limit'), 90);
    numKeys = math.max(1, math.min(3, k == 0 ? 1 : k));
    hint = !s.containsKey('hint_on')
        ? jsMax(0, jsOr(sNum(s, 'hint_sec'), 0))
        : (jsOr(sNum(s, 'hint_on'), 0) != 0 ? jsMax(3, jsOr(sNum(s, 'hint_sec'), 12)) : 0);
    exitCell = cols * rows - 1;
    _build();
  }

  static const giftPts = 50, keyPts = 50, escapePts = 300, timePts = 3, speed = 8;
  static const hintShowSec = 3.0;

  final bool big;
  final double Function() random;
  final void Function()? onBump;
  final void Function(String item)? onItem;
  final void Function()? onEscape;

  late final int cols, rows, numGifts, exitCell;
  late final double time, hint;
  late int numKeys;

  List<int> open = const [];
  final Map<int, String> items = {};
  List<int> keyCells = [];

  int px = 0, py = 0, fromX = 0, fromY = 0;
  double moveT = 1;
  bool moving = false;
  String? slideDir, pendingSwipe;
  final List<String> queue = [];
  String lastDir = 'down';
  _Held? _held;
  int gifts = 0, keysFound = 0;
  bool hasKey = false, escaped = false, ended = false;
  double timeLeft = 0, endAt = 0, lastProgress = 0, hintUntil = 0, msgUntil = 0;
  List<int>? hintPath;
  String msgText = '';
  double _el = 0;

  int idx(int x, int y) => y * cols + x;

  // ---------------- 미로 만들기 (반복형 깊이 우선 탐색) ----------------
  List<int> _generate() {
    final n = cols * rows;
    final o = List<int>.filled(n, 0);
    final vis = List<bool>.filled(n, false);
    final st = <int>[0];
    vis[0] = true;
    while (st.isNotEmpty) {
      final c = st.last, x = c % cols, y = c ~/ cols;
      final nb = <(int, List<int>)>[];
      for (var i = 0; i < 4; i++) {
        final d = mazeDirs[mazeDirList[i]]!;
        final nx = x + d[0], ny = y + d[1];
        if (nx >= 0 && ny >= 0 && nx < cols && ny < rows && !vis[idx(nx, ny)]) nb.add((idx(nx, ny), d));
      }
      if (nb.isEmpty) {
        st.removeLast();
        continue;
      }
      final pick = nb[(random() * nb.length).floor()];
      o[c] |= pick.$2[2];
      o[pick.$1] |= pick.$2[3];
      vis[pick.$1] = true;
      st.add(pick.$1);
    }
    return o;
  }

  List<int> bfs(List<int> o, int s) {
    final n = cols * rows;
    final dist = List<int>.filled(n, -1);
    final q = <int>[s];
    var h = 0;
    dist[s] = 0;
    while (h < q.length) {
      final c = q[h++];
      for (var i = 0; i < 4; i++) {
        final d = mazeDirs[mazeDirList[i]]!;
        if (o[c] & d[2] != 0) {
          final nn = c + d[0] + d[1] * cols;
          if (dist[nn] < 0) {
            dist[nn] = dist[c] + 1;
            q.add(nn);
          }
        }
      }
    }
    return dist;
  }

  void _build() {
    final n = cols * rows;
    ({List<int> o, List<int> a, List<int> b, int mx})? best;
    for (var tries = 0; tries < 20; tries++) {
      final o = _generate(), a = bfs(o, 0), b = bfs(o, exitCell);
      var mx = 0;
      for (var k = 1; k < n - 1; k++) {
        mx = math.max(mx, a[k] + b[k]);
      }
      if (best == null || mx > best.mx) best = (o: o, a: a, b: b, mx: mx);
      if (mx >= n * 0.6) break;
    }
    final bb = best!;
    open = bb.o;
    final cands = <int>[];
    for (var j = 1; j < n - 1; j++) {
      if (bb.a[j] + bb.b[j] >= bb.mx * 0.85) cands.add(j);
    }
    var bestMin = 0;
    for (final j2 in cands) {
      bestMin = math.max(bestMin, math.min(bb.a[j2], bb.b[j2]));
    }
    final mids = cands.where((j2) => math.min(bb.a[j2], bb.b[j2]) >= bestMin - 1).toList();
    keyCells = [mids[(random() * mids.length).floor()]];
    final dists = [bb.a, bb.b, bfs(open, keyCells[0])];
    while (keyCells.length < numKeys) {
      final scored = <(int, int)>[];
      for (var q = 1; q < n - 1; q++) {
        if (keyCells.contains(q)) continue;
        var md = 1000000000;
        for (final dd in dists) {
          md = math.min(md, dd[q]);
        }
        scored.add((md, q));
      }
      if (scored.isEmpty) break;
      // legacy: Array.sort((u, v) => v[0] - u[0]) — 안정 정렬 (같은 값은 원래 순서 = 칸 번호 순)
      scored.sort((u, v) => v.$1 != u.$1 ? v.$1 - u.$1 : u.$2 - v.$2);
      final top = scored.sublist(0, math.min(3, scored.length)).where((u) => u.$1 >= scored[0].$1 - 1).toList();
      final kc = top[(random() * top.length).floor()].$2;
      keyCells.add(kc);
      dists.add(bfs(open, kc));
    }
    numKeys = keyCells.length;
    items.clear();
    for (final kc in keyCells) {
      items[kc] = 'key';
    }
    final free = <int>[];
    for (var f = 1; f < n - 1; f++) {
      if (!items.containsKey(f) && bb.a[f] >= 3) free.add(f);
    }
    for (var k = 0; k < numGifts && free.isNotEmpty; k++) {
      final p = free.removeAt((random() * free.length).floor());
      items[p] = 'gift';
    }
  }

  // ---------------- 배치 ----------------
  MazeLayout layout(double w, double h) {
    final padH = big
        ? math.max(84, math.min(100, jsRound(h * 0.14))).toDouble()
        : math.max(68, math.min(92, jsRound(h * 0.13))).toDouble();
    final areaH = h - padH;
    final cell = jsMin((w - 12) / cols, (areaH - 12) / rows).floorToDouble();
    final ox = jsRound((w - cell * cols) / 2).toDouble(), oy = jsRound((areaH - cell * rows) / 2).toDouble();
    return MazeLayout(w, h, padH, cell, ox, oy);
  }

  // ---------------- 이동 ----------------
  bool canMove(int x, int y, String dir) => open[idx(x, y)] & mazeDirs[dir]![2] != 0;
  int openCount(int c) {
    var k = 0;
    for (var i = 0; i < 4; i++) {
      if (open[c] & mazeDirs[mazeDirList[i]]![2] != 0) k++;
    }
    return k;
  }

  bool _tryStep(String dir) {
    if (escaped || ended) return false;
    if (moving) {
      if (queue.length < 3) queue.add(dir);
      return false;
    }
    if (!canMove(px, py, dir)) {
      if (slideDir == null) onBump?.call();
      return false;
    }
    final d = mazeDirs[dir]!;
    fromX = px;
    fromY = py;
    px += d[0];
    py += d[1];
    moveT = 0;
    moving = true;
    lastDir = dir;
    return true;
  }

  void _showMsg(String t, [double sec = 1.6]) {
    msgText = t;
    msgUntil = _el + sec;
  }

  void _arrive() {
    final c = idx(px, py);
    final it = items[c];
    var stop = false;
    if (it == 'gift') {
      items.remove(c);
      gifts++;
      onItem?.call('gift');
      _showMsg('🎁 선물 +$giftPts');
      stop = true;
    } else if (it == 'key') {
      items.remove(c);
      keysFound++;
      hasKey = keysFound >= numKeys;
      onItem?.call('key');
      stop = true;
      _showMsg(hasKey ? '🔑 열쇠를 모두 찾았어요! 출구로 가요' : '🔑 열쇠 $keysFound/$numKeys — 하나 더 찾아요');
    }
    if (it != null) {
      lastProgress = _el;
      hintUntil = 0;
    }
    if (c == exitCell) {
      stop = true;
      if (hasKey) {
        escaped = true;
        slideDir = null;
        pendingSwipe = null;
        queue.clear();
        timeLeft = jsMax(0, time - _el).floorToDouble();
        _showMsg('🎉 탈출 성공!', 5);
        endAt = _el + 0.9;
        onEscape?.call();
      } else {
        _showMsg(numKeys > 1 ? '🔒 열쇠 $numKeys개를 모두 찾아야 해요!' : '🔒 열쇠를 먼저 찾아야 해요!');
      }
    }
    if (escaped) return;
    if (pendingSwipe != null) {
      final sd = pendingSwipe!;
      pendingSwipe = null;
      slideDir = sd;
      if (!_tryStep(sd)) slideDir = null;
      return;
    }
    if (slideDir != null) {
      if (stop || openCount(c) != 2) {
        slideDir = null;
      } else {
        final back = mazeDirs[lastDir]!;
        String? next;
        for (var i = 0; i < 4; i++) {
          final dn = mazeDirList[i], dd = mazeDirs[dn]!;
          if (open[c] & dd[2] != 0 && !(dd[0] == -back[0] && dd[1] == -back[1])) next = dn;
        }
        slideDir = next;
        if (next != null) {
          _tryStep(next);
          return;
        }
      }
    }
    if (queue.isNotEmpty) _tryStep(queue.removeAt(0));
  }

  // ---------------- 입력 ----------------
  /// 스와이프 (legacy onSwipe).
  void swipe(String dir, double el) {
    _el = el;
    if (ended || escaped) return;
    _held = null;
    queue.clear();
    if (moving) {
      slideDir = null;
      pendingSwipe = dir;
      return;
    }
    slideDir = dir;
    if (!_tryStep(dir)) slideDir = null;
  }

  /// 방향 버튼 누름 (legacy btnDown).
  void buttonDown(String dir, int pid, double el) {
    _el = el;
    if (ended || escaped) return;
    if (_held != null && _held!.pid != pid) return;
    slideDir = null;
    pendingSwipe = null;
    _held = _Held(dir, pid, el + 0.3);
    _tryStep(dir);
  }

  /// 방향 버튼 뗌 (legacy btnUp). pid 가 null 이면 무조건 (일시정지).
  void buttonUp([int? pid]) {
    if (_held != null && (pid == null || _held!.pid == pid)) _held = null;
  }

  String? get heldDir => _held?.dir;

  // ---------------- 길 안내 ----------------
  List<int>? pathToNext() {
    final n = cols * rows, s0 = idx(px, py);
    final prev = List<int>.filled(n, -2);
    final q = <int>[s0];
    var h = 0, goal = -1;
    prev[s0] = -1;
    while (h < q.length) {
      final c = q[h++];
      if (hasKey ? c == exitCell : items[c] == 'key') {
        goal = c;
        break;
      }
      for (var i = 0; i < 4; i++) {
        final d = mazeDirs[mazeDirList[i]]!;
        if (open[c] & d[2] != 0) {
          final nn = c + d[0] + d[1] * cols;
          if (prev[nn] == -2) {
            prev[nn] = c;
            q.add(nn);
          }
        }
      }
    }
    if (goal < 0) return null;
    final path = <int>[];
    for (var p = goal; p != -1; p = prev[p]) {
      path.add(p);
    }
    return path.reversed.toList();
  }

  bool hintShown(double el) => hintPath != null && el < hintUntil;

  /// 한 프레임 (legacy update). 끝났으면 true.
  bool update(double dt, double el) {
    _el = el;
    if (ended) return true;
    final left = time - el;
    if (moving) {
      moveT += dt * speed;
      if (moveT >= 1) {
        moveT = 1;
        moving = false;
        _arrive();
      }
    }
    if (hint > 0 && !escaped && el - lastProgress >= hint) {
      lastProgress = el;
      hintPath = pathToNext();
      hintUntil = el + hintShowSec;
      if (hintPath != null) _showMsg('✨ 반짝이는 길을 따라가 봐요', hintShowSec);
    }
    final hd = _held;
    if (hd != null && !moving && el >= hd.next && !escaped) {
      hd.next = el + 1 / speed + 0.02;
      _tryStep(hd.dir);
    }
    if ((escaped && el >= endAt) || (!escaped && left <= 0)) ended = true;
    return ended;
  }

  int get score => gifts * giftPts + keysFound * keyPts + (escaped ? escapePts + (timeLeft * timePts).toInt() : 0);

  String get hudText => '${numGifts > 0 ? '🎁 $gifts/$numGifts  ' : ''}🔑 $keysFound/$numKeys';

  /// legacy submit().
  Map<String, int> result() => {
        'score': score,
        'gifts': gifts,
        'keys': keysFound,
        'has_key': hasKey ? 1 : 0,
        'escaped': escaped ? 1 : 0,
        'time_left': escaped ? jsRound(timeLeft) : 0,
      };
}
