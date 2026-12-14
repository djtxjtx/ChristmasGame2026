// legacy game.js 와의 동등성: test/fixtures/legacy_runs.json (legacy game.js 를 Node 에서 돌린 기록)의 시드로
// Dart [SpotLogic] 이 같은 장면(물건 수·다른 곳 위치·크기·종류·다른 그림 쪽)과 같은 그림 배치를 만드는지,
// 같은 입력(터치 좌표·힌트)을 같은 dt 로 재생했을 때 진행 기록·끝난 프레임·결과 JSON 이 정확히 같은지 확인한다.
import 'dart:io';

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:cg_game_spot_diff/src/logic.dart';
import 'package:flutter_test/flutter_test.dart';

import 'equivalence/equiv_util.dart';

void main() {
  final runs = loadRuns();
  final manifest = GameManifest.parse(File('manifest.json').readAsStringSync());

  test('fixtures cover lv1~lv6 × normal/assist/challenge, 힌트·시간 초과', () {
    expect({for (final r in runs) '${r['level']}/${r['mode']}'}.length, 18);
    expect(runs.any((r) => (r['result'] as Map)['hints'] > 0), isTrue);
    expect(runs.any((r) => (r['result'] as Map)['found'] < r['settings']['diff_count']), isTrue);
  });

  test('Mulberry32 (웹 안전 16bit 곱) = legacy mulberry32', () {
    for (final seed in [0, 1, 42, 0x7fffffff, 0xffffffff, 123456789]) {
      final a = Mulberry32(seed), b = mulberry32(seed);
      for (var i = 0; i < 2000; i++) {
        expect(a.next(), b());
      }
    }
  });

  for (final run in runs) {
    final level = run['level'] as String, mode = run['mode'] as String;
    test('$level $mode seed=${run['seed']} ${run['W']}x${run['H']}: legacy 와 같은 장면·진행·결과', () {
      final settings = applyMode(manifest, effectiveSettings(manifest, null, level), mode);
      expect(settings, run['settings']);
      final init = run['extra'] as Map;
      final rnd = mulberry32(run['seed'] as int);
      rnd(); // legacy 는 첫 규칙 난수를 장면 시드 계산에 썼다
      final logic = SpotLogic(settings: settings, big: level == 'lv1' || mode == 'assist', seed: init['seed'] as int, random: rnd);
      expect(logic.objs.length, init['objects']);
      expect(logic.diffCopy, init['diffCopy']);
      expect([for (final d in logic.diffs) [d.x, d.y, d.r, d.kind]],
          [for (final d in (init['diffs'] as List).cast<Map>()) [d['x'], d['y'], d['r'], d['kind']]]);
      logic.layout((run['W'] as num).toDouble(), (run['H'] as num).toDouble());
      expect([for (final p in logic.pics) [p.x, p.y, p.w, p.h]], [for (final p in (init['pics'] as List).cast<Map>()) [p['x'], p['y'], p['w'], p['h']]]);

      final ev = eventsByFrame(run);
      final dt = dtSeq(run['dtSeed'] as int);
      var el = 0.0;
      final trace = <List<dynamic>>[];
      int? endFrame;
      for (var f = 0; f < 20000; f++) {
        el += dt();
        for (final e in ev[f] ?? const <List<dynamic>>[]) {
          if (e[1] == 'hint') {
            logic.useHint(el);
          } else {
            logic.tap((e[2] as num).toDouble(), (e[3] as num).toDouble(), el);
          }
        }
        final done = logic.update(el);
        if (f % 30 == 0 || done) {
          final h = logic.hint;
          trace.add([f, logic.score, logic.diffs.map((d) => d.found ? 1 : 0).join(), logic.hintReady, h != null && el < h.until, h?.idx ?? -1, logic.hintsUsed]);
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
