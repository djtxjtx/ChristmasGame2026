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
final List<void Function()> _inputBlur = [];

bool _isTextInput(JSAny? el) {
  if (el == null || !el.isA<JSObject>()) return false;
  final tag = (el as JSObject).getProperty<JSAny?>('tagName'.toJS);
  if (tag == null || !tag.isA<JSString>()) return false;
  final t = (tag as JSString).toDart.toUpperCase();
  return t == 'INPUT' || t == 'TEXTAREA';
}

void _hookIme() {
  if (_imeHooked) return;
  _imeHooked = true;
  try {
    final doc = globalContext.getProperty<JSObject>('document'.toJS);
    void on(String type, void Function(JSObject? e) f) => doc.callMethod<JSAny?>(
      'addEventListener'.toJS,
      type.toJS,
      ((JSAny? e) => f(e != null && e.isA<JSObject>() ? e as JSObject : null)).toJS,
      true.toJS,
    );
    on('compositionstart', (_) => _imeComposing = true);
    on('compositionend', (_) {
      _imeComposing = false;
      for (final f in List.of(_imeEnd)) {
        f();
      }
    });
    on('focusin', (_) => _imeComposing = false);
    on('focusout', (e) {
      if (!_isTextInput(e?.getProperty<JSAny?>('target'.toJS))) return;
      for (final f in List.of(_inputBlur)) {
        f();
      }
    });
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

// ---------------- 입력 요소 포커스 ----------------
// 접근성(semantics)이 켜져 있으면 글자 칸 밖(버튼 등)을 누를 때 브라우저 입력 요소의 포커스가 빠져도 Flutter 의 FocusNode 는
// 포커스로 남는다 → 다시 눌러도 requestFocus 가 아무 일도 안 해서 글자가 안 들어간다. 게임이 이 알림으로 FocusNode 를 맞춘다.

/// 지금 브라우저 포커스가 글자 입력 요소에 있는지.
bool get domTextInputFocused {
  try {
    JSAny? a = globalContext.getProperty<JSObject>('document'.toJS).getProperty<JSAny?>('activeElement'.toJS);
    // shadow DOM 안쪽까지
    for (var i = 0; i < 4 && a != null && a.isA<JSObject>(); i++) {
      final sr = (a as JSObject).getProperty<JSAny?>('shadowRoot'.toJS);
      if (sr == null || !sr.isA<JSObject>()) break;
      final inner = (sr as JSObject).getProperty<JSAny?>('activeElement'.toJS);
      if (inner == null) break;
      a = inner;
    }
    return _isTextInput(a);
  } catch (_) {
    return false;
  }
}

/// 글자 입력 요소에서 포커스가 빠질 때(focusout) 부를 함수 등록. 돌려준 함수로 해제.
void Function() onDomInputBlur(void Function() fn) {
  _hookIme();
  _inputBlur.add(fn);
  return () => _inputBlur.remove(fn);
}
