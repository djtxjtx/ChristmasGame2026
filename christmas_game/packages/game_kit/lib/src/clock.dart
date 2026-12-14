/// 게임 시계·프레임 루프·타이머. 일시정지 중에는 셋 다 멈춘다.
///
/// legacy framework.js 의 clock{base,acc,running} · ctx.loop · ctx.elapsed 와 같은 의미.
/// 게임은 `Timer`·`Future.delayed`·`DateTime.now()` 대신 반드시 이것을 쓴다
/// (그래야 백그라운드·일시정지 동안 시간이 흐르지 않고, 서버의 '일시정지 뺀 시간' 검증과 맞는다).
library;

import 'dart:math' as math;

/// 단조 증가 시간(초). 테스트에서는 가짜로 바꾼다.
typedef TimeSource = double Function();

final Stopwatch _sw = Stopwatch()..start();

/// 기본 시간원: 프로세스 시작 후 경과 초 (performance.now() 와 같은 단조 시간).
double monotonicSeconds() => _sw.elapsedMicroseconds / 1e6;

/// 일시정지를 뺀 경과 시간.
class GameClock {
  GameClock([TimeSource? now]) : _now = now ?? monotonicSeconds;
  final TimeSource _now;
  double _base = 0, _acc = 0;
  bool _running = false;

  bool get running => _running;

  /// 일시정지를 뺀 경과 초.
  double get elapsed => _acc + (_running ? _now() - _base : 0);

  void run(bool on) {
    if (on && !_running) {
      _base = _now();
      _running = true;
    } else if (!on && _running) {
      _acc += _now() - _base;
      _running = false;
    }
  }

  void reset() {
    _acc = 0;
    _base = 0;
    _running = false;
  }
}

/// [GameLoop.after]·[GameLoop.every] 가 돌려주는 타이머.
class GameTimer {
  GameTimer._(this._due, this._interval, this._fn);
  double _due;
  final double? _interval;
  final void Function() _fn;
  bool _cancelled = false;
  bool get active => !_cancelled;
  void cancel() => _cancelled = true;
}

/// 프레임 루프 + 게임 시간 타이머. 프레임워크가 플레이 중에만 [tick] 을 부른다.
class GameLoop {
  GameLoop(this.clock);
  final GameClock clock;
  final List<void Function(double dt)> _loops = [];
  final List<GameTimer> _timers = [];

  /// 프레임 사이 최대 dt (legacy 와 같이 0.05초) — 느린 기기·되돌아온 탭에서 한 번에 크게 뛰지 않도록.
  static const maxDt = 0.05;

  /// 매 프레임 `fn(dt)` (dt: 초, 최대 0.05). 반환값을 호출하면 해제.
  void Function() add(void Function(double dt) fn) {
    _loops.add(fn);
    return () => _loops.remove(fn);
  }

  /// 게임 시간으로 [seconds] 뒤에 한 번.
  GameTimer after(double seconds, void Function() fn) {
    final t = GameTimer._(clock.elapsed + seconds, null, fn);
    _timers.add(t);
    return t;
  }

  /// 게임 시간으로 [seconds] 마다.
  GameTimer every(double seconds, void Function() fn) {
    final t = GameTimer._(clock.elapsed + seconds, math.max(0.001, seconds), fn);
    _timers.add(t);
    return t;
  }

  bool get isEmpty => _loops.isEmpty && _timers.isEmpty;

  /// 한 프레임 진행. 게임 코드 예외는 기록만 하고 계속 (legacy 와 같음).
  void tick(double dt, {void Function(Object e, StackTrace st)? onError}) {
    dt = dt.clamp(0.0, maxDt);
    final now = clock.elapsed;
    for (final t in List.of(_timers)) {
      if (t._cancelled) continue;
      if (now >= t._due) {
        if (t._interval != null) {
          t._due += t._interval;
          if (t._due < now) t._due = now + t._interval; // 밀린 것은 한 번만
        } else {
          t._cancelled = true;
        }
        try {
          t._fn();
        } catch (e, st) {
          onError?.call(e, st);
        }
      }
    }
    _timers.removeWhere((t) => t._cancelled);
    for (final f in List.of(_loops)) {
      try {
        f(dt);
      } catch (e, st) {
        onError?.call(e, st);
      }
    }
  }

  void clear() {
    _loops.clear();
    for (final t in _timers) {
      t._cancelled = true;
    }
    _timers.clear();
  }
}
