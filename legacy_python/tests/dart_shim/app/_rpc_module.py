"""Dart 구현을 부르는 모듈 대역: 대문자 이름은 상수(rpc_get), 나머지는 함수(rpc)."""


def make_getattr(modname):
    def __getattr__(name):
        if name.startswith("__"):
            raise AttributeError(name)
        import cg_dart_adapter as A
        if name.isupper():
            return A.rpc_get(f"{modname}.{name}")

        def call(*args, **kwargs):
            return A.rpc(f"{modname}.{name}", *args, **kwargs)
        call.__name__ = name
        return call
    return __getattr__
