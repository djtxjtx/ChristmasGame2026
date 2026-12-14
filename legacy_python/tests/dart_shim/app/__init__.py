"""CG_TARGET=dart 테스트 모드의 `app` 대역(shim). 진짜 Python 서버는 legacy_python/app 이다.

- config, db, security: legacy_python/app 의 Python 코드를 그대로 실행(같은 SQLite 파일·pin.key 를 직접 쓴다).
- games_registry, levels, data_migrations, promo: Dart 서버의 /__test/rpc 로 Dart 구현을 호출한다.
"""
IS_DART_SHIM = True
