"""db 대역: legacy db.py 그대로 (Dart 서버와 같은 DB 파일을 직접 연다)."""
from ._legacy import exec_legacy

exec_legacy("db", globals())
