/// 미니게임 모듈 규칙 — 순수 로직 (Python app/games_registry.py 의 파일 시스템을 쓰지 않는 부분).
///
/// manifest 검사, 단계별 설정값 계산, 결과 검증, 별 계산, 그림 설명 카드 정리.
/// 서버(`packages/server/lib/src/games_registry.dart`)가 디스크에서 manifest 를 읽어 이 함수들을 쓴다.
library;

import 'dart:convert';

import 'levels.dart';
import 'py.dart';

const List<String> requiredValidation = ['max_score', 'min_duration_sec', 'max_duration_sec', 'max_score_per_sec'];

final RegExp moduleRe = RegExp(r'^[A-Za-z0-9_\-]{1,40}$');

/// check_manifest(m): 문제 목록.
List<String> checkManifest(Map m) {
  final errs = <String>[];
  for (final k in ['module', 'title', 'entry', 'settings_schema', 'default_settings', 'result_schema']) {
    if (!m.containsKey(k)) errs.add("manifest 에 '$k' 항목이 없습니다");
  }
  final rs = pyOr(m['result_schema'], const {});
  if (rs is! Map || !rs.containsKey('score')) errs.add('result_schema 에 score 가 없습니다');
  final v = m['validation'];
  if (v is! Map) {
    errs.add('결과 검증 규칙(validation)이 없습니다');
  } else {
    for (final k in requiredValidation) {
      if (!v.containsKey(k)) errs.add("결과 검증 규칙에 '$k' 가 없습니다");
    }
  }
  final ss = pyOr(m['settings_schema'], const {});
  for (final k in ['star1', 'star2', 'star3']) {
    if (ss is! Map || !ss.containsKey(k)) errs.add("settings_schema 에 별 기준 '$k' 가 없습니다");
  }
  final ds = pyOr(m['default_settings'], const {});
  for (final d in levelKeys) {
    if (ds is! Map || !ds.containsKey(d)) errs.add("default_settings 에 단계 '$d' 가 없습니다");
  }
  final o = m.containsKey('orientation') ? m['orientation'] : 'portrait';
  if (o != 'portrait' && o != 'landscape') errs.add('orientation 은 portrait 또는 landscape 여야 합니다');
  return errs;
}

/// _coerce(spec, value) — 실패하면 null.
Object? coerceSetting(Map spec, Object? value) {
  final t = spec['type'] ?? 'int';
  num v;
  try {
    if (t == 'int') {
      final f = pyFloat(value);
      if (f.isNaN || f.isInfinite) return null;
      v = pyRound(f);
    } else if (t == 'float') {
      final f = pyFloat(value);
      if (f.isNaN || f.isInfinite) return null;
      v = f;
    } else if (t == 'bool') {
      return truthy(value);
    } else {
      return pyLeft(pyStr(value), 200);
    }
  } on PyValueError {
    return null;
  } on PyTypeError {
    return null;
  }
  if (spec['min'] is num) v = pyMax(spec['min'] as num, v);
  if (spec['max'] is num) v = pyMin(spec['max'] as num, v);
  return v;
}

/// effective_settings(manifest, saved, difficulty)
Map<String, Object?> effectiveSettings(Map manifest, Object? saved, String difficulty) {
  final schema = (manifest['settings_schema'] as Map?) ?? const {};
  final dsAll = pyOr(manifest['default_settings'], const {}) as Map;
  final base = Map.of((pyOr(dsAll[difficulty], const {}) as Map));
  final savedMap = pyOr(saved, const {}) as Map;
  final over = pyOr(savedMap[difficulty], const {}) as Map;
  final out = <String, Object?>{};
  for (final e in schema.entries) {
    final key = e.key as String;
    final val = over.containsKey(key) ? over[key] : base[key];
    if (val == null) continue;
    final cv = coerceSetting(e.value as Map, val);
    if (cv != null) out[key] = cv;
  }
  return out;
}

