/// 효과음: Web Audio 로 그 자리에서 만드는 짧은 소리 (소리 파일·외부 자원 없음).
///
///  * 사용자가 화면을 처음 누르기 전에는 소리가 나지 않는다 (브라우저 자동 재생 정책).
///    프레임워크가 [시작하기] 버튼을 누르는 순간 [unlock] 한다.
///  * 일시정지·종료 중에는 소리를 내지 않는다.
library;

import 'platform/platform.dart' as platform;

enum Sfx { tap, good, bad, combo, countdown, go, win, lose }

class GameSound {
  GameSound({bool Function()? allowed}) : _allowed = allowed ?? (() => true);
  final bool Function() _allowed;
  final platform.ToneSynth _synth = platform.ToneSynth();

  /// 끄기 (게임 설정 등). 기본 켬.
  bool muted = false;

  bool get unlocked => _synth.unlocked;

  /// 사용자 터치(포인터 이벤트) 처리 중에 불러야 한다. 프레임워크가 부른다.
  void unlock() => _synth.unlock();

  /// 소리 하나. [type]: sine | triangle | square | sawtooth.
  void tone(double freq, int ms, {String type = 'triangle', double volume = 0.25, int delayMs = 0}) {
    if (muted || !_allowed()) return;
    _synth.tone(freq, ms, type: type, volume: volume, delayMs: delayMs);
  }

  /// 미리 만든 효과음.
  void play(Sfx s) {
    switch (s) {
      case Sfx.tap:
        tone(880, 70, volume: 0.15);
      case Sfx.good:
        tone(660, 90);
        tone(990, 120, delayMs: 80);
      case Sfx.bad:
        tone(140, 250, type: 'sawtooth', volume: 0.12);
      case Sfx.combo:
        tone(784, 80);
        tone(988, 80, delayMs: 70);
        tone(1319, 140, delayMs: 140);
      case Sfx.countdown:
        tone(523, 120, type: 'sine', volume: 0.2);
      case Sfx.go:
        tone(1047, 220, type: 'sine', volume: 0.22);
      case Sfx.win:
        for (final (i, f) in [523.0, 659.0, 784.0, 1047.0].indexed) {
          tone(f, 160, delayMs: i * 120);
        }
      case Sfx.lose:
        tone(392, 180, delayMs: 0);
        tone(330, 260, delayMs: 160);
    }
  }

  void dispose() => _synth.dispose();
}
