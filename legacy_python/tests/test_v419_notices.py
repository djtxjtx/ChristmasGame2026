"""v4.1.9 학생 알림 상자·알림함(app/student_notices.py) — 1건 = 알림 1번, 새로고침·다시 로그인해도 다시 안 뜸."""
import threading

from conftest import admin_client
from st_helpers import S  # noqa: F401  (pytest fixture)

D = "st_darts"   # 2~4명, 승자 고르기


def notices(c):
    d = c.get("/api/notices").get_json()
    assert d["ok"], d
    return d


def unseen(c, kind=None):
    return [n for n in notices(c)["items"] if not n["seen"] and (kind is None or n["kind"] == kind)]


def test_teacher_award_one_notice_once_and_relogin(S):
    a = S.student("알림학생")
    body = {"student_ids": [a.sid], "coins": 30, "stars": 1, "activity": "눈싸움", "memo": "", "request_key": "notice00001"}
    assert S.adm.post("/api/admin/awards", json=body).get_json()["ok"]
    assert S.adm.post("/api/admin/awards", json=body).get_json()["ok"]   # 같은 요청 재전송 → 지급 1번
    from app import db
    assert db.q1("SELECT COUNT(*) AS c FROM coin_ledger WHERE student_id=? AND kind='teacher'", (a.sid,))["c"] == 1
    # 조회를 여러 번 해도 알림은 1건
    for _ in range(3):
        n = unseen(a, "award")
    assert len(n) == 1 and "눈싸움" in n[0]["text"] and "코인 +30" in n[0]["text"] and n[0]["link"] == "/me"
    d = notices(a)
    assert d["toast_sec"] == 10 and d["sound"] is True and d["badge"] == 1
    # 표시(확인) → 예전 확인 표시도 함께 켜짐 → 새로고침·다시 로그인해도 다시 안 뜸
    assert a.post("/api/notices/seen", json={"ids": [n[0]["id"]]}).get_json()["seen"] == 1
    assert not unseen(a)
    assert not [x for x in a.get("/api/me/status").get_json()["notifications"] if x["type"] == "award"]
    b = S.app.test_client()
    assert b.post("/api/login", json={"name": "알림학생", "grade": "초3", "pin": "1111"}).get_json()["ok"]
    assert not unseen(b)
    items = notices(b)["items"]
    assert len(items) == 1 and items[0]["seen"]   # 알림함에는 남아 있음
    # 알림함 열기 → 배지 0
    assert b.post("/api/notices/opened", json={}).get_json()["opened"] == 1
    assert notices(b)["badge"] == 0


def test_concurrent_polls_create_one_notice(S):
    a = S.student()
    S.adm.post("/api/admin/awards", json={"student_ids": [a.sid], "coins": 5, "stars": 0, "activity": "청소", "request_key": "notice00002"})
    from app import db, student_notices
    st = db.q1("SELECT * FROM students WHERE id=?", (a.sid,))
    ts = [threading.Thread(target=student_notices.sync, args=(st,)) for _ in range(8)]
    [t.start() for t in ts]
    [t.join() for t in ts]
    assert db.q1("SELECT COUNT(*) AS c FROM student_notices WHERE student_id=?", (a.sid,))["c"] == 1


def test_other_students_cannot_ack(S):
    a, b = S.student(), S.student()
    S.adm.post("/api/admin/awards", json={"student_ids": [a.sid], "coins": 5, "stars": 0, "activity": "청소", "request_key": "notice00003"})
    nid = unseen(a)[0]["id"]
    assert b.post("/api/notices/seen", json={"ids": [nid]}).get_json()["seen"] == 0
    assert unseen(a)
    assert S.app.test_client().get("/api/notices").status_code == 401


def test_timed_announcement_toasts_pinned_does_not(S):
    a = S.student()
    S.adm.post("/api/admin/announce", json={"text": "<b>간식 시간</b>", "target": "all", "duration": 60})
    n = unseen(a, "announce")
    assert len(n) == 1 and n[0]["text"] == "<b>간식 시간</b>"   # 일반 텍스트 그대로(화면은 textContent)
    a.post("/api/notices/seen", json={"ids": [n[0]["id"]]})
    S.adm.post("/api/admin/announce", json={"text": "계속 보이는 공지", "target": "all", "duration": 0})
    assert not unseen(a, "announce")   # 고정 공지는 띠로만(사라지면 안 됨)
    assert a.get("/api/map").get_json()["xnotice"]["announce"]["pinned"] is True


