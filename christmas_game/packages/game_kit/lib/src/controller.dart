/// 게임 한 판의 흐름 (legacy framework.js 의 상태 기계를 그대로 옮김).
///
/// intro → (시작하기) → starting(세션 시작·게임 코드 로드·load) → countdown → playing
///   ↔ paused (서버 pause/resume, 백그라운드 자동 일시정지)
///   → ending (end·결과 보관·제출·재전송) → result | message
///
/// 화면(GameHost)과 분리되어 있어 위젯 없이 테스트할 수 있다.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

import 'package:flutter/foundation.dart';

import 'backend.dart';
import 'clock.dart';
import 'context.dart';
import 'hud.dart';
import 'manifest.dart';
import 'mini_game.dart';
import 'phase.dart';
import 'platform/platform.dart' as platform;
import 'registry.dart';
import 'retry_queue.dart';
import 'rng.dart';
import 'rules.dart' as rules;
import 'sound.dart';
import 'submit_guard.dart';

/// 안내 화면의 버튼 종류.
enum MessageAction { retry, exit }

class GameMessage {
  const GameMessage(this.title, this.body, this.actions);
  final String title;
  final String body;
  final List<MessageAction> actions;
}

class GameSessionController extends ChangeNotifier implements GameContextHost {
  GameSessionController({
    required this.gameId,
    required this.backend,
    required this.registry,
    this.preview = false,
    this.difficulty,
    this.mode,
    ResultQueue? queue,
    TimeSource? now,
    Future<void> Function(Duration)? delay,
    this.countdownSeconds = 3,
    this.seed,
    bool? lowFx,
    SubmitGuard? submitGuard,
    this.onLoginRequired,
  })  : queue = queue ?? ResultQueue.device(),
        _now = now ?? monotonicSeconds,
        _delay = delay ?? ((d) => Future<void>.delayed(d)),
        lowFx = lowFx ?? platform.detectLowFx(),
        submitGuard = submitGuard ?? SubmitGuard.global {
    clock = GameClock(_now);
    loop = GameLoop(clock);
    sound = GameSound(allowed: () => _phase == GamePhase.playing || _phase == GamePhase.countdown || _phase == GamePhase.result);
  }

  final String gameId;
  final bool preview;

  /// 미리보기 쿼리 (`?difficulty=lvN&mode=assist|challenge`). 학생 플레이에서는 서버가 정한다.
  final String? difficulty;
  final String? mode;
  final GameBackend backend;
  final GameRegistry registry;
  final ResultQueue queue;
  final SubmitGuard submitGuard;
  final TimeSource _now;
  final Future<void> Function(Duration) _delay;
  final double countdownSeconds;
  final int? seed;
  final bool lowFx;
  final VoidCallback? onLoginRequired;

  late final GameClock clock;
  late final GameLoop loop;
  late final GameSound sound;

  GamePhase _phase = GamePhase.loadingInfo;
  GamePhase get phase => _phase;

  Map<String, dynamic>? info;
  Map<String, dynamic>? session;

  /// 서버 제출 응답 (결과 화면).
  Map<String, dynamic>? response;
  GameMessage? message;
  String pauseReason = '';
  String endingText = '잠시만 기다려 주세요.';

  /// 마지막으로 보낸 결과 항목 (하네스·테스트 확인용).
  Map<String, dynamic>? lastSubmitItem;

  /// 결과가 result_schema 와 맞지 않을 때의 문제 목록 (개발 중 확인용, 제출은 그대로 한다).
  List<String> resultProblems = const [];

  /// 0: 지금 단계, -1: 한 단계 쉽게, 1: 한 단계 어렵게
  int shift = 0;

  MiniGame? game;
  GameContext? ctx;
  final ValueNotifier<HudState> hud = ValueNotifier(const HudState());
  final ValueNotifier<double> countdown = ValueNotifier(0);
  final ValueNotifier<String?> toast = ValueNotifier(null);

