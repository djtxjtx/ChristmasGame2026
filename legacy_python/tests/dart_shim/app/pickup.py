"""pickup 대역: Dart 서버의 /__test/rpc 로 Dart 구현을 호출한다.

예외: assign_code(c, order_id) 는 테스트가 *Python sqlite 연결의 열린 트랜잭션* 을 넘긴다.
아직 커밋되지 않은 그 트랜잭션의 행은 Dart 쪽 연결에서 보이지 않으므로, 이 함수만은 같은 연결 위에서
legacy app/pickup.py 와 같은 규칙(5자리, 처음 150번은 예전 번호도 피함, 그 뒤 미수령 사이에서만 고유)으로 실행한다.
Dart 구현(pickup.dart assignCode/_newCode)은 같은 규칙이며, 중복을 막는 부분 고유 인덱스는 Dart 의 ensure_schema 가 만든다.
"""
import secrets

from ._rpc_module import make_getattr

_rpc_getattr = make_getattr("pickup")
CODE_MIN, CODE_MAX = 10000, 99999


def _new_code(c):
    used_open = lambda code: c.execute("SELECT 1 FROM orders WHERE pickup_code=? AND status='approved'", (code,)).fetchone()  # noqa: E731
    used_ever = lambda code: c.execute("SELECT 1 FROM orders WHERE pickup_code=?", (code,)).fetchone()  # noqa: E731
    for i in range(200):
        code = str(secrets.randbelow(CODE_MAX - CODE_MIN + 1) + CODE_MIN)
        if (used_ever(code) if i < 150 else used_open(code)) is None:
            return code
    raise RuntimeError("수령 번호를 만들 수 없습니다.")


def assign_code(c, order_id):
    row = c.execute("SELECT pickup_code FROM orders WHERE id=?", (order_id,)).fetchone()
    if row and row["pickup_code"]:
        return row["pickup_code"]
    code = _new_code(c)
    c.execute("UPDATE orders SET pickup_code=?, approve_fail=NULL WHERE id=?", (code, order_id))
    return code


__getattr__ = _rpc_getattr
