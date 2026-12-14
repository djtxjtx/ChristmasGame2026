import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  late FakeTime time;
  late RecordingBackend be;
  late ProbeGame game;
  late ResultQueue queue;
  late List<Duration> waits;

  GameSessionController make({SubmitGuard? guard}) => GameSessionController(
        gameId: 'g1',
        backend: be,
        registry: probeRegistry(game),
        queue: queue,
        now: time.call,
        delay: (d) async => waits.add(d),
        countdownSeconds: 3,
        seed: 1,
        lowFx: false,
        submitGuard: guard ?? SubmitGuard(),
      );

  /// 화면 프레임 흉내: [sec] 초 동안 1/60초 간격.
  void frames(GameSessionController c, double sec) {
    for (var i = 0; i < (sec * 60).round(); i++) {
      time.t += 1 / 60;
      c.frame(time.t);
    }
  }

  setUp(() {
    time = FakeTime();
    be = RecordingBackend();
    game = ProbeGame();
    queue = ResultQueue(MemoryStore());
    waits = [];
  });

  test('전체 흐름: 소개 → 카운트다운 → 플레이 → 제출 → 결과', () async {
    final c = make();
    await c.loadInfo();
    expect(c.phase, GamePhase.intro);
    expect(c.module, 'probe', reason: 'entry_url 에서 모듈 이름');
    c.toggleShift(1);
    await c.startGame();
    expect(be.calls, contains('start 1'));
    expect(c.phase, GamePhase.countdown);
    expect(game.events, ['load']);
    expect(c.ctx!.settings['time_limit'], 10);
    expect(c.ctx!.level, 'lv2');
    expect(c.ctx!.bigTouch, isFalse);
    frames(c, 3.1);
    expect(c.phase, GamePhase.playing);
    expect(c.clock.elapsed, lessThan(0.2), reason: '카운트다운 동안 게임 시계는 멈춰 있다');
    frames(c, 10.1);
    await Future<void>.delayed(Duration.zero);
    expect(c.phase, GamePhase.result);
    expect(game.events, ['load', 'start', 'end', 'destroy']);
    expect(be.submits, hasLength(1));
    final item = be.submits.single;
    expect(item.keys, unorderedEquals(['session_id', 'submit_key', 'result', 'client_elapsed']));
    expect(item['result'], {'score': 0, 'taps': 0});
    expect(item['client_elapsed'], closeTo(10, 0.1));
    expect(queue.length, 0, reason: '저장 성공 후 보관함에서 지움');
    expect(c.resultProblems, isEmpty);
  });

  test('일시정지: 시계·루프 정지 + 서버 pause/resume', () async {
    final c = make();
    await c.loadInfo();
    await c.startGame();
    frames(c, 3.1);
    frames(c, 2);
    final e1 = c.clock.elapsed;
    c.pause('다른 화면으로 이동해서 게임이 멈췄어요');
    expect(c.phase, GamePhase.paused);
    expect(be.calls.last, startsWith('pause'));
    expect(game.events.last, 'pause');
    time.t += 120; // 2분 백그라운드
    frames(c, 1); // 화면이 프레임을 보내도
    expect(c.clock.elapsed, closeTo(e1, 1e-9));
    c.pause(); // 중복 무시
    expect(be.calls.where((x) => x.startsWith('pause')), hasLength(1));
    await c.resume();
    expect(c.phase, GamePhase.playing);
    expect(game.events.last, 'resume');
    frames(c, 1);
    expect(c.clock.elapsed, closeTo(e1 + 1, 0.05));
  });

  test('카운트다운 중 일시정지 → 재개하면 카운트다운부터 다시', () async {
    final c = make();
    await c.loadInfo();
    await c.startGame();
    frames(c, 1);
    c.pause();
    expect(c.phase, GamePhase.paused);
    expect(game.events, ['load'], reason: 'start 전이라 게임 pause 는 부르지 않는다');
    await c.resume();
    expect(c.phase, GamePhase.countdown);
    expect(c.countdown.value, 3);
  });

  test('너무 오래 멈춤(expired) → 안내 화면', () async {
    final c = make();
    be.resumeResponse = {'ok': false, 'expired': true, 'error': '너무 오래 멈춰 있어서'};
    await c.loadInfo();
    await c.startGame();
    frames(c, 4);
    c.pause();
    await c.resume();
    expect(c.phase, GamePhase.message);
    expect(c.message!.title, '게임 시간이 끝났어요');
    expect(game.events, contains('destroy'));
  });

  test('중복 제출 방지: finish 를 여러 번 불러도 제출은 한 번', () async {
    game.finishTwice = true;
    final c = make();
    await c.loadInfo();
    await c.startGame();
    frames(c, 3.1);
    frames(c, 10.2);
    c.finishGame({'score': 99}); // 결과 화면 뒤 늦게 와도 무시
    await Future<void>.delayed(Duration.zero);
    expect(be.submits, hasLength(1));
    expect(be.submits.single['result'], {'score': 0, 'taps': 0});
  });

  test('같은 세션 ID 는 다른 컨트롤러에서도 한 번만 (SubmitGuard)', () async {
    final guard = SubmitGuard()..claim('S2');
    final c = make(guard: guard);
    await c.loadInfo(); // calls: info → 세션 ID 'S2'
    await c.startGame();
    frames(c, 14);
    await Future<void>.delayed(Duration.zero);
    expect(be.submits, isEmpty);
  });

  test('연결 실패·5xx → 보관함에 남기고 2초·4초 뒤 재전송, 성공하면 지움', () async {
    be.submitScript.addAll(['throw', 503]);
    final c = make();
    await c.loadInfo();
    await c.startGame();
    frames(c, 14);
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(be.submits, hasLength(3));
    expect(waits, [const Duration(seconds: 2), const Duration(seconds: 4)]);
    expect(be.submits.map((e) => e['submit_key']).toSet(), {'K'}, reason: '같은 submit_key 로 재전송 (서버가 한 번만 처리)');
    expect(c.phase, GamePhase.result);
    expect(queue.length, 0);
  });

  test('보내기 전 보관: 제출 중 앱이 닫혀도 결과가 기기에 남는다', () async {
    be.submitScript.add('throw');
    final c = make();
    await c.loadInfo();
    await c.startGame();
    frames(c, 14);
    expect(queue.load().single['result'], {'score': 0, 'taps': 0});
    c.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(queue.length, 1, reason: '다음에 flush 로 보냄');
  });

  test('result_schema 와 맞지 않는 결과는 문제 목록에 남는다 (제출은 그대로)', () async {
    game.extra = {'tapz': 1};
    final c = make();
    await c.loadInfo();
    await c.startGame();
    frames(c, 14);
    await Future<void>.delayed(Duration.zero);
    expect(c.resultProblems, isNotEmpty);
    expect(be.submits.single['result'], {'score': 0, 'tapz': 1});
  });

  test('나가기(abandon)·다시 도전', () async {
    final c = make();
    await c.loadInfo();
    await c.startGame();
    frames(c, 4);
    await c.abandon();
    expect(be.calls.last, startsWith('abandon'));
    expect(game.events, contains('destroy'));
    await c.retry();
    expect(c.phase, GamePhase.intro);
    expect(c.session, isNull);
  });

  test('GameChrome: 게임 조작 중에는 공지·도와주세요 숨김', () {
    for (final p in GamePhase.values) {
      final ch = GameChrome(p);
      final inPlay = {GamePhase.starting, GamePhase.countdown, GamePhase.playing, GamePhase.ending}.contains(p);
      expect(ch.showNotices, !inPlay && p != GamePhase.loadingInfo, reason: '$p');
    }
    expect(const GameChrome(GamePhase.paused).showHelpButton, isTrue);
    expect(const GameChrome(GamePhase.paused, preview: true).showHelpButton, isFalse);
  });
}
