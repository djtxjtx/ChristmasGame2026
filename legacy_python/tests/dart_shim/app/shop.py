"""shop 대역: Dart 서버의 /__test/rpc 로 Dart 구현을 호출한다.

available_coins(conn, student_id) 의 conn 은 Python sqlite 연결이라 보낼 수 없으므로 빼고 부른다
(Dart 쪽이 같은 DB 파일을 자기 연결로 읽는다).
"""
from ._rpc_module import make_getattr

_rpc_getattr = make_getattr("shop")


def available_coins(conn, student_id):
    import cg_dart_adapter as A
    return A.rpc("shop.available_coins", None, student_id)


__getattr__ = _rpc_getattr
