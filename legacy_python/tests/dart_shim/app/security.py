"""security 대역: legacy security.py 그대로 (Python↔Dart 해시·PIN 암호 호환 확인에도 쓰인다)."""
from ._legacy import exec_legacy

exec_legacy("security", globals())
