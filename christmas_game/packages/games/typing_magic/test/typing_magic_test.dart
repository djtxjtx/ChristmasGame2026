// 타자 마법을 프레임워크(GameHost) 안에서 끝까지 플레이하고,
// 결과가 manifest.json 의 result_schema·validation 규칙(서버와 같은 규칙)을 통과하는지 확인한다.
import 'dart:convert';
import 'dart:io';

import 'package:cg_game_typing_magic/src/emoji_text.dart';
import 'package:cg_game_typing_magic/src/tm_sim.dart';
import 'package:cg_game_typing_magic/typing_magic.dart';
import 'package:flutter/services.dart';
import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const module = 'typing_magic';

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

Finder _btn(String label) => find.byWidgetPredicate((w) => w is Semantics && w.properties.button == true && w.properties.label == label);

void main() {
  final manifest = GameManifest.parse(File('manifest.json').readAsStringSync());

  test('manifest: module 이름·필수 항목', () {
    expect(manifest.module, module);
    expect(manifest.resultSchema.keys, containsAll(['score', 'correct', 'answered', 'accuracy']));
    for (final lv in levelKeys) {
      expect(manifest.defaultSettings[lv], isNotNull, reason: lv);
    }
  });

  test('words_data.dart == words.json (게임 조각 안에 넣은 사본)', () {
    expect(jsonDecode(File('words.json').readAsStringSync()), loadWords());
  });

  test('낱말 그림·안내 문구의 이모지는 모두 그림이 있음', () {
    final texts = <String>[
      for (final v in (loadWords()!['pictures'] as Map).values) '$v',
      '🪄✨⚡✍️🎄🧩👆⭐❄️🎁',
    ];
    final emojiRe = RegExp(r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}]', unicode: true);
    for (final t in texts) {
      final rest = splitEmoji(t).where((p) => p.$2 == null).map((p) => p.$1).join();
      expect(emojiRe.hasMatch(rest), isFalse, reason: '그림 없는 이모지: $t');
    }
  });

  test('legacy 문자열 비교: NFC·공백·레벤슈타인·정확도', () {
    expect(tmNorm('산타  ㄱ '), '산타 ㄱ');
    expect(tmCompact(' 하얀  눈 '), '하얀눈');
    expect(lev('산타', '산타'), 0);
    expect(lev('산타클로스', '산타클로'), 1);
    expect(similarity('하얀 눈', '하얀눈'), 1);
    expect(similarity('가나', '산타'), 0);
    expect(similarity('', ''), 1);
    expect(similarity('산다', '산타'), 0.5);
  });

  test('legacy 점수 규칙: 낱말 점수 = 정확도 × (100 + 50 × 속도계수), 최종 = 1000 × 합 / (150 × 낱말 수)', () {
    var now = 0.0;
    final sim = TypingSim(settings: const {'word_count': 2, 'time_limit': 100, 'word_level': 2, 'par_sec_per_char': 3}, rnd: () => 0.1, now: () => now, big: false);
    sim.load();
    sim.begin();
    // 글자 n 개: 빠른 시간 0.35n+0.5, 기준 시간 max(빠른+1, 3n+2)
    final w = sim.word;
    final n = tmCompact(w).runes.length;
    now = 0.35 * n + 0.5; // 아주 빠름 → 150
    sim.submitWord(w);
    expect(sim.total, closeTo(150, 1e-9));
    final w2 = sim.word;
    final n2 = tmCompact(w2).runes.length;
    now += 3.0 * n2 + 2; // 기준 시간 → 100
    sim.submitWord(w2);
    expect(sim.total, closeTo(250, 1e-9));
    expect(sim.score, (1000 * 250 / 300).round());
    expect(sim.result(), {'score': 833, 'correct': 2, 'answered': 2, 'accuracy': 100});
  });

  test('글자 블록: 헷갈리는 글자 2개 + 낱말 글자, 3번 틀리면 다음 글자 반짝임, 정확도 = max(0.4, 1 − 0.2 × 실수)', () {
    var now = 0.0;
    final sim = TypingSim(settings: const {'word_count': 1, 'time_limit': 100, 'word_level': 1, 'input_mode': 1}, rnd: () => 0.4, now: () => now, big: true);
    sim.load();
    sim.start();
    final t = sim.syl(sim.word);
    expect(sim.blockList.length, t.length + 2);
    int find(bool right) => sim.blockList.indexWhere((b) => !b.used && (b.ch == t[sim.bPos]) == right);
    for (var i = 0; i < 4; i++) {
      sim.blockDown(find(false));
    }
    expect(sim.blockList.where((b) => b.help).length, 1);
    expect(sim.blockList[find(true)].help, isTrue);
    while (!sim.ended) {
      sim.blockDown(find(true));
    }
    expect(sim.result()['accuracy'], 40);
    expect(sim.correct, 0);
  });

  for (final (level, mode, how) in [
    ('lv1', 'normal', 'blocks'),
    ('lv2', 'normal', 'ime'),
    ('lv2', 'assist', 'switch'),
    ('lv5', 'challenge', 'ime'),
    ('lv6', 'normal', 'ime'),
  ]) {
    testWidgets('$level/$mode ($how): 끝까지 → 서버 검증 통과', (tester) async {
      tester.view.physicalSize = const Size(320 * 2, 568 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final time = _Time();
      final be = _Backend(manifest, level, time, mode);
      late GameSessionController c;
      TypingMagicGame? g;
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
                load: () async => () => g = createGame() as TypingMagicGame,
                resultSchema: manifest.resultSchema),
          ]),
          resultQueue: ResultQueue(MemoryStore()),
          timeSource: time.call,
          seed: 9,
          lowFx: false,
          onController: (x) => c = x,
        ),
      ));
      await tester.pump();
      await tester.tap(find.text('▶ 시작하기'));
      await tester.pump();
      await tester.pump();
      var words = 0, composedOk = 0, composedEnter = 0, minTarget = 999.0;
      var lastIdx = -2;
      for (var i = 0; i < 4000 && (c.phase == GamePhase.countdown || c.phase == GamePhase.playing); i++) {
        time.t += 0.05;
        await tester.pump(const Duration(milliseconds: 50));
        if (c.phase != GamePhase.playing || i % 20 != 0) continue;
        final sim = g!.sim;
        final mt = g!.debugMinTarget();
        if (mt < minTarget) minTarget = mt;
        if (sim.blocks) {
          for (final p in c.debugTargetsGlobal()) {
            await tester.tapAt(p);
          }
          continue;
        }
        if (!sim.started) {
          expect(_btn('마법 시작'), findsOneWidget);
          for (final p in c.debugTargetsGlobal()) {
            await tester.tapAt(p);
          }
          await tester.pump();
          expect(tester.testTextInput.isVisible, isTrue, reason: '[마법 시작] 누르면 글자판');
          continue;
        }
        if (sim.idx == lastIdx || sim.idx >= sim.k) continue;
        lastIdx = sim.idx;
        if (how == 'switch' && sim.idx == 1) {
          await tester.tap(_btn('글자 블록으로 하기'));
          await tester.pump();
          expect(sim.blocks, isTrue);
          expect(tester.testTextInput.isVisible, isFalse, reason: '블록으로 바꾸면 글자판 닫힘');
          continue;
        }
        final w = sim.word;
        final chars = [for (final r in w.runes) String.fromCharCode(r)];
        final before = sim.answered;
        // 한 글자씩: 앞 글자들은 확정, 마지막 글자는 조합 중 → 이 동안은 판정하지 않음
        for (var k = 1; k < chars.length; k++) {
          final v = chars.take(k).join();
          tester.testTextInput.updateEditingValue(TextEditingValue(text: v, selection: TextSelection.collapsed(offset: v.length)));
          await tester.pump();
        }
        tester.testTextInput.updateEditingValue(
            TextEditingValue(text: w, selection: TextSelection.collapsed(offset: w.length), composing: TextRange(start: w.length - chars.last.length, end: w.length)));
        await tester.pump();
        expect(sim.answered, before, reason: '조합 중에는 자동 판정 안 함');
        switch (words % 3) {
          case 0: // 조합이 끝나면 자동 판정 (autoCheck)
            tester.testTextInput.updateEditingValue(TextEditingValue(text: w, selection: TextSelection.collapsed(offset: w.length)));
            await tester.pump();
          case 1: // 조합 중 [확인] → 바로 판정 (조합 중 글자 포함), 입력칸 다시 열림
            await tester.tap(find.text('확인'));
            await tester.pump();
            await tester.pump();
            composedOk++;
          case 2: // 조합 중 완료 키 → 조합이 끝난 뒤 판정
            await tester.testTextInput.receiveAction(TextInputAction.done);
            await tester.pump();
            expect(sim.answered, before, reason: '완료 키: 조합이 끝날 때까지 기다림');
            tester.testTextInput.updateEditingValue(TextEditingValue(text: w, selection: TextSelection.collapsed(offset: w.length)));
            await tester.pump();
            await tester.pump(Duration.zero);
            composedEnter++;
        }
        expect(sim.answered, before + 1, reason: "한 번 판정 ($w) case=${words % 3} text=${g!.debugText} fb=${sim.fbText} paused=${sim.paused} started=${sim.started}");
        expect(sim.correct, sim.answered, reason: '빠짐·중복 없이 정확 ($w)');
        expect(g!.debugText, '', reason: '판정 뒤 입력칸 비움');
        words++;
      }
      await tester.pump();
      expect(c.phase, GamePhase.result, reason: 'idx=${g!.sim.idx} blocks=${g!.sim.blocks} ended=${g!.sim.ended} t=${time.t} answered=${g!.sim.answered}');
      final item = be.submits.single;
      final result = (item['result'] as Map).cast<String, Object?>();
      expect(checkResultKeys(manifest.resultSchema, result), isEmpty);
      expect(be.outcome!.ok, isTrue, reason: be.outcome!.reason);
      expect(result['answered'], be.settings['word_count']);
      expect(result['correct'], be.settings['word_count']);
      expect(result['accuracy'], 100);
      expect(starsFor(result['score'] as num, be.settings), greaterThanOrEqualTo(2));
      if (how == 'ime') expect(composedOk + composedEnter, greaterThan(0));
      final big = level == 'lv1' || mode == 'assist';
      expect(minTarget, greaterThanOrEqualTo(big ? 64 : 48));
      expect(c.ctx, isNull, reason: 'destroy 후 정리');
      await tester.pump(const Duration(seconds: 3));
    });
  }
}
