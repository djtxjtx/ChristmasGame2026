"""v3.4 학년대별 랭킹: 학년대 자동 분류, 탭별 순위·동점, 학년 변경, 학년대 구성 변경, 교실 화면 3방식, 내보내기, 순위 상승 메시지."""
import csv
import io

from openpyxl import load_workbook

from conftest import admin_client
from test_api import enable_sample, play_once, signup

DEFAULT_NAMES = ["초등 저학년", "초등 고학년", "중학생", "고등학생"]


def _ids(adm):
    return {s["name"]: s["id"] for s in adm.get("/api/admin/students").get_json()["students"]}


def _give(adm, sid, coins, key, stars=0):
    r = adm.post("/api/admin/awards", json={"student_ids": [sid], "coins": coins, "stars": stars, "activity": "테스트",
                                            "request_key": key}).get_json()
    assert r["ok"], r


def _bands(c, board=False):
    d = c.get("/api/ranking/bands" + ("?board=1" if board else "")).get_json()
    assert d["ok"], d
    return d


def _group(d, name):
    return [g for g in d["groups"] if g["name"] == name][0]


def test_default_bands_and_auto_classification(env):
    app, _ = env
    adm = admin_client(app)
    cfg = adm.get("/api/admin/rank_groups").get_json()
    assert [g["name"] for g in cfg["groups"]] == DEFAULT_NAMES
    assert cfg["groups"][0]["grades"] == ["초1", "초2", "초3"] and cfg["unassigned"] == []
    assert cfg["board_mode"] == "bands"
    students = {"일학년": "초1", "삼학년": "초3", "사학년": "초4", "중이": "중2", "고삼": "고3"}
    clients = {n: signup(app, name=n, grade=g) for n, g in students.items()}
    d = _bands(clients["삼학년"])
    assert d["me"]["group_name"] == "초등 저학년" and d["me"]["rank"] == 1
    assert sorted(r["name"] for r in _group(d, "초등 저학년")["rows"]) == ["삼학년", "일학년"]
    assert [r["name"] for r in _group(d, "초등 고학년")["rows"]] == ["사학년"]
    assert [r["name"] for r in _group(d, "중학생")["rows"]] == ["중이"]
    assert [r["name"] for r in _group(d, "고등학생")["rows"]] == ["고삼"]
    assert d["all"]["count"] == 5 and d["total"] == 5
    me_rows = [r for r in _group(d, "초등 저학년")["rows"] if r.get("me")]
    assert [r["name"] for r in me_rows] == ["삼학년"]
    m = clients["중이"].get("/api/map").get_json()
    assert m["rank_band"]["group_name"] == "중학생" and m["rank_band"]["rank"] == 1


def test_tab_ranks_and_ties(env):
    app, _ = env
    adm = admin_client(app)
    for n, g in [("가가", "초1"), ("나나", "초2"), ("다다", "초3"), ("라라", "초5"), ("마마", "중1")]:
        signup(app, name=n, grade=g)
    ids = _ids(adm)
    _give(adm, ids["가가"], 30, "k000000001", stars=1)
    _give(adm, ids["나나"], 30, "k000000002", stars=3)   # 같은 코인, 별이 더 많음 → 앞 순위(v4.10.7)
    _give(adm, ids["다다"], 10, "k000000003")
    _give(adm, ids["라라"], 50, "k000000004")
    _give(adm, ids["마마"], 30, "k000000005")
    d = _bands(app.test_client())
    low = _group(d, "초등 저학년")["rows"]
    assert [(r["name"], r["rank"]) for r in low] == [("나나", 1), ("가가", 2), ("다다", 3)]
    allr = d["all"]["rows"]
    assert [(r["name"], r["rank"]) for r in allr] == [("나나", 1), ("가가", 2), ("라라", 3), ("마마", 4), ("다다", 5)]
    assert _group(d, "초등 고학년")["rows"][0]["rank"] == 1
    # 예전 /api/ranking 도 같은 기준
    old = app.test_client().get("/api/ranking").get_json()["rows"]
    assert [(r["name"], r["rank"]) for r in old] == [(r["name"], r["rank"]) for r in allr]
    # 지도 상단: 학년대 순위와 전체 순위
    c = app.test_client()
    c.post("/api/login", json={"name": "가가", "pin": "1234"})
    m = c.get("/api/map").get_json()
    assert m["rank_band"] == {"group_key": "g1", "group_name": "초등 저학년", "rank": 2, "overall_rank": 2, "stars": 1, "coins": 30}
    assert m["rank"] == 2
    # 상품 교환(승인)으로 랭킹 점수는 줄지 않는다
    adm.post("/api/admin/products", data={"name": "사탕", "price": "20", "stock": "5", "per_student_limit": "0"})
    pid = c.get("/api/shop").get_json()["products"][0]["id"]
    assert c.post("/api/shop/order", json={"product_id": pid}).get_json()["ok"]
    oid = adm.get("/api/admin/orders").get_json()["orders"][0]["id"]
    assert adm.post(f"/api/admin/orders/{oid}/approve", json={}).get_json()["ok"]
    assert c.get("/api/map").get_json()["rank_band"]["rank"] == 2


