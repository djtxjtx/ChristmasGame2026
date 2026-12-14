/// 게임 manifest.json 의 읽기 전용 모델.
///
/// 형식은 legacy(v3) 와 같다. 서버(packages/server)가 같은 파일로 설정값·결과를 검증하고,
/// 이 프레임워크는 결과 키 확인(result_schema)·하네스(가짜 서버)·그림 카드에만 쓴다.
library;

import 'dart:convert';

/// result_schema 의 한 항목 (`{"type": "int", "min": 0, "max": 1000}`).
class ResultField {
  const ResultField({this.type = 'int', this.min, this.max});

  factory ResultField.fromJson(Map<String, dynamic> j) => ResultField(
        type: (j['type'] ?? 'int').toString(),
        min: j['min'] as num?,
        max: j['max'] as num?,
      );

  /// `int` | `float`
  final String type;
  final num? min;
  final num? max;

  bool get isInt => type == 'int';
}

/// 소개 화면 그림 설명 카드 (manifest `howto_cards` 또는 관리자 수정본 — info API 가 내려준다).
class HowtoCard {
  const HowtoCard({required this.icon, required this.text, this.gesture, this.bad = false, this.textRu, this.textZh});

  factory HowtoCard.fromJson(Map<String, dynamic> j) => HowtoCard(
        icon: (j['icon'] ?? '').toString(),
        text: (j['text'] ?? '').toString(),
        gesture: (j['gesture'] as String?)?.trim().isEmpty ?? true ? null : (j['gesture'] as String).trim(),
        bad: j['bad'] == true,
        textRu: _s(j['text_ru']),
        textZh: _s(j['text_zh']),
      );

  static String? _s(Object? v) {
    final t = v?.toString().trim() ?? '';
    return t.isEmpty ? null : t;
  }

  final String icon;
  final String text;

  /// tap | drag-x | swipe | swipe-up | swipe-down | swipe-left | swipe-right | drag | type
  final String? gesture;
  final bool bad;
  final String? textRu;
  final String? textZh;

  /// 도움말 언어(ru·zh) 번역 줄. 한국어(ko)이거나 번역이 없으면 null.
  String? sub(String lang) => switch (lang) {
        'ru' => textRu,
        'zh' => textZh,
        _ => null,
      };

  static const gestures = {'tap', 'drag-x', 'swipe', 'swipe-up', 'swipe-down', 'swipe-left', 'swipe-right', 'drag', 'type'};
  bool get hasGesture => gesture != null && gestures.contains(gesture);
}

/// manifest.json 전체.
class GameManifest {
  GameManifest(this.raw);

  factory GameManifest.parse(String jsonText) => GameManifest(jsonDecode(jsonText) as Map<String, dynamic>);

  final Map<String, dynamic> raw;

  String get module => (raw['module'] ?? '').toString();
  String get title => (raw['title'] ?? module).toString();
  String get description => (raw['description'] ?? '').toString();
  String get howto => (raw['howto'] ?? '').toString();
  String get iconEmoji => (raw['icon_emoji'] ?? '🎄').toString();
  String get orientation => (raw['orientation'] ?? 'portrait').toString();
  String get scoreUnit => (raw['score_unit'] ?? '점').toString();

  Map<String, dynamic> get settingsSchema => _map(raw['settings_schema']);
  Map<String, dynamic> get defaultSettings => _map(raw['default_settings']);
  Map<String, dynamic> get validation => _map(raw['validation']);
  Map<String, dynamic> get defaultRewards => _map(raw['default_rewards']);

  Map<String, ResultField> get resultSchema => {
        for (final e in _map(raw['result_schema']).entries) e.key: ResultField.fromJson(_map(e.value)),
      };

  List<HowtoCard> get howtoCards => [
        for (final c in (raw['howto_cards'] as List? ?? const [])) if (c is Map) HowtoCard.fromJson(c.cast<String, dynamic>()),
      ];

  static Map<String, dynamic> _map(Object? v) => v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};
}
