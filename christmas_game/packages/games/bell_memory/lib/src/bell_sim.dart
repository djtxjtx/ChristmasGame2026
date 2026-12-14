/// 루돌프의 종소리 기억하기 — 규칙·점수·진행 (화면과 분리된 순수 로직).
///
/// legacy games/bell_memory/game.js 를 한 줄씩 옮겼다. 같은 난수 열·같은 시각의 입력이면 legacy 와
/// 같은 결과가 나온다 (test/equivalence_test.dart 가 legacy JS 실행 결과와 비교).
library;

import 'rng.dart';

class BellInfo {
  const BellInfo(this.icon, this.name, this.color, this.tone);
  final String icon;
  final String name;
  final int color;
  final double tone;
}

const kBells = [
  BellInfo('🔔', '빨강 종', 0xFFD32F2F, 523.25),
  BellInfo('🎄', '초록 트리', 0xFF2E7D32, 587.33),
  BellInfo('⭐', '노랑 별', 0xFFF9A825, 659.25),
  BellInfo('🎁', '파랑 선물', 0xFF1565C0, 783.99),
  BellInfo('⛄', '하양 눈사람', 0xFFECEFF1, 880.0),
  BellInfo('🦌', '갈색 루돌프', 0xFF6D4C41, 1046.5),
];

class _Ev {
  _Ev(this.t, this.fn);
  final double t;
  final void Function() fn;
}

/// JS `x | 0` (숫자 설정값 → 정수, 0 쪽으로 버림).
int _i(Object? v) => v is num ? v.toInt() : 0;

class BellSim {
  BellSim({
    required this.settings,
    required this.rnd,
    required this.now,
    required this.big,
    this.onTone,
    this.onBuzz,
    this.onVibrate,
    this.onHud,
    this.onComplete,
  }) {
    nBells = _i(settings['bells']).clamp(3, 6);
    startLen = _i(settings['start_len']) < 1 ? 1 : _i(settings['start_len']);
    goal = _i(settings['goal_len']) < startLen ? startLen : _i(settings['goal_len']);
    flashMs = _i(settings['flash_ms']) < 200 ? 200 : _i(settings['flash_ms']);
    timeLimit = (settings['time_limit'] as num).toDouble();
    lives = _i(settings['lives']);
    len = startLen;
    silentLast = _i(settings['silent_last']);
    reverseLast = _i(settings['reverse_last']);
    hintOnWrong = _i(settings['hint_on_wrong']) != 0;
  }

  final Map<String, dynamic> settings;
  final Rnd rnd;
  final double Function() now;

  /// ctx.bigTouch (lv1·보조 모드)
  final bool big;

  final void Function(int bell, double ms)? onTone;
  final void Function()? onBuzz;
  final void Function(int ms)? onVibrate;
  final void Function()? onHud;
  final void Function()? onComplete;

  late final int nBells, startLen, goal, flashMs, silentLast, reverseLast;
  late final double timeLimit;
  late final bool hintOnWrong;
  late int len, lives;
  final List<int> seq = [];
  int score = 0, rounds = 0, mistakes = 0;

  /// idle | show | input | wait | done
  String phase = 'idle';
  int inputIdx = 0;
  List<int> expected = [];
  List<_Ev> _events = [];
  double phaseStart = 0, _nextAt = 0;
  void Function()? _nextFn;
  bool ended = false;
  int success = 0, ignoredTaps = 0, showCount = 0;

  // ---- 화면 상태 (legacy 의 classList: lit / hintlit / wrong / press, root.showing) ----
  final Set<int> lit = {};
  final Set<int> hintLit = {};
  final Set<int> wrongMark = {};
  final Map<int, double> pressAt = {};
  final Map<int, double> litUntil = {}; // 누른 종 0.18초 반짝임 (legacy setTimeout 180ms)
  bool showing = false;
  String bannerText = '';
  String bannerCls = '';
  double bannerAt = 0;

  /// 같은 종이 3번 연속 나오지 않게
  void _addStep() {
    int b;
    do {
      b = rndInt(rnd, nBells);
    } while (seq.length >= 2 && seq[seq.length - 1] == b && seq[seq.length - 2] == b);
    seq.add(b);
  }

  bool get isSilentRound => silentLast > 0 && len > goal - silentLast;
  bool get isReverseRound => reverseLast > 0 && len > goal - reverseLast;

  void _setBanner(String text, String cls) {
    bannerText = text;
    bannerCls = cls;
    bannerAt = now();
  }

  void _light(int i, bool on) => on ? lit.add(i) : lit.remove(i);

  /// legacy load(): 첫 차례 만들기 + '잘 보세요'
  void load() {
    for (var k = 0; k < len; k++) {
      _addStep();
    }
    _setBanner('잘 보세요 👀', 'watch');
    onHud?.call();
  }

  /// legacy start(): 손가락 시범(lv1·보조 4초, 그 외 2.5초)이 끝난 뒤 첫 라운드
  void start() {
    _setBanner('준비해요…', 'watch');
    phase = 'wait';
    _later((big ? 4.0 : 2.5) + 0.3, showRound);
  }

