/// 산타의 선물 받기 — 게임 규칙 (그림·Flutter 와 무관한 순수 계산).
///
/// legacy games/catch_gifts/game.js 의 update()·spawn()·충돌 판정·점수 계산을 줄 단위로 옮겼다.
/// 같은 설정·같은 난수 수열·같은 프레임 dt·같은 입력이면 legacy 와 비트 단위로 같은 결과가 나온다
/// (test/equivalence_test.dart 가 legacy game.js 를 Node 에서 돌린 기록과 비교한다).
library;

import 'dart:math' as math;

import 'js.dart';

class CatchItem {
  CatchItem(this.type, this.x, this.y, this.r, this.vy);
  final String type; // gift | gold | coal
  double x, y;
  final double r;
  final double vy;
  double rot = 0;
  bool get good => type == 'gift' || type == 'gold';
}

class CatchLogic {
  CatchLogic({required Map<String, dynamic> settings, required this.random, this.onCatch, this.onHit}) {
    final s = settings;
    time = jsOr(sNum(s, 'time_limit'), 40);
    spawnSec = jsMax(0.5, jsOr(sNum(s, 'spawn_sec'), 0.8));
    fall = jsOr(sNum(s, 'fall_speed'), 0.35);
    obs = jsMin(0.6, jsMax(0, jsOr(sNum(s, 'obstacle_ratio'), 0)));
    final l = sInt(s, 'lives');
    livesMax = math.max(1, l == 0 ? 3 : l);
    sled = jsMax(0.8, jsMin(2, jsOr(sNum(s, 'sled_scale'), 1)));
    lives = livesMax;
  }

  static const giftPts = 10, goldPts = 30, goldEvery = 6, hitPts = 15;

  /// 규칙 난수 (0 이상 1 미만). 게임에서는 ctx.random.next.
  final double Function() random;

  /// 선물을 받았을 때 (x, 받는 선 y, 점수, 황금 선물?) — 그림 효과·진동용.
  final void Function(double x, double y, int pts, bool gold)? onCatch;

  /// 석탄에 맞았을 때 (x, y).
  final void Function(double x, double y)? onHit;

  late final double time, spawnSec, fall, obs, sled;
  late final int livesMax;

  double w = 0, h = 0;
  double santaX = 0, targetX = 0, santaSize = 64, itemSize = 44, flash = 0;
  int score = 0, caught = 0, hits = 0, lives = 3, giftCount = 0, spawnCount = 0;
  double spawnAcc = 0;
  bool ended = false;
  final List<CatchItem> items = [];

  /// legacy resize(): 화면 크기에 맞춘 크기·위치 (처음이면 가운데, 아니면 비율 유지).
  void resize(double width, double height) {
    if (width <= 0 || height <= 0) return;
    final oldW = w;
    w = width;
    h = height;
    santaSize = jsMax(52, jsMin(84, w * 0.17));
    itemSize = jsMax(36, jsMin(58, w * 0.12));
    if (oldW == 0) {
      santaX = targetX = w / 2;
    } else {
      santaX = santaX / oldW * w;
      targetX = targetX / oldW * w;
    }
  }

  double get sledHalf => santaSize * 0.62 * sled;
  double get catchTop => h - santaSize * 1.25;

  // ---------------- 입력 (legacy pDown/pMove — 한 손가락만은 GameTouchArea 가 거른다) ----------------
  void pointerDown(double x) {
    if (ended) return;
    targetX = x;
  }

  void pointerMove(double x) {
    if (ended) return;
    targetX = x;
  }

  void _spawn(double el) {
    spawnCount++;
    final obstacle = random() < obs;
    String type;
    if (obstacle) {
      type = 'coal';
    } else {
      giftCount++;
      type = giftCount % goldEvery == 0 ? 'gold' : 'gift';
    }
    final r = itemSize / 2;
    final speedUp = 1 + 0.3 * jsMin(1, el / time);
    final x = r + random() * (w - 2 * r);
    final vy = fall * h * speedUp * (0.9 + random() * 0.2);
    items.add(CatchItem(type, x, -r, r, vy));
  }

  /// 한 프레임 (legacy update(dt), el = ctx.elapsed()). 끝났으면 true.
  bool update(double dt, double el) {
    if (ended || w == 0) return ended;
    final left = time - el;
    final half = jsMax(santaSize * 0.5, sledHalf);
    final tx = jsMax(half, jsMin(w - half, targetX));
    santaX += (tx - santaX) * jsMin(1, dt * 16);
    spawnAcc += dt;
    if (spawnAcc >= spawnSec) {
      spawnAcc -= spawnSec;
      _spawn(el);
    }
    final sTop = h - santaSize * 1.25, sBot = h - santaSize * 0.35, catchHalf = sledHalf;
    for (var i = items.length - 1; i >= 0; i--) {
      final it = items[i];
      it.y += it.vy * dt;
      it.rot += dt * 2;
      final good = it.good;
      if (it.y + it.r * 0.6 >= sTop && it.y - it.r * 0.6 <= sBot && (it.x - santaX).abs() < (good ? catchHalf : santaSize * 0.4)) {
        items.removeAt(i);
        if (good) {
          final p = it.type == 'gold' ? goldPts : giftPts;
          score += p;
          caught++;
          onCatch?.call(it.x, sTop, p, it.type == 'gold');
        } else {
          hits++;
          lives--;
          score = math.max(0, score - hitPts);
          flash = 0.35;
          onHit?.call(it.x, sTop);
        }
        continue;
      }
      if (it.y - it.r > h) items.removeAt(i);
    }
    if (flash > 0) flash -= dt;
    if (left <= 0 || lives <= 0) ended = true;
    return ended;
  }

  String get hearts => lives > 0 ? List.filled(lives, '❤️').join() : '💔';

  /// legacy submit() — 키 = manifest result_schema.
  Map<String, int> result() => {'score': math.max(0, score), 'caught': caught, 'hits': hits};
}
