// 게임을 프레임워크(GameHost) 안에서 끝까지 플레이하고(자동 테스트 지점 ctx.setDebugTargets 를 누름),
// 결과가 manifest result_schema·validation(서버와 같은 규칙)을 통과하는지 확인한다. (템플릿 테스트와 같은 구조)
import 'dart:io';
import 'dart:math' as math;

import 'package:cg_game_snow_maze/snow_maze.dart';
import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:cg_game_snow_maze/src/logic.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const module = 'snow_maze';

class _Time {
  double t = 0;
  double call() => t;
}

class _Backend implements GameBackend {
  _Backend(this.m, this.level, this.mode, this.time);
  final GameManifest m;
  final String level, mode;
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
    settings = applyMode(m, effectiveSettings(m, null, level), mode);
    startedAt = time.t;
    return {'ok': true, 'session_id': 'S-$level', 'submit_key': 'K', 'settings': settings, 'difficulty': level, 'mode': mode};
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

/// 한 판 끝까지. [tapEvery] 프레임마다 debug 지점을 누른다.
Future<(GameSessionController, _Backend)> playOnce(WidgetTester tester, GameManifest manifest, String level, String mode,
    {double width = 320, double height = 568, int tapEvery = 4, int maxFrames = 6000}) async {
  tester.view.physicalSize = Size(width * 2, height * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final time = _Time();
  final be = _Backend(manifest, level, mode, time);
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
  await tester.ensureVisible(find.text('▶ 시작하기'));
  await tester.pump();
  await tester.tap(find.text('▶ 시작하기'));
  await tester.pump();
  await tester.pump();
  for (var i = 0; i < maxFrames && (c.phase == GamePhase.countdown || c.phase == GamePhase.playing); i++) {
    time.t += 0.05;
    await tester.pump(const Duration(milliseconds: 50));
    if (c.phase == GamePhase.playing && i % tapEvery == 0) {
      for (final p in c.debugTargetsGlobal()) {
        await tester.tapAt(p);
      }
    }
  }
  await tester.pump();
  return (c, be);
}

void main() {
  final manifest = GameManifest.parse(File('manifest.json').readAsStringSync());

  test('manifest: module 이름·필수 항목', () {
    expect(manifest.module, module);
    for (final lv in levelKeys) {
      expect(manifest.defaultSettings[lv], isNotNull, reason: lv);
    }
  });

  for (final (level, mode, minSide) in [('lv1', 'normal', 64.0), ('lv3', 'normal', 48.0), ('lv2', 'assist', 64.0)]) {
    test('$level/$mode: 방향 버튼 ${minSide.toInt()}px 이상 (320×500 게임 영역)', () {
      final m = manifest;
      final g = createGame() as SnowMazeGame;
      final logic = MazeLogic(settings: applyMode(m, effectiveSettings(m, null, level), mode), big: minSide == 64, random: () => 0.5);
      final l = logic.layout(320, 500);
      final side = minSide == 64 ? 8.0 : 10.0;
      final bw = (320 - side * 2 - 8 * 3) / 4, bh = l.padH - 16;
      expect(math.min(bw, bh), greaterThanOrEqualTo(minSide));
      expect(g, isNotNull);
    });
  }

  for (final (level, mode) in [('lv1', 'assist'), ('lv3', 'normal'), ('lv6', 'challenge')]) {
    testWidgets('$level/$mode: 자동 플레이로 끝까지 → 결과가 서버 검증 규칙 통과', (tester) async {
      final (c, be) = await playOnce(tester, manifest, level, mode);
      expect(c.phase, GamePhase.result);
      final item = be.submits.single;
      final result = (item['result'] as Map).cast<String, Object?>();
      expect(checkResultKeys(manifest.resultSchema, result), isEmpty);
      expect(be.outcome!.ok, isTrue, reason: be.outcome!.reason);
      checkResult(result, be.settings);
      expect(c.ctx, isNull, reason: 'destroy 후 정리');
      await tester.pump(const Duration(seconds: 3));
    });
  }
}

/// 길을 아는 봇이 방향 버튼을 눌러 열쇠를 모두 찾고 탈출한다.
void checkResult(Map<String, Object?> r, Map<String, dynamic> s) {
  expect(r['escaped'], 1);
  expect(r['has_key'], 1);
  expect(r['keys'], s['keys']);
  expect(r['time_left'] as int, greaterThan(0));
}
