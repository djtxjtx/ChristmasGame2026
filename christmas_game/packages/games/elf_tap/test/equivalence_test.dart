// legacy game.js 와의 동등성: test/fixtures/legacy_runs.json (legacy game.js 를 Node 에서 돌린 기록)의 구멍 배치가 같은지,
// 같은 입력(터치 좌표)을 같은 난수 수열(나오는 구멍·요정/산타 주머니)·같은 dt 로 재생했을 때 진행 기록·끝난 프레임·
// 결과 JSON(avg_reaction_ms 포함)이 정확히 같은지, 결과가 서버 규칙을 통과하는지 확인한다.
import 'dart:io';

import 'package:cg_game_elf_tap/src/logic.dart';
import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import 'equivalence/equiv_util.dart';

void main() {
  final runs = loadRuns();
  final manifest = GameManifest.parse(File('manifest.json').readAsStringSync());

  test('fixtures cover lv1~lv6 × normal/assist/challenge, 산타 누름·놓침', () {
    expect({for (final r in runs) '${r['level']}/${r['mode']}'}.length, 18);
    expect(runs.any((r) => (r['result'] as Map)['wrong'] > 0), isTrue);
    expect(runs.any((r) => (r['result'] as Map)['missed'] > 0), isTrue);
  });

  for (final run in runs) {
    final level = run['level'] as String, mode = run['mode'] as String;
    test('$level $mode seed=${run['seed']} ${run['W']}x${run['H']}: legacy 와 같은 배치·진행·결과', () {
      final settings = applyMode(manifest, effectiveSettings(manifest, null, level), mode);
      expect(settings, run['settings']);
      final logic = ElfLogic(settings: settings, random: mulberry32(run['seed'] as int));
      logic.resize((run['W'] as num).toDouble(), (run['H'] as num).toDouble());
      final holes = ((run['extra'] as Map)['holes'] as List).cast<Map>();
      expect(logic.holes.length, holes.length);
      for (var i = 0; i < holes.length; i++) {
        final a = logic.holes[i], b = holes[i];
        expect([a.x, a.y, a.hx, a.hy, a.rx, a.cx, a.cy, a.cw, a.ch], [b['x'], b['y'], b['hx'], b['hy'], b['rx'], b['cx'], b['cy'], b['cw'], b['ch']]);
      }
      final ev = eventsByFrame(run);
      final dt = dtSeq(run['dtSeed'] as int);
      var el = 0.0;
      final trace = <List<dynamic>>[];
      int? endFrame;
      for (var f = 0; f < 20000; f++) {
        final d = dt();
        el += d;
        for (final e in ev[f] ?? const <List<dynamic>>[]) {
          logic.tap((e[2] as num).toDouble(), (e[3] as num).toDouble(), el);
        }
        final done = logic.update(d, el);
        if (f % 30 == 0 || done) {
          trace.add([f, logic.score, logic.caught, logic.missed, logic.wrong, logic.targets.length, logic.maxElves,
            logic.caught > 0 ? logic.rtSum / logic.caught : 0]);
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
