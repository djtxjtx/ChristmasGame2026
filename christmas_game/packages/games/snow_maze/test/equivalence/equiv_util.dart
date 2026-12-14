// 동등성 테스트 공통 도우미 (tool/legacy_equiv/shim.mjs 의 Dart 사본: mulberry32·dt 수열·fixture 읽기).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

/// mulberry32 — shim.mjs / spot_diff game.js 와 같은 수열.
double Function() mulberry32(int seed) {
  var a = seed & 0xffffffff;
  int imul(int x, int y) => (x * y) & 0xffffffff; // 64bit VM 에서는 곱의 아래 32bit 가 정확
  return () {
    a = (a + 0x6D2B79F5) & 0xffffffff;
    var t = imul(a ^ (a >> 15), 1 | a);
    t = ((t + imul(t ^ (t >> 7), 61 | t)) & 0xffffffff) ^ t;
    return ((t ^ (t >> 14)) & 0xffffffff) / 4294967296;
  };
}

/// shim.mjs dtSeq 와 같은 프레임 dt 수열.
double Function() dtSeq(int seed) {
  final r = mulberry32(seed);
  return () {
    final u = r();
    final raw = u < 0.03 ? 0.03 + u * 2 : 1 / 60 + (u - 0.5) * 0.008;
    return math.min(0.05, raw);
  };
}

/// test/fixtures/legacy_runs.json (node test/equivalence/gen_fixtures.mjs 로 만듦)
List<Map<String, dynamic>> loadRuns() {
  final j = jsonDecode(File('test/fixtures/legacy_runs.json').readAsStringSync()) as Map<String, dynamic>;
  return (j['runs'] as List).cast<Map<String, dynamic>>();
}

/// 프레임 번호 → 그 프레임의 입력 이벤트들
Map<int, List<List<dynamic>>> eventsByFrame(Map<String, dynamic> run) {
  final m = <int, List<List<dynamic>>>{};
  for (final e in (run['events'] as List).cast<List<dynamic>>()) {
    m.putIfAbsent(e[0] as int, () => []).add(e);
  }
  return m;
}
