import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  testWidgets('GameHost: 소개 → 시작 → 백그라운드 자동 일시정지(시계 정지) → 계속 → 결과', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 740 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final time = FakeTime();
    final be = RecordingBackend();
    final game = ProbeGame();
    final phases = <GamePhase>[];
    GameSessionController? c;
    await tester.pumpWidget(WidgetsApp(
      color: const Color(0xFF000000),
      builder: (_, _) => GameHost(
        gameId: 'g1',
        preview: false,
        backend: be,
        registry: probeRegistry(game),
        resultQueue: ResultQueue(MemoryStore()),
        timeSource: time.call,
        lowFx: true,
        onController: (x) => c = x,
        onPhaseChanged: (ch) => phases.add(ch.phase),
        helpButtonBuilder: (_, _) => const Text('🙋 선생님 도와주세요'),
        onExit: () {},
      ),
    ));
    await tester.pump();
    expect(find.text('테스트 게임'), findsOneWidget);
    expect(find.text('눌러요'), findsOneWidget);
    expect(find.text('Нажми'), findsNothing, reason: '도움말 언어 ko');
    expect(find.text('🙋 선생님 도와주세요'), findsOneWidget, reason: '소개 화면에는 도와주세요');
    await tester.tap(find.text('▶ 시작하기'));
    await tester.pump();
    await tester.pump();
    expect(c!.phase, GamePhase.countdown);
    expect(find.text('🙋 선생님 도와주세요'), findsNothing, reason: '게임 중에는 숨김');
    // 카운트다운 3초 (프레임마다 가짜 시계도 함께)
    for (var i = 0; i < 40; i++) {
      time.t += 0.1;
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(c!.phase, GamePhase.playing);
    for (var i = 0; i < 20; i++) {
      time.t += 0.1;
      await tester.pump(const Duration(milliseconds: 100));
    }
    // 게임 영역 터치 → 점수
    await tester.tapAt(const Offset(180, 400));
    expect(game.score, 1);
    // 백그라운드로 (앱 수명주기 hidden)
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(c!.phase, GamePhase.paused);
    expect(find.text('다른 화면으로 이동해서 게임이 멈췄어요'), findsOneWidget);
    expect(find.text('🙋 선생님 도와주세요'), findsOneWidget, reason: '일시정지 화면에는 도와주세요');
    final e1 = c!.clock.elapsed;
    time.t += 30;
    await tester.pump(const Duration(seconds: 1));
    expect(c!.clock.elapsed, e1);
    await tester.tapAt(const Offset(180, 600)); // 일시정지 중 터치는 게임에 안 감
    expect(game.score, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.tap(find.text('계속하기'));
    await tester.pump();
    expect(c!.phase, GamePhase.playing);
    for (var i = 0; i < 100 && c!.phase == GamePhase.playing; i++) {
      time.t += 0.1;
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump();
    expect(c!.phase, GamePhase.result);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('미션 성공!'), findsOneWidget);
    expect(be.submits.single['result'], {'score': 1, 'taps': 0});
    expect(phases, containsAllInOrder([GamePhase.intro, GamePhase.countdown, GamePhase.playing, GamePhase.paused, GamePhase.playing, GamePhase.result]));
    await tester.pump(const Duration(seconds: 3));
  });
}
