import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';

/// 가짜 시계 (초).
class FakeTime {
  double t = 100;
  double call() => t;
}

/// 호출을 기록하는 가짜 서버. legacy 와 같은 JSON 모양.
class RecordingBackend implements GameBackend {
  final calls = <String>[];
  final submits = <Map<String, dynamic>>[];

  /// 제출 응답 차례 (비면 ok). 'throw' 면 연결 실패, 숫자면 그 HTTP 상태.
  final submitScript = <Object>[];
  Map<String, dynamic> resumeResponse = {'ok': true};

  /// 소개 화면 그림 카드 (null 이면 기본 2장).
  List<Map<String, dynamic>>? cards;
  String? description;

  @override
  Future<Map<String, dynamic>> info(String gameId, {bool preview = false, String? difficulty, String? mode}) async {
    calls.add('info');
    return {
      'ok': true,
      'playable': true,
      'difficulty': 'lv2',
      'difficulty_label': '2단계',
      'shift_options': {
        '-1': {'level': 'lv1', 'mode': 'normal', 'coin_pct': 80, 'label': '1단계', 'demo_sec': 4.0},
        '0': {'level': 'lv2', 'mode': 'normal', 'coin_pct': 100, 'label': '2단계', 'demo_sec': 2.5},
        '1': {'level': 'lv3', 'mode': 'normal', 'coin_pct': 100, 'label': '3단계', 'demo_sec': 2.5},
      },
      'allow_shift': true,
      'reward_text': '⭐1개 이상이면 미션 완료!',
      'reward_coins': '최대 🪙30',
      'game': {
        'id': 'g1',
        'name': '테스트 게임',
        'entry_url': '/games/probe/game.js?v=1',
        'asset_base': '/games/probe/',
        'orientation': 'portrait',
        'description': ?description,
        'howto_cards': cards ??
            [
              {'icon': '⭐', 'gesture': 'tap', 'text': '눌러요', 'text_ru': 'Нажми'},
              {'icon': '⏱️', 'text': '빨리'},
            ],
      },
    };
  }

  @override
  Future<Map<String, dynamic>> start(Map<String, dynamic> body) async {
    calls.add('start ${body['shift']}');
    return {
      'ok': true,
      'session_id': 'S${calls.length}',
      'submit_key': 'K',
      'settings': {'time_limit': 10, 'star1': 1, 'star2': 2, 'star3': 3},
      'difficulty': 'lv2',
      'mode': 'normal',
      'preview': false,
    };
  }

  @override
  Future<Map<String, dynamic>> pause(String sessionId) async {
    calls.add('pause $sessionId');
    return {'ok': true};
  }

  @override
  Future<Map<String, dynamic>> resume(String sessionId) async {
    calls.add('resume $sessionId');
    return resumeResponse;
  }

  @override
  Future<Map<String, dynamic>> abandon(String sessionId) async {
    calls.add('abandon $sessionId');
    return {'ok': true};
  }

  @override
  Future<Map<String, dynamic>> submit(Map<String, dynamic> item) async {
    calls.add('submit ${item['session_id']}');
    submits.add(item);
    final step = submitScript.isEmpty ? 200 : submitScript.removeAt(0);
    if (step == 'throw') throw GameBackendException('offline');
    if (step is int && step >= 500) return {'_status': step, 'ok': false};
    return {
      'ok': true,
      '_status': 200,
      'result': {'score': (item['result'] as Map)['score'], 'score_text': '${(item['result'] as Map)['score']}점', 'stars': 2, 'coins': 20},
    };
  }
}

/// 시험용 게임: 시간이 [limit] 초 지나면 끝난다. 눌린 횟수를 셈.
class ProbeGame extends MiniGame {
  late GameContext ctx;
  final events = <String>[];
  int score = 0;
  double limit = 10;
  bool finishTwice = false;
  Map<String, num> extra = {'taps': 0};

  @override
  Future<void> load(GameContext ctx) async {
    this.ctx = ctx;
    limit = ctx.setting('time_limit', 10);
    events.add('load');
  }

  @override
  void start() {
    events.add('start');
    ctx.loop((dt) {
      if (ctx.elapsed >= limit) {
        ctx.finish(score, extra);
        if (finishTwice) ctx.finish(score + 1, extra);
      }
    });
  }

  @override
  void pause() => events.add('pause');
  @override
  void resume() => events.add('resume');
  @override
  void end() => events.add('end');
  @override
  void destroy() => events.add('destroy');

  @override
  Widget build(BuildContext context) => GameTouchArea(
        enabled: () => ctx.isPlaying,
        onDown: (_) => score++,
        child: const SizedBox.expand(),
      );
}

GameRegistry probeRegistry(ProbeGame g) => GameRegistry([
      GameRegistryEntry(
        module: 'probe',
        packageName: 'cg_game_probe',
        load: () async => () => g,
        resultSchema: const {'score': ResultField(min: 0, max: 100), 'taps': ResultField(min: 0, max: 100)},
      ),
    ]);
