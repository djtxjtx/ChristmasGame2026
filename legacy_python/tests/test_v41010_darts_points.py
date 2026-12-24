"""v4.10.10 다트: 승리 포인트를 선생님이 직접 넣고, 한 판 500까지(합계 한도 없음)."""
import pytest

from conftest import admin_client
from st_helpers import Ctx

NEW_SETUP = True
DARTS, BOWL, BOARD = "st_darts", "st_bowling", "st_board"


@pytest.fixture()
def B(env, monkeypatch):
    app, clock = env
    from app import event_state, helpreq
    monkeypatch.setattr(helpreq, "_clock", clock)
    monkeypatch.setattr(event_state, "_clock", clock)
    return Ctx(app, clock, admin_client(app))


def view(B, sid=DARTS):
    return B.adm.get("/api/manage/" + sid).get_json()


def scan(st, sid):
    from app import db
    assert st.get("/t/" + db.q1("SELECT code FROM tags WHERE kind='STATION' AND game_id=?", (sid,))["code"]).status_code == 302


def play(B, st, outcome="win", points=None, sid=DARTS):
    if not view(B, sid)["playing"]:
        scan(st, sid)
    m = view(B, sid)["playing"][0]
    uid = m["people"][0]["student_id"]
    body = {"match_id": m["match_id"], "outcomes": {uid: outcome}}
    if points is not None:
        body["points"] = {uid: points}
    r = B.adm.post(f"/api/manage/{sid}/result", json=body).get_json()
    B.clock.advance(1)
    return r


def fix(B, i, outcome, points=None):
    m = view(B)["recent"][i]
    uid = m["people"][0]["student_id"]
    body = {"match_id": m["match_id"], "outcomes": {uid: outcome}}
    if points is not None:
        body["points"] = {uid: points}
    return B.adm.post(f"/api/manage/{DARTS}/change", json=body).get_json()


def coins(st):
    """합계와 포인트 내역이 늘 같아야 한다."""
    from app import db
    r = db.q1("SELECT id, coins_earned FROM students WHERE name=?", (st.name,))
    assert db.q1("SELECT COALESCE(SUM(delta),0) AS n FROM coin_ledger WHERE student_id=?", (r["id"],))["n"] == r["coins_earned"]
    return r["coins_earned"]


def test_only_darts_asks_for_points(B):
    from app import db
    assert [r["id"] for r in db.q("SELECT id FROM stations WHERE win_points_max>0")] == [DARTS]
    a = B.student()
    before = coins(a)
    lose = view(B, BOWL)["station"]["coins_win"]
    assert play(B, a, points=900, sid=BOWL)["ok"]      # 다른 게임에 포인트를 보내도 정해진 보상
    assert coins(a) - before == lose


def test_teacher_gives_up_to_500_each_game_without_total_limit(B):
    a = B.student()
    before = coins(a)
    r = play(B, a, points=501)
    assert not r["ok"] and "500" in r["error"] and coins(a) == before
    assert view(B)["playing"]                           # 거절되면 경기는 그대로 남는다
    for n in (500, 500, 500, 0):
        assert play(B, a, points=n)["ok"]
    assert coins(a) - before == 1500


@pytest.mark.parametrize("bad", [-1, "abc", 1.5, True, "", [5], 501])
def test_bad_points_change_nothing(B, bad):
    a = B.student()
    before = coins(a)
    assert not play(B, a, points=bad)["ok"]
    assert coins(a) == before and len(view(B)["playing"]) == 1


def test_default_points_when_nothing_is_typed(B):
    a = B.student()
    before, s = coins(a), view(B)["station"]
    assert play(B, a)["ok"] and play(B, a, "lose")["ok"]
    assert coins(a) - before == s["coins_win"] + s["coins_lose"]


def test_fixing_a_record(B):
    a = B.student()
    before, lose = coins(a), view(B)["station"]["coins_lose"]
    assert play(B, a, points=300)["ok"]
    assert not fix(B, 0, "win", 501)["ok"] and coins(a) - before == 300
    assert fix(B, 0, "win", 500)["ok"] and coins(a) - before == 500    # 승리 그대로, 포인트만 고치기
    assert fix(B, 0, "win")["ok"] and coins(a) - before == 500         # 포인트를 안 보내면 그대로
    assert fix(B, 0, "lose")["ok"] and coins(a) - before == lose
    assert fix(B, 0, "win", 100)["ok"] and coins(a) - before == 100


def test_cannot_take_back_spent_points(B):
    from app import db
    a = B.student()
    assert play(B, a, points=500)["ok"]
    with db.tx() as c:
        c.execute("UPDATE students SET coins_spent=coins_earned WHERE name=?", (a.name,))
    r = fix(B, 0, "win", 100)
    assert not r["ok"] and view(B)["recent"][0]["people"][0]["coins"] == 500


def test_student_page_says_teacher_decides(B):
    a = B.student()
    assert "선생님이 정한" in a.get("/api/stations/" + DARTS).get_json()["station"]["rewards_text"]
    assert "선생님이 정한" not in a.get("/api/stations/" + BOARD).get_json()["station"]["rewards_text"]
    assert B.adm.get("/admin/print/stations").get_data(as_text=True).count("이기면 선생님이 정한") == 1
