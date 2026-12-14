// cg_core 단위 테스트: 단계(levels)·설정·결과 검증·별 계산·Python 호환 도우미.
// 기대값은 Python 판(legacy_python/app)으로 계산한 값이다.
import 'dart:convert';
import 'dart:io';

import 'package:cg_core/cg_core.dart';
import 'package:test/test.dart';

Map _bellManifest() {
  // 패키지 폴더(packages/core)에서 실행된다고 가정: ../games/bell_memory/manifest.json
  final f = File('../games/bell_memory/manifest.json');
  return jsonDecode(f.readAsStringSync()) as Map;
}

void main() {
  group('levels', () {
    test('학년 → 단계 (기본 설정)', () {
      final lv = defaultLevels();
      expect(levelForGrade('초1', 0, lv), 'lv1');
      expect(levelForGrade('중2', 0, lv), 'lv4');
      expect(levelForGrade('고3', 0, lv), 'lv6');
      expect(levelForGrade('고등학생', 1, lv), 'lv6');
    });

    test('한 단계 쉽게/어렵게', () {
      int pct(int step) => step < 0 ? 80 : 100;
      expect(shiftedLevel('lv1', -1, coinPct: pct), ('lv1', 'assist', 80));
      expect(shiftedLevel('lv6', 1, coinPct: pct), ('lv6', 'challenge', 100));
      final (a, b, _) = shiftedLevel('lv3', -1, coinPct: pct);
      expect((a, b), ('lv2', 'normal'));
      final (c, d, _) = shiftedLevel('lv3', 1, coinPct: pct);
      expect((c, d), ('lv4', 'normal'));
    });

    test('보조·도전 모드 adjust (test_apply_mode_adjust 와 같은 값)', () {
      final man = {
        'settings_schema': {
          'time_limit': {'type': 'int', 'min': 10, 'max': 300, 'adjust': 'time'},
          'fall_speed': {'type': 'float', 'min': 0.1, 'max': 2, 'adjust': 'speed'},
          'spawn_sec': {'type': 'float', 'min': 0.2, 'max': 5, 'adjust': 'interval'},
          'guide': {'type': 'int', 'min': 0, 'max': 1, 'adjust': 'assist'},
        }
      };
      final base = {'time_limit': 100, 'fall_speed': 1.0, 'spawn_sec': 1.15, 'guide': 0};
      expect(applyMode(man, base, 'assist'), {'time_limit': 130, 'fall_speed': 1.0, 'spawn_sec': 1.15, 'guide': 1});
      final c = applyMode(man, base, 'challenge');
      expect(c['time_limit'], 80);
      expect(c['fall_speed'], 1.15);
      expect(((c['spawn_sec'] as num) - 1.0).abs() < 1e-9, isTrue);
      expect(c['guide'], 0);
    });
  });

  group('games_registry', () {
    test('effective_settings + apply_mode (bell_memory)', () {
      final man = _bellManifest();
      final lv1a = applyMode(man, effectiveSettings(man, {}, 'lv1'), 'assist');
      expect(lv1a['time_limit'], 195);
      expect(applyMode(man, effectiveSettings(man, {}, 'lv1'), 'challenge')['flash_ms'], 783);
      final lv6c = applyMode(man, effectiveSettings(man, {}, 'lv6'), 'challenge');
      expect(lv6c['flash_ms'], 391);
      expect(lv6c['time_limit'], 112);
    });

    test('결과 검증과 별', () {
      final man = _bellManifest();
      final st = effectiveSettings(man, {}, 'lv3');
      expect(validateResult(man, st, {'score': 5000}, 60), (false, 'score 값이 허용 범위를 넘었습니다', null));
      expect(validateResult(man, st, {'score': 600}, 3).$1, isFalse);
      expect(validateResult(man, st, {'score': 600}, 3).$2, '점수 증가 속도가 비정상입니다(점수 검증 실패)');
      final ok = validateResult(man, st, {'score': 300, 'rounds': 2}, 60);
      expect(ok.$1, isTrue);
      expect(ok.$3, {'score': 300, 'rounds': 2});
      expect([for (final s in [0, 100, 300, 600, 900]) starsFor(s, st)], [0, 0, 2, 3, 3]);
    });

    test('검증 규칙 없는 manifest 는 거부', () {
      final errs = checkManifest({'module': 'x'});
      expect(errs, contains('결과 검증 규칙(validation)이 없습니다'));
      expect(errs.length, 16);
    });
  });

  group('py 호환', () {
    test('round 는 banker\'s rounding', () {
      expect(pyRound(2.5), 2);
      expect(pyRound(3.5), 4);
      expect(pyRoundTo(0.125, 2), 0.12);
    });
    test('json.dumps 모양', () {
      expect(pyDumps({'b': 1, 'a': [1.0, '한']}), '{"b": 1, "a": [1.0, "한"]}');
      expect(pyDumps({'b': 1, 'a': 2}, compact: true, sortKeys: true), '{"a":2,"b":1}');
    });
    test('이름·비밀번호 규칙', () {
      expect(validName('김산타'), isTrue);
      expect(validName('a'), isFalse);
      expect(validPin('1234'), isTrue);
      expect(validPin('12a4'), isFalse);
    });
  });
}
