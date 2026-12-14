// legacy game.js 와의 동등성: test/fixtures/legacy_runs.json (legacy game.js 를 Node 에서 돌린 기록)의
// 미로(벽·열쇠·선물 위치)·화면 배치가 같은 난수 수열에서 똑같이 만들어지는지, 같은 입력(버튼·스와이프)을 같은 dt 로
// 재생했을 때 진행 기록·끝난 프레임·결과 JSON 이 정확히 같은지, 결과가 서버 규칙을 통과하는지 확인한다.
import 'dart:io';

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:cg_game_snow_maze/src/logic.dart';
import 'package:flutter_test/flutter_test.dart';

import 'equivalence/equiv_util.dart';

void main() {
  final runs = loadRuns();
  final manifest = GameManifest.parse(File('manifest.json').readAsStringSync());

  test('fixtures cover lv1~lv6 × normal/assist/challenge, 탈출·시간 초과·힌트', () {
    expect({for (final r in runs) '${r['level']}/${r['mode']}'}.length, 18);
    expect(runs.any((r) => (r['result'] as Map)['escaped'] == 0), isTrue);
    expect(runs.any((r) => (r['trace'] as List).any((t) => t[7] == true)), isTrue, reason: '길 안내 힌트');
  });

  for (final run in runs) {
    final level = run['level'] as String, mode = run['mode'] as String;
    test('$level $mode seed=${run['seed']} ${run['W']}x${run['H']}: legacy 와 같은 미로·진행·결과', () {
      final settings = applyMode(manifest, effectiveSettings(manifest, null, level), mode);
      expect(settings, run['settings']);
      final big = level == 'lv1' || mode == 'assist';
      final logic = MazeLogic(settings: settings, big: big, random: mulberry32(run['seed'] as int));
      final init = run['extra'] as Map;
      expect([logic.cols, logic.rows, logic.numKeys], [init['C'], init['R'], init['keysNeeded']]);
      expect(logic.open, init['open']);
      expect({for (final e in logic.items.entries) '${e.key}': e.value}, init['items']);
      final lay = logic.layout((run['W'] as num).toDouble(), (run['H'] as num).toDouble());
      expect([lay.cell, lay.ox, lay.oy], [init['cell'], init['ox'], init['oy']]);

      final ev = eventsByFrame(run);
      final dt = dtSeq(run['dtSeed'] as int);
      var el = 0.0;
      final trace = <List<dynamic>>[];
      int? endFrame;
      for (var f = 0; f < 20000; f++) {
        final d = dt();
        el += d;
        for (final e in ev[f] ?? const <List<dynamic>>[]) {
          switch (e[1]) {
            case 'btn':
              logic.buttonDown(e[2] as String, e[3] as int, el);
            case 'btnup':
              logic.buttonUp(e[2] as int);
            case 'swipe':
              logic.swipe(e[2] as String, el);
          }
        }
        final done = logic.update(d, el);
        if (f % 30 == 0 || done) {
          trace.add([f, logic.px, logic.py, logic.moving, logic.keysFound, logic.gifts, logic.escaped, logic.hintShown(el)]);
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
