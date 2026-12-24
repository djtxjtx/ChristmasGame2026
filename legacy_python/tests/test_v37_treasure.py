"""v3.7 숨은 보물 태그: 1회 지급·선착순·코인 0·비활성·행사 종료·랭킹 포함 설정·미션 수 영향 없음·로그인 후 복귀."""
import threading

import pytest

from conftest import admin_client
from test_api import enable_sample, play_once, signup


@pytest.fixture()
def tv(env, monkeypatch):
    app, clock = env
    from app import event_state
    monkeypatch.setattr(event_state, "_clock", clock)
    adm = admin_client(app)
    return app, clock, adm


def make(adm, code="GIFT01", **kw):
    b = {"code": code, "name": "루돌프 방울", "emoji": "🔔", "bonus_coins": 20, "first_come": 0, "found_msg": "산타가 기뻐해요!"}
    b.update(kw)
    r = adm.post("/api/admin/treasures", json=b).get_json()
    assert r["ok"], r
    return code


def me(c):
    return c.get("/api/me/status").get_json()["me"]


def ledger(sid):
    from app import db
    return db.q("SELECT * FROM coin_ledger WHERE student_id=? AND kind='treasure'", (sid,))


def finds(code=None):
    from app import db
    if code:
        return db.q1("SELECT COUNT(*) AS c FROM treasure_finds WHERE tag_code=?", (code,))["c"]
    return db.q1("SELECT COUNT(*) AS c FROM treasure_finds")["c"]


# ---------------------------------------------------------------- 발견·지급
def test_first_find_pays_and_celebrates(tv):
    app, _, adm = tv
    make(adm)
    c = signup(app)
    r = c.get("/t/GIFT01")
    assert r.status_code == 302 and r.headers["Location"].endswith("/treasure/GIFT01?new=1")
    page = c.get("/treasure/GIFT01?new=1").get_data(as_text=True)
    assert "🎉 숨은 보물 &#x27;루돌프 방울&#x27;을 찾았어요! +20코인" in page
    assert "산타가 기뻐해요!" in page and "찾은 보물 1/1" in page
    m = me(c)
    assert m["coins_earned"] == 20 and m["coins_available"] == 20
    rows = ledger(m["id"])
    assert len(rows) == 1 and rows[0]["delta"] == 20 and rows[0]["ref"] == "treasure:GIFT01"


def test_rescan_and_resend_pay_once(tv):
    app, _, adm = tv
    make(adm)
    c = signup(app)
    c.get("/t/GIFT01")
    for _ in range(3):                                   # 다시 찍기·새로 고침·재전송
        r = c.get("/t/GIFT01")
        assert r.headers["Location"].endswith("/treasure/GIFT01")
    assert "이미 찾은 보물이에요" in c.get("/treasure/GIFT01").get_data(as_text=True)
    m = me(c)
    assert m["coins_earned"] == 20 and len(ledger(m["id"])) == 1 and finds("GIFT01") == 1


def test_concurrent_claims_pay_once(tv):
    app, _, adm = tv
    make(adm, first_come=1)
    signup(app)
    from app import db, treasure
    sid = db.q1("SELECT id FROM students")["id"]
    out = []
    ts = [threading.Thread(target=lambda: out.append(treasure.claim(sid, "GIFT01")[0])) for _ in range(8)]
    [t.start() for t in ts]
    [t.join() for t in ts]
    assert out.count("found") == 1 and out.count("already") == 7
    assert db.q1("SELECT coins_earned, treasure_coins FROM students WHERE id=?", (sid,))["coins_earned"] == 20
    assert len(ledger(sid)) == 1