  /// 시작 직후 손가락 시범을 보여 주는 중인가
  final ValueNotifier<bool> demoVisible = ValueNotifier(false);

  GamePhase _pausedFrom = GamePhase.playing;
  bool _resuming = false;
  bool _disposed = false;
  bool _rotateNeeded = false;
  double? _lastFrameT;
  int _toastSeq = 0;

  bool get rotateNeeded => _rotateNeeded;

  /// 게임 영역 왼쪽 위의 화면 좌표 (화면이 설정. 자동 테스트용).
  Offset Function()? stageOrigin;

  /// 게임이 알려 준 자동 테스트용 누를 지점 (화면 좌표).
  List<Offset> debugTargetsGlobal() {
    final c = ctx;
    if (c == null) return const [];
    final o = stageOrigin?.call() ?? Offset.zero;
    return [for (final t in c.debugTargets()) t + o];
  }

  // ---------------- 편의 값 ----------------

  Map<String, dynamic> get gameInfo => (info?['game'] as Map?)?.cast<String, dynamic>() ?? const {};

  List<HowtoCard> get howtoCards => [
        for (final c in (gameInfo['howto_cards'] as List? ?? const [])) if (c is Map) HowtoCard.fromJson(c.cast<String, dynamic>()),
      ];

  Map<String, dynamic> get shiftOptions => (info?['shift_options'] as Map?)?.cast<String, dynamic>() ?? const {};

  Map<String, dynamic> get chosenOption =>
      ((shiftOptions['$shift'] ?? shiftOptions['0']) as Map?)?.cast<String, dynamic>() ?? const {};

  String get sessionId => (session?['session_id'] ?? '').toString();

  /// info 응답에서 모듈 이름. v4 서버는 game.module 을 준다. (v3 호환: entry_url·asset_base 의 /games/<모듈>/)
  String? get module {
    final m = gameInfo['module'];
    if (m is String && m.isNotEmpty) return m;
    for (final k in ['asset_base', 'entry_url']) {
      final u = gameInfo[k];
      if (u is String) {
        final r = RegExp(r'/games/([A-Za-z0-9_\-]{1,40})/').firstMatch(u);
        if (r != null) return r.group(1);
      }
    }
    return null;
  }

  @override
  bool get isPlaying => _phase == GamePhase.playing;
  @override
  bool get isPaused => _phase == GamePhase.paused;

  void _set(GamePhase p) {
    if (_disposed) return;
    _phase = p;
    notifyListeners();
  }

  void showToast(String msg) {
    final seq = ++_toastSeq;
    toast.value = msg;
    _delay(const Duration(milliseconds: 2600)).then((_) {
      if (!_disposed && seq == _toastSeq) toast.value = null;
    });
  }

  void _fail(String title, String body, [List<MessageAction> actions = const [MessageAction.exit]]) {
    message = GameMessage(title, body, actions);
    _set(GamePhase.message);
  }

  // ---------------- 소개 ----------------

  /// 소개 정보 불러오기 (+ 보관된 미전송 결과 재전송, legacy common.js 처럼).
  Future<void> loadInfo() async {
    _set(GamePhase.loadingInfo);
    unawaited(queue.flush(backend));
    try {
      final d = await backend.info(gameId, preview: preview, difficulty: difficulty, mode: mode);
      if (_disposed) return;
      if (d['login_required'] == true) {
        onLoginRequired?.call();
        _fail('로그인이 필요해요', '다시 로그인해 주세요.');
        return;
      }
      if (d['ok'] != true) {
        _fail((d['title'] ?? '미션을 열 수 없어요').toString(), (d['error'] ?? '잠시 후 다시 시도해 주세요.').toString());
        return;
      }
      info = d;
      _set(GamePhase.intro);
    } catch (e) {
      _fail('연결할 수 없어요', '학원 Wi-Fi에 연결되어 있는지 확인한 뒤 다시 시도해 주세요.', const [MessageAction.retry]);
    }
  }