/// clean_settings_input(manifest, data, names) → (정리된 dict, 오류 목록)
(Map<String, Object?>, List<String>) cleanSettingsInput(Map manifest, Object? data, Map<String, String> names) {
  final schema = (manifest['settings_schema'] as Map?) ?? const {};
  final out = <String, Object?>{};
  final errs = <String>[];
  final dataMap = pyOr(data, const {});
  for (final d in levelKeys) {
    final label = names[d] ?? d;
    final src = (dataMap is Map ? pyOr(dataMap[d], const {}) : const {}) as Map;
    final o = <String, Object?>{};
    for (final e in schema.entries) {
      final key = e.key as String;
      final spec = e.value as Map;
      if (!src.containsKey(key) || src[key] == '' || src[key] == null) continue;
      final cv = coerceSetting(spec, src[key]);
      if (cv == null) {
        errs.add('$label - ${spec['label'] ?? key} 값이 올바르지 않습니다');
        continue;
      }
      o[key] = cv;
    }
    final merged = effectiveSettings(manifest, {d: o}, d);
    if (['star1', 'star2', 'star3'].every(merged.containsKey)) {
      final s1 = merged['star1'] as num, s2 = merged['star2'] as num, s3 = merged['star3'] as num;
      if (!(s1 <= s2 && s2 <= s3)) errs.add('$label: 별 기준 점수는 별1 ≤ 별2 ≤ 별3 이어야 합니다');
    }
    out[d] = o;
  }
  return (out, errs);
}

/// resolve(spec, settings, default)
double? resolveRule(Object? spec, Map settings, double? dflt) {
  if (spec == null) return dflt;
  if (spec is bool) return spec ? 1.0 : 0.0;
  if (spec is num) return spec.toDouble();
  if (spec is Map && spec.containsKey('setting')) {
    final base = settings[spec['setting']];
    if (base == null) return dflt;
    return pyFloat(base) * pyFloat(spec['times'] ?? 1) + pyFloat(spec['plus'] ?? 0);
  }
  return dflt;
}

/// validate_result(manifest, settings, result, active_sec) → (ok, 사유, 정리된 결과)
(bool, String, Map<String, Object?>?) validateResult(Map manifest, Map settings, Object? result, num activeSec) {
  if (result is! Map) return (false, '결과 형식이 올바르지 않습니다', null);
  final schema = (manifest['result_schema'] as Map?) ?? const {};
  final clean = <String, Object?>{};
  for (final e in schema.entries) {
    final key = e.key as String;
    final spec = e.value as Map;
    if (!result.containsKey(key)) {
      if (key == 'score') return (false, '점수가 없습니다', null);
      continue;
    }
    final raw = result[key];
    if (raw is bool || raw is! num) return (false, '$key 값 형식 오류', null);
    if (raw is double && (raw.isNaN || raw.isInfinite)) return (false, '$key 값 형식 오류', null);
    if (spec['min'] is num && raw < (spec['min'] as num)) return (false, '$key 값이 허용 범위보다 작습니다', null);
    if (spec['max'] is num && raw > (spec['max'] as num)) return (false, '$key 값이 허용 범위를 넘었습니다', null);
    clean[key] = (spec['type'] ?? 'int') == 'int' ? pyRound(raw) : raw.toDouble();
  }
  final rules = (pyOr(manifest['validation'], const {}) as Map);
  final score = clean['score'] as num;
  final minD = resolveRule(rules['min_duration_sec'], settings, 0);
  final maxD = resolveRule(rules['max_duration_sec'], settings, null);
  final maxS = resolveRule(rules['max_score'], settings, null);
  final rate = resolveRule(rules['max_score_per_sec'], settings, null);
  if (activeSec + 0.5 < (minD ?? 0)) return (false, '너무 빨리 끝났습니다(시간 검증 실패)', null);
  if (maxD != null && activeSec > maxD) return (false, '제한 시간을 넘었습니다(시간 검증 실패)', null);
  if (maxS != null && score > maxS) return (false, '최대 점수를 넘었습니다(점수 검증 실패)', null);
  if (rate != null && score > rate * (activeSec > 1.0 ? activeSec : 1.0) + 1) {
    return (false, '점수 증가 속도가 비정상입니다(점수 검증 실패)', null);
  }
  return (true, '', clean);
}

/// stars_for(score, settings)
int starsFor(num score, Map settings) {
  var stars = 0;
  const keys = ['star1', 'star2', 'star3'];
  for (var i = 0; i < keys.length; i++) {
    final v = settings[keys[i]];
    if (v is num && score >= v) stars = i + 1;
  }
  return stars;
}