def test_first_come_exhausted(tv):
    app, _, adm = tv
    make(adm, first_come=2)
    a, b, c3 = signup(app, "가나다"), signup(app, "라마바"), signup(app, "사아자")
    a.get("/t/GIFT01")
    b.get("/t/GIFT01")
    r = c3.get("/t/GIFT01")
    assert r.status_code == 200 and "아쉽게도 보물이 모두 발견됐어요" in r.get_data(as_text=True)
    assert me(c3)["coins_earned"] == 0 and finds("GIFT01") == 2
    assert a.get("/t/GIFT01").headers["Location"].endswith("/treasure/GIFT01")   # 이미 찾은 학생은 '이미 찾음'
    t = [x for x in adm.get("/api/admin/treasures").get_json()["treasures"] if x["code"] == "GIFT01"][0]
    assert t["found"] == 2 and t["remaining"] == 0
    d = adm.get("/api/admin/dashboard").get_json()
    assert d["treasures"][0]["found"] == 2 and d["treasures"][0]["remaining"] == 0


def test_zero_coins_records_find_without_pay(tv):
    app, _, adm = tv
    make(adm, bonus_coins=0)
    c = signup(app)
    c.get("/t/GIFT01")
    page = c.get("/treasure/GIFT01?new=1").get_data(as_text=True)
    assert "찾았어요!" in page and "+0코인" not in page and "코인" not in page.split("<h1")[1].split("</h1>")[0]
    m = me(c)
    assert m["coins_earned"] == 0 and not ledger(m["id"]) and finds("GIFT01") == 1
    s = c.get("/api/treasures/summary").get_json()
    assert s["found"] == 1 and s["total"] == 1


def test_inactive_no_pay(tv):
    app, _, adm = tv
    make(adm)
    assert adm.post("/api/admin/treasures/GIFT01", json={"active": False}).get_json()["ok"]
    c = signup(app)
    r = c.get("/t/GIFT01")
    assert "현재 운영하지 않는 미션입니다" in r.get_data(as_text=True)
    assert me(c)["coins_earned"] == 0 and finds() == 0


def test_after_event_end_no_pay_not_recorded(tv):
    app, _, adm = tv
    make(adm)
    c = signup(app)
    assert adm.post("/api/admin/event", json={"action": "end"}).get_json()["ok"]
    r = c.get("/t/GIFT01")
    assert "행사가 끝나서 보물 코인은 받을 수 없어요" in r.get_data(as_text=True)
    assert me(c)["coins_earned"] == 0 and finds() == 0           # 종료 후에는 발견도 기록하지 않음
    adm.post("/api/admin/event", json={"action": "resume"})
    c.get("/t/GIFT01")
    assert me(c)["coins_earned"] == 20 and finds() == 1


def test_login_redirect_returns_to_treasure(tv):
    app, _, adm = tv
    make(adm)
    signup(app)
    c = app.test_client()
    r = c.get("/t/GIFT01")
    assert r.status_code == 302 and r.headers["Location"] == "/login?next=/t/GIFT01"
    assert finds() == 0
    assert c.post("/api/login", json={"name": "김산타", "pin": "1234"}).get_json()["ok"]
    r = c.get("/t/GIFT01")                                # 로그인 화면이 next 로 되돌아온 요청
    assert r.headers["Location"].endswith("/treasure/GIFT01?new=1")
    assert me(c)["coins_earned"] == 20


def test_token_required_treasure(tv):
    app, _, adm = tv
    make(adm)
    from app import db
    tok = db.q1("SELECT token FROM tags WHERE code='GIFT01'")["token"]
    adm.post("/api/admin/tags/GIFT01", json={"require_token": True})
    c = signup(app)
    assert "태그 주소가 올바르지 않아요" in c.get("/t/GIFT01").get_data(as_text=True)
    assert finds() == 0
    assert c.get("/t/GIFT01?k=" + tok).headers["Location"].endswith("?new=1")


def test_admin_phone_scan_only_checks_card(tv):
    app, _, adm = tv
    make(adm)
    r = adm.get("/t/GIFT01")
    assert "카드 확인" in r.get_data(as_text=True) and finds() == 0


