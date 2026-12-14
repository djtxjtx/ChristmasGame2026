// legacy game.js 와의 동등성: test/fixtures/legacy_runs.json (legacy game.js 를 Node 에서 돌린 기록)의 입력(카드 누르기)을
// 같은 난수 수열(카드 섞기)·같은 dt 로 Dart [MemoryLogic] 에 재생해 진행 기록·끝난 프레임·결과 JSON·카드 배치가
// 정확히 같은지 확인하고, 결과가 서버 규칙(validateResult)을 통과하는지도 본다.
import 'dart:io';

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:cg_game_memory_cards/src/logic.dart';
import 'package:flutter_test/flutter_test.dart';

import 'equivalence/equiv_util.dart';

void main() {
  final runs = loadRuns();
  final manifest = GameManifest.parse(File('manifest.json').readAsStringSync());

  test('fixtures cover lv1~lv6 × normal/assist/challenge', () {
    expect({for (final r in runs) '${r['level']}/${r['mode']}'}.length, 18);
    expect(runs.any((r) => (r['trace'] as List).last[4] > 0), isTrue, reason: '짝 도움(pair_hint) 경우 포함');
    expect(runs.any((r) => (r['result'] as Map)['matched'] < r['settings']['pairs']), isTrue, reason: '시간 초과 경우 포함');
  });

  for (final run in runs) {
    final level = run['level'] as String, mode = run['mode'] as String;
    test('$level $mode seed=${run['seed']} ${run['W']}x${run['H']}: legacy 와 같은 진행·결과·배치', () {
      final settings = applyMode(manifest, effectiveSettings(manifest, null, level), mode);
      expect(settings, run['settings']);
      final levelNum = int.parse(level.substring(2));
      final logic = MemoryLogic(settings: settings, levelNum: levelNum, big: levelNum == 1 || mode == 'assist', random: mulberry32(run['seed'] as int));
      // 카드 배치 (legacy layout())
      final lay = logic.layout((run['W'] as num).toDouble(), (run['H'] as num).toDouble());
      final ex = run['extra'] as Map;
      final grid = (ex['grid'] as List).cast<num>();
      final cards = (ex['cards'] as List).cast<List>();
      for (var i = 0; i < cards.length; i++) {
        expect([lay.rects[i].x, lay.rects[i].y, lay.cardW, lay.cardH], [grid[0] + cards[i][0], grid[1] + cards[i][1], cards[i][2], cards[i][3]],
            reason: 'card $i');
      }
      final ev = eventsByFrame(run);
      final dt = dtSeq(run['dtSeed'] as int);
      var el = 0.0;
      final trace = <List<dynamic>>[];
      int? endFrame;
      for (var f = 0; f < 20000; f++) {
        el += dt();
        for (final e in ev[f] ?? const <List<dynamic>>[]) {
          logic.tapCard(e[2] as int, el);
        }
        final done = logic.update(el);
        if (f % 30 == 0 || done) {
          trace.add([f, logic.phase, logic.matched, logic.misses, logic.hints, logic.maxStreak,
            logic.cards.map((c) => c.done ? 'd' : c.open ? 'o' : 'c').join()]);
        }
        if (done) {
          endFrame = f;
          break;
        }
      }
      expect(endFrame, run['completeFrame']);
      expect(el, run['elapsed']);
      expect(trace, run['trace']);
      expect(logic.result(), run['result']);
      final v = validateResult(manifest, settings, logic.result(), el + 3);
      expect(v.ok, isTrue, reason: v.reason);
      expect(v.ok, (run['server'] as Map)['ok']);
    });
  }
}