/// 코인 보상 계산 (play.submit_result 의 공통 부분).
/// [table] coins_by_stars, [pct] 단계 이동 코인 %. 보상 횟수 제한은 호출하는 쪽에서 판단한다.
int coinsForStars(List table, int stars, num pct) {
  if (table.isEmpty) return 0;
  final idx = stars < table.length - 1 ? stars : table.length - 1;
  var coins = pyInt(table[idx]);
  if (pct != 100 && coins > 0) {
    final c = pyRound(coins * pct / 100);
    coins = c > 1 ? c : 1;
  }
  return coins;
}

// ---------------- 그림 설명 카드 / 설명 영상 ----------------
const List<String> gestures = ['tap', 'drag-x', 'swipe', 'swipe-up', 'swipe-down', 'swipe-left', 'swipe-right', 'drag', 'type'];
const int cardTextMax = 14;
const int cardTransMax = 30;
const List<String> cardTransKeys = ['text_ru', 'text_zh'];
const List<String> videoExt = ['.mp4', '.webm'];

/// clean_cards(cards) → (정리된 목록, 오류 목록)
(List<Map<String, Object?>>, List<String>) cleanCards(Object? cards) {
  final errs = <String>[];
  if (cards is! List) return (<Map<String, Object?>>[], ['카드 형식이 올바르지 않습니다']);
  final out = <Map<String, Object?>>[];
  final list = cards.take(4).toList();
  for (var i = 0; i < list.length; i++) {
    final c = list[i];
    if (c is! Map) continue;
    final icon = pyLeft(dropControl(pyStr(pyOr(c['icon'], ''))).trim(), 8);
    var text = dropControl(pyStr(pyOr(c['text'], ''))).replaceAll('\n', ' ').trim();
    final g = pyStr(pyOr(c['gesture'], '')).trim();
    if (icon.isEmpty || text.isEmpty) {
      errs.add('${i + 1}번 카드: 그림과 문구를 모두 넣어 주세요');
      continue;
    }
    if (pyLen(text) > cardTextMax) {
      errs.add('${i + 1}번 카드: 문구는 $cardTextMax자 이내로 써 주세요 (${pyLen(text)}자)');
      text = pyLeft(text, cardTextMax);
    }
    final item = <String, Object?>{'icon': icon, 'text': text};
    if (g.isNotEmpty) {
      if (!gestures.contains(g)) {
        errs.add("${i + 1}번 카드: 동작 '$g' 은(는) 지원하지 않습니다");
      } else {
        item['gesture'] = g;
      }
    }
    if (truthy(c['bad'])) item['bad'] = true;
    for (final tk in cardTransKeys) {
      final raw = String.fromCharCodes(pyStr(pyOr(c[tk], '')).runes.map((r) => r >= 0x20 ? r : 0x20));
      var tv = pySplitWs(raw).join(' ');
      if (tv.isEmpty) continue;
      if (pyLen(tv) > cardTransMax) {
        errs.add('${i + 1}번 카드: 번역(${tk.substring(tk.length - 2)})은 $cardTransMax자 이내로 써 주세요 (${pyLen(tv)}자)');
        tv = pyLeft(tv, cardTransMax);
      }
      item[tk] = tv;
    }
    out.add(item);
  }
  if (out.length < 2) errs.add('카드는 2장 이상이어야 합니다');
  return (out, errs);
}

/// default_cards(manifest)
List<Map<String, Object?>> defaultCards(Map manifest) {
  final (cards, _) = cleanCards(pyOr(manifest['howto_cards'], const []));
  if (cards.length >= 2) return cards;
  final howtoSrc = pyStr(pyOr(manifest['howto'], '화면을 눌러 게임을 해요'));
  final howto = pyLeft(howtoSrc.split('.').first, cardTextMax);
  return [
    {'icon': pyOr(manifest['icon_emoji'], '🎄'), 'gesture': 'tap', 'text': '화면을 콕 눌러요'},
    {'icon': '⭐', 'text': howto.isNotEmpty ? howto : '별을 모아요'},
  ];
}

/// effective_cards(manifest, saved_json)
List<Map<String, Object?>> effectiveCards(Map manifest, String? savedJson) {
  if (savedJson != null && savedJson.isNotEmpty) {
    try {
      final (cards, _) = cleanCards(jsonDecode(savedJson));
      if (cards.length >= 2) return cards;
    } on FormatException {
      // 기본값 사용
    }
  }
  return defaultCards(manifest);
}
