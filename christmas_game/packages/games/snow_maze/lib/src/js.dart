/// legacy game.js 의 숫자 규칙(JavaScript)을 그대로 따르기 위한 작은 도우미.
///
/// 설정값 읽기(`+S.x || 기본값`, `S.x | 0`)와 `Math.round` 를 JS 와 똑같이 계산해야
/// 같은 입력에서 legacy 와 같은 점수가 나온다 (EQUIVALENCE.md).
library;

import 'dart:math' as math;

/// JS `+v` (단항 +). 없는 키(undefined) → NaN, null → 0.
double jsNum(Object? v, {bool present = true}) {
  if (!present) return double.nan;
  if (v == null) return 0;
  if (v is num) return v.toDouble();
  if (v is bool) return v ? 1 : 0;
  return double.tryParse('$v'.trim()) ?? double.nan;
}

/// 설정 키의 JS `+S[key]`.
double sNum(Map<String, dynamic> s, String key) => jsNum(s[key], present: s.containsKey(key));

/// JS `a || b` (숫자): 0·NaN 이면 b.
double jsOr(double a, double b) => (a == 0 || a.isNaN) ? b : a;

/// JS `v | 0` (ToInt32).
int jsInt32(double v) {
  if (v.isNaN || v.isInfinite) return 0;
  final t = v.truncate() & 0xffffffff;
  return t >= 0x80000000 ? t - 0x100000000 : t;
}

/// 설정 키의 JS `S[key] | 0`.
int sInt(Map<String, dynamic> s, String key) => jsInt32(sNum(s, key));

/// JS `Math.round` (0.5 는 +∞ 쪽으로).
int jsRound(double x) {
  final f = x.floorToDouble();
  return (x - f >= 0.5 ? f + 1 : f).toInt();
}

/// JS `Math.min`/`Math.max` (NaN 전파는 쓰지 않으므로 dart:math 와 같게 둔다).
double jsMin(double a, double b) => a < b ? a : b;
double jsMax(double a, double b) => a > b ? a : b;

/// JS `Math.hypot(a, b)` — V8 과 같은 계산(최댓값으로 나눈 뒤 Kahan 합)이라 마지막 자리까지 같다.
/// (`sqrt(a*a+b*b)` 는 드물게 1ulp 다를 수 있어 거리 비교가 legacy 와 어긋날 수 있다.)
double jsHypot(double a, double b) {
  final x = a.abs(), y = b.abs();
  if (x.isInfinite || y.isInfinite) return double.infinity;
  if (x.isNaN || y.isNaN) return double.nan;
  final mx = x > y ? x : y;
  if (mx == 0) return 0;
  var sum = 0.0, comp = 0.0;
  for (final v in [x, y]) {
    final n = v / mx;
    final summand = n * n - comp;
    final pre = sum + summand;
    comp = (pre - sum) - summand;
    sum = pre;
  }
  return math.sqrt(sum) * mx;
}
