"""roster 대역: Dart 서버의 /__test/rpc 로 Dart 구현을 호출한다.

- `roster.security`: monkeypatch.setattr(roster.security, "enc_pin", fn) 을 받으면 fn 을 Python 콜백으로 등록하고
  Dart 의 roster.encPinImpl 이 그 함수를 부르게 한다(원래 함수로 되돌리면 Dart 도 원래 구현으로 돌아간다).
- `roster._fails.clear()`: Dart 의 로그인 링크 실패 기록을 비운다.
"""
from . import security as _security
from ._rpc_module import make_getattr

__getattr__ = make_getattr("roster")


class _SecurityProxy:
    """legacy security 를 그대로 보여 주되, enc_pin 을 바꿔 끼우면(setattr) Dart 도 그 함수를 부른다.
    delattr(enc_pin) 은 원래대로 되돌린다(pytest monkeypatch 의 undo 가 이 경로를 쓴다)."""

    def __getattr__(self, name):
        ov = self.__dict__.get("_override")
        if name == "enc_pin" and ov is not None:
            return ov
        return getattr(_security, name)

    def __setattr__(self, name, value):
        import cg_dart_adapter as A
        if name != "enc_pin":
            raise AttributeError("dart shim: roster.security." + name + " 는 바꿀 수 없습니다")
        if value is _security.enc_pin:
            self.__delattr__(name)
            return
        self.__dict__["_override"] = value
        url = A.register_callback("roster.security.enc_pin", value)
        A.rpc("roster.set_enc_pin_override", url)

    def __delattr__(self, name):
        import cg_dart_adapter as A
        if name != "enc_pin":
            raise AttributeError(name)
        self.__dict__["_override"] = None
        A.unregister_callback("roster.security.enc_pin")
        A.rpc("roster.set_enc_pin_override", None)


security = _SecurityProxy()


class _Fails:
    def clear(self):
        import cg_dart_adapter as A
        A.rpc("roster.fails_clear")


_fails = _Fails()
