"""event_state 대역: Dart 서버의 /__test/rpc 로 Dart 구현을 호출한다.

_clock 은 테스트가 monkeypatch 로 바꿔 끼우는 자리다. Dart 서버의 시계는 하나(clock.dart)이고
테스트의 clock.advance() 가 이미 /__test/clock 으로 그 시계를 앞당기므로 여기서는 쓰지 않는다.
"""
from ._rpc_module import make_getattr

_clock = None
__getattr__ = make_getattr("event_state")
