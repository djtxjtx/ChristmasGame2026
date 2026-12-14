// legacy game.js 와의 동등성: 같은 설정·같은 난수 시드·같은 프레임의 같은 터치 좌표 → 결과 JSON·끝난 프레임이 같아야 한다.
// legacy 결과는 test/equivalence/gen_legacy.mjs 가 실제 Chromium 에서 legacy game.js 를 돌려 기록한 것.
import 'package:cg_game_jewel_pop/src/jewel_sim.dart';
import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import 'equivalence/eq_support.dart';

void main() {
  final manifest = loadManifest();
  final scenarios = loadScenarios();
  final legacyHangs = <String>[];
  tearDownAll(() => printOnFailure('legacy 멈춤 시나리오: $legacyHangs'));

  test('시나리오 수 (lv1~lv6 × normal/assist/challenge × 3가지 플레이)', () => expect(scenarios.length, 54));

  for (final sc in scenarios) {
    test('${sc['id']}', () {
      final level = sc['level'] as String, mode = sc['mode'] as String;
      final settings = (sc['settings'] as Map).cast<String, dynamic>();
      expect(sameSettings(dartSettings(manifest, level, mode), settings), isTrue, reason: '설정 계산이 서버와 다름');
      final legacy = (sc['legacy'] as Map).cast<String, dynamic>();
      final dt = (sc['dt'] as num).toDouble();
      var t = 0.0;
      var done = false, paused = false;
      late JewelSim sim;
      Map<String, int>? result;
      sim = JewelSim(
        settings: settings,
        rnd: mulberry32(sc['seed'] as int),
        now: () => t,
        levelNum: int.parse(level.substring(2)),
        lowFx: sc['lowFx'] as bool,
        isPaused: () => paused,
        onComplete: () {
          if (done) return;
          done = true;
          sim.end();
          result = sim.result();
        },
      );
      sim.newBoard();
      sim.cs = ((legacy['extra'] as Map)['cs'] as num).toDouble();
      final actions = (legacy['actions'] as List).cast<Map<String, dynamic>>();
      var ai = 0, doneFrame = -1;
      for (var f = 0; f < (sc['maxFrames'] as int) && !done; f++) {
        while (ai < actions.length && actions[ai]['f'] == f) {
          final a = actions[ai++];
          final x = (a['x'] as num?)?.toDouble() ?? 0, y = (a['y'] as num?)?.toDouble() ?? 0;
          switch (a['a']) {
            case 'down':
              sim.down(1, x, y);
            case 'move':
              sim.move(1, x, y);
            case 'up':
              sim.up(1);
            case 'pause':
              paused = true;
              sim.dropPointer();
            case 'resume':
              paused = false;
              sim.dropPointer();
          }
        }
        if (done) {
          doneFrame = f;
          break;
        }
        t += dt;
        sim.step(dt);
        if (done) doneFrame = f;
      }
      expect(ai, actions.length, reason: '입력이 모두 쓰이지 않음');
      if (legacy['result'] == null) {
        // legacy 는 '틀린 이동이 되돌아가는 중 시간 끝' 에서 영원히 멈춘다(결과 제출 안 됨) — Flutter 판은 고쳐서 끝낸다.
        // 이때 Flutter 결과는 legacy 가 멈춘 상태의 submit() 값과 같아야 한다.
        expect(result, legacy['stuckResult'], reason: 'legacy 멈춤 상태의 값과 다름');
        expect(doneFrame, greaterThan(0));
        expect(t, lessThan((settings['time_limit'] as num) + 1));
        legacyHangs.add(sc['id'] as String);
      } else {
        expect(result, legacy['result'], reason: 'legacy 결과와 다름 (phase=${sim.phase})');
        expect(doneFrame, legacy['doneFrame']);
      }
      if (result != null) {
        final v = validateResult(manifest, settings, result, t);
        expect(v.ok, isTrue, reason: v.reason);
      }
    });
  }
}
