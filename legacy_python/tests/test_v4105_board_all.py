"""v4.10.5 모든 학생 랭킹(/board/all): 인원 제한 없음, 별 → 포인트 순, 동점, 최종 확정본, 학년대 랭킹은 그대로."""
from conftest import admin_client
from test_api import signup
from test_v34_ranking import _bands, _give, _ids


def _rows(app):
    d = app.test_client().get("/api/board/everyone").get_json()
    assert d["ok"] and d["total"] == len(d["rows"])
    return d


def test_page_opens_without_login(env):
    app, _ = env
    r = app.test_client().get("/board/all")
    assert r.status_code == 200 and "모든 학생 랭킹" in r.get_data(as_text=True)
    assert _rows(app)["rows"] == []


def test_stars_first_then_points(env):
    app, _ = env
    adm = admin_client(app)
    for n, g in [("코인왕", "초1"), ("별왕", "중1"), ("별둘", "고1"), ("동점", "초5"), ("빈손", "초6")]:
        signup(app, name=n, grade=g)
    ids = _ids(adm)
    for i, (n, coins, stars) in enumerate([("코인왕", 400, 1), ("별왕", 10, 5), ("별둘", 50, 2), ("동점", 50, 2)]):
        _give(adm, ids[n], coins, f"boardall-{i}", stars)
    rows = _rows(app)["rows"]
    assert [(r["rank"], r["name"]) for r in rows] == [(1, "별왕"), (2, "별둘"), (2, "동점"), (4, "코인왕"), (5, "빈손")]
    assert set(rows[0]) == {"rank", "name", "grade", "coins", "stars"}   # 학생 번호 등은 내보내지 않는다
    assert _bands(app.test_client(), board=True)["all"]["rows"][0]["name"] == "코인왕"   # 기존 랭킹 기준은 그대로


def test_no_limit(env):
    app, _ = env
    from app import db
    n = 130
    with db.tx() as c:
        for i in range(n):
            c.execute("INSERT INTO students(name,grade,pin_hash,created_at) VALUES(?,?,?,?)", (f"학생{i}", "초1", "x", i))
    assert _rows(app)["total"] == n


def test_final_uses_confirmed_snapshot():
    from app import rank_groups
    snap = [{"rank": 1, "name": "가", "grade": "초1", "coins": 90, "stars": 1, "student_id": 1},
            {"rank": 2, "name": "나", "grade": "초2", "coins": 80, "stars": 3, "student_id": 2}]
    out = rank_groups.everyone(snap)
    assert [(r["rank"], r["name"]) for r in out] == [(1, "나"), (2, "가")] and snap[0]["rank"] == 1