def test_grade_change_moves_band_immediately(env):
    app, _ = env
    adm = admin_client(app)
    c = signup(app, name="이동학생", grade="초3")
    signup(app, name="중학선배", grade="중1")
    ids = _ids(adm)
    _give(adm, ids["중학선배"], 40, "k000000011")
    _give(adm, ids["이동학생"], 10, "k000000012")
    assert c.get("/api/map").get_json()["rank_band"]["group_name"] == "초등 저학년"
    assert c.get("/api/map").get_json()["rank_band"]["rank"] == 1
    assert adm.post(f"/api/admin/students/{ids['이동학생']}", json={"grade": "중2"}).get_json()["ok"]
    rb = c.get("/api/map").get_json()["rank_band"]
    assert rb["group_name"] == "중학생" and rb["rank"] == 2
    d = _bands(c)
    assert d["me"]["group_key"] == "g3" and d["me"]["rank"] == 2
    assert _group(d, "초등 저학년")["count"] == 0 and _group(d, "초등 저학년")["rows"] == []
    assert [r["name"] for r in _group(d, "중학생")["rows"]] == ["중학선배", "이동학생"]


def test_grade_check_student_only_in_all(env):
    app, _ = env
    from app import db
    adm = admin_client(app)
    c = signup(app, name="옛학년", grade="고1")
    with db.tx() as conn:
        conn.execute("UPDATE students SET grade='성인', grade_check=1 WHERE name='옛학년'")
    d = _bands(c)
    assert d["me"]["group_key"] is None and d["me"]["rank"] == 1
    assert all(g["count"] == 0 for g in d["groups"]) and d["all"]["count"] == 1
    assert c.get("/api/map").get_json()["rank_band"]["group_name"] == "전체"
    # 학년이 학년대에 맞으면(확인 필요 표시가 남아 있어도) 그 학년대
    with db.tx() as conn:
        conn.execute("UPDATE students SET grade='고2' WHERE name='옛학년'")
    assert _bands(c)["me"]["group_name"] == "고등학생"
    csv_text = adm.get("/api/admin/rank_groups/export.csv").data.decode("utf-8-sig")
    assert "고등학생,1,옛학년,고2" in csv_text


