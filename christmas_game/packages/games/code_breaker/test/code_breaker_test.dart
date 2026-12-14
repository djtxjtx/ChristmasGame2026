// 암호 해독을 프레임워크(GameHost) 안에서 끝까지 플레이하고,
// 결과가 manifest.json 의 result_schema·validation 규칙(서버와 같은 규칙)을 통과하는지 확인한다.
import 'dart:convert';
import 'dart:io';

import 'package:cg_game_code_breaker/code_breaker.dart';
import 'package:cg_game_code_breaker/src/cb_sim.dart';
import 'package:cg_game_code_breaker/src/emoji_text.dart';
import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const module = 'code_breaker';

class _Time {
  double t = 0;
  double call() => t;
}

class _Backend implements GameBackend {
  _Backend(this.m, this.level, this.time, [this.mode = 'normal']);
  final String mode;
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
    settings = applyMode(m, effectiveSettings(m, null, level), mode);
    startedAt = time.t;
    return {'ok': true, 'session_id': 'S-$level-$mode', 'submit_key': 'K', 'settings': settings, 'difficulty': level, 'mode': mode};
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
    expect(manifest.resultSchema.keys, containsAll(['score', 'correct', 'answered']));
    for (final lv in levelKeys) {
      expect(manifest.defaultSettings[lv], isNotNull, reason: lv);
    }
  });

  test('questions_data.dart == questions.json (게임 조각 안에 넣은 사본)', () {
    expect(jsonDecode(File('questions.json').readAsStringSync()), loadBank());
  });

  test('문제·보기에 나오는 이모지는 모두 그림이 있음', () {
    final texts = <String>['🔐', '🔓', '🔒', '🎄⭐🔔🎁⛄🧦🍪🦌'];
    for (final lv in loadBank()!.values) {
      for (final q in lv as List) {
        texts.add('${q['q']}');
        texts.addAll([for (final x in (q['choices'] as List?) ?? const []) '$x']);
        texts.addAll([for (final x in (q['lines'] as List?) ?? const []) '$x']);
      }
    }
    final emojiRe = RegExp(r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}]', unicode: true);
    for (final t in texts) {
      final rest = splitEmoji(t).where((p) => p.$2 == null).map((p) => p.$1).join();
      expect(emojiRe.hasMatch(rest), isFalse, reason: '그림 없는 이모지: $t');
    }
  });

  test('norm: 한글 NFC·공백·대소문자 (legacy norm 과 같음)', () {
    // '눈사람' 을 첫가끝(조합형 자모)으로 쓴 것
    const nfd = '눈사람';
    expect(cbNorm(nfd), '눈사람');
    expect(cbNorm('  산타 클로스 '), '산타클로스');
    expect(cbNorm('SnoW'), 'snow');
    expect(cbNorm(null), '');
  });

  test('legacy 점수 규칙: 정답 100 + 빠르기 보너스(4초 이하 50 → 16초 0), 숫자판 +2초·글자 +6초 여유', () {
    for (final (type, t, want) in [('choice', 1.0, 150), ('choice', 10.0, 125), ('choice', 16.0, 100), ('number', 6.0, 150), ('text', 22.0, 100), ('text', 13.0, 138)]) {
      var now = 0.0;
      final sim = CodeBreakerSim(settings: const {'question_count': 3, 'time_limit': 600, 'level': 3}, rnd: () => 0.3, now: () => now, levelNum: 3);
      sim.load();
      sim.start();
      sim.tick(0.5); // 잠금 풀림 (qStart = 0)
      sim.cur!.type = type;
      now = t;
      sim.judge(true, '');
      expect(sim.score, want, reason: '$type $t');
    }
  });

  test('한 문제 최대 150점 × 문제 수 = 서버 max_score, 빠른 만점 기록 통과·불가능한 기록 거부', () {
    for (final lv in levelKeys) {
      for (final mode in ['normal', 'assist', 'challenge']) {
        final st = applyMode(manifest, effectiveSettings(manifest, null, lv), mode);
        final n = st['question_count'] as int;
        // 문제마다 잠금 0.5초 + 1.5초 풀이 + 정답 표시 0.9초
        final dur = n * (0.5 + 1.5 + 0.9);
        final v = validateResult(manifest, st, {'score': n * 150, 'correct': n, 'answered': n}, dur);
        expect(v.ok, isTrue, reason: '$lv $mode ${v.reason}');
        expect(starsFor(n * 150, st), 3);
        expect(validateResult(manifest, st, {'score': n * 150 + 1, 'correct': n, 'answered': n}, 600).ok, isFalse);
        expect(validateResult(manifest, st, {'score': 100, 'correct': 1, 'answered': 1}, 1).ok, isFalse);
      }
    }
  });

  for (final (level, mode) in [('lv1', 'normal'), ('lv3', 'normal'), ('lv6', 'challenge'), ('lv2', 'assist')]) {
    testWidgets('$level/$mode: 보기·숫자판·글자 입력(한글 조합 중 확인 포함)으로 끝까지 → 서버 검증 통과', (tester) async {
      tester.view.physicalSize = const Size(320 * 2, 568 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final time = _Time();
      final be = _Backend(manifest, level, time, mode);
      late GameSessionController c;
      CodeBreakerGame? g;
      await tester.pumpWidget(WidgetsApp(
        color: const Color(0xFF000000),
        builder: (_, _) => GameHost(
          gameId: module,
          preview: true,
          backend: be,
          registry: GameRegistry([
            GameRegistryEntry(
                module: module,
                packageName: 'cg_game_$module',
                load: () async => () => g = createGame() as CodeBreakerGame,
                resultSchema: manifest.resultSchema),
          ]),
          resultQueue: ResultQueue(MemoryStore()),
          timeSource: time.call,
          seed: 7,
          lowFx: true,
          onController: (x) => c = x,
        ),
      ));
      await tester.pump();
      await tester.tap(find.text('▶ 시작하기'));
      await tester.pump();
      await tester.pump();
      var texts = 0, composed = 0, minTarget = 999.0;
      for (var i = 0; i < 4000 && (c.phase == GamePhase.countdown || c.phase == GamePhase.playing); i++) {
        time.t += 0.05;
        await tester.pump(const Duration(milliseconds: 50));
        if (c.phase != GamePhase.playing || i % 6 != 0) continue;
        final sim = g!.sim;
        final q = sim.cur;
        if (q == null || sim.locked) continue;
        final mt = g!.debugMinTarget();
        if (mt < minTarget) minTarget = mt;
        if (q.type == 'text') {
          final ans = (q.answer as List).first as String;
          await tester.tap(find.byType(EditableText));
          await tester.pump();
          // 마지막 글자가 조합 중인 채로 [확인] → 포커스를 빼서 조합을 확정한 뒤 판정 (마지막 글자 빠짐·중복 없음)
          final part = ans.substring(0, ans.length - 1);
          tester.testTextInput.updateEditingValue(TextEditingValue(
              text: ans, selection: TextSelection.collapsed(offset: ans.length), composing: TextRange(start: part.length, end: ans.length)));
          await tester.pump();
          final before = sim.answered;
          await tester.tap(find.text('확인'));
          await tester.pump();
          expect(sim.answered, before + 1, reason: '조합이 확정되면 한 번만 판정');
          expect(sim.feedback!.ok, isTrue, reason: '조합 중이던 마지막 글자까지 들어간 답');
          time.t += 0.5;
          await tester.pump(const Duration(milliseconds: 500));
          expect(sim.answered, before + 1, reason: '400ms 대비 타이머가 두 번 판정하지 않음');
          texts++;
          composed++;
        } else {
          for (final p in c.debugTargetsGlobal()) {
            await tester.tapAt(p);
          }
        }
      }
      await tester.pump();
      expect(c.phase, GamePhase.result);
      final item = be.submits.single;
      final result = (item['result'] as Map).cast<String, Object?>();
      expect(checkResultKeys(manifest.resultSchema, result), isEmpty);
      expect(be.outcome!.ok, isTrue, reason: be.outcome!.reason);
      expect(result['correct'], be.settings['question_count']);
      expect(result['answered'], be.settings['question_count']);
      expect(starsFor(result['score'] as num, be.settings), greaterThanOrEqualTo(2));
      if (level == 'lv1' || level == 'lv2') expect(texts, 0, reason: 'lv1·lv2 는 글자판 없음');
      if (level == 'lv1' || mode == 'assist') expect(minTarget, greaterThanOrEqualTo(64));
      expect(minTarget, greaterThanOrEqualTo(48));
      expect(composed, texts);
      expect(c.ctx, isNull, reason: 'destroy 후 정리');
      await tester.pump(const Duration(seconds: 3));
    });
  }
}
