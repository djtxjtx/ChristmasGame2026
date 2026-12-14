// 웹(브라우저) 구현 — package:web 사용. 외부 파일·CDN 없음.
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../retry_queue.dart';

class _LocalStore implements KeyValueStore {
  final _fallback = MemoryStore();
  @override
  String? read(String key) {
    try {
      return web.window.localStorage.getItem(key);
    } catch (_) {
      return _fallback.read(key);
    }
  }

  @override
  void write(String key, String value) {
    try {
      web.window.localStorage.setItem(key, value);
    } catch (_) {
      _fallback.write(key, value); // 사생활 보호 모드 등 저장 불가
    }
  }
}

final _store = _LocalStore();
KeyValueStore deviceStore() => _store;

void Function() onOnline(void Function() cb) {
  final f = ((web.Event _) => cb()).toJS;
  web.window.addEventListener('online', f);
  return () => web.window.removeEventListener('online', f);
}

/// visibilitychange(hidden) · pagehide · blur → cb. legacy framework.js 와 같은 자동 일시정지.
void Function() onPageHidden(void Function(String why) cb) {
  final vis = ((web.Event _) {
    if (web.document.hidden) cb('hidden');
  }).toJS;
  final hide = ((web.Event _) => cb('pagehide')).toJS;
  final blur = ((web.Event _) => cb('blur')).toJS;
  web.document.addEventListener('visibilitychange', vis);
  web.window.addEventListener('pagehide', hide);
  web.window.addEventListener('blur', blur);
  return () {
    web.document.removeEventListener('visibilitychange', vis);
    web.window.removeEventListener('pagehide', hide);
    web.window.removeEventListener('blur', blur);
  };
}

/// 진동 (Android Chrome 등 지원 기기만. iPhone Safari 는 미지원 → false).
bool vibrate(int ms) {
  try {
    final nav = web.window.navigator;
    if (!(nav as JSObject).hasProperty('vibrate'.toJS).toDart) return false;
    return nav.vibrate(ms.toJS);
  } catch (_) {
    return false;
  }
}

/// 저사양 모드: 기기 설정 localStorage xmas_lowfx=1 또는 CPU 코어 2개 이하 (legacy 와 같음).
bool detectLowFx() {
  try {
    if (web.window.localStorage.getItem('xmas_lowfx') == '1') return true;
    final n = web.window.navigator.hardwareConcurrency;
    return n > 0 && n <= 2;
  } catch (_) {
    return false;
  }
}

/// 도움말 언어 (legacy help.js 의 localStorage 'xmas_help_lang': ko | ru | zh).
String? deviceHelpLang() {
  try {
    final v = web.window.localStorage.getItem('xmas_help_lang');
    return (v == 'ko' || v == 'ru' || v == 'zh') ? v : null;
  } catch (_) {
    return null;
  }
}

/// Web Audio 로 만드는 짧은 소리 (legacy bell_memory 의 tone()/buzz() 와 같은 방식, 파일 없음).
/// 브라우저 정책상 사용자 터치 안에서 [unlock] 을 먼저 불러야 소리가 난다.
class ToneSynth {
  web.AudioContext? _ctx;
  bool get unlocked => _ctx != null;

  void unlock() {
    try {
      _ctx ??= web.AudioContext();
      if (_ctx!.state == 'suspended') _ctx!.resume();
    } catch (_) {
      _ctx = null;
    }
  }

  void tone(double freq, int ms, {String type = 'triangle', double volume = 0.25, int delayMs = 0}) {
    final a = _ctx;
    if (a == null) return; // 사용자 터치 전에는 소리 없음
    try {
      if (a.state == 'suspended') a.resume();
      final t0 = a.currentTime + delayMs / 1000;
      final o = a.createOscillator();
      final g = a.createGain();
      o.type = type;
      o.frequency.value = freq;
      g.gain.setValueAtTime(0.0001, t0);
      g.gain.exponentialRampToValueAtTime(volume.clamp(0.0001, 1.0), t0 + 0.02);
      g.gain.exponentialRampToValueAtTime(0.0001, t0 + ms / 1000);
      o.connect(g);
      g.connect(a.destination);
      o.start(t0);
      o.stop(t0 + ms / 1000 + 0.05);
    } catch (_) {/* 미지원 기기 */}
  }