  void _later(double sec, void Function() fn) {
    _nextAt = now() + sec;
    _nextFn = fn;
  }

  void showRound() {
    phase = 'show';
    inputIdx = 0;
    showCount++;
    lit.clear();
    pressAt.clear();
    wrongMark.clear();
    hintLit.clear();
    final silent = isSilentRound;
    _setBanner(silent ? '잘 보세요 👀 (소리 없이 불빛만)' : '잘 보세요 👀', 'watch');
    showing = true;
    _events = [];
    var t = 0.6;
    final on = flashMs * 0.62 / 1000, step = flashMs / 1000;
    for (final b in seq.sublist(0, len)) {
      _events.add(_Ev(t, () {
        _light(b, true);
        if (!silent) onTone?.call(b, flashMs * 0.6);
      }));
      _events.add(_Ev(t + on, () => _light(b, false)));
      t += step;
    }
    _events.add(_Ev(t + 0.2, _startInput));
    phaseStart = now();
  }

  void _startInput() {
    phase = 'input';
    inputIdx = 0;
    showing = false;
    final rev = isReverseRound;
    expected = seq.sublist(0, len);
    if (rev) expected = expected.reversed.toList();
    _setBanner(rev ? '거꾸로 눌러요 🔄👆' : '이제 눌러요 👆', 'go');
  }

  /// 종 누르기.
  void press(int i) {
    if (ended) return;
    if (phase != 'input') {
      ignoredTaps++; // 보여주는 동안·기다리는 동안은 반응하지 않음
      return;
    }
    pressAt[i] = now();
    litUntil[i] = now() + 0.18;
    if (i == expected[inputIdx]) {
      onTone?.call(i, 220);
      inputIdx++;
      if (inputIdx >= expected.length) _roundOk();
    } else {
      _wrong(i);
    }
  }

  void _roundOk() {
    rounds++;
    score += len * 10;
    phase = 'wait';
    onHud?.call();
    if (len >= goal) {
      success = 1;
      final left = (timeLimit - now()).floor() < 0 ? 0 : (timeLimit - now()).floor();
      score += lives * 30 + left; // 성공 보너스: 남은 목숨 × 30 + 남은 시간(초)
      onHud?.call();
      _setBanner('미션 성공! 🎉', 'win');
      _later(1.0, _finish);
      return;
    }
    _setBanner('잘했어요! ✨ 하나 더 길어져요', 'ok');
    len++;
    if (seq.length < len) _addStep();
    _later(1.0, showRound);
  }

  void _wrong(int i) {
    mistakes++;
    lives--;
    phase = 'wait';
    onBuzz?.call();
    onVibrate?.call(120);
    wrongMark.add(i);
    onHud?.call();
    if (lives <= 0) {
      _setBanner('목숨이 다 떨어졌어요', 'bad');
      _later(1.2, _finish);
      return;
    }
    final correct = expected[inputIdx];
    if (hintOnWrong) {
      // lv1·보조 모드: 정답 종을 한 번 더 반짝여 알려 줌
      _setBanner('이 종이었어요! 👉 ${kBells[correct].icon}', 'bad');
      _later(0.5, () {
        hintLit.add(correct);
        onTone?.call(correct, 400);
        _later(1.1, () {
          hintLit.remove(correct);
          showRound();
        });
      });
    } else {
      _setBanner('아쉬워요! 같은 차례를 다시 보여 줄게요', 'bad');
      _later(1.3, showRound); // 같은 라운드 다시 보여 주기
    }
  }

  void _finish() {
    if (ended) return;
    phase = 'done';
    onComplete?.call();
  }

  /// legacy frame() — 매 프레임.
  void frame() {
    if (ended) return;
    final t0 = now();
    final left = timeLimit - t0;
    if (left <= 0 && phase != 'done') {
      _setBanner('시간이 끝났어요', 'bad');
      phase = 'done';
      onComplete?.call();
      return;
    }
    if (phase == 'show') {
      final t = t0 - phaseStart;
      while (_events.isNotEmpty && _events.first.t <= t) {
        _events.removeAt(0).fn();
      }
    }
    final f = _nextFn;
    if (f != null && t0 >= _nextAt) {
      _nextFn = null;
      f();
    }
  }

  /// legacy pause(): 불빛 끄기
  void pause() => lit.clear();

  /// legacy resume(): 진행 중이던 라운드를 처음부터 다시 보여 준다
  void resume() {
    if (!ended && (phase == 'show' || phase == 'input')) showRound();
  }

  void end() => ended = true;

  double get timeLeft => timeLimit - now();

  String get hudText => '❤️×$lives · $len/$goal';

  /// legacy submit()
  Map<String, int> result() => {
        'score': score,
        'rounds': rounds,
        'max_len': success == 1 ? goal : (len - 1 < 0 ? 0 : len - 1),
        'lives_left': lives < 0 ? 0 : lives,
        'success': success,
        'mistakes': mistakes,
      };
}
