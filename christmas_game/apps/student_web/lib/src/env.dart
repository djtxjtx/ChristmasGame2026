// 브라우저(웹) 기능을 한곳에 모은 도우미. 저장소 접근은 모두 try/catch(사생활 보호 모드·저장 차단 대비).
import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

class Env {
  Env._();

  static String get pathname => web.window.location.pathname;
  static String get search => web.window.location.search;
  static String get hash => web.window.location.hash;
  static String get host => web.window.location.host;
  static String get userAgent => web.window.navigator.userAgent;
  static int get maxTouchPoints => web.window.navigator.maxTouchPoints;
  static int get hardwareConcurrency {
    try {
      return web.window.navigator.hardwareConcurrency;
    } catch (_) {
      return 4;
    }
  }

  /// 전체 페이지 이동(서버 경로: /t/코드, /teacher 등).
  static void assign(String url) => web.window.location.assign(url);
  static void replace(String url) => web.window.location.replace(url);
  static void reload() => web.window.location.reload();

  /// 주소창의 경로(/board 등)를 바꾸지 않고 해시만 남긴다.
  static void replaceUrl(String url) {
    try {
      web.window.history.replaceState(null, '', url);
    } catch (_) {}
  }

  static String? ls(String k) {
    try {
      return web.window.localStorage.getItem(k);
    } catch (_) {
      return null;
    }
  }

  static void lsSet(String k, String v) {
    try {
      web.window.localStorage.setItem(k, v);
    } catch (_) {}
  }

  static String? ss(String k) {
    try {
      return web.window.sessionStorage.getItem(k);
    } catch (_) {
      return null;
    }
  }

  static void ssSet(String k, String v) {
    try {
      web.window.sessionStorage.setItem(k, v);
    } catch (_) {}
  }

  static void vibrate(List<int> pattern) {
    try {
      web.window.navigator.vibrate(pattern.map((e) => e.toJS).toList().toJS);
    } catch (_) {}
  }

  static bool get hidden => web.document.hidden;

  /// 화면이 다시 보일 때(탭 전환·잠금 해제) 호출. 반환값을 호출하면 해제.
  static void Function() onVisible(void Function(bool visible) cb) {
    final JSFunction f = ((web.Event _) => cb(!web.document.hidden)).toJS;
    web.document.addEventListener('visibilitychange', f);
    return () => web.document.removeEventListener('visibilitychange', f);
  }

  static void Function() onOnline(void Function() cb) {
    final JSFunction f = ((web.Event _) => cb()).toJS;
    web.window.addEventListener('online', f);
    return () => web.window.removeEventListener('online', f);
  }

  static void Function() onPageHide(void Function() cb) {
    final JSFunction f = ((web.Event _) => cb()).toJS;
    web.window.addEventListener('pagehide', f);
    return () => web.window.removeEventListener('pagehide', f);
  }

  static void setTitle(String t) {
    try {
      web.document.title = t;
    } catch (_) {}
  }

  /// index.html 의 순수 HTML 로딩 화면 제거(첫 프레임 이후).
  static void removeLoader() {
    try {
      final el = web.document.getElementById('cg-loading');
      el?.remove();
    } catch (_) {}
  }

  /// 기종 (NFC 켜는 법 안내용)
  static String device() {
    final ua = userAgent;
    if (RegExp(r'iPhone|iPod').hasMatch(ua)) return 'iphone';
    if (RegExp(r'iPad').hasMatch(ua) || (RegExp(r'Macintosh').hasMatch(ua) && maxTouchPoints > 1)) return 'ipad';
    if (RegExp(r'SamsungBrowser|SM-[A-Z0-9]|Samsung', caseSensitive: false).hasMatch(ua)) return 'samsung';
    if (RegExp(r'Android', caseSensitive: false).hasMatch(ua)) return 'android';
    return 'other';
  }

  static bool get prefersReducedMotion {
    try {
      return web.window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    } catch (_) {
      return false;
    }
  }

  static bool get lowFx => ls('xmas_lowfx') == '1' || prefersReducedMotion;

  /// 테스트 표시(e2e): 접근성 트리를 켜서 Playwright 가 버튼·글자를 찾을 수 있게 한다.
  static bool get semanticsRequested => ls('cg_semantics') == '1' || search.contains('semantics=1');

  /// 테스트용 기록(window.__cg) — e2e 스크립트가 읽는다.
  static void debugMark(String key, String value) {
    try {
      final JSObject obj = web.window;
      var cg = obj.getProperty<JSObject?>('__cg'.toJS);
      if (cg == null) {
        cg = JSObject();
        obj.setProperty('__cg'.toJS, cg);
      }
      cg.setProperty(key.toJS, value.toJS);
    } catch (_) {}
  }

  static Timer periodic(Duration d, void Function() f) => Timer.periodic(d, (_) => f());
}


/// 복사: Clipboard API(보안 연결에서만 동작) → execCommand('copy') (학원 Wi-Fi 의 http 주소에서도 동작) 순서.
Future<bool> copyText(String text) async {
  try {
    final cb = web.window.navigator.clipboard;
    await cb.writeText(text).toDart;
    return true;
  } catch (_) {}
  try {
    final ta = web.document.createElement('textarea') as web.HTMLTextAreaElement;
    ta.value = text;
    ta.setAttribute('readonly', '');
    ta.setAttribute('style', 'position:fixed;left:-9999px;top:0;opacity:0');
    web.document.body!.append(ta);
    ta.focus();
    ta.select();
    ta.setSelectionRange(0, text.length);
    final ok = web.document.execCommand('copy');
    ta.remove();
    return ok;
  } catch (_) {
    return false;
  }
}
