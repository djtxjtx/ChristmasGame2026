/// 학년·단계(난이도) 구성 — 순수 로직 (Python app/levels.py 의 DB 를 쓰지 않는 부분).
///
/// - 단계 키(lv1~lv6)는 고정, 이름과 학년 연결은 관리자 설정(settings.levels)에서 온다.
///   DB 를 읽는 부분은 서버(`packages/server/lib/src/levels.dart`)가 이 함수들에 설정값을 넘겨 호출한다.
/// - 보조 모드: 제한 시간 +30%, 도움 켬 / 도전 모드: 제한 시간 −20%, 속도 +15%.
library;

import 'py.dart';

const List<String> levelKeys = ['lv1', 'lv2', 'lv3', 'lv4', 'lv5', 'lv6'];

/// (학교급 이름, 학년 목록)
const List<(String, List<String>)> gradeGroups = [
  ('초등', ['초1', '초2', '초3', '초4', '초5', '초6']),
  ('중등', ['중1', '중2', '중3']),
  ('고등', ['고1', '고2', '고3']),
];

final List<String> allGrades = [for (final g in gradeGroups) ...g.$2];

/// 기본 단계 구성 (새 리스트를 돌려준다).
List<Map<String, Object?>> defaultLevels() => [
      {'key': 'lv1', 'name': '초등 1~2학년', 'grades': ['초1', '초2']},
      {'key': 'lv2', 'name': '초등 3~4학년', 'grades': ['초3', '초4']},
      {'key': 'lv3', 'name': '초등 5~6학년', 'grades': ['초5', '초6']},
      {'key': 'lv4', 'name': '중등 1~2학년', 'grades': ['중1', '중2']},
      {'key': 'lv5', 'name': '중3·고1', 'grades': ['중3', '고1']},
      {'key': 'lv6', 'name': '고등 2~3학년', 'grades': ['고2', '고3']},
    ];

/// 예전(3단계) 설정 키 → 새 단계 (v3.2 데이터 옮기기)
const Map<String, String> oldKeyMap = {'elem_low': 'lv1', 'elem_high': 'lv3', 'middle': 'lv4'};

const double assistTime = 1.30;
const double challengeTime = 0.80;
const double challengeSpeed = 1.15;
const double demoSecLv1 = 4.0;
const double demoSec = 2.5;

/// get_levels(): 저장값(없거나 깨졌으면 기본값)을 정리한다.
List<Map<String, Object?>> normalizeLevels(Object? saved) {
  if (saved is! List) return defaultLevels();
  final byKey = <Object?, Map>{};
  for (final x in saved) {
    if (x is Map) byKey[x['key']] = x;
  }
  final out = <Map<String, Object?>>[];
  for (final d in defaultLevels()) {
    final s = byKey[d['key']] ?? const {};
    var name = pyLeft(pyStr(pyOr(s['name'], d['name'])).trim(), 20);
    if (name.isEmpty) name = d['name'] as String;
    final src = s['grades'] is List ? s['grades'] as List : d['grades'] as List;
    final grades = [for (final g in src) if (g is String && allGrades.contains(g)) g];
    out.add({'key': d['key'], 'name': name, 'grades': grades});
  }
  return out;
}

/// save_levels() 의 검증 부분. 문제가 있으면 [PyValueError] (Python 과 같은 문구).
List<Map<String, Object?>> validateLevels(Object? items) {
  final byKey = <Object?, Map>{};
  if (items is List) {
    for (final x in items) {
      if (x is Map) byKey[x['key']] = x;
    }
  }
  final seen = <String, String>{};
  final out = <Map<String, Object?>>[];
  for (final d in defaultLevels()) {
    final s = byKey[d['key']] ?? const {};
    var name = pyLeft(dropControl(pyStr(pyOr(s['name'], d['name']))).trim(), 20);
    if (name.isEmpty) name = d['name'] as String;
    final src = truthy(s['grades']) && s['grades'] is List ? s['grades'] as List : const [];
    final grades = [for (final g in src) if (g is String && allGrades.contains(g)) g];
    for (final g in grades) {
      if (seen.containsKey(g)) {
        throw PyValueError("$g 이(가) '${seen[g]}' 와 '$name' 두 단계에 들어 있습니다.");
      }
      seen[g] = name;
    }
    out.add({'key': d['key'], 'name': name, 'grades': grades});
  }
  final missing = [for (final g in allGrades) if (!seen.containsKey(g)) g];
  if (missing.isNotEmpty) {
    throw PyValueError('어느 단계에도 연결되지 않은 학년이 있습니다: ${missing.join(', ')}');
  }
  return out;
}