  bool get playable => info?['playable'] == true;

  /// 한 단계 쉽게(-1)/어렵게(1). 같은 버튼을 다시 누르면 원래대로.
  void toggleShift(int step) {
    if (_phase != GamePhase.intro) return;
    shift = shift == step ? 0 : step;
    notifyListeners();
  }

  // ---------------- 시작 ----------------

  /// [시작하기]. 사용자 터치 처리 안에서 불러야 소리 잠금이 풀린다.
  Future<void> startGame() async {
    if (_phase != GamePhase.intro || !playable) return;
    sound.unlock(); // 사용자 터치 → 이후 효과음 허용
    _set(GamePhase.starting);
    try {
      final d = await backend.start({
        'game_id': gameId,
        'preview': preview,
        'difficulty': difficulty,
        'mode': mode,
        'shift': shift,
      });
      if (_disposed) return;
      if (d['ok'] != true) {
        _set(GamePhase.intro);
        if (d['login_required'] == true) {
          onLoginRequired?.call();
          return;
        }
        showToast((d['error'] ?? '시작할 수 없어요').toString());
        return;
      }
      session = d;
      final lv = (d['difficulty'] ?? 'lv1').toString();
      final md = (d['mode'] ?? 'normal').toString();
      session!['demo_sec'] = (chosenOption['demo_sec'] as num?)?.toDouble() ?? rules.demoSeconds(lv, md);
      final m = module;
      final entry = m == null ? null : registry[m];
      if (entry == null) throw StateError('등록되지 않은 게임 모듈: $m');
      final factory = await entry.load(); // deferred: 이 게임 코드만 이때 내려받는다
      if (_disposed) return;
      final g = factory();
      final c = GameContext(
        host: this,
        gameId: gameId,
        module: m!,
        settings: (d['settings'] as Map?)?.cast<String, dynamic>() ?? {},
        level: lv,
        mode: md,
        preview: d['preview'] == true,
        lowFx: lowFx,
        loopRunner: loop,
        random: seed != null ? GameRandom(seed!) : GameRandom.fromString(sessionId),
        sound: sound,
      );
      if (_lastSize != null) c.sizeNotifier.value = _lastSize!;
      game = g;
      ctx = c;
      hud.value = const HudState();
      await g.load(c);
      if (_disposed) return;
      _startCountdown();
    } catch (e, st) {
      debugPrint('게임 시작 실패: $e\n$st');
      _fail('게임을 불러오지 못했어요', '네트워크 연결을 확인하고 다시 시도해 주세요.', const [MessageAction.retry, MessageAction.exit]);
    }
  }

  void _startCountdown() {
    countdown.value = countdownSeconds;
    _lastFrameT = null;
    _lastBeep = countdownSeconds.ceil() + 1;
    if (countdownSeconds <= 0) {
      _beginPlay();
    } else {
      _set(GamePhase.countdown);
    }
  }

  int _lastBeep = 0;

  void _beginPlay() {
    _set(GamePhase.playing);
    clock.run(true);
    _lastFrameT = null;
    sound.play(Sfx.go);
    try {
      game?.start();
    } catch (e, st) {
      debugPrint('start() 오류: $e\n$st');
    }
    _showDemo();
    if (session?['mode'] == 'assist') {
      loop.after(12, _showDemo); // 보조 모드: 시범 한 번 더
    }
  }

  void _showDemo() {
    if (howtoCards.every((c) => !c.hasGesture)) return;
    demoVisible.value = true;
    final sec = (session?['demo_sec'] as num?)?.toDouble() ?? 2.5;
    loop.after(sec, () => demoVisible.value = false);
  }

