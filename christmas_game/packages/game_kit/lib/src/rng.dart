/// 시드가 있는 난수 (같은 시드 → 같은 게임 진행. 하네스 `?seed=` 로 재현).
library;

import 'dart:math' as math;

class GameRandom {
  GameRandom(this.seed) : _r = math.Random(seed);

  /// 문자열(세션 ID 등)에서 시드를 만든다 (FNV-1a 32bit).
  factory GameRandom.fromString(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return GameRandom(h & 0x7fffffff);
  }

  final int seed;
  final math.Random _r;

  /// 0 이상 1 미만.
  double next() => _r.nextDouble();

  /// [min] 이상 [max] 미만 실수.
  double range(double min, double max) => min + _r.nextDouble() * (max - min);

  /// 0 이상 [n] 미만 정수.
  int nextInt(int n) => _r.nextInt(n);

  /// [min] 이상 [max] 이하 정수.
  int intBetween(int min, int max) => min + _r.nextInt(max - min + 1);

  /// 확률 [p] 로 true.
  bool chance(double p) => _r.nextDouble() < p;

  T pick<T>(List<T> items) => items[_r.nextInt(items.length)];

  /// 제자리 섞기 (Fisher–Yates).
  List<T> shuffle<T>(List<T> items) {
    for (var i = items.length - 1; i > 0; i--) {
      final j = _r.nextInt(i + 1);
      final t = items[i];
      items[i] = items[j];
      items[j] = t;
    }
    return items;
  }
}
