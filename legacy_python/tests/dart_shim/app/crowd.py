"""crowd 대역: Dart 서버의 /__test/rpc 로 Dart 구현을 호출한다.

snapshot() 은 JSON 을 거치며 게임 ID 키가 문자열이 되므로 숫자 키는 int 로, _members 는 set 으로 되돌린다.
"""
from ._rpc_module import make_getattr

_rpc_getattr = make_getattr("crowd")


def snapshot(*args, **kwargs):
    import cg_dart_adapter as A
    raw = A.rpc("crowd.snapshot", *args, **kwargs)
    out = {}
    for k, v in raw.items():
        if isinstance(v, dict) and isinstance(v.get("_members"), list):
            v = dict(v, _members=set(v["_members"]))
        out[int(k) if isinstance(k, str) and k.lstrip("-").isdigit() else k] = v
    return out


__getattr__ = _rpc_getattr
