"""roster 대역: Dart 서버의 /__test/rpc 로 Dart 구현을 호출한다.

- `roster.security`: monkeypatch.setattr(roster.security, "enc_pin", fn) 을 받으면 fn 을 Python 콜백으로 등록하고
  Dart 의 roster.encPinImpl 이 그 함수를 부르게 한다(원래 함수로 되돌리면 Dart 도 원래 구현으로 돌아간다).
- `roster._fails.clear()`: Dart 의 로그인 링크 실패 기록을 비운다.
"""
from . import security as _security
from ._rpc_module import make_getattr

__getattr__ = make_getattr("roster")


class _SecurityProxy:
    def __getattr__(self, name):
        return getattr(_security, name)

    def __setattr__(self, name, value):
        import cg_dart_adapter as A
        if name != "enc_pin":
            raise AttributeError("dart shim: roster.security." + name + " 는 바꿀 수 없습니다")
        if value is _security.enc_pin:
            A.unregister_callback("roster.security.enc_pin")
            A.rpc("roster.set_enc_pin_override", None)
        else:
            url = A.register_callback("roster.security.enc_pin", value)
            A.rpc("roster.set_enc_pin_override", url)


security = _SecurityProxy()


class _Fails:
    def clear(self):
        import cg_dart_adapter as A
        A.rpc("roster.fails_clear")


_fails = _Fails()