  void dispose() {
    try {
      _ctx?.close();
    } catch (_) {}
    _ctx = null;
  }
}

bool speechSupported() {
  try {
    return (web.window as JSObject).hasProperty('speechSynthesis'.toJS).toDart &&
        (web.window as JSObject).hasProperty('SpeechSynthesisUtterance'.toJS).toDart;
  } catch (_) {
    return false;
  }
}

void speak(String text, {String lang = 'ko-KR', double rate = 0.95}) {
  try {
    final s = web.window.speechSynthesis;
    s.cancel();
    final u = web.SpeechSynthesisUtterance(text)
      ..lang = lang
      ..rate = rate;
    final prefix = lang.split('-').first.toLowerCase();
    for (final v in s.getVoices().toDart) {
      if (v.lang.toLowerCase().startsWith(prefix)) {
        u.voice = v;
        break;
      }
    }
    s.speak(u);
  } catch (_) {}
}

void cancelSpeech() {
  try {
    web.window.speechSynthesis.cancel();
  } catch (_) {}
}

String _hex(Color c) {
  int ch(double v) => (v * 255).round().clamp(0, 255);
  return 'rgba(${ch(c.r)},${ch(c.g)},${ch(c.b)},${c.a.toStringAsFixed(3)})';
}

/// ru·zh 번역 줄을 DOM 텍스트 노드(textContent)로 그린다 → 기기 시스템 글꼴 사용(Flutter 글꼴 내려받기 없음).
Widget domText(String text, {required String lang, double fontSize = 12, Color color = const Color(0xFFDDE7F5), double height = 32}) {
  return SizedBox(
    height: height,
    child: IgnorePointer(
      child: HtmlElementView.fromTagName(
        key: ValueKey('dom:$lang:$text:$fontSize'),
        tagName: 'div',
        isVisible: true,
        onElementCreated: (Object o) {
          final d = o as web.HTMLElement;
          d.textContent = text; // innerHTML 금지
          d.lang = lang == 'zh' ? 'zh-CN' : lang;
          d.className = 'cg-dom-text';
          d.style
            ..setProperty('display', 'flex')
            ..setProperty('align-items', 'center')
            ..setProperty('justify-content', 'center')
            ..setProperty('text-align', 'center')
            ..setProperty('width', '100%')
            ..setProperty('height', '100%')
            ..setProperty('overflow', 'hidden')
            ..setProperty('font-family', 'system-ui, -apple-system, "Segoe UI", Roboto, "Noto Sans", sans-serif')
            ..setProperty('font-size', '${fontSize}px')
            ..setProperty('line-height', '1.25')
            ..setProperty('color', _hex(color))
            ..setProperty('pointer-events', 'none')
            ..setProperty('user-select', 'none');
        },
      ),
    ),
  );
}

/// 소개 영상: 소리 없이 반복 재생 (이 게임 소개를 열 때만 불러옴).
Widget? videoView(String url, {VoidCallback? onError}) {
  return IgnorePointer(
    child: HtmlElementView.fromTagName(
      key: ValueKey('video:$url'),
      tagName: 'video',
      onElementCreated: (Object o) {
        final v = o as web.HTMLVideoElement;
        v.muted = true;
        v.loop = true;
        v.autoplay = true;
        v.setAttribute('playsinline', '');
        v.setAttribute('muted', '');
        v.preload = 'metadata';
        v.style
          ..setProperty('width', '100%')
          ..setProperty('height', '100%')
          ..setProperty('object-fit', 'contain');
        if (onError != null) v.addEventListener('error', ((web.Event _) => onError()).toJS);
        v.src = url;
      },
    ),
  );
}
