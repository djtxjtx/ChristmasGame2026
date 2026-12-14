/// 서버 규칙의 클라이언트 쪽 사본 (legacy app/games_registry.py · app/levels.py 와 같은 계산).
///
/// 실제 판정은 언제나 서버가 한다. 여기 함수는
///  * 결과를 보내기 전에 키·형식을 확인(개발 중 실수 조기 발견)하고,
///  * 게임 하네스(tool/game_harness)의 가짜 서버가 서버와 같은 규칙으로 검증하는 데 쓴다.
library;

import 'dart:math' as math;

import 'manifest.dart';

const levelKeys = ['lv1', 'lv2', 'lv3', 'lv4', 'lv5', 'lv6'];

const assistTime = 1.30; // 보조 모드 제한 시간 +30%
const challengeTime = 0.80; // 도전 모드 제한 시간 −20%
const challengeSpeed = 1.15; // 도전 모드 속도 +15%

/// 검증 결과 (ok, 사유, 정리된 결과).
class ValidationOutcome {
  const ValidationOutcome(this.ok, this.reason, this.clean);
  final bool ok;
  final String reason;
  final Map<String, num>? clean;
  @override
  String toString() => ok ? 'ok $clean' : 'rejected: $reason';
}

num? _coerce(Map<String, dynamic> spec, Object? value) {
  final t = (spec['type'] ?? 'int').toString();
  num v;
  if (t == 'int') {
    final d = value is num ? value.toDouble() : double.tryParse('$value');
    if (d == null || d.isNaN || d.isInfinite) return null;
    v = _pyRound(d);
  } else if (t == 'float') {
    final d = value is num ? value.toDouble() : double.tryParse('$value');
    if (d == null || d.isNaN || d.isInfinite) return null;
    v = d;
  } else {
    return null; // bool·str 설정은 이 프레임워크에서 계산에 쓰지 않음
  }
  if (spec['min'] is num) v = math.max(spec['min'] as num, v);
  if (spec['max'] is num) v = math.min(spec['max'] as num, v);
  return v;
}

/// Python round() (짝수 반올림).
int _pyRound(double d) {
  final f = d.floorToDouble();
  final diff = d - f;
  if (diff > 0.5) return f.toInt() + 1;
  if (diff < 0.5) return f.toInt();
  return f.toInt().isEven ? f.toInt() : f.toInt() + 1;
}

/// games_registry.effective_settings — 기본값 위에 관리자 저장값, 스키마 범위로 제한.
Map<String, dynamic> effectiveSettings(GameManifest m, Map<String, dynamic>? saved, String difficulty) {
  final base = (m.defaultSettings[difficulty] as Map?)?.cast<String, dynamic>() ?? const {};
  final over = (saved?[difficulty] as Map?)?.cast<String, dynamic>() ?? const {};
  final out = <String, dynamic>{};
  m.settingsSchema.forEach((key, spec) {
    final val = over.containsKey(key) ? over[key] : base[key];
    if (val == null) return;
    final s = (spec as Map).cast<String, dynamic>();
    final t = (s['type'] ?? 'int').toString();
    if (t == 'bool') {
      out[key] = val == true;
    } else if (t != 'int' && t != 'float') {
      final str = val.toString();
      out[key] = str.length > 200 ? str.substring(0, 200) : str;
    } else {
      final cv = _coerce(s, val);
      if (cv != null) out[key] = cv;
    }
  });
  return out;
}

num _clamp(Map<String, dynamic> spec, num v) {
  if (spec['min'] is num) v = math.max(spec['min'] as num, v);
  if (spec['max'] is num) v = math.min(spec['max'] as num, v);
  return (spec['type'] ?? 'int') == 'int' ? _pyRound(v.toDouble()) : (v * 1000).round() / 1000;
}

/// levels.apply_mode — 보조·도전 모드 (settings_schema[키].adjust: time | speed | interval | assist).
Map<String, dynamic> applyMode(GameManifest m, Map<String, dynamic> settings, String mode) {
  final out = Map<String, dynamic>.of(settings);
  if (mode != 'assist' && mode != 'challenge') return out;
  m.settingsSchema.forEach((key, specRaw) {
    final spec = (specRaw as Map).cast<String, dynamic>();
    final adj = spec['adjust'];
    if (!out.containsKey(key) || adj == null || out[key] is! num) return;
    final v = out[key] as num;
    if (adj == 'time') {
      out[key] = _clamp(spec, v * (mode == 'assist' ? assistTime : challengeTime));
    } else if (adj == 'speed' && mode == 'challenge') {
      out[key] = _clamp(spec, v * challengeSpeed);
    } else if (adj == 'interval' && mode == 'challenge') {
      out[key] = _clamp(spec, v / challengeSpeed);
    } else if (adj == 'assist' && mode == 'assist') {
      out[key] = _clamp(spec, (spec['max'] as num?) ?? 1);
    }
  });
  return out;
}

