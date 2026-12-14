// 웹이 아닌 환경(유닛·위젯 테스트, VM)용 대체 구현. 모두 조용히 아무것도 하지 않는다.
import 'package:flutter/widgets.dart';

import '../retry_queue.dart';

KeyValueStore deviceStore() => _mem;
final _mem = MemoryStore();

void Function() onOnline(void Function() cb) => () {};

/// 페이지가 숨겨지거나(다른 앱·탭) 창이 포커스를 잃을 때. 반환값 호출 시 해제.
void Function() onPageHidden(void Function(String why) cb) => () {};

bool vibrate(int ms) => false;

bool detectLowFx() => false;

String? deviceHelpLang() => null;

/// 짧은 효과음 합성기 (웹: Web Audio 오실레이터).
class ToneSynth {
  bool get unlocked => false;
  void unlock() {}
  void tone(double freq, int ms, {String type = 'triangle', double volume = 0.25, int delayMs = 0}) {}
  void dispose() {}
}

bool speechSupported() => false;
void speak(String text, {String lang = 'ko-KR', double rate = 0.95}) {}
void cancelSpeech() {}

/// 시스템 글꼴로 그리는 텍스트(ru·zh). 웹이 아니면 일반 Text.
Widget domText(String text, {required String lang, double fontSize = 12, Color color = const Color(0xFFDDE7F5), double height = 32}) =>
    SizedBox(
      height: height,
      child: Center(child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
          style: TextStyle(fontSize: fontSize, color: color))),
    );

/// 소개 영상 (웹: muted loop autoplay <video>). 그 밖에는 null.
Widget? videoView(String url, {VoidCallback? onError}) => null;
