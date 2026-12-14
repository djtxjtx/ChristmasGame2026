// 웹 구현: window 전역 함수·localStorage.
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

bool get _debug => Uri.base.queryParameters['debug'] == '1';

/// `?debug=1` 일 때 `window.<name>()` 으로 게임 상태(JSON)를 읽게 한다 (legacy window.__xxxDebug 와 같은 용도).
void exposeDebug(String name, String Function() json) {
  if (!_debug) return;
  globalContext.setProperty(name.toJS, (() => json().toJS).toJS);
}

void removeDebug(String name) {
  try {
    if (globalContext.has(name)) globalContext.delete(name.toJS);
  } catch (_) {}
}

JSObject? get _ls {
  try {
    return globalContext.getProperty<JSObject?>('localStorage'.toJS);
  } catch (_) {
    return null;
  }
}

/// 기기 저장값 (localStorage). 막혀 있으면 null.
String? localGet(String key) {
  try {
    return _ls?.callMethod<JSString?>('getItem'.toJS, key.toJS)?.toDart;
  } catch (_) {
    return null;
  }
}

void localSet(String key, String value) {
  try {
    _ls?.callMethod<JSAny?>('setItem'.toJS, key.toJS, value.toJS);
  } catch (_) {}
}