# ---------------------------------------------------------------- 랭킹 포함 설정
def test_ranking_include_on_off(tv):
    app, clock, adm = tv
    enable_sample(adm)
    make(adm, bonus_coins=50)
    a = signup(app, "가나다")
    b = signup(app, "라마바")
    play_once(b, clock)                                  # b: 게임 코인
    game_coins = me(b)["coins_earned"]
    assert 0 < game_coins < 50
    a.get("/t/GIFT01")                                   # a: 보물 50
    adm.post("/api/admin/awards", json={"student_ids": [me(a)["id"]], "coins": 0, "stars": me(b)["stars"], "activity": "별 맞추기",
                                          "request_key": "evenstars1"})   # 별이 같을 때 점수로 순위가 갈린다(v4.10.7)
    rank = lambda c: c.get("/api/ranking").get_json()
    assert rank(a)["rows"][0]["name"] == "가나다" and rank(a)["me"]["coins"] == 50   # 켜짐(기본): 보물 코인 포함
    r = adm.post("/api/admin/treasures/settings", json={"in_ranking": False}).get_json()
    assert r["ok"] and r["in_ranking"] is False
    rk = rank(a)
    assert rk["rows"][0]["name"] == "라마바" and rk["me"]["coins"] == 0 and rk["me"]["rank"] == 2   # 꺼짐: 이미 받은 코인도 제외
    from app import final_results, rank_groups, db
    sid_a = db.q1("SELECT id FROM students WHERE name='가나다'")["id"]
    assert rank_groups.position(sid_a)["overall_rank"] == 2
    assert final_results.compute()["all"][0]["name"] == "라마바"
    m = me(a)                                            # 상점에서 쓸 수 있는 코인은 그대로
    assert m["coins_available"] == 50 and m["coins_balance"] == 50
    from app import shop
    with db.tx() as c:
        assert shop.available_coins(c, sid_a) == 50
    adm.post("/api/admin/treasures/settings", json={"in_ranking": True})
    assert rank(a)["rows"][0]["name"] == "가나다"


def test_spend_treasure_coins_when_excluded(tv):
    app, _, adm = tv
    make(adm, bonus_coins=30)
    adm.post("/api/admin/treasures/settings", json={"in_ranking": False})
    c = signup(app)
    c.get("/t/GIFT01")
    assert adm.post("/api/admin/products", json={"name": "사탕", "price": 30, "stock": 5, "per_student_limit": 1}).get_json()["ok"]
    from app import db
    pid = db.q1("SELECT id FROM products WHERE name='사탕'")["id"]
    assert c.post("/api/shop/order", json={"product_id": pid, "qty": 1}).get_json()["ok"]
    oid = db.q1("SELECT id FROM orders")["id"]
    assert adm.post(f"/api/admin/orders/{oid}/approve").get_json()["ok"]
    m = me(c)
    assert m["coins_balance"] == 0
    assert c.get("/api/ranking").get_json()["me"]["coins"] == 0   # 랭킹 점수 = 30 - 30(보물) = 0, 교환으로 줄지 않음


# ---------------------------------------------------------------- 미션 수·완료율 영향 없음
def test_treasure_not_a_mission(tv):
    app, clock, adm = tv
    enable_sample(adm)
    c = signup(app)
    before = c.get("/api/me/status").get_json()["progress"]
    d_before = adm.get("/api/admin/dashboard").get_json()
    make(adm)
    make(adm, code="GIFT02", name="별 사탕")
    c.get("/t/GIFT01")
    c.get("/t/GIFT02")
    after = c.get("/api/me/status").get_json()["progress"]
    assert after == before
    d = adm.get("/api/admin/dashboard").get_json()
    assert d["mission_total"] == d_before["mission_total"] and d["completion_rate"] == d_before["completion_rate"]
    assert d["all_complete_students"] == d_before["all_complete_students"]
    mp = c.get("/api/map").get_json()
    assert mp["progress"] == after and all(g["id"] not in ("GIFT01", "GIFT02") for g in mp["games"])


