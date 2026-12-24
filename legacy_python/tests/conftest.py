import os
import sys
import time

import pytest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)


class Clock:
    def __init__(self):
        self.offset = 0.0

    def __call__(self):
        return self._real() + self.offset

    def advance(self, sec):
        self.offset += sec


@pytest.fixture()
def env(tmp_path, monkeypatch, request):
    # v4.10.0: 기존 테스트는 현장 게임 10개·여러 명 참가(합치기 전) 구성으로 규칙을 검사한다. 새 구성은 tests/test_v4100_board.py 가 검사.
    monkeypatch.setenv("CG_SKIP_MIGRATIONS", "" if getattr(request.module, "NEW_SETUP", False) else "v4.10.0-onsite,v4.10.1-board,v4.10.3-staff-pin,v4.10.10-darts-points")
    monkeypatch.setenv("CG_DATA_DIR", str(tmp_path / "data"))
    from app import config, db, games_registry, security
    config.data_dir()
    db.set_db_path(str(tmp_path / "data" / "christmas.db"))
    security.reset_key_cache()
    games_registry._cache["sig"] = None
    clock = Clock()
    clock._real = time.time
    import app.play as play_mod
    import app.server as server_mod
    import app.shop as shop_mod
    fake_time = type("T", (), {"time": staticmethod(clock), "strftime": staticmethod(time.strftime)})
    monkeypatch.setattr(play_mod, "time", fake_time)
    monkeypatch.setattr(server_mod, "time", fake_time)
    monkeypatch.setattr(shop_mod, "time", fake_time)
    from app.server import create_app
    app = create_app()
    app.config["TESTING"] = True
    # v4.1.10: 선물 상점 기본값은 '끔'. 기존 상점 테스트는 지시대로 '상점 켬' 상태에서 그대로 돌린다.
    # (상점 끔 동작은 tests/test_v4110_shop_off.py 가 직접 끄고 검사한다.)
    from app import db as _db
    _db.set_setting("shop_enabled", True)
    # v4.2.0: 산타 마켓 기본값은 '켬'. 기존 테스트(코인 문구 등)는 마켓을 쓰지 않던 상태 그대로 돌리고,
    # 마켓 동작은 tests/test_v420_*.py 가 직접 켜고 검사한다.
    _db.set_setting("market_enabled", False)
    # v4.9.1: 처음 값은 선생님이 정한 게임별 포인트 표(app/seed/migrations/2026-12_v4.9.1_rewards.json).
    # 기존 테스트는 규칙(승리 = 기본 × 배수 올림, 횟수 제한 등)을 전체 공통값 20 × 1.5 로 검사하므로 그 상태로 돌린다.
    # (표가 그대로 들어가는지는 tests/test_v491_rewards.py 가 직접 검사한다.)
    _db.set_setting("station_win_mult", 1.5)
    with _db.tx() as _c:
        _c.execute("UPDATE stations SET reward_base=0")
    yield app, clock


@pytest.fixture()
def client(env):
    app, _ = env
    return app.test_client()


def admin_client(app):
    from app import db, security
    db.set_setting("admin_pw_hash", security.hash_secret("teacher123"))
    db.set_setting("admin_pw_ver", 1)
    c = app.test_client()
    r = c.post("/api/admin/login", json={"password": "teacher123"})
    assert r.get_json()["ok"]
    c.environ_base["HTTP_X_CG"] = "1"
    return c


# ---------------------------------------------------------------- Dart 서버 대상 모드
# CG_TARGET=dart 이면 같은 테스트를 Dart 서버(christmas_game/packages/server)에 실제 HTTP 로 돌린다.
# env / client / admin_client 를 dart_shim/cg_dart_adapter.py 의 것으로 바꾸고, `app` 은 dart_shim/app 대역을 쓴다.
# CG_TARGET 이 없으면(일반 모드) 위 정의를 그대로 쓴다.
if os.environ.get("CG_TARGET") == "dart":
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "dart_shim"))
    from cg_dart_adapter import admin_client, client, env  # noqa: E402,F401,F811
