import 'dart:io';

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 템플릿 게임의 실제 manifest (서버가 같은 파일로 검증)
  final m = GameManifest.parse(File('../games/_template/manifest.json').readAsStringSync());
  final lv3 = effectiveSettings(m, null, 'lv3');

  test('effective_settings: 기본값·관리자 수정값·범위 제한', () {
    expect(lv3, {'time_limit': 20, 'spawn_sec': 0.9, 'star1': 8, 'star2': 14, 'star3': 20});
    final saved = {
      'lv3': {'time_limit': 999, 'spawn_sec': '0.5'},
    };
    final s = effectiveSettings(m, saved, 'lv3');
    expect(s['time_limit'], 300); // max
    expect(s['spawn_sec'], 0.5);
  });

  test('apply_mode: 보조 +30% 시간, 도전 −20% 시간·간격 /1.15', () {
    expect(applyMode(m, lv3, 'assist')['time_limit'], 26);
    final ch = applyMode(m, lv3, 'challenge');
    expect(ch['time_limit'], 16);
    expect(ch['spawn_sec'], closeTo(0.9 / 1.15, 0.001));
    expect(applyMode(m, lv3, 'normal'), lv3);
  });

  test('shift: lv1 에서 쉽게 = 보조, lv6 에서 어렵게 = 도전', () {
    expect(shiftLevel('lv1', -1), (level: 'lv1', mode: 'assist'));
    expect(shiftLevel('lv6', 1), (level: 'lv6', mode: 'challenge'));
    expect(shiftLevel('lv3', 1), (level: 'lv4', mode: 'normal'));
    expect(demoSeconds('lv1', 'normal'), 4.0);
    expect(demoSeconds('lv3', 'normal'), 2.5);
  });

  group('validate_result (서버 규칙 사본)', () {
    test('정상', () {
      final v = validateResult(m, lv3, {'score': 15, 'taps': 15}, 20.4);
      expect(v.ok, isTrue, reason: v.reason);
      expect(v.clean, {'score': 15, 'taps': 15});
    });
    test('score 없음 / 형식 오류 / 범위', () {
      expect(validateResult(m, lv3, {'taps': 1}, 20).reason, '점수가 없습니다');
      expect(validateResult(m, lv3, {'score': true}, 20).reason, 'score 값 형식 오류');
      expect(validateResult(m, lv3, {'score': '3'}, 20).reason, 'score 값 형식 오류');
      expect(validateResult(m, lv3, {'score': -1}, 20).reason, 'score 값이 허용 범위보다 작습니다');
      expect(validateResult(m, lv3, {'score': 1, 'taps': 6000}, 20).reason, 'taps 값이 허용 범위를 넘었습니다');
      expect(validateResult(m, lv3, [1], 20).ok, isFalse);
    });
    test('시간·속도 검증', () {
      // min_duration = time_limit*0.8 = 16
      expect(validateResult(m, lv3, {'score': 1}, 15).reason, contains('너무 빨리'));
      expect(validateResult(m, lv3, {'score': 1}, 15.6).ok, isTrue);
      // max_duration = time_limit+30 = 50
      expect(validateResult(m, lv3, {'score': 1}, 50.1).reason, contains('제한 시간'));
      // max_score_per_sec = 4 → 20초에 81점 초과 불가
      expect(validateResult(m, lv3, {'score': 82}, 20).reason, contains('속도'));
      expect(validateResult(m, lv3, {'score': 81}, 20).ok, isTrue);
    });
    test('별 기준', () {
      expect(starsFor(7, lv3), 0);
      expect(starsFor(8, lv3), 1);
      expect(starsFor(14, lv3), 2);
      expect(starsFor(25, lv3), 3);
    });
  });

  group('결과 키 확인 (result_schema)', () {
    final schema = m.resultSchema;
    test('맞는 결과', () => expect(checkResultKeys(schema, {'score': 3, 'taps': 3}), isEmpty));
    test('없는 키·빠진 키·형식·범위', () {
      expect(checkResultKeys(schema, {'score': 3, 'tap': 3}), containsAll([contains("'tap'"), contains("'taps' 값이 없습니다")]));
      expect(checkResultKeys(schema, {'taps': 3}), contains('score 가 없습니다'));
      expect(checkResultKeys(schema, {'score': 'x', 'taps': 1}).single, contains('숫자'));
      expect(checkResultKeys(schema, {'score': 1001, 'taps': 1}).single, contains('최대'));
    });
  });

  test('howto_cards: ru·zh 번역 줄', () {
    final c = m.howtoCards.first;
    expect(c.gesture, 'tap');
    expect(c.sub('ru'), 'Нажми на звезду');
    expect(c.sub('zh'), '点一下星星');
    expect(c.sub('ko'), isNull);
  });
}
