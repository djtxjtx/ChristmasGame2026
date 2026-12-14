// legacy game.js 와의 동등성: 같은 설정·같은 난수 시드·같은 프레임의 같은 입력
// → 고른 낱말·글자 블록(섞인 순서·헷갈리는 글자)·결과 JSON·끝난 프레임이 같아야 한다.
// legacy 결과는 test/equivalence/gen_legacy.mjs 가 실제 Chromium 에서 legacy game.js 를 돌려 기록한 것.
import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:cg_game_typing_magic/src/tm_sim.dart';
import 'package:flutter_test/flutter_test.dart';

import 'equivalence/eq_support.dart';

void main() {
  final manifest = loadManifest();
  final scenarios = loadScenarios();

  test('시나리오 수 (lv1~lv6 × normal/assist/challenge × 4가지 플레이)', () => expect(scenarios.length, 72));

  for (final sc in scenarios) {
    test('${sc['id']}', () {
      final level = sc['level'] as String, mode = sc['mode'] as String;
      final settings = (sc['settings'] as Map).cast<String, dynamic>();
      expect(sameSettings(dartSettings(manifest, level, mode), settings), isTrue, reason: '설정 계산이 서버와 다름');
      final legacy = (sc['legacy'] as Map).cast<String, dynamic>();
      final extra = (legacy['extra'] as Map).cast<String, dynamic>();
      final dt = (sc['dt'] as num).toDouble();
      final lowFx = sc['lowFx'] == true;
      var t = 0.0;
      var done = false;
      late TypingSim sim;
      Map<String, int>? result;
      sim = TypingSim(
        settings: settings,
        rnd: mulberry32(sc['seed'] as int),
        now: () => t,
        big: level == 'lv1' || mode == 'assist',
        fxOn: () => !lowFx,
        onComplete: () {
          if (done) return;
          done = true;
          sim.end();
          result = sim.result();
        },
      );
      sim.load();
      sim.start();
      final blocksSeen = <Map<String, Object?>>[];
      String? blockKey;
      final actions = (legacy['actions'] as List).cast<Map<String, dynamic>>();
      var ai = 0, doneFrame = -1;
      for (var f = 0; f < (sc['maxFrames'] as int) && !done; f++) {
        if (sim.blocks && sim.idx >= 0 && sim.idx < sim.k) {
          final key = '${sim.idx}:${sim.blockList.map((b) => b.ch).join()}';
          if (key != blockKey) {
            blockKey = key;
            blocksSeen.add({'idx': sim.idx, 'word': sim.word, 'blocks': [for (final b in sim.blockList) b.ch]});
          }
        }
        while (ai < actions.length && actions[ai]['f'] == f) {
          final a = actions[ai++];
          switch (a['a']) {
            case 'begin':
              sim.begin();
            case 'switch':
              sim.switchToBlocks();
            case 'input':
              sim.autoCheck(a['v'] as String);
            case 'submit':
              sim.submitWord(a['v'] as String);
            case 'block':
              sim.blockDown(a['i'] as int);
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
        sim.tick();
        if (done) doneFrame = f;
      }
      expect(ai, actions.length, reason: '입력이 모두 쓰이지 않음');
      final lw = (extra['words'] as List).cast<String>();
      expect(sim.words.sublist(0, lw.length), lw, reason: '고른 낱말');
      expect(blocksSeen, extra['blocks'], reason: '글자 블록');
      expect(result, legacy['result'], reason: 'legacy 결과와 다름');
      expect(doneFrame, legacy['doneFrame']);
      final v = validateResult(manifest, settings, result, t);
      expect(v.ok, isTrue, reason: v.reason);
    });
  }
}
