// 동등성 테스트 공통: legacy 드라이버(tool/legacy_equivalence/driver.mjs)와 같은 난수·같은 설정 계산.
import 'dart:convert';
import 'dart:io';

import 'package:cg_game_kit/cg_game_kit.dart';

/// JS 드라이버의 mulberry32 와 비트 단위로 같은 난수 (Math.random 대신 legacy 에 넣은 것).
double Function() mulberry32(int seed) {
  var a = seed & 0xFFFFFFFF;
  int imul(int x, int y) => ((x & 0xFFFFFFFF) * (y & 0xFFFFFFFF)) & 0xFFFFFFFF;
  return () {
    a = (a + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = imul(a ^ (a >> 15), 1 | a);
    t = ((t + imul(t ^ (t >> 7), 61 | t)) & 0xFFFFFFFF) ^ t;
    return ((t ^ (t >> 14)) & 0xFFFFFFFF) / 4294967296;
  };
}

GameManifest loadManifest() => GameManifest.parse(File('manifest.json').readAsStringSync());

List<Map<String, dynamic>> loadScenarios() {
  final j = jsonDecode(File('test/equivalence/legacy_results.json').readAsStringSync()) as Map<String, dynamic>;
  return (j['scenarios'] as List).cast<Map<String, dynamic>>();
}

/// 서버(legacy Python)가 계산한 설정값 == Dart 사본(game_kit rules) 계산값
Map<String, dynamic> dartSettings(GameManifest m, String level, String mode) => applyMode(m, effectiveSettings(m, null, level), mode);

bool sameSettings(Map<String, dynamic> a, Map<String, dynamic> b) {
  if (a.length != b.length) return false;
  for (final k in a.keys) {
    final x = a[k], y = b[k];
    if (x is num && y is num) {
      if ((x - y).abs() > 1e-9) return false;
    } else if (x != y) {
      return false;
    }
  }
  return true;
}
