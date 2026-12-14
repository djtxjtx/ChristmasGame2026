/// 서버의 단일 시계.
///
/// 서버의 모든 '업무 시간'(세션 시작·제출, 기록 시각, 만료 계산 등)은 [now] 하나만 쓴다.
/// 테스트 훅(CG_TEST_HOOKS=1, test_hooks.dart)만 [advanceClock] 으로 시간을 앞당길 수 있다.
/// 운영(실제 행사)에서는 테스트 훅이 켜지지 않으므로 offset 은 항상 0 이다.
///
/// 예외: 암호 토큰(Fernet 타임스탬프)과 쿠키 만료처럼 '다른 프로그램·브라우저가 실제 시각으로 확인하는 값'은
/// [wallNow] (offset 없는 실제 시각)를 쓴다.
library;

double _offset = 0;

/// 현재 시각 (epoch 초, Python time.time() 과 같은 단위).
double now() => DateTime.now().microsecondsSinceEpoch / 1e6 + _offset;

/// offset 없는 실제 시각 (암호 토큰·쿠키 만료 전용).
double wallNow() => DateTime.now().microsecondsSinceEpoch / 1e6;

/// 테스트 훅 전용.
void advanceClock(double sec) => _offset += sec;

/// 테스트 훅 전용.
double clockOffset() => _offset;

DateTime localTime([double? t]) => DateTime.fromMicrosecondsSinceEpoch(((t ?? now()) * 1e6).round());

String _p2(int v) => v.toString().padLeft(2, '0');

/// Python time.strftime 의 일부(%Y %m %d %H %M %S %%)를 지역 시각으로 처리한다.
String strftime(String fmt, [double? t]) {
  final d = localTime(t);
  final sb = StringBuffer();
  for (var i = 0; i < fmt.length; i++) {
    final ch = fmt[i];
    if (ch != '%' || i + 1 >= fmt.length) {
      sb.write(ch);
      continue;
    }
    final c = fmt[++i];
    switch (c) {
      case 'Y':
        sb.write(d.year.toString().padLeft(4, '0'));
      case 'm':
        sb.write(_p2(d.month));
      case 'd':
        sb.write(_p2(d.day));
      case 'H':
        sb.write(_p2(d.hour));
      case 'M':
        sb.write(_p2(d.minute));
      case 'S':
        sb.write(_p2(d.second));
      case '%':
        sb.write('%');
      default:
        sb.write('%$c');
    }
  }
  return sb.toString();
}