def test_band_config_change_and_validation(env):
    app, _ = env
    adm = admin_client(app)
    c = signup(app, name="삼학년", grade="초3")
    signup(app, name="중일", grade="중1")
    # 중복 학년 거부
    bad = adm.post("/api/admin/rank_groups", json={"groups": [{"name": "A", "grades": ["초1", "초2"]}, {"name": "B", "grades": ["초2"]}]}).get_json()
    assert not bad["ok"] and "초2" in bad["error"]
    assert not adm.post("/api/admin/rank_groups", json={"groups": [{"name": "", "grades": ["초1"]}]}).get_json()["ok"]
    assert not adm.post("/api/admin/rank_groups", json={"groups": [{"name": "A", "grades": []}, {"name": "A", "grades": []}]}).get_json()["ok"]
    assert not adm.post("/api/admin/rank_groups", json={"groups": [{"name": "A", "grades": ["대1"]}]}).get_json()["ok"]
    assert not adm.post("/api/admin/rank_groups", json={"board_mode": "zzz"}).get_json()["ok"]
    # 이름·개수·학년 연결 변경: 3개 학년대, 중·고 학년 일부는 어디에도 없음
    r = adm.post("/api/admin/rank_groups", json={"groups": [
        {"key": "g1", "name": "꼬마반", "grades": ["초1", "초2"]},
        {"name": "<b>형님반</b>", "grades": ["초3", "초4", "초5", "초6"]},
        {"key": "g3", "name": "중등부", "grades": ["중2", "중3"]}]}).get_json()
    assert r["ok"], r
    assert [g["name"] for g in r["groups"]] == ["꼬마반", "<b>형님반</b>", "중등부"]
    assert len({g["key"] for g in r["groups"]}) == 3 and r["groups"][0]["key"] == "g1"
    assert r["unassigned"] == ["중1", "고1", "고2", "고3"]
    assert "중1" in r["message"]
    d = _bands(c)   # 바로 반영
    assert [g["name"] for g in d["groups"]] == ["꼬마반", "<b>형님반</b>", "중등부"]
    assert d["me"]["group_name"] == "<b>형님반</b>"
    assert [x["name"] for x in d["all"]["rows"]] and _group(d, "중등부")["count"] == 0   # 중1 은 전체에만
    assert "중일" in [x["name"] for x in d["all"]["rows"]]
    # 학년대 0개 → 전체만
    assert adm.post("/api/admin/rank_groups", json={"groups": []}).get_json()["ok"]
    d = _bands(c)
    assert d["groups"] == [] and d["me"]["group_key"] is None
    assert c.get("/api/map").get_json()["rank_band"]["group_name"] == "전체"


def test_board_modes_and_empty_band(env):
    app, _ = env
    adm = admin_client(app)
    names = ["저학년" + ch for ch in "가나다라마바사아자차카타"]
    for n in names:
        signup(app, name=n, grade="초2")
    signup(app, name="고학년", grade="초6")
    ids = _ids(adm)
    for i, n in enumerate(names):
        _give(adm, ids[n], 10 + i, f"kb{i:08d}")
    board = app.test_client()
    d = _bands(board, board=True)
    assert d["mode"] == "bands" and d["me"] is None
    low = _group(d, "초등 저학년")
    assert len(low["rows"]) == 5 and low["count"] == 12 and low["rows"][0]["name"] == "저학년타"
    assert _group(d, "중학생")["count"] == 0 and _group(d, "중학생")["rows"] == []
    assert adm.post("/api/admin/rank_groups", json={"board_mode": "rotate"}).get_json()["ok"]
    d = _bands(board, board=True)
    assert d["mode"] == "rotate" and d["rotate_sec"] == 10 and len(_group(d, "초등 저학년")["rows"]) == 10
    assert adm.post("/api/admin/rank_groups", json={"board_mode": "all"}).get_json()["ok"]
    d = _bands(board, board=True)
    assert d["mode"] == "all" and len(d["all"]["rows"]) == 13
    assert adm.get("/api/admin/rank_groups").get_json()["board_mode"] == "all"
    # 교실 화면은 학생 공개 설정과 무관, 학생 화면은 비공개면 막힘
    adm.post("/api/admin/settings", json={"show_ranking_to_students": False})
    assert board.get("/api/ranking/bands?board=1").get_json()["ok"]
    assert board.get("/api/ranking/bands").status_code == 403
    # 관리자 전용 API
    assert board.get("/api/admin/rank_groups").status_code == 401
    assert board.post("/api/admin/rank_groups", json={"board_mode": "bands"}).status_code == 401


def test_dashboard_stats(env):
    app, clock = env
    adm = admin_client(app)
    enable_sample(adm)
    a = signup(app, name="일등", grade="초1")
    signup(app, name="이등", grade="초2")
    signup(app, name="중학생임", grade="중3")
    play_once(a, clock, score=15)
    st = adm.get("/api/admin/rank_groups/stats").get_json()
    assert st["ok"]
    low = [b for b in st["bands"] if b["name"] == "초등 저학년"][0]
    assert low["count"] == 2 and low["first"] == "일등" and low["first_coins"] == 30
    assert low["avg_done"] == 0.5 and low["mission_total"] >= 1
    mid = [b for b in st["bands"] if b["name"] == "중학생"][0]
    assert mid["count"] == 1 and mid["first"] is None and mid["avg_done"] == 0
    high = [b for b in st["bands"] if b["name"] == "고등학생"][0]
    assert high["count"] == 0 and high["first"] is None
    assert st["bands"][-1]["name"] == "전체" and st["bands"][-1]["count"] == 3


