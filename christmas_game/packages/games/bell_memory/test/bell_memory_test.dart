// 템플릿 게임을 프레임워크(GameHost) 안에서 끝까지 플레이하고,
// 결과가 manifest.json 의 result_schema·validation 규칙(서버와 같은 규칙)을 통과하는지 확인한다.
// 새 게임을 만들 때 이 테스트도 같이 복사해 모듈 이름만 바꾸면 된다.
import 'dart:io';

import 'package:cg_game_bell_memory/bell_memory.dart';
import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const module = 'bell_memory';

class _Time {
  double t = 0;
  double call() => t;
}

class _Backend implements GameBackend {
  _Backend(this.m, this.level, this.time);
  final GameManifest m;
  final String level;
  final _Time time;
  Map<String, dynamic> settings = {};
  double startedAt = 0, pausedAt = 0, pausedTotal = 0;
  final submits = <Map<String, dynamic>>[];
  ValidationOutcome? outcome;

  @override
  Future<Map<String, dynamic>> info(String id, {bool preview = false, String? difficulty, String? mode}) async => {
        'ok': true,
        'playable': true,
        'game': {'id': id, 'module': module, 'name': m.title, 'howto_cards': m.raw['howto_cards']},
      };
  @override
  Future<Map<String, dynamic>> start(Map<String, dynamic> body) async {
    settings = effectiveSettings(m, null, level);
    startedAt = time.t;
    return {'ok': true, 'session_id': 'S-$level', 'submit_key': 'K', 'settings': settings, 'difficulty': level, 'mode': 'normal'};
  }

  @override
  Future<Map<String, dynamic>> pause(String sid) async {
    pausedAt = time.t;
    return {'ok': true};
  }

  @override
  Future<Map<String, dynamic>> resume(String sid) async {
    pausedTotal += time.t - pausedAt;
    return {'ok': true};
  }

  @override
  Future<Map<String, dynamic>> abandon(String sid) async => {'ok': true};
  @override
  Future<Map<String, dynamic>> submit(Map<String, dynamic> item) async {
    submits.add(item);
    outcome = validateResult(m, settings, item['result'], time.t - startedAt - pausedTotal);
    final score = (item['result'] as Map)['score'] as int;
    return {
      'ok': outcome!.ok,
      'error': outcome!.reason,
      'result': {'score': score, 'score_text': '$score점', 'stars': starsFor(score, settings), 'coins': 0},
    };
  }
}

void main() {
  final manifest = GameManifest.parse(File('manifest.json').readAsStringSync());

  test('manifest: module 이름·필수 항목', () {
    expect(manifest.module, module);
    expect(manifest.resultSchema.keys, containsAll(['score', 'rounds', 'max_len', 'lives_left', 'success', 'mistakes']));
    for (final lv in levelKeys) {
      expect(manifest.defaultSettings[lv], isNotNull, reason: lv);
    }
  });

  // legacy tests/test_api.py test_bell_validation_all_levels_and_modes 를 그대로 옮김
  test('잘하는 학생의 빠른 정상 기록은 모든 단계·모드에서 통과, 불가능한 기록은 거부', () {
    for (final lv in levelKeys) {
      for (final mode in ['normal', 'assist', 'challenge']) {
        final st = applyMode(manifest, effectiveSettings(manifest, null, lv), mode);
        for (final tap in [0.25, 0.5, 1.0]) {
          final s = st['start_len'] as int, g = st['goal_len'] as int, fl = (st['flash_ms'] as num) / 1000;
          var flashes = 0;
          for (var k = s; k <= g; k++) {
            flashes += k;
          }
          const gap = 1.6;
          final dur = 0.6 * (g - s + 1) + flashes * fl + flashes * tap + gap * (g - s);
          final left = ((st['time_limit'] as num) - dur).toInt();
          final score = 10 * flashes + (st['lives'] as int) * 30 + (left > 0 ? left : 0);
          final v = validateResult(manifest, st,
              {'score': score, 'rounds': g - s + 1, 'max_len': g, 'lives_left': st['lives'], 'success': 1, 'mistakes': 0}, dur);
          expect(v.ok, isTrue, reason: '$lv $mode $tap $score $dur ${v.reason}');
          expect(starsFor(score, st), greaterThanOrEqualTo(2), reason: '$lv $mode');
        }
        expect(validateResult(manifest, st, {'score': 5000}, 60).ok, isFalse);
        expect(validateResult(manifest, st, {'score': 600}, 3).ok, isFalse);
      }
    }
  });

  for (final level in ['lv1', 'lv3', 'lv6']) {
    testWidgets('$level: 보여 준 차례대로 종을 눌러 목표 길이까지 → 결과가 서버 검증 규칙 통과', (tester) async {
      tester.view.physicalSize = const Size(320 * 2, 568 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final time = _Time();
      final be = _Backend(manifest, level, time);
      late GameSessionController c;
      await tester.pumpWidget(WidgetsApp(
        color: const Color(0xFF000000),
        builder: (_, _) => GameHost(
          gameId: module,
          preview: true,
          backend: be,
          registry: GameRegistry([
            GameRegistryEntry(module: module, packageName: 'cg_game_$module', load: () async => createGame, resultSchema: manifest.resultSchema),
          ]),
          resultQueue: ResultQueue(MemoryStore()),
          timeSource: time.call,
          seed: 42,
          lowFx: true,
          onController: (x) => c = x,
        ),
      ));
      await tester.pump();
      await tester.tap(find.text('▶ 시작하기'));
      await tester.pump();
      await tester.pump();
      var taps = 0;
      for (var i = 0; i < 6000 && (c.phase == GamePhase.countdown || c.phase == GamePhase.playing); i++) {
        time.t += 0.05;
        await tester.pump(const Duration(milliseconds: 50));
        if (c.phase == GamePhase.playing && i % 8 == 0) {
          for (final p in c.debugTargetsGlobal()) {
            await tester.tapAt(p);
            taps++;
          }
        }
      }
      await tester.pump();
      expect(c.phase, GamePhase.result);
      final item = be.submits.single;
      final result = (item['result'] as Map).cast<String, Object?>();
      expect(checkResultKeys(manifest.resultSchema, result), isEmpty);
      expect(be.outcome!.ok, isTrue, reason: be.outcome!.reason);
      expect(result['success'], 1);
      expect(result['mistakes'], 0);
      expect(result['max_len'], be.settings['goal_len']);
      expect(taps, greaterThan(5));
      expect(starsFor(result['score'] as num, be.settings), greaterThanOrEqualTo(2));
      expect(c.ctx, isNull, reason: 'destroy 후 정리');
      await tester.pump(const Duration(seconds: 3));
    });
  }
}
