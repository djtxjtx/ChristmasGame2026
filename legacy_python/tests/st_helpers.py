"""v4.1 현장 보드게임 테스트 공통 도우미 (pytest 파일이 아님)."""
import json

import pytest

from conftest import admin_client

SYL = "가나다라마바사아자차카타파하고노도로모보소오조초코토포호"


def kname(i):
    return "김" + SYL[i // len(SYL) % len(SYL)] + SYL[i % len(SYL)]


class Ctx:
    def __init__(self, app, clock, adm):
        self.app, self.clock, self.adm = app, clock, adm
        self.n = 0

    def student(self, name=None, grade="초3"):
        name = name or kname(self.n)
        self.n += 1
        c = self.app.test_client()
        r = c.post("/api/signup", json={"name": name, "grade": grade, "pin": "1111"})
        assert r.get_json()["ok"], r.get_json()
        c.environ_base["HTTP_X_CG"] = "1"
        c.name = name
        from app import db
        c.sid = db.q1("SELECT id FROM students WHERE name=?", (name,))["id"]
        return c

    def view(self, c, sid):
        d = c.get(f"/api/stations/{sid}").get_json()
        assert d["ok"], d
        return d

    def post(self, c, sid, action, **kw):
        return c.post(f"/api/stations/{sid}/{action}", json=kw).get_json()

    def setst(self, sid, **kw):
        d = self.adm.post(f"/api/admin/stations/{sid}", json=kw).get_json()
        assert d["ok"], d
        return d

    def match_id(self, sid):
        from app import db
        r = db.q1("SELECT id FROM station_matches WHERE station_id=? AND status IN ('gather','playing','result_wait') ORDER BY id DESC", (sid,))
        return r["id"] if r else None

    def play(self, sid, n=2, start=True):
        """n명 참가(+시작). 반환: 학생 클라이언트 목록, match id."""
        cs = [self.student() for _ in range(n)]
        for c in cs:
            d = self.post(c, sid, "join")
            assert d["ok"], d
        if start and self.match_status(sid) == "gather":
            assert self.post(cs[0], sid, "start")["ok"]
        return cs, self.match_id(sid)

    def match_status(self, sid):
        from app import db
        r = db.q1("SELECT status FROM station_matches WHERE station_id=? ORDER BY id DESC", (sid,))
        return r["status"] if r else None

    def save(self, mid, outcomes, client=None, **extra):
        c = client or self.adm
        payload = dict(outcomes={str(k): v for k, v in outcomes.items()}, confirmed=True, **extra)
        return c.post(f"/api/stations/match/{mid}/result", json=payload).get_json()

    def coins(self, c):
        from app import db
        return db.q1("SELECT coins_earned, stars FROM students WHERE id=?", (c.sid,))


@pytest.fixture()
def S(env, monkeypatch):
    app, clock = env
    from app import db, event_state, helpreq
    monkeypatch.setattr(helpreq, "_clock", clock)
    monkeypatch.setattr(event_state, "_clock", clock)
    adm = admin_client(app)
    db.set_setting("mode", "free")
    r = adm.post("/api/admin/stations/pin", json={"pin": "1234"}).get_json()
    assert r["ok"], r
    db.set_setting("station_phone_result", True)   # v4.6.0: 학생 휴대폰 [선생님 결과 입력]은 기본 끔 — 예전(v4.1) 흐름 테스트는 켜고 한다
    return Ctx(app, clock, adm)


def no_secret(obj, *secrets):
    s = json.dumps(obj, ensure_ascii=False)
    assert "pbkdf2" not in s and "pin_hash" not in s and "token_hash" not in s
    for x in secrets:
        assert x not in s, x
