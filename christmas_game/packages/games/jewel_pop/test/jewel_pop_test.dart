// 템플릿 게임을 프레임워크(GameHost) 안에서 끝까지 플레이하고,
// 결과가 manifest.json 의 result_schema·validation 규칙(서버와 같은 규칙)을 통과하는지 확인한다.
// 새 게임을 만들 때 이 테스트도 같이 복사해 모듈 이름만 바꾸면 된다.
import 'dart:io';

import 'package:cg_game_jewel_pop/jewel_pop.dart';
import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const module = 'jewel_pop';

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
    expect(manifest.resultSchema.keys, containsAll(['score', 'moves', 'best_combo', 'pieces']));
    for (final lv in levelKeys) {
      expect(manifest.defaultSettings[lv], isNotNull, reason: lv);
    }
  });

  for (final level in ['lv1', 'lv4', 'lv6']) {
    testWidgets('$level: 장식을 눌러 바꾸며 끝까지 → 결과가 서버 검증 규칙 통과', (tester) async {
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
      for (var i = 0; i < 4000 && (c.phase == GamePhase.countdown || c.phase == GamePhase.playing); i++) {
        time.t += 0.05;
        await tester.pump(const Duration(milliseconds: 50));
        if (c.phase == GamePhase.playing && i % 4 == 0) {
          for (final p in c.debugTargetsGlobal()) {
            await tester.tapAt(p);
            await tester.pump(const Duration(milliseconds: 16));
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
      expect(result['moves'], greaterThan(5));
      expect(result['pieces'], greaterThanOrEqualTo((result['moves'] as int) * 3));
      expect(taps, greaterThan(10));
      expect(item['client_elapsed'], closeTo(be.settings['time_limit'] as num, 1.5)); // 마지막 연쇄는 끝까지 터진 뒤 종료
      expect(c.ctx, isNull, reason: 'destroy 후 정리');
      await tester.pump(const Duration(seconds: 3));
    });
  }
}
