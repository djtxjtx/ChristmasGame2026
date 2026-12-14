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

// ---------------- 한글 조합(IME) 상태 ----------------
// Flutter 웹 엔진은 접근성(semantics)이 켜져 있으면(화면 낭독기·E2E) 글자 칸의 조합 범위(composing)를 프레임워크에 알려 주지 않는다
// (SemanticsTextEditingStrategy 는 composition 이벤트를 듣지 않음). 그래서 브라우저의 compositionstart/compositionend 를 문서에서
// 직접 듣는다 (composition 이벤트는 shadow DOM 밖까지 전달됨). 포커스가 새로 들어가면 조합 상태를 지운다(끝 알림이 없는 브라우저 대비).
bool _imeComposing = false;
bool _imeHooked = false;
final List<void Function()> _imeEnd = [];

void _hookIme() {
  if (_imeHooked) return;
  _imeHooked = true;
  try {
    final doc = globalContext.getProperty<JSObject>('document'.toJS);
    void on(String type, void Function() f) => doc.callMethod<JSAny?>('addEventListener'.toJS, type.toJS, ((JSAny? _) => f()).toJS, true.toJS);
    on('compositionstart', () => _imeComposing = true);
    on('compositionend', () {
      _imeComposing = false;
      for (final f in List.of(_imeEnd)) {
        f();
      }
    });
    on('focusin', () => _imeComposing = false);
  } catch (_) {}
}

/// 브라우저 글자판이 지금 글자를 조합하는 중인지 (compositionstart ~ compositionend).
bool get imeComposing {
  _hookIme();
  return _imeComposing;
}

/// compositionend 때 부를 함수 등록. 돌려준 함수로 해제.
void Function() onImeCompositionEnd(void Function() fn) {
  _hookIme();
  _imeEnd.add(fn);
  return () => _imeEnd.remove(fn);
}
