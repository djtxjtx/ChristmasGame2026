// legacy game.js 와의 동등성: test/fixtures/legacy_runs.json (legacy game.js 를 Node 에서 돌린 기록)의
// 입력을 같은 난수 수열·같은 dt 로 Dart [CatchLogic] 에 재생해 진행 기록(trace)·끝난 프레임·결과 JSON 이
// 정확히 같은지 확인하고, 결과가 서버 규칙(validateResult)을 통과하는지도 본다.
import 'dart:io';

import 'package:cg_game_catch_gifts/src/logic.dart';
import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import 'equivalence/equiv_util.dart';

Map<String, dynamic> replay(Map<String, dynamic> run, List<List<dynamic>> traceOut) {
  final settings = (run['settings'] as Map).cast<String, dynamic>();
  final logic = CatchLogic(settings: settings, random: mulberry32(run['seed'] as int));
  logic.resize((run['W'] as num).toDouble(), (run['H'] as num).toDouble());
  final ev = eventsByFrame(run);
  final dt = dtSeq(run['dtSeed'] as int);
  var el = 0.0;
  for (var f = 0; f < 20000; f++) {
    final d = dt();
    el += d;
    for (final e in ev[f] ?? const <List<dynamic>>[]) {
      switch (e[1]) {
        case 'down':
          logic.pointerDown((e[2] as num).toDouble());
        case 'move':
          logic.pointerMove((e[2] as num).toDouble());
        case 'up':
          break;
      }
    }
    final done = logic.update(d, el);
    if (f % 30 == 0 || done) traceOut.add([f, logic.score, logic.lives, logic.items.length, logic.santaX]);
    if (done) return {'frame': f, 'elapsed': el, 'result': logic.result()};
  }
  throw StateError('did not finish');
}

void main() {
  final runs = loadRuns();
  final manifest = GameManifest.parse(File('manifest.json').readAsStringSync());

  test('fixtures cover lv1~lv6 × normal/assist/challenge', () {
    final combos = {for (final r in runs) '${r['level']}/${r['mode']}'};
    expect(combos.length, 18);
  });

  for (final run in runs) {
    test('${run['level']} ${run['mode']} seed=${run['seed']} ${run['W']}x${run['H']}: legacy 와 같은 진행·결과', () {
      // 서버 설정값 = Dart 프레임워크 사본(effectiveSettings + applyMode) 과도 같아야 한다.
      final dartSettings = applyMode(manifest, effectiveSettings(manifest, null, run['level'] as String), run['mode'] as String);
      expect(dartSettings, run['settings']);
      final trace = <List<dynamic>>[];
      final out = replay(run, trace);
      expect(out['frame'], run['completeFrame']);
      expect(out['elapsed'], run['elapsed']);
      expect(trace, run['trace']);
      expect(out['result'], run['result']);
      final v = validateResult(manifest, dartSettings, out['result'], (out['elapsed'] as double) + 3);
      expect(v.ok, isTrue, reason: v.reason);
      expect(v.ok, (run['server'] as Map)['ok'], reason: 'Dart 검증 = legacy python 검증');
    });
  }
}
