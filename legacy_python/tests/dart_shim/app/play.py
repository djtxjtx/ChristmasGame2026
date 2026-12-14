"""play 대역: Dart 서버의 /__test/rpc 로 Dart 구현을 호출한다.

abandon_session(sid, owner_ok) 의 owner_ok 는 Python 함수라 보낼 수 없으므로,
세션 행을 같은 DB 에서 읽어 owner_ok(row) 를 여기서 계산하고 그 결과(참/거짓)를 Dart 에 넘긴다.
"""
from ._rpc_module import make_getattr

_rpc_getattr = make_getattr("play")


def abandon_session(sid, owner_ok):
    import cg_dart_adapter as A
    from . import db
    row = db.q1("SELECT * FROM play_sessions WHERE id=?", (sid,))
    ok = bool(row is not None and owner_ok(row))
    return A.rpc("play.abandon_session", sid, ok)


__getattr__ = _rpc_getattr
