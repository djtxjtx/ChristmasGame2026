// legacy game.js 와의 동등성: 같은 설정·같은 난수 시드·같은 프레임의 같은 입력
// → 만들어진 문제(종류·문장·보기·정답)·결과 JSON·끝난 프레임이 같아야 한다.
// legacy 결과는 test/equivalence/gen_legacy.mjs 가 실제 Chromium 에서 legacy game.js 를 돌려 기록한 것.
import 'package:cg_game_code_breaker/src/cb_sim.dart';
import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import 'equivalence/eq_support.dart';

void main() {
  final manifest = loadManifest();
  final scenarios = loadScenarios();

  test('시나리오 수 (lv1~lv6 × normal/assist/challenge × 4가지 플레이 + 은행 없음)', () => expect(scenarios.length, 73));

  for (final sc in scenarios) {
    test('${sc['id']}', () {
      final level = sc['level'] as String, mode = sc['mode'] as String;
      final settings = (sc['settings'] as Map).cast<String, dynamic>();
      expect(sameSettings(dartSettings(manifest, level, mode), settings), isTrue, reason: '설정 계산이 서버와 다름');
      final legacy = (sc['legacy'] as Map).cast<String, dynamic>();
      final extra = (legacy['extra'] as Map).cast<String, dynamic>();
      final dt = (sc['dt'] as num).toDouble();
      var t = 0.0;
      var done = false;
      late CodeBreakerSim sim;
      Map<String, int>? result;
      sim = CodeBreakerSim(
        settings: settings,
        rnd: mulberry32(sc['seed'] as int),
        now: () => t,
        levelNum: int.parse(level.substring(2)),
        onComplete: () {
          if (done) return;
          done = true;
          sim.end();
          result = sim.result();
        },
      );
      sim.load(sc['noBank'] == true ? const {} : null);
      // 만들어진 문제가 legacy 와 같은지
      expect(sim.level, extra['level']);
      expect(sim.wordChoice, extra['wordChoice']);
      expect(sim.questions.map((q) => q.type).toList(), extra['types']);
      expect(sim.questions.map((q) => q.calc).toList(), extra['calcs']);
      for (final lq in (extra['qs'] as List).cast<Map<String, dynamic>>()) {
        final q = sim.questions[lq['index'] as int];
        expect(q.answer, lq['answer'], reason: '정답 ${lq['index']}');
        expect(q.lines, lq['lines']);
        expect(q.q, lq['text']);
        expect('🔐 ${q.title}', lq['title']);
        if (q.type == 'choice') expect(q.choices, lq['choices']);
        if (q.type == 'text') expect(q.hint != null ? '정답 (${q.hint})' : '정답을 써요', lq['placeholder']);
      }
      sim.start();
      final actions = (legacy['actions'] as List).cast<Map<String, dynamic>>();
      var ai = 0, doneFrame = -1;
      for (var f = 0; f < (sc['maxFrames'] as int) && !done; f++) {
        while (ai < actions.length && actions[ai]['f'] == f) {
          final a = actions[ai++];
          switch (a['a']) {
            case 'choice':
              sim.pressChoice(a['i'] as int);
            case 'key':
              sim.padKey(a['k'] as String);
            case 'text':
              if (!sim.paused) sim.judgeText(a['v'] as String);
            case 'pause':
              sim.pause();
            case 'resume':
              sim.resume();
          }
        }
        if (done) {
          doneFrame = f;
          break;
        }
        t += dt;
        sim.tick(dt);
        if (done) doneFrame = f;
      }
      expect(ai, actions.length, reason: '입력이 모두 쓰이지 않음');
      expect(result, legacy['result'], reason: 'legacy 결과와 다름');
      expect(doneFrame, legacy['doneFrame']);
      final v = validateResult(manifest, settings, result, t);
      expect(v.ok, isTrue, reason: v.reason);
    });
  }
}