def test_export_csv_and_xlsx(env):
    app, clock = env
    adm = admin_client(app)
    enable_sample(adm)
    from app import db
    a = signup(app, name="수식학생", grade="초1")
    with db.tx() as conn:   # 엑셀 수식 주입 방지 확인용(가입 화면에서는 이런 이름을 만들 수 없음)
        conn.execute("UPDATE students SET name='=수식학생' WHERE name='수식학생'")
    signup(app, name="동점학생", grade="초3")
    signup(app, name="고등이", grade="고2")
    ids = _ids(adm)
    play_once(a, clock, score=15)                       # 30코인, 별 3, 완료 1
    _give(adm, ids["동점학생"], 30, "ke00000001", stars=1)
    adm.post("/api/admin/rank_groups", json={"groups": [{"key": "g1", "name": "초등 저학년", "grades": ["초1", "초2", "초3"]},
                                                         {"key": "g4", "name": "고등학생", "grades": ["고1", "고3"]}]})
    r = adm.get("/api/admin/rank_groups/export.csv")
    assert r.status_code == 200 and r.data.startswith(b"\xef\xbb\xbf")
    assert "attachment" in r.headers["Content-Disposition"]
    rows = list(csv.reader(io.StringIO(r.data.decode("utf-8-sig"))))
    assert rows[0] == ["학년대", "순위", "이름", "학년", "랭킹 점수", "별", "완료 미션 수"]
    assert rows[1] == ["초등 저학년", "1", "'=수식학생", "초1", "30", "3", "1"]
    assert rows[2] == ["초등 저학년", "2", "동점학생", "초3", "30", "1", "0"]
    assert rows[3][0].startswith("학년대 없음") and rows[3][2] == "고등이" and rows[3][1] == "3"
    assert len(rows) == 4
    x = adm.get("/api/admin/rank_groups/export.xlsx")
    assert x.status_code == 200 and x.data[:2] == b"PK"
    wb = load_workbook(io.BytesIO(x.data))
    ws = wb.active
    assert ws.title == "학년대별 최종 순위"
    vals = [list(rw) for rw in ws.iter_rows(values_only=True)]
    assert vals[0] == ["학년대", "순위", "이름", "학년", "랭킹 점수", "별", "완료 미션 수"]
    assert vals[1] == ["초등 저학년", 1, "'=수식학생", "초1", 30, 3, 1]
    assert vals[2] == ["초등 저학년", 2, "동점학생", "초3", 30, 1, 0]
    assert vals[3][2] == "고등이" and len(vals) == 4
    assert app.test_client().get("/api/admin/rank_groups/export.xlsx").status_code == 401


def test_rank_up_on_result(env):
    app, clock = env
    adm = admin_client(app)
    enable_sample(adm)
    me = signup(app, name="도전자", grade="초2")
    signup(app, name="앞사람일", grade="초1")
    signup(app, name="앞사람이", grade="초3")
    signup(app, name="중학고수", grade="중1")
    ids = _ids(adm)
    _give(adm, ids["앞사람일"], 5, "kr00000001")
    _give(adm, ids["앞사람이"], 20, "kr00000002")
    _give(adm, ids["중학고수"], 100, "kr00000003")
    assert me.get("/api/map").get_json()["rank_band"]["rank"] == 3
    _, r = play_once(me, clock, score=15)   # +30 코인 → 학년대 1위
    d = r.get_json()
    assert d["ok"] and d["result"]["coins"] == 30
    assert d["rank_up"] == {"group": "초등 저학년", "group_key": "g1", "before": 3, "after": 1, "up": 2}
    # 순위가 그대로면 rank_up 없음 (보상 횟수 소진 → 코인 0)
    _, r2 = play_once(me, clock, score=15)
    assert "rank_up" not in r2.get_json()
    # 관리자 테스트 플레이에는 없음
    s = adm.post("/api/session/start", json={"game_id": "g_sample", "preview": True}).get_json()
    if s.get("ok"):
        clock.advance(20)
        p = adm.post("/api/session/submit", json={"session_id": s["session_id"], "submit_key": s["submit_key"], "result": {"score": 15, "taps": 15}}).get_json()
        assert "rank_up" not in p