def test_map_summary_hints_active_only(tv):
    app, _, adm = tv
    make(adm, code="GIFT01", hint="트리 아래를 보세요", show_hint=True)
    make(adm, code="GIFT02", name="별 사탕", hint="비밀 힌트", show_hint=False)
    make(adm, code="GIFT03", name="양말")
    make(adm, code="GIFT04", name="꺼진 보물", hint="안 보임", show_hint=True)
    adm.post("/api/admin/treasures/GIFT04", json={"active": False})
    c = signup(app)
    c.get("/t/GIFT02")
    s = c.get("/api/treasures/summary").get_json()
    assert s["total"] == 3 and s["found"] == 1
    assert [h["hint"] for h in s["hints"]] == ["트리 아래를 보세요"] and s["hints"][0]["name"] == ""   # 찾기 전엔 이름 숨김


# ---------------------------------------------------------------- 관리자 입력·인쇄·CSV
def test_admin_validation_and_new_card_convert(tv):
    app, _, adm = tv
    r = adm.post("/api/admin/treasures", json={"code": "GIFT09", "name": "x", "found_msg": "가" * 41}).get_json()
    assert not r["ok"] and "40" in r["error"]
    assert not adm.post("/api/admin/treasures", json={"code": "JOIN", "name": "x"}).get_json()["ok"]   # 기존 태그 덮어쓰기 금지
    code = adm.post("/api/admin/tags/new", json={"count": 1}).get_json()["cards"][0]["code"]
    assert adm.post("/api/admin/treasures", json={"code": code, "name": "카드 보물", "bonus_coins": 9999}).get_json()["ok"]
    t = [x for x in adm.get("/api/admin/treasures").get_json()["treasures"] if x["code"] == code][0]
    assert t["bonus_coins"] == 500 and t["first_come"] == 0 and t["print_qr"] is False and t["active"]
    tags = {x["code"]: x for x in adm.get("/api/admin/tags").get_json()["tags"]}
    assert tags[code]["kind"] == "TREASURE" and tags[code]["url"].endswith("/t/" + code)


def test_print_and_csv_mark_treasure(tv):
    app, _, adm = tv
    make(adm, code="GIFT01")
    make(adm, code="GIFT02", name="별 사탕", print_qr=True)
    html = adm.get("/admin/print/tags?kind=treasure").get_data(as_text=True)
    assert "🎁 보물 태그" in html and "루돌프 방울" in html
    g1 = html.split("GIFT01")[0].rsplit('<section', 1)[1]
    assert "/api/admin/tags/GIFT01/qr.png" not in html            # 기본: NFC 전용(QR 없음)
    assert "/api/admin/tags/GIFT02/qr.png" in html                 # 보물별 QR 포함 선택
    assert "treasure" in g1
    all_html = adm.get("/admin/print/tags").get_data(as_text=True)
    assert all_html.index("GIFT01") > all_html.index("태그 JOIN")   # 보물 카드는 뒤쪽에 따로
    csv = adm.get("/api/admin/tags/urls.csv").get_data(as_text=True)
    head = csv.splitlines()[0]
    assert head.endswith(",보물")
    line = [l for l in csv.splitlines() if l.startswith("GIFT01,")][0]
    assert line.endswith(",보물") and "TREASURE" in line
    join = [l for l in csv.splitlines() if l.startswith("JOIN,")][0]
    assert join.endswith(",")


def test_texts_are_escaped(tv):
    app, _, adm = tv
    make(adm, name="<b>보물</b>", found_msg="<script>x</script>")
    c = signup(app)
    c.get("/t/GIFT01")
    page = c.get("/treasure/GIFT01?new=1").get_data(as_text=True)
    assert "<script>x" not in page and "&lt;script&gt;" in page
