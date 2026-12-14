"""data_migrations 대역: Dart 서버의 /__test/rpc 로 Dart 구현을 호출한다."""
from ._rpc_module import make_getattr

__getattr__ = make_getattr("data_migrations")