  /// 화면이 매 프레임 부른다 (Ticker). [t] 는 초 단위 단조 시간.
  void frame(double t) {
    final last = _lastFrameT;
    _lastFrameT = t;
    final dt = last == null ? 0.0 : math.max(0.0, t - last);
    if (_phase == GamePhase.countdown) {
      countdown.value = math.max(0, countdown.value - math.min(dt, 0.1));
      final n = countdown.value.ceil();
      if (n < _lastBeep && n > 0) {
        _lastBeep = n;
        sound.play(Sfx.countdown);
      }
      if (countdown.value <= 0) _beginPlay();
    } else if (_phase == GamePhase.playing) {
      loop.tick(dt, onError: (e, st) => debugPrint('게임 루프 오류: $e\n$st'));
      ctx?.frame.tick();
    }
  }

  bool get needsFrames => _phase == GamePhase.countdown || _phase == GamePhase.playing;

  // ---------------- 화면 크기 / 방향 ----------------

  Size? _lastSize;

  /// 게임 영역 크기 (화면이 알려 준다).
  void setStageSize(Size s) {
    _lastSize = s;
    final c = ctx;
    if (c != null && c.sizeNotifier.value != s) c.sizeNotifier.value = s;
  }

  /// 가로 전용 게임이면 세로 화면에서 일시정지 (legacy checkOrientation).
  void setViewport(Size s) {
    final need = gameInfo['orientation'] == 'landscape' && s.height > s.width;
    if (need == _rotateNeeded) return;
    _rotateNeeded = need;
    if (need && (_phase == GamePhase.playing || _phase == GamePhase.countdown)) {
      pause('화면을 가로로 돌려 주세요');
    } else {
      notifyListeners();
    }
  }

  // ---------------- 일시정지 / 재개 ----------------

  /// 일시정지 (게임 중·카운트다운 중만). 서버에도 알린다(기다리지 않음).
  void pause([String reason = '게임이 잠시 멈췄어요']) {
    if (_phase != GamePhase.playing && _phase != GamePhase.countdown) return;
    _pausedFrom = _phase;
    if (_phase == GamePhase.playing) {
      clock.run(false);
      try {
        game?.pause();
      } catch (e) {
        debugPrint('pause() 오류: $e');
      }
    }
    pauseReason = reason;
    _set(GamePhase.paused);
    if (sessionId.isNotEmpty) unawaited(backend.pause(sessionId).then((_) {}, onError: (_) {}));
  }

  /// [계속하기]. 서버가 '너무 오래 멈춤'으로 끝냈으면 안내 화면.
  Future<void> resume() async {
    if (_phase != GamePhase.paused || _resuming) return;
    if (_rotateNeeded) {
      notifyListeners();
      return;
    }
    _resuming = true;
    try {
      final d = await backend.resume(sessionId);
      if (_disposed || _phase != GamePhase.paused) return;
      if (d['ok'] == false && d['expired'] == true) {
        _cleanupGame();
        _fail('게임 시간이 끝났어요', (d['error'] ?? '너무 오래 멈춰 있어서 이번 게임은 종료되었어요. 다시 도전해 주세요!').toString(),
            const [MessageAction.retry, MessageAction.exit]);
        return;
      }
      if (_pausedFrom == GamePhase.countdown) {
        _startCountdown();
        return;
      }
      _lastFrameT = null;
      _set(GamePhase.playing);
      clock.run(true);
      try {
        game?.resume();
      } catch (e) {
        debugPrint('resume() 오류: $e');
      }
    } catch (_) {
      showToast('서버에 연결할 수 없어요. Wi-Fi를 확인해 주세요.');
    } finally {
      _resuming = false;
    }
  }

  // ---------------- 종료 / 제출 ----------------

