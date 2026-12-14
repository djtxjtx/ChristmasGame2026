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
def env(tmp_path, monkeypatch):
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
