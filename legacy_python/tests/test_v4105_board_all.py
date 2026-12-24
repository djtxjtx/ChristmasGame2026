"""모든 학생 + 학년대별 랭킹(/board/all)과 순위 기준(v4.10.7: 모든 랭킹·최종 순위·시상이 별 → 포인트 순)."""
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
    assert r.status_code == 200 and "모든 학생·학년대별 랭킹" in r.get_data(as_text=True)
    assert _rows(app)["rows"] == [] and all(g["rows"] == [] for g in _rows(app)["groups"])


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
    want = [(r["rank"], r["name"]) for r in rows]
    from app import final_results, rank_groups
    pub = app.test_client()
    for other in (_bands(pub, board=True)["all"]["rows"], pub.get("/api/ranking?board=1").get_json()["rows"], final_results.compute()["all"]):
        assert [(r["rank"], r["name"]) for r in other] == want   # 어느 화면이든 같은 순위
    assert [rank_groups.position(ids[n])["overall_rank"] for _, n in want] == [k for k, _ in want]


def test_no_limit(env):
    app, _ = env
    from app import db
    n = 130
    with db.tx() as c:
        for i in range(n):
            c.execute("INSERT INTO students(name,grade,pin_hash,created_at) VALUES(?,?,?,?)", (f"학생{i}", "초1", "x", i))
    assert _rows(app)["total"] == n


def test_bands_on_same_screen_match_board(env):
    app, _ = env
    adm = admin_client(app)
    names = [f"초등{c}" for c in "가나다라마바"]
    for n in names:
        signup(app, name=n, grade="초2")
    ids = _ids(adm)
    for i, n in enumerate(names):
        _give(adm, ids[n], 10 * (i + 1), f"bandkey-{i}", 6 - i)   # 별과 포인트 순서를 반대로
    d = _rows(app)
    low = d["groups"][0]
    assert low["count"] == 6 and [r["name"] for r in low["rows"]] == names[:5]
    board = _bands(app.test_client(), board=True)["groups"]
    assert [[(r["rank"], r["name"]) for r in g["rows"]] for g in d["groups"]] == [[(r["rank"], r["name"]) for r in g["rows"]] for g in board]


def test_final_and_awards_use_stars_and_stay_frozen(env, monkeypatch):
    app, clock = env
    from app import event_state
    monkeypatch.setattr(event_state, "_clock", clock)
    adm = admin_client(app)
    for n in ("별만", "코인만", "빈손"):
        signup(app, name=n, grade="초1")
    ids = _ids(adm)
    _give(adm, ids["별만"], 0, "finalstar1", 2)
    _give(adm, ids["코인만"], 300, "finalcoin1")
    adm.post("/api/admin/event", json={"action": "end"})
    clock.advance(200)
    d = _rows(app)
    assert d["final"] and [r["name"] for r in d["rows"]] == ["별만", "코인만", "빈손"]
    from app import final_results
    steps = final_results.award_steps(final_results.latest())
    assert [(s["rank"], s["names"][0]["name"]) for s in steps] == [(2, "코인만"), (1, "별만")]   # 별만 있어도 시상, 아무것도 없으면 제외
    _give(adm, ids["빈손"], 0, "finalstar2", 9)
    assert [r["name"] for r in _rows(app)["rows"]] == ["별만", "코인만", "빈손"]   # 확정 뒤에는 그대로