Map<String, String> levelNamesOf(List<Map<String, Object?>> levels) =>
    {for (final x in levels) x['key'] as String: x['name'] as String};

/// level_for_grade(grade, grade_check)
String levelForGrade(String? grade, Object? gradeCheck, List<Map<String, Object?>> levels) {
  if (truthy(gradeCheck)) return 'lv6';
  for (final x in levels) {
    if ((x['grades'] as List).contains(grade)) return x['key'] as String;
  }
  return allGrades.contains(grade) ? 'lv1' : 'lv6';
}

/// coin_pct(step) — 설정값(level_down_coin_pct / level_up_coin_pct)을 받아 계산.
int coinPctFor(int step, {required Object? downPct, required Object? upPct}) {
  if (step < 0) return pyInt(pyOr(downPct, 0));
  if (step > 0) return pyInt(pyOr(upPct, 0));
  return 100;
}

/// shifted(base, step) → (적용 단계, 모드 normal|assist|challenge, 코인 %)
(String, String, int) shiftedLevel(String? base, num step, {required int Function(int step) coinPct}) {
  final s = step < 0 ? -1 : (step > 0 ? 1 : 0);
  final i = levelKeys.contains(base) ? levelKeys.indexOf(base!) : 0;
  var mode = 'normal';
  var j = i + s;
  if (j < 0) {
    j = 0;
    mode = 'assist';
  } else if (j >= levelKeys.length) {
    j = levelKeys.length - 1;
    mode = 'challenge';
  }
  return (levelKeys[j], mode, coinPct(s));
}

num _clamp(Map spec, num v) {
  if (spec.containsKey('min')) v = pyMax(spec['min'] as num, v);
  if (spec.containsKey('max')) v = pyMin(spec['max'] as num, v);
  return (spec['type'] ?? 'int') == 'int' ? pyRound(v) : pyRoundTo(v.toDouble(), 3);
}

/// apply_mode(manifest, settings, mode)
Map<String, Object?> applyMode(Map manifest, Map settings, String? mode) {
  final out = Map<String, Object?>.from(settings);
  if (mode != 'assist' && mode != 'challenge') return out;
  final schema = (manifest['settings_schema'] as Map?) ?? const {};
  for (final entry in schema.entries) {
    final key = entry.key as String;
    final spec = entry.value as Map;
    final adj = spec['adjust'];
    if (!out.containsKey(key) || !truthy(adj)) continue;
    final v = out[key];
    if (v is! num) continue;
    if (adj == 'time') {
      out[key] = _clamp(spec, v * (mode == 'assist' ? assistTime : challengeTime));
    } else if (adj == 'speed' && mode == 'challenge') {
      out[key] = _clamp(spec, v * challengeSpeed);
    } else if (adj == 'interval' && mode == 'challenge') {
      out[key] = _clamp(spec, v / challengeSpeed);
    } else if (adj == 'assist' && mode == 'assist') {
      out[key] = _clamp(spec, (spec['max'] ?? 1) as num);
    }
  }
  return out;
}

double demoSeconds(String level, String mode) => (level == 'lv1' || mode == 'assist') ? demoSecLv1 : demoSec;

/// migrate_v6 의 게임 설정 변환(순수). 바꿀 필요가 없으면 null.
Map<String, Object?>? migrateSettingsV6(Map s) {
  if (!oldKeyMap.keys.any(s.containsKey)) return null;
  final out = <String, Object?>{
    for (final e in s.entries)
      if (levelKeys.contains(e.key)) e.key as String: e.value
  };
  oldKeyMap.forEach((old, lv) {
    if (truthy(s[old]) && !out.containsKey(lv)) out[lv] = s[old];
  });
  return out;
}