def test_help_going_and_treasure_and_station_result_and_pre(S):
    a = S.student()
    r = a.post("/api/help_request", json={"reason": "tag", "screen": "map"}).get_json()
    q = S.adm.get("/api/admin/helpreq").get_json()
    rid = (q.get("open") or q.get("requests") or q.get("items"))[0]["id"]
    S.adm.post(f"/api/admin/helpreq/{rid}", json={"action": "going"})
    assert [n["text"] for n in unseen(a, "help")] == ["선생님이 오고 계세요! 지금 있는 곳에서 기다려 주세요"], r
    # 보물
    assert S.adm.post("/api/admin/treasures", json={"code": "GIFT09", "name": "루돌프 방울", "emoji": "🔔", "bonus_coins": 20,
                                                     "first_come": 0, "found_msg": "!"}).get_json()["ok"]
    from app import db, treasure
    treasure.claim(a.sid, "GIFT09")
    treasure.claim(a.sid, "GIFT09")
    t = unseen(a, "treasure")
    assert len(t) == 1 and "루돌프 방울" in t[0]["text"] and "+20" in t[0]["text"]
    # 현장 게임 결과(경기 1번 = 알림 1번, 중복 저장도 1번)
    cs, mid = S.play(D, 2)
    outs = {cs[0].sid: "win", cs[1].sid: "lose"}
    assert S.save(mid, outs)["saved"]
    S.save(mid, outs)
    w = unseen(cs[0], "station")
    assert len(w) == 1 and "승리" in w[0]["text"] and w[0]["link"] == f"/station/{D}"
    a2 = notices(cs[1])["items"]
    assert len([x for x in a2 if x["kind"] == "station"]) == 1
    # 알림 상자를 확인해도 현장 게임 화면의 결과 카드([확인] 누를 때까지)는 그대로
    cs[0].post("/api/notices/seen", json={"ids": [w[0]["id"]]})
    assert db.q1("SELECT result_seen FROM station_participants WHERE match_id=? AND student_id=?", (mid, cs[0].sid))["result_seen"] == 0
    assert not unseen(cs[0], "station")
    # 곧 차례예요(미리 알림 1번 = 1건)
    with db.tx() as c:
        c.execute("INSERT INTO station_queue(station_id, student_id, joined_at, pos, status, pre_text, pre_at, updated_at) "
                  "VALUES(?,?,?,?,?,?,?,?)", (D, a.sid, 1.0, 99, "waiting", "곧 차례예요! 준비해 주세요", 1e10, 1.0))
    p = unseen(a, "pre")
    assert len(p) == 1 and "곧 차례예요" in p[0]["text"]
    assert len(unseen(a, "pre")) == 1


def test_old_records_before_update_not_toasted(S):
    """업데이트 직후 예전 보물·결과가 한꺼번에 뜨지 않게(notices_since 이전 것은 알림 안 만듦)."""
    a = S.student()
    from app import db
    with db.tx() as c:
        c.execute("INSERT INTO treasure_finds(student_id, tag_code, coins, found_at) VALUES(?,?,?,?)", (a.sid, "OLD01", 5, 1.0))
    assert not unseen(a, "treasure")


def test_admin_toast_settings_clamped(S):
    assert S.adm.post("/api/admin/settings", json={"notice_toast_sec": 1, "notice_sound": False}).get_json()["ok"]
    s = S.adm.get("/api/admin/settings").get_json()["settings"]
    assert s["notice_toast_sec"] == 3 and s["notice_sound"] is False
    S.adm.post("/api/admin/settings", json={"notice_toast_sec": 99})
    a = S.student()
    d = notices(a)
    assert d["toast_sec"] == 30 and d["sound"] is False


def test_order_notice_when_shop_on(env):
    app, clock = env
    adm = admin_client(app)
    from app import db
    db.set_setting("shop_enabled", True)
    adm.post("/api/admin/products", data={"name": "곰 인형", "price": "0", "stock": "5", "per_student_limit": "1"})
    pid = adm.get("/api/admin/products").get_json()["products"][0]["id"]
    c = app.test_client()
    assert c.post("/api/signup", json={"name": "교환학생", "grade": "초3", "pin": "1234"}).get_json()["ok"]
    r = c.post("/api/shop/order", json={"product_id": pid}).get_json()
    assert r["ok"], r
    oid = db.q1("SELECT id FROM orders")["id"]
    assert adm.post(f"/api/admin/orders/{oid}/approve", json={}).get_json()["ok"]
    n = [x for x in c.get("/api/notices").get_json()["items"] if x["kind"] == "order"]
    assert len(n) == 1 and "곰 인형" in n[0]["text"] and n[0]["link"] == "/shop"