/// levels.shifted — (적용 단계, 모드, 코인 %). 코인 % 는 서버 설정이라 여기서는 인자로 받는다.
({String level, String mode}) shiftLevel(String base, int step) {
  step = step.sign;
  var i = levelKeys.indexOf(base);
  if (i < 0) i = 0;
  var j = i + step;
  var mode = 'normal';
  if (j < 0) {
    j = 0;
    mode = 'assist';
  } else if (j >= levelKeys.length) {
    j = levelKeys.length - 1;
    mode = 'challenge';
  }
  return (level: levelKeys[j], mode: mode);
}

/// levels.demo_seconds
double demoSeconds(String level, String mode) => (level == 'lv1' || mode == 'assist') ? 4.0 : 2.5;

/// games_registry.resolve — 숫자 또는 {"setting": 키, "times": a, "plus": b}.
double? resolveRule(Object? spec, Map<String, dynamic> settings, [double? fallback]) {
  if (spec == null) return fallback;
  if (spec is num) return spec.toDouble();
  if (spec is Map && spec.containsKey('setting')) {
    final base = settings[spec['setting']];
    if (base is! num) return fallback;
    return base.toDouble() * ((spec['times'] as num?) ?? 1).toDouble() + ((spec['plus'] as num?) ?? 0).toDouble();
  }
  return fallback;
}

/// games_registry.validate_result — 서버와 같은 순서·같은 사유 문구.
ValidationOutcome validateResult(GameManifest m, Map<String, dynamic> settings, Object? result, double activeSec) {
  if (result is! Map) return const ValidationOutcome(false, '결과 형식이 올바르지 않습니다', null);
  final clean = <String, num>{};
  for (final e in m.resultSchema.entries) {
    final key = e.key, spec = e.value;
    if (!result.containsKey(key)) {
      if (key == 'score') return const ValidationOutcome(false, '점수가 없습니다', null);
      continue;
    }
    final raw = result[key];
    if (raw is bool || raw is! num) return ValidationOutcome(false, '$key 값 형식 오류', null);
    if (raw is double && (raw.isNaN || raw.isInfinite)) return ValidationOutcome(false, '$key 값 형식 오류', null);
    if (spec.min != null && raw < spec.min!) return ValidationOutcome(false, '$key 값이 허용 범위보다 작습니다', null);
    if (spec.max != null && raw > spec.max!) return ValidationOutcome(false, '$key 값이 허용 범위를 넘었습니다', null);
    clean[key] = spec.isInt ? _pyRound(raw.toDouble()) : raw.toDouble();
  }
  final rules = m.validation;
  final score = clean['score']!;
  final minD = resolveRule(rules['min_duration_sec'], settings, 0);
  final maxD = resolveRule(rules['max_duration_sec'], settings);
  final maxS = resolveRule(rules['max_score'], settings);
  final rate = resolveRule(rules['max_score_per_sec'], settings);
  if (activeSec + 0.5 < (minD ?? 0)) return const ValidationOutcome(false, '너무 빨리 끝났습니다(시간 검증 실패)', null);
  if (maxD != null && activeSec > maxD) return const ValidationOutcome(false, '제한 시간을 넘었습니다(시간 검증 실패)', null);
  if (maxS != null && score > maxS) return const ValidationOutcome(false, '최대 점수를 넘었습니다(점수 검증 실패)', null);
  if (rate != null && score > rate * math.max(activeSec, 1.0) + 1) {
    return const ValidationOutcome(false, '점수 증가 속도가 비정상입니다(점수 검증 실패)', null);
  }
  return ValidationOutcome(true, '', clean);
}

/// games_registry.stars_for
int starsFor(num score, Map<String, dynamic> settings) {
  var stars = 0;
  const keys = ['star1', 'star2', 'star3'];
  for (var i = 0; i < keys.length; i++) {
    final v = settings[keys[i]];
    if (v is num && score >= v) stars = i + 1;
  }
  return stars;
}

/// 게임이 만든 결과의 키·형식이 result_schema 와 맞는지 (보내기 전 확인).
///
/// 반환: 문제 목록(비어 있으면 통과). 서버는 schema 에 없는 키를 버리고, 빠진 score 는 거부한다.
List<String> checkResultKeys(Map<String, ResultField> schema, Map<String, Object?> result) {
  final problems = <String>[];
  if (!result.containsKey('score')) problems.add('score 가 없습니다');
  for (final k in result.keys) {
    if (!schema.containsKey(k)) problems.add("'$k' 는 manifest result_schema 에 없는 키입니다");
  }
  for (final e in schema.entries) {
    final v = result[e.key];
    if (v == null) {
      if (e.key != 'score') problems.add("'${e.key}' 값이 없습니다");
      continue;
    }
    if (v is bool || v is! num || (v is double && (v.isNaN || v.isInfinite))) {
      problems.add("'${e.key}' 는 숫자여야 합니다");
      continue;
    }
    if (e.value.min != null && v < e.value.min!) problems.add("'${e.key}' 값($v)이 최소 ${e.value.min} 보다 작습니다");
    if (e.value.max != null && v > e.value.max!) problems.add("'${e.key}' 값($v)이 최대 ${e.value.max} 를 넘습니다");
  }
  return problems;
}