  /// ctx.finish 가 부른다. 여러 번 불려도 한 번만 처리.
  @override
  void finishGame(Map<String, Object?> result) {
    if (_phase != GamePhase.playing && _phase != GamePhase.paused && _phase != GamePhase.countdown) return;
    if (session == null) return;
    if (!submitGuard.claim(sessionId)) return; // 같은 세션 두 번 제출 방지
    final wasPaused = _phase == GamePhase.paused;
    clock.run(false);
    _set(GamePhase.ending);
    loop.clear();
    demoVisible.value = false;
    try {
      game?.end();
    } catch (e) {
      debugPrint('end() 오류: $e');
    }
    final schema = registry[module ?? '']?.resultSchema ?? const <String, ResultField>{};
    resultProblems = schema.isEmpty ? const [] : rules.checkResultKeys(schema, result);
    if (resultProblems.isNotEmpty) {
      debugPrint('⚠️ 결과가 manifest result_schema 와 맞지 않습니다: $resultProblems');
    }
    final item = <String, dynamic>{
      'session_id': sessionId,
      'submit_key': session!['submit_key'],
      'result': result,
      'client_elapsed': (clock.elapsed * 10).round() / 10,
    };
    lastSubmitItem = item;
    queue.enqueue(item); // 전송 실패 대비 보관 (재전송해도 서버가 한 번만 처리)
    endingText = '잠시만 기다려 주세요.';
    if (wasPaused) notifyListeners();
    unawaited(_send(item, 0));
  }

  Future<void> _send(Map<String, dynamic> item, int attempt) async {
    try {
      final d = await backend.submit(item);
      if (statusOf(d) >= 500) throw GameBackendException('server ${statusOf(d)}');
      queue.dequeue(item['session_id'] as String);
      if (_disposed) return;
      _cleanupGame();
      if (d['ok'] != true) {
        _fail('결과를 저장하지 못했어요', (d['error'] ?? '').toString(), const [MessageAction.retry, MessageAction.exit]);
        return;
      }
      response = d;
      final stars = ((d['result'] as Map?)?['stars'] as num?) ?? 0;
      _set(GamePhase.result);
      sound.play(stars > 0 ? Sfx.win : Sfx.lose);
    } catch (_) {
      if (_disposed) return;
      final wait = math.min(15, 2 + attempt * 2);
      endingText = '연결이 끊겼어요. $wait초 후 다시 보내요… (결과는 안전하게 보관 중)';
      notifyListeners();
      await _delay(Duration(seconds: wait));
      if (_disposed) return;
      await _send(item, attempt + 1);
    }
  }

  @override
  void setHud(HudState h) => hud.value = h;

  void _cleanupGame() {
    loop.clear();
    clock.run(false);
    demoVisible.value = false;
    final g = game;
    game = null;
    if (g != null) {
      try {
        g.destroy();
      } catch (e) {
        debugPrint('destroy() 오류: $e');
      }
    }
    ctx?.dispose();
    ctx = null;
  }

  /// [그만하기] 확인 후. 서버에 abandon 을 알리고 끝낸다.
  Future<void> abandon() async {
    final sid = sessionId;
    _cleanupGame();
    _set(GamePhase.ending);
    if (sid.isNotEmpty) {
      try {
        await backend.abandon(sid);
      } catch (_) {}
    }
  }

  /// [다시 도전] — 처음(소개 화면)부터 다시 (legacy: location.reload()).
  Future<void> retry() async {
    _cleanupGame();
    session = null;
    response = null;
    message = null;
    shift = 0;
    clock.reset();
    hud.value = const HudState();
    await loadInfo();
  }

  @override
  void dispose() {
    // 화면을 떠나는 중 게임 중이었다면 서버 세션도 일시정지 (legacy pagehide 와 같음).
    if (_phase == GamePhase.playing || _phase == GamePhase.countdown) {
      if (sessionId.isNotEmpty) unawaited(backend.pause(sessionId).then((_) {}, onError: (_) {}));
    }
    _disposed = true;
    _cleanupGame();
    sound.dispose();
    hud.dispose();
    countdown.dispose();
    toast.dispose();
    demoVisible.dispose();
    super.dispose();
  }
}
