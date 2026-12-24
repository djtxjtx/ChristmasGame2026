"""v4.10.8 선생님이 확인하는 미션(코스튬): 관리자 지급 한 번만, 취소, 학생 지도 표시, 미션 수 제외, 리허설."""
import threading

from conftest import admin_client
from test_v34_ranking import _ids

URL = "/api/admin/teacher_missions"
M = "costume-elf"


def _map(c):
    d = c.get("/api/map").get_json()
    return d, {m["id"]: m for m in d["teacher_missions"]}[M]


def _give(adm, sid):
    return adm.post(f"{URL}/{M}/give", json={"student_id": sid}).get_json()


def _setup(app):
    adm = admin_client(app)
    c = app.test_client()
    c.post("/api/signup", json={"name": "요정이", "grade": "초3", "pin": "1111"})
    return adm, c, _ids(adm)["요정이"]


def test_give_once_shows_on_map_and_cancel(env):
    app, _ = env
    adm, stu, sid = _setup(app)
    before, m = _map(stu)
    assert m["coins"] == 300 and not m["done"] and "요정" in m["name"]
    assert _give(adm, sid)["ok"] and "이미" in _give(adm, sid)["message"]
    d, m = _map(stu)
    assert m["done"] and d["me"]["coins_earned"] == 300 and d["me"]["stars"] == 0
    assert d["progress"] == before["progress"]   # 미션 수·완료율에는 안 들어감
    assert [n["coins"] for n in d["notifications"]] == [300]
    st = adm.get(URL).get_json()
    lid = st["missions"][0]["given"][str(sid)]["ledger_id"]
    assert adm.post(f"/api/admin/awards/{lid}/cancel", json={}).get_json()["ok"]
    d, m = _map(stu)
    assert not m["done"] and d["me"]["coins_earned"] == 0
    assert _give(adm, sid)["ok"] and _map(stu)[0]["me"]["coins_earned"] == 300   # 취소한 뒤 다시 주기


def test_two_teachers_at_once(env):
    app, _ = env
    adm, stu, sid = _setup(app)
    from app import teacher_missions
    ts = [threading.Thread(target=teacher_missions.give, args=(M, sid)) for _ in range(6)]
    [t.start() for t in ts]
    [t.join() for t in ts]
    assert _map(stu)[0]["me"]["coins_earned"] == 300


def test_edit_off_and_restart_keeps_values(env):
    app, _ = env
    adm, stu, sid = _setup(app)
    assert _give(adm, sid)["ok"]
    body = {"name": "루돌프 되기", "emoji": "🦌", "description": "뿔을 써요", "coins": 150, "active": True}
    assert adm.post(f"{URL}/{M}", json=body).get_json()["ok"]
    from app import teacher_missions
    teacher_missions.ensure()
    _, m = _map(stu)
    assert m["name"] == "루돌프 되기" and m["coins"] == 300   # 이미 받은 학생은 받은 값
    for bad in ({"coins": 0}, {"coins": "x"}, {"name": " "}):
        assert not adm.post(f"{URL}/{M}", json=dict(body, **bad)).get_json()["ok"]
    adm.post(f"{URL}/{M}", json=dict(body, active=False))
    assert stu.get("/api/map").get_json()["teacher_missions"] == [] and not _give(adm, sid)["ok"]


def test_admin_only(env):
    app, _ = env
    _, stu, sid = _setup(app)
    assert stu.get(URL).status_code in (401, 403)
    assert stu.post(f"{URL}/{M}/give", json={"student_id": sid}, headers={"X-CG": "1"}).status_code in (401, 403)
    assert _map(stu)[0]["me"]["coins_earned"] == 0


def test_rehearsal_award_does_not_block_real_one(env):
    app, _ = env
    adm, stu, sid = _setup(app)
    from app import practice
    practice.start()
    assert _give(adm, sid)["ok"] and _map(stu)[1]["done"]
    practice.stop()
    assert not _map(stu)[1]["done"]
    assert _give(adm, sid)["ok"] and _map(stu)[1]["done"]
    practice.wipe(practice.CONFIRM_WIPE, "teacher123")
    d, m = _map(stu)
    assert m["done"] and d["me"]["coins_earned"] == 300
