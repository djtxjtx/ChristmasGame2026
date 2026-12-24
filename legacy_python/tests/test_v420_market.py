"""v4.2.0 ~ v4.2.2 🎅 산타 마켓 — 키오스크 주문 · 산타 마켓 관리 화면 결제 · 환불 · 권한 · 관리자 · 학생 휴대폰.

conftest 는 기존 테스트를 위해 마켓을 끈 상태로 시작하므로, 여기서는 켜고(운영 방식 '둘 다') 검사한다.
실제 태블릿·실제 휴대폰으로 주문·결제해 보지는 않았다(미검증, TEST_REPORT.md).
"""
import io
import threading
import uuid

import pytest

from conftest import admin_client

STAFF_PIN = "2468"


def rid():
    return uuid.uuid4().hex


class M:
    def __init__(self, app, clock, adm):
        self.app, self.clock, self.adm = app, clock, adm

    def student(self, name, grade="초3", coins=60, pin="1111"):
        c = self.app.test_client()
        r = c.post("/api/signup", json={"name": name, "grade": grade, "pin": pin}).get_json()
        assert r["ok"], r
        from app import db
        sid = db.q1("SELECT id FROM students WHERE name=?", (name,))["id"]
        if coins:
            with db.tx() as w:
                w.execute("UPDATE students SET coins_earned=coins_earned+? WHERE id=?", (coins, sid))
        c.sid, c.name = sid, name
        c.environ_base["HTTP_X_CG"] = "1"
        return c

    def kiosk(self, name="간식 키오스크 1"):
        d = self.adm.post("/api/admin/market/pair", json={"name": name}).get_json()
        assert d["ok"], d
        k = self.app.test_client()
        k.environ_base["HTTP_X_CG"] = "1"
        r = k.post("/api/kiosk/pair", json={"code": d["code"]}).get_json()
        assert r["ok"] and r["device_name"] == name, r
        return k

    def staff(self, pin=STAFF_PIN):
        s = self.app.test_client()
        s.environ_base["HTTP_X_CG"] = "1"
        r = s.post("/api/market/staff/login", json={"pin": pin}).get_json()
        assert r["ok"], r
        return s

    def item(self, name, price, stock=None, per_limit=0, cat=None, **kw):
        b = {"name": name, "price": price, "stock": "" if stock is None else stock, "per_limit": per_limit, "category_id": cat or ""}
        b.update(kw)
        d = self.adm.post("/api/admin/market/items", json=b).get_json()
        assert d["ok"], d
        return d["id"]

    def coins(self, sid):
        from app import db, market
        return market.balance(db.connect(), sid)

    def earned(self, sid):
        from app import db
        return db.q1("SELECT coins_earned FROM students WHERE id=?", (sid,))["coins_earned"]

    def verify(self, k, sid, pin="1111"):
        return k.post("/api/kiosk/verify", json={"student_id": sid, "pin": pin}).get_json()

    def order(self, k, auth, items, request_id=None):
        return k.post("/api/kiosk/order", json={"auth": auth, "request_id": request_id or rid(), "items": items}).get_json()

    def pay(self, s, sid, amount, memo="", items=None, request_id=None, auth=None):
        return s.post("/api/market/staff/pay", json={"student_id": sid, "amount": amount, "memo": memo, "items": items or [],
                                                     "request_id": request_id or rid(), "auth": auth}).get_json()

    def notices(self, c):
        return [n["text"] for n in c.get("/api/notices").get_json()["items"]]


@pytest.fixture()
def mk(env):
    app, clock = env
    adm = admin_client(app)
    from app import db
    db.set_setting("shop_enabled", False)     # 실제 기본값(v4.1.10 선물 상점 끔)
    d = adm.post("/api/admin/market/settings", json={"market_enabled": True, "market_mode": "both"}).get_json()
    assert d["ok"], d
    assert adm.post("/api/admin/market/staff_pin", json={"pin": STAFF_PIN}).get_json()["ok"]
    m = M(app, clock, adm)
    cat = adm.post("/api/admin/market/categories", json={"name": "과자", "name_ru": "Печенье"}).get_json()["id"]
    cat2 = adm.post("/api/admin/market/categories", json={"name": "음료"}).get_json()["id"]
    m.cat, m.cat2 = cat, cat2
    m.choco = m.item("초코과자", 15, stock=10, cat=cat)
    m.juice = m.item("주스", 10, cat=cat2)          # 무제한
    m.jelly = m.item("젤리", 5, stock=20, per_limit=2, cat=cat, allergy="젤라틴")
    return m


# ---------------------------------------------------------------- 키오스크 기기
def test_pair_code_expires_after_5_minutes(mk):
    d = mk.adm.post("/api/admin/market/pair", json={"name": "키오스크 A"}).get_json()
    assert len(d["code"]) == 6 and d["expires_in"] == 300 and "/kiosk?code=" + d["code"] in d["url"]
    assert mk.adm.get("/api/admin/market/pair_qr.png?code=" + d["code"]).status_code == 200
    mk.clock.advance(301)
    k = mk.app.test_client()
    k.environ_base["HTTP_X_CG"] = "1"
    r = k.post("/api/kiosk/pair", json={"code": d["code"]})
    assert r.status_code == 403 and r.get_json().get("bad_code")
    assert k.get("/api/kiosk/config").status_code == 401
    # 새 코드(5분 안) → 연결, 같은 코드는 두 번 못 씀
    d2 = mk.adm.post("/api/admin/market/pair", json={}).get_json()
    assert k.post("/api/kiosk/pair", json={"code": d2["code"]}).get_json()["ok"]
    k2 = mk.app.test_client()
    k2.environ_base["HTTP_X_CG"] = "1"
    assert k2.post("/api/kiosk/pair", json={"code": d2["code"]}).status_code == 403


def test_kiosk_token_cannot_open_admin_or_staff_api(mk):
    k = mk.kiosk()
    assert k.get("/api/kiosk/config").get_json()["ok"]
    for url in ("/api/admin/students", "/api/admin/market", "/api/admin/dashboard", "/api/admin/settings"):
        assert k.get(url).status_code == 403, url
    for url, body in (("/api/admin/awards", {"student_ids": [1], "coins": 5}), ("/api/admin/market/settings", {"market_name": "해킹"}),
                      ("/api/admin/market/staff_pin", {"pin": "0000"})):
        assert k.post(url, json=body).status_code == 403, url
    assert k.get("/api/market/staff/config").status_code == 403
    assert k.post("/api/market/staff/pay", json={}).status_code == 403
    # X-CG 없는 요청은 거절
    k.environ_base.pop("HTTP_X_CG")
    assert k.get("/api/kiosk/config").status_code == 403


def test_revoke_device_takes_effect_immediately(mk):
    k = mk.kiosk()
    a = mk.student("김하늘")
    v = mk.verify(k, a.sid)
    assert v["ok"]
    did = mk.adm.get("/api/admin/market").get_json()["devices"][0]["id"]
    assert mk.adm.post(f"/api/admin/market/devices/{did}/revoke", json={}).get_json()["ok"]
    r = k.get("/api/kiosk/config")
    assert r.status_code == 401 and r.get_json()["kiosk_pair"]
    assert k.post("/api/kiosk/order", json={"auth": v["auth"], "request_id": rid(), "items": [{"id": mk.juice, "qty": 1}]}).status_code == 401
    assert mk.coins(a.sid) == 60


# ---------------------------------------------------------------- 키오스크 흐름
def test_full_kiosk_flow_band_choseong_name_pin_menu_pay(mk):
    k = mk.kiosk()
    a = mk.student("김하늘", "초3")
    mk.student("이도윤", "초4", coins=500)
    mk.student("박서준", "초1")
    cfg = k.get("/api/kiosk/config").get_json()
    assert cfg["name"] == "🎅 산타 마켓" and cfg["open"] and cfg["bands"] == ["초1~2", "초3~4", "초5~6", "중", "고"]
    assert cfg["timing"]["idle_sec"] == 30 and cfg["timing"]["done_max_sec"] == 12
    lst = k.get("/api/kiosk/students?band=1").get_json()["students"]
    assert [x["label"] for x in lst] == ["김하늘", "이도윤"]        # 가나다순, 다른 학년대 없음
    assert all(set(x) == {"id", "label", "name", "cho"} for x in lst)  # 코인 잔액 없음
    assert [x["cho"] for x in lst] == ["ㄱ", "ㅇ"]
    v = mk.verify(k, a.sid)
    assert v["ok"] and v["name"] == "김하늘" and v["coins"] == 60
    assert set(v) >= {"auth", "name", "coins"} and "pin_hash" not in v
    menu = k.post("/api/kiosk/menu", json={"auth": v["auth"]}).get_json()
    assert menu["coins"] == 60 and [c["name"] for c in menu["categories"]] == ["과자", "음료"]
    jelly = [i for i in menu["items"] if i["id"] == mk.jelly][0]
    assert jelly["limit_left"] == 2 and jelly["allergy"] == "젤라틴"
    r = mk.order(k, v["auth"], [{"id": mk.choco, "qty": 1}, {"id": mk.juice, "qty": 1}])
    assert r["ok"] and r["order_no"] == "A001" and r["total"] == 25 and r["coins"] == 35 and r["balance_after"] == 35
    assert r["announce"] == "김하늘 학생이 초코과자와 주스를 주문했어요"
    from app import db
    o = db.q1("SELECT * FROM market_orders WHERE order_no='A001'")
    assert o["status"] == "done" and o["source"] == "kiosk" and o["device_name"] == "간식 키오스크 1"
    led = db.q1("SELECT * FROM coin_ledger WHERE ref=?", (f"market:{o['id']}",))
    assert led["delta"] == -25 and led["memo"] == "산타 마켓 주문 #A001 (초코과자 1, 주스 1)"
    assert db.q1("SELECT stock FROM market_items WHERE id=?", (mk.choco,))["stock"] == 9
    assert "🍪 초코과자 1개와 주스 1개를 샀어요 · 남은 코인 35" in mk.notices(a)
    # 학생 확인은 주문 1번만: 같은 확인으로 다시 결제 → 처음부터
    r2 = k.post("/api/kiosk/order", json={"auth": v["auth"], "request_id": rid(), "items": [{"id": mk.juice, "qty": 1}]})
    assert r2.status_code == 401 and r2.get_json()["need_auth"]
    # 메뉴도 확인 없이(다른 학생 정보 없음)
    m2 = k.post("/api/kiosk/menu", json={"auth": v["auth"]}).get_json()
    assert "coins" not in m2


def test_same_name_label_and_inactive_hidden(mk):
    from app import market
    assert market.labels([{"name": "김하늘", "grade": "초3"}, {"name": "김하늘", "grade": "초5"}, {"name": "이도윤", "grade": "초3"}]) == \
        ["김하늘 (초3)", "김하늘 (초5)", "이도윤"]
    k = mk.kiosk()
    mk.student("김하늘", "초3")
    b = mk.student("김바다", "초4")
    from app import db
    with db.tx() as c:
        c.execute("UPDATE students SET disabled=1 WHERE id=?", (b.sid,))
    assert [x["name"] for x in k.get("/api/kiosk/students?band=1").get_json()["students"]] == ["김하늘"]
    s = mk.staff()
    assert [x["name"] for x in s.get("/api/market/staff/students?q=김").get_json()["students"]] == ["김하늘"]
    assert mk.verify(k, b.sid)["ok"] is False


def test_student_pin_lockout_5_fails_60_sec(mk):
    k = mk.kiosk()
    a = mk.student("김하늘")
    for i in range(4):
        r = k.post("/api/kiosk/verify", json={"student_id": a.sid, "pin": "9999"})
        assert r.status_code == 403 and r.get_json()["wrong_pin"]
    r = k.post("/api/kiosk/verify", json={"student_id": a.sid, "pin": "9999"})
    assert r.status_code == 429 and r.get_json()["locked"]
    r = k.post("/api/kiosk/verify", json={"student_id": a.sid, "pin": "1111"})
    assert r.status_code == 429                         # 잠금 중에는 맞아도 안 됨
    mk.clock.advance(61)
    assert mk.verify(k, a.sid)["ok"]


def test_reset_drops_verification_and_reauth_needed(mk):
    """[처음으로]·30초 무입력(화면) → /api/kiosk/reset 으로 확인 폐기 → 다시 이름·비밀번호."""
    k = mk.kiosk()
    a = mk.student("김하늘")
    v = mk.verify(k, a.sid)
    assert k.post("/api/kiosk/reset", json={"auth": v["auth"]}).get_json()["ok"]
    r = k.post("/api/kiosk/order", json={"auth": v["auth"], "request_id": rid(), "items": [{"id": mk.juice, "qty": 1}]})
    assert r.status_code == 401
    # 확인 토큰은 다른 키오스크에서 못 씀
    v2 = mk.verify(k, a.sid)
    k2 = mk.kiosk("키오스크 2")
    assert k2.post("/api/kiosk/order", json={"auth": v2["auth"], "request_id": rid(), "items": [{"id": mk.juice, "qty": 1}]}).status_code == 401
    # 확인 후 5분(auth_sec)이 지나도 다시 확인
    mk.clock.advance(301)
    assert k.post("/api/kiosk/order", json={"auth": v2["auth"], "request_id": rid(), "items": [{"id": mk.juice, "qty": 1}]}).status_code == 401
    assert mk.coins(a.sid) == 60


def test_kiosk_insufficient_soldout_limit(mk):
    k = mk.kiosk()
    a = mk.student("김하늘", coins=20)
    v = mk.verify(k, a.sid)
    r = k.post("/api/kiosk/order", json={"auth": v["auth"], "request_id": rid(), "items": [{"id": mk.choco, "qty": 2}]})
    assert r.status_code == 409 and r.get_json()["problem"] == "coins" and r.get_json()["short"] == 10
    r = k.post("/api/kiosk/order", json={"auth": v["auth"], "request_id": rid(), "items": [{"id": mk.jelly, "qty": 3}]})
    assert r.status_code == 409 and r.get_json()["problem"] == "limit" and r.get_json()["limit"] == 2
    assert "2개까지" in r.get_json()["error"]
    mk.adm.post(f"/api/admin/market/items/{mk.juice}", json={"sold_out": True})
    r = k.post("/api/kiosk/order", json={"auth": v["auth"], "request_id": rid(), "items": [{"id": mk.juice, "qty": 1}]})
    assert r.status_code == 409 and r.get_json()["problem"] == "sold_out"
    assert mk.coins(a.sid) == 20                       # 실패한 시도는 차감 없음, 확인은 그대로 유효
    assert mk.order(k, v["auth"], [{"id": mk.jelly, "qty": 2}])["ok"]
    v = mk.verify(k, a.sid)
    r = k.post("/api/kiosk/order", json={"auth": v["auth"], "request_id": rid(), "items": [{"id": mk.jelly, "qty": 1}]})
    assert r.get_json()["problem"] == "limit" and r.get_json()["left"] == 0   # 1인 제한은 지난 주문까지 합산


def test_stock_runs_out_at_payment(mk):
    k1, k2 = mk.kiosk("키오스크 1"), mk.kiosk("키오스크 2")
    last = mk.item("마지막 과자", 5, stock=1)
    a, b = mk.student("김하늘"), mk.student("이도윤")
    va, vb = mk.verify(k1, a.sid), mk.verify(k2, b.sid)
    # 두 학생 모두 장바구니에 담음(메뉴에서는 남아 있음)
    assert not [i for i in k2.post("/api/kiosk/menu", json={"auth": vb["auth"]}).get_json()["items"] if i["id"] == last][0]["sold_out"]
    assert mk.order(k1, va["auth"], [{"id": last, "qty": 1}])["ok"]
    r = k2.post("/api/kiosk/order", json={"auth": vb["auth"], "request_id": rid(), "items": [{"id": last, "qty": 1}]})
    assert r.status_code == 409 and r.get_json()["problem"] == "sold_out" and r.get_json()["item"] == "마지막 과자"
    assert mk.coins(b.sid) == 60
    assert mk.order(k2, vb["auth"], [{"id": mk.juice, "qty": 1}])["ok"]   # 장바구니로 돌아가 다시 결제 가능


def test_same_request_twice_charges_once(mk):
    k = mk.kiosk()
    a = mk.student("김하늘")
    v = mk.verify(k, a.sid)
    req = rid()
    r1 = mk.order(k, v["auth"], [{"id": mk.choco, "qty": 1}], req)
    r2 = mk.order(k, v["auth"], [{"id": mk.choco, "qty": 1}], req)
    assert r1["order_no"] == r2["order_no"] and r2["duplicate"] and mk.coins(a.sid) == 45
    s = mk.staff()
    req = rid()
    p1, p2 = mk.pay(s, a.sid, 10, request_id=req), mk.pay(s, a.sid, 10, request_id=req)
    assert p1["order_no"] == p2["order_no"] and p2["duplicate"] and mk.coins(a.sid) == 35
    from app import db
    assert db.q1("SELECT COUNT(*) AS n FROM coin_ledger WHERE kind='market'")["n"] == 2


def test_concurrent_kiosks_and_staff_never_negative(mk):
    from app import db
    hot = mk.item("인기 과자", 10, stock=3)
    a = mk.student("김하늘", coins=30)
    kiosks = [mk.kiosk(f"키오스크 {i}") for i in range(4)]
    staffs = [mk.staff() for _ in range(2)]
    others = [mk.student("학생" + "가나다라마바"[i], coins=100) for i in range(6)]
    jobs = []
    for i, st in enumerate(others):
        k = kiosks[i % 4]
        v = mk.verify(k, st.sid)
        jobs.append(lambda k=k, v=v: mk.order(k, v["auth"], [{"id": hot, "qty": 1}]))
    for s in staffs:
        for _ in range(3):
            jobs.append(lambda s=s: mk.pay(s, a.sid, 15))
    results = []
    th = [threading.Thread(target=lambda j=j: results.append(j())) for j in jobs]
    for t in th:
        t.start()
    for t in th:
        t.join()
    assert db.q1("SELECT stock FROM market_items WHERE id=?", (hot,))["stock"] == 0
    assert sum(1 for r in results if r.get("order_no", "").startswith("A")) == 3
    assert mk.coins(a.sid) == 0 and sum(1 for r in results if r.get("order_no", "").startswith("S")) == 2
    for st in others + [a]:
        assert mk.coins(st.sid) >= 0
    assert db.q1("SELECT COUNT(*) AS n FROM market_orders")["n"] == 5


# ---------------------------------------------------------------- 관리 화면
def test_mode_routing_and_market_staff_removed(mk):
    adm, c = mk.adm, mk.app.test_client()
    assert c.get("/kiosk").status_code == 200 and c.get("/santa-market").status_code == 200
    adm.post("/api/admin/market/settings", json={"market_mode": "staff"})
    assert c.get("/kiosk").status_code == 403 and c.get("/santa-market").status_code == 200
    k = mk.app.test_client()
    k.environ_base["HTTP_X_CG"] = "1"
    assert k.get("/api/kiosk/config").status_code == 403
    adm.post("/api/admin/market/settings", json={"market_mode": "kiosk"})
    assert c.get("/kiosk").status_code == 200 and c.get("/santa-market").status_code == 403
    assert k.post("/api/market/staff/login", json={"pin": STAFF_PIN}).status_code == 403
    adm.post("/api/admin/market/settings", json={"market_mode": "both", "market_enabled": False})
    assert c.get("/kiosk").status_code == 403 and c.get("/santa-market").status_code == 403
    r = c.get("/market-staff")
    assert r.status_code == 200 and b'href="/santa-market"' in r.data and "없어졌어요" in r.get_data(as_text=True)
    assert adm.post("/api/admin/market/settings", json={"market_mode": "bad"}).status_code == 400


def test_staff_search_partial_choseong_ime_band(mk):
    mk.student("김하늘", "초3")
    mk.student("김하람", "중1")
    mk.student("이하늘", "초5")
    s = mk.staff()

    def names(q, band=""):
        return [x["name"] for x in s.get(f"/api/market/staff/students?q={q}&band={band}").get_json()["students"]]
    assert names("하늘") == ["김하늘", "이하늘"]
    assert names("ㄱㅎㄴ") == ["김하늘"]
    assert names("김한") == ["김하늘"]          # 한글 조합 중('하늘'을 치는 도중)
    assert names("ㄱㅎ") == ["김하늘", "김하람"]
    assert names("ㄱㅎ", 3) == ["김하람"]        # 학년대(중)
    assert names("", 1) == ["김하늘"]
    r = s.get("/api/market/staff/students?q=김하늘").get_json()["students"][0]
    assert r["grade"] == "초3" and r["coins"] == 60 and r["label"] == "김하늘"


def test_quick_amounts_and_bad_amounts(mk):
    s = mk.staff()
    cfg = s.get("/api/market/staff/config").get_json()
    assert cfg["quick_amounts"] == [5, 10, 15, 20, 30] and cfg["plus_amounts"] == [] and cfg["student_pin"] is False
    assert mk.adm.post("/api/admin/market/settings", json={"market_quick_amounts": "7, 14, 0"}).status_code == 400
    assert mk.adm.post("/api/admin/market/settings", json={"market_quick_amounts": "7, 14", "market_plus_amounts": [5]}).get_json()["ok"]
    cfg = s.get("/api/market/staff/config").get_json()
    assert cfg["quick_amounts"] == [7, 14] and cfg["plus_amounts"] == [5]
    a = mk.student("김하늘")
    for bad in (0, -5, "abc", None):
        r = s.post("/api/market/staff/pay", json={"student_id": a.sid, "amount": bad, "request_id": rid()})
        assert r.status_code == 400, bad
    assert mk.coins(a.sid) == 60


def test_staff_payment_ok_record_notice_recent(mk):
    s = mk.staff()
    a = mk.student("김하늘")
    r = mk.pay(s, a.sid, 25, memo="초코과자 1, 주스 1")
    assert r["ok"] and r["order_no"] == "S001" and r["coins"] == 35
    assert r["announce"] == "김하늘 학생이 초코과자 1, 주스 1을 샀어요"
    from app import db
    led = db.q1("SELECT * FROM coin_ledger WHERE kind='market'")
    assert led["delta"] == -25 and led["memo"] == "산타 마켓 결제 #S001 (초코과자 1, 주스 1)"
    assert "🎅 산타 마켓에서 25코인을 썼어요 · 남은 코인 35" in mk.notices(a)
    r2 = mk.pay(s, a.sid, 5)
    assert r2["announce"] == "김하늘 학생이 5코인을 결제했어요"
    assert db.q1("SELECT memo FROM coin_ledger WHERE kind='market' ORDER BY id DESC")["memo"] == "산타 마켓 결제 #S002"


def test_menu_button_fills_and_decrements_stock(mk):
    s = mk.staff()
    a = mk.student("김하늘")
    menu = s.get("/api/market/staff/menu").get_json()
    assert {i["name"] for i in menu["items"]} == {"초코과자", "주스", "젤리"}
    r = mk.pay(s, a.sid, 25, memo="초코과자 1, 주스 1", items=[{"id": mk.choco, "qty": 1}, {"id": mk.juice, "qty": 1}])
    assert r["ok"]
    from app import db
    assert db.q1("SELECT stock FROM market_items WHERE id=?", (mk.choco,))["stock"] == 9
    assert db.q1("SELECT COUNT(*) AS n FROM market_order_lines")["n"] == 2
    # 메뉴 1인 제한은 관리 화면에서도 확인
    r = s.post("/api/market/staff/pay", json={"student_id": a.sid, "amount": 15, "items": [{"id": mk.jelly, "qty": 3}], "request_id": rid()})
    assert r.status_code == 409 and r.get_json()["problem"] == "limit"


def test_staff_shortage_no_charge_recorded_notice_recommend(mk):
    s = mk.staff()
    a = mk.student("김하늘", coins=15)
    from app import db
    games = db.q("SELECT id FROM games WHERE active=1 AND archived=0")
    req = rid()
    r = mk.pay(s, a.sid, 25, memo="과자", request_id=req)
    assert r["ok"] is False and r["insufficient"] and r["short"] == 10 and r["coins"] == 15
    if games:
        assert 1 <= len(r["recommend"]) <= 2
    assert mk.coins(a.sid) == 15
    sh = db.q("SELECT * FROM market_shortages")
    assert len(sh) == 1 and sh[0]["amount"] == 25 and sh[0]["short"] == 10 and sh[0]["created_at"]
    texts = mk.notices(a)
    assert any(t.startswith("🎅 산타 마켓: 10코인만 더 모으면 살 수 있어요! 추천 게임: ") for t in texts)
    again = mk.pay(s, a.sid, 25, memo="과자", request_id=req)      # 같은 요청 재전송: 기록·알림 1번
    assert again["duplicate"] and len(db.q("SELECT * FROM market_shortages")) == 1
    st = mk.adm.get("/api/admin/market/stats").get_json()
    assert st["shortages"] == 1 and st["payments"] == 0


def test_student_pin_option(mk):
    mk.adm.post("/api/admin/market/settings", json={"market_student_pin": True})
    s = mk.staff()
    a = mk.student("김하늘")
    assert s.get("/api/market/staff/config").get_json()["student_pin"] is True
    r = s.post("/api/market/staff/pay", json={"student_id": a.sid, "amount": 5, "request_id": rid()})
    assert r.status_code == 403 and r.get_json()["need_student_pin"]
    assert s.post("/api/market/staff/verify", json={"student_id": a.sid, "pin": "0000"}).status_code == 403
    v = s.post("/api/market/staff/verify", json={"student_id": a.sid, "pin": "1111"}).get_json()
    assert v["ok"] and v["coins"] == 60
    assert mk.pay(s, a.sid, 5, auth=v["auth"])["ok"]
    r = s.post("/api/market/staff/pay", json={"student_id": a.sid, "amount": 5, "request_id": rid(), "auth": v["auth"]})
    assert r.status_code == 403            # 확인은 결제 1번만


def test_refunds_restore_coins_stock_and_audit(mk):
    k, s = mk.kiosk(), mk.staff()
    a = mk.student("김하늘")
    v = mk.verify(k, a.sid)
    ko = mk.order(k, v["auth"], [{"id": mk.choco, "qty": 2}])
    so = mk.pay(s, a.sid, 10, memo="주스")
    assert mk.coins(a.sid) == 20
    rec = s.get("/api/market/staff/recent").get_json()["payments"]
    assert [(x["order_no"], x["source_label"]) for x in rec] == [("S001", "직원"), ("A001", "키오스크")]
    assert rec[0]["refundable_here"] and rec[0]["name"] == "김하늘" and rec[0]["memo"] == "주스"
    # v4.10.9 비밀번호 없이 환불 — 단, 선생님으로 로그인한 화면에서만(학생용 키오스크·학생 휴대폰은 거절)
    assert k.post("/api/market/staff/refund", json={"order_id": ko["order_id"]}).status_code in (401, 403)
    assert a.post("/api/market/staff/refund", json={"order_id": ko["order_id"]}).status_code in (401, 403)
    assert mk.coins(a.sid) == 20
    r = s.post("/api/market/staff/refund", json={"order_id": ko["order_id"]}).get_json()
    assert r["ok"] and r["coins"] == 50
    from app import db
    assert db.q1("SELECT stock FROM market_items WHERE id=?", (mk.choco,))["stock"] == 10
    led = db.q1("SELECT * FROM coin_ledger WHERE kind='market_refund'")
    assert led["delta"] == 30 and led["memo"] == "산타 마켓 환불 #A001"
    assert db.q1("SELECT * FROM admin_log WHERE action='market_refund'")["detail"].startswith("#A001 김하늘 30코인 환불 (관리 화면)")
    assert any(t.startswith("↩️") or "환불" in t for t in mk.notices(a))
    assert s.post("/api/market/staff/refund", json={"order_id": ko["order_id"]}).status_code == 409
    # 30분 지나면 관리 화면에서는 막히고, 관리자 PC 에서는 됨
    mk.clock.advance(31 * 60)
    r = s.post("/api/market/staff/refund", json={"order_id": so["order_id"]})
    assert r.status_code == 403 and r.get_json()["admin_only"]
    assert not s.get("/api/market/staff/recent").get_json()["payments"][0]["refundable_here"]
    assert mk.adm.post(f"/api/admin/market/orders/{so['order_id']}/refund", json={}).get_json()["ok"]
    assert mk.coins(a.sid) == 60
    # 환불 시간 설정 변경(60분) → 관리 화면에서 다시 가능
    so2 = mk.pay(s, a.sid, 5)
    mk.clock.advance(45 * 60)
    mk.adm.post("/api/admin/market/settings", json={"market_refund_min": 60})
    assert s.post("/api/market/staff/refund", json={"order_id": so2["order_id"]}).get_json()["ok"]
    assert [x["status_label"] for x in a.get("/api/market/me").get_json()["orders"]] == ["환불", "환불", "환불"]


def test_staff_session_permissions(mk):
    anon = mk.app.test_client()
    anon.environ_base["HTTP_X_CG"] = "1"
    for m, url in (("get", "/api/market/staff/config"), ("get", "/api/market/staff/students?q=김"), ("get", "/api/market/staff/recent"),
                   ("get", "/api/market/staff/menu"), ("post", "/api/market/staff/pay"), ("post", "/api/market/staff/refund"),
                   ("post", f"/api/market/staff/items/{mk.choco}/sold_out"), ("post", "/api/market/staff/verify")):
        r = getattr(anon, m)(url, json={}) if m == "post" else anon.get(url)
        assert r.status_code == 401, url
    s = mk.staff()
    a = mk.student("김하늘")
    for url in ("/api/admin/students", "/api/admin/market", "/api/admin/market/orders", "/api/admin/settings"):
        assert s.get(url).status_code == 403, url
    for url, b in (("/api/admin/awards", {"student_ids": [a.sid], "coins": 100, "activity": "x", "request_key": "abcdefgh1"}),
                   (f"/api/admin/students/{a.sid}", {"grade": "고3"}), ("/api/admin/market/settings", {"market_open": False}),
                   ("/api/admin/settings", {"mode": "free"}), ("/api/admin/market/staff_pin", {"pin": "1234"}),
                   ("/api/admin/market/orders/1/refund", {})):
        assert s.post(url, json=b).status_code == 403, url
    assert mk.earned(a.sid) == 60
    # X-CG 없으면 거절
    s.environ_base.pop("HTTP_X_CG")
    assert s.get("/api/market/staff/config").status_code == 403


def test_staff_login_lockout_logout_pin_change(mk):
    s = mk.app.test_client()
    s.environ_base["HTTP_X_CG"] = "1"
    for _ in range(4):
        assert s.post("/api/market/staff/login", json={"pin": "1111"}).status_code == 403
    assert s.post("/api/market/staff/login", json={"pin": "1111"}).status_code == 429
    assert s.post("/api/market/staff/login", json={"pin": STAFF_PIN}).status_code == 429
    mk.clock.advance(301)
    s1, s2 = mk.staff(), mk.staff()
    assert s1.get("/api/market/staff/config").get_json()["ok"]
    assert s1.post("/api/market/staff/logout", json={}).get_json()["ok"]
    assert s1.get("/api/market/staff/config").status_code == 401
    mk.adm.post("/api/admin/market/staff_pin", json={"pin": "1357"})
    assert s2.get("/api/market/staff/config").status_code == 401          # PIN 변경 → 모든 로그인 종료
    mk.staff("1357")
    s3 = mk.staff("1357")
    mk.clock.advance(7201)
    assert s3.get("/api/market/staff/config").status_code == 401          # 2시간 유지


def test_staff_sold_out_and_resale(mk):
    s, k = mk.staff(), mk.kiosk()
    d = s.post(f"/api/market/staff/items/{mk.choco}/sold_out", json={"sold_out": True}).get_json()
    assert [i for i in d["items"] if i["id"] == mk.choco][0]["sold_out"]
    assert [i for i in k.post("/api/kiosk/menu", json={}).get_json()["items"] if i["id"] == mk.choco][0]["sold_out"]
    s.post(f"/api/market/staff/items/{mk.choco}/sold_out", json={"sold_out": False})
    assert not [i for i in k.post("/api/kiosk/menu", json={}).get_json()["items"] if i["id"] == mk.choco][0]["sold_out"]
    from app import db
    assert db.q1("SELECT COUNT(*) AS n FROM admin_log WHERE action IN ('market_sold_out','market_resale')")["n"] == 2


def test_market_closed_blocks_payments(mk):
    k, s = mk.kiosk(), mk.staff()
    a = mk.student("김하늘")
    v = mk.verify(k, a.sid)
    mk.adm.post("/api/admin/market/settings", json={"market_open": False})
    assert k.get("/api/kiosk/config").get_json()["open"] is False
    r = k.post("/api/kiosk/order", json={"auth": v["auth"], "request_id": rid(), "items": [{"id": mk.juice, "qty": 1}]})
    assert r.status_code == 409 and r.get_json()["closed"]
    r = s.post("/api/market/staff/pay", json={"student_id": a.sid, "amount": 5, "request_id": rid()})
    assert r.status_code == 409 and "닫혀" in r.get_json()["error"]
    mk.adm.post("/api/admin/market/settings", json={"market_open": True, "market_after_event": False})
    from app import event_state
    event_state.end_event()
    assert s.post("/api/market/staff/pay", json={"student_id": a.sid, "amount": 5, "request_id": rid()}).status_code == 409
    mk.adm.post("/api/admin/market/settings", json={"market_after_event": True})
    assert mk.pay(s, a.sid, 5)["ok"]          # 기본: 행사 종료 뒤에도 열 수 있음
    assert mk.coins(a.sid) == 55


def test_ranking_not_lowered_by_spending(mk):
    k, s = mk.kiosk(), mk.staff()
    a = mk.student("김하늘", coins=60)
    b = mk.student("이도윤", coins=50)
    rank = lambda c: c.get("/api/ranking").get_json()["me"]["rank"]
    assert rank(a) == 1
    v = mk.verify(k, a.sid)
    mk.order(k, v["auth"], [{"id": mk.choco, "qty": 2}])
    mk.pay(s, a.sid, 25)
    assert mk.earned(a.sid) == 60 and mk.coins(a.sid) == 5 and rank(a) == 1 and rank(b) == 2
    assert a.get("/api/ranking").get_json()["me"]["coins"] == 60


# ---------------------------------------------------------------- 학생 휴대폰
def test_student_phone_history_status_notices_and_coin_text(mk):
    k, s = mk.kiosk(), mk.staff()
    a = mk.student("김하늘")
    v = mk.verify(k, a.sid)
    o = mk.order(k, v["auth"], [{"id": mk.choco, "qty": 1}])
    mk.pay(s, a.sid, 5)
    s.post("/api/market/staff/refund", json={"order_id": o["order_id"]})
    d = a.get("/api/market/me").get_json()
    assert d["name"] == "🎅 산타 마켓"
    assert [(x["order_no"], x["status_label"], x["total"]) for x in d["orders"]] == [("S001", "완료", 5), ("A001", "환불", 15)]
    me = a.get("/api/me/status").get_json()["me"]
    assert me["coins_shown"] == 55 and me["coin_suffix"] == " 코인" and me["market_enabled"] is True
    page = a.get("/me").get_data(as_text=True)
    assert "🪙 코인은 🎅 산타 마켓에서 쓸 수 있어요" in page
    texts = mk.notices(a)
    assert any("환불" in t and "#A001" in t for t in texts)
    # 학생 휴대폰에서는 주문 못 함(키오스크·관리 화면 API 는 학생 세션으로 안 열림)
    assert a.post("/api/kiosk/order", json={"items": [{"id": mk.juice, "qty": 1}], "request_id": rid()}).status_code == 401
    assert a.post("/api/market/staff/pay", json={"student_id": a.sid, "amount": 5, "request_id": rid()}).status_code == 401


def test_market_off_keeps_v4110_coin_text(mk):
    a = mk.student("김하늘")
    mk.adm.post("/api/admin/market/settings", json={"market_enabled": False})
    me = a.get("/api/me/status").get_json()["me"]
    assert me["coin_suffix"] == " 코인 · 랭킹에 반영돼요" and me["coins_shown"] == 60
    assert "산타 마켓에서 쓸 수 있어요" not in a.get("/me").get_data(as_text=True)


def test_shop_tag_market_info(mk):
    from app import db
    db.set_setting("shop_enabled", False)
    a = mk.student("김하늘")
    r = a.get("/t/SHOP")
    assert r.status_code == 302 and r.headers["Location"].endswith("/market")
    assert a.get("/market").status_code == 200
    d = a.get("/api/market/info").get_json()
    assert d["coins"] == 60 and {i["name"] for i in d["items"]} == {"초코과자", "주스", "젤리"}
    assert "order" not in str(d.keys())
    mk.adm.post("/api/admin/market/settings", json={"market_tag_enabled": False})
    r = a.get("/t/SHOP")
    assert r.headers["Location"].endswith("/shop")       # 예전처럼 → '상점 운영 안 함' 안내
    assert "운영하지 않아요" in a.get("/shop").get_data(as_text=True)


# ---------------------------------------------------------------- 관리자
def _png():
    from PIL import Image
    b = io.BytesIO()
    Image.new("RGB", (40, 30), (200, 50, 50)).save(b, "PNG")
    return b.getvalue()


def test_admin_menu_crud_photo_order_csv_stats_dashboard(mk):
    adm = mk.adm
    r = adm.post("/api/admin/market/items", data={"name": "C콘", "price": "7", "stock": "3", "read_name": "씨콘", "category_id": str(mk.cat),
                                                  "file": (io.BytesIO(_png()), "c.png")}, content_type="multipart/form-data").get_json()
    assert r["ok"]
    it = [i for i in r["items"] if i["name"] == "C콘"][0]
    assert it["image"].startswith("/media/market/") and it["read_name"] == "씨콘" and it["low_stock"]
    assert mk.app.test_client().get(it["image"]).status_code == 200
    bad = adm.post("/api/admin/market/items", data={"name": "x", "price": "1", "file": (io.BytesIO(b"<svg xmlns='x'></svg>"), "x.svg")},
                   content_type="multipart/form-data")
    assert bad.status_code == 400 and "SVG" in bad.get_json()["error"]
    big = adm.post("/api/admin/market/items", data={"name": "y", "price": "1", "file": (io.BytesIO(b"\x89PNG" + b"0" * (5 * 1024 * 1024 + 10)), "y.png")},
                   content_type="multipart/form-data")
    assert big.status_code == 400
    # 수정·보관·순서·무제한 재고·판매 중 끄기
    assert adm.post(f"/api/admin/market/items/{it['id']}", json={"price": 8, "stock": ""}).get_json()["ok"]
    m = adm.get("/api/admin/market").get_json()
    it = [i for i in m["items"] if i["id"] == it["id"]][0]
    assert it["price"] == 8 and it["stock"] is None
    order = [i["id"] for i in m["items"] if not i["archived"]]
    adm.post(f"/api/admin/market/items/{order[-1]}", json={"move": "up"})
    order2 = [i["id"] for i in adm.get("/api/admin/market").get_json()["items"] if not i["archived"]]
    assert order2[-2] == order[-1]
    adm.post(f"/api/admin/market/items/{mk.jelly}", json={"on_sale": False})
    k = mk.kiosk()
    assert mk.jelly not in [i["id"] for i in k.post("/api/kiosk/menu", json={}).get_json()["items"]]
    adm.post(f"/api/admin/market/items/{mk.jelly}", json={"archived": True})
    assert adm.post("/api/admin/market/items", json={"name": "", "price": 5}).status_code == 400
    assert adm.post("/api/admin/market/items", json={"name": "공짜", "price": 0}).status_code == 400
    assert adm.post(f"/api/admin/market/categories/{mk.cat2}", json={"name": "마실 것", "move": "up"}).get_json()["ok"]
    assert [c["name"] for c in adm.get("/api/admin/market").get_json()["categories"]][:2] == ["마실 것", "과자"]
    # 결제 → 기록 검색·CSV·통계·대시보드
    s = mk.staff()
    a = mk.student("김하늘")
    v = mk.verify(k, a.sid)
    mk.order(k, v["auth"], [{"id": mk.choco, "qty": 1}])
    mk.pay(s, a.sid, 10, memo="주스")
    mk.pay(s, a.sid, 100)        # 부족
    lst = adm.get("/api/admin/market/orders?q=ㄱㅎㄴ").get_json()["orders"]
    assert [x["order_no"] for x in lst] == ["S001", "A001"]
    assert [x["order_no"] for x in adm.get("/api/admin/market/orders?source=kiosk").get_json()["orders"]] == ["A001"]
    csvtext = adm.get("/api/admin/market/orders.csv").get_data(as_text=True)
    assert "번호,종류,시각,이름,학년" in csvtext and "A001,키오스크" in csvtext and "S001,직원" in csvtext and "pin" not in csvtext.lower()
    st = adm.get("/api/admin/market/stats").get_json()
    assert st["payments"] == 2 and st["coins_used"] == 25 and st["shortages"] == 1
    assert [x for x in st["per_menu"] if x["name"] == "초코과자"][0]["sold"] == 1
    assert st["per_student"][0]["name"] == "김하늘" and st["per_student"][0]["coins"] == 25
    dash = adm.get("/api/admin/market/dashboard").get_json()
    assert dash["today_payments"] == 2 and dash["today_coins"] == 25 and dash["today_shortages"] == 1
    assert "C콘" in [x["name"] for x in dash["low_stock"]] or all(x["stock"] <= 5 for x in dash["low_stock"])


def test_admin_settings_name_and_ledger_use_name(mk):
    mk.adm.post("/api/admin/market/settings", json={"market_name": "🍪 간식마켓"})
    s = mk.staff()
    a = mk.student("김하늘")
    assert s.get("/api/market/staff/config").get_json()["name"] == "🍪 간식마켓"
    mk.pay(s, a.sid, 5)
    from app import db
    assert db.q1("SELECT memo FROM coin_ledger WHERE kind='market'")["memo"] == "간식마켓 결제 #S001"
    assert "🍪 간식마켓에서 5코인을 썼어요 · 남은 코인 55" in mk.notices(a)
    assert "🍪 간식마켓" in mk.app.test_client().get("/santa-market").get_data(as_text=True)
    assert mk.adm.post("/api/admin/market/settings", json={"market_name": "  "}).status_code == 400


def test_migration_waiting_to_done_no_coin_change(mk):
    from app import config, db, market
    a = mk.student("김하늘")
    with db.tx() as c:
        c.execute("INSERT INTO market_orders(order_no,source,student_id,total,status,created_at) VALUES('A900','kiosk',?,15,'waiting',1)", (a.sid,))
        c.execute("INSERT INTO market_orders(order_no,source,student_id,total,status,created_at) VALUES('A901','kiosk',?,5,'전달 대기',2)", (a.sid,))
        c.execute("UPDATE students SET coins_spent=20 WHERE id=?", (a.sid,))
    before = (db.q1("SELECT coins_earned, coins_spent FROM students WHERE id=?", (a.sid,)), db.q1("SELECT COUNT(*) AS n FROM coin_ledger")["n"])
    import os
    nb = len(os.listdir(os.path.join(config.data_dir(), "backups")))
    from app import bootstrap
    bootstrap.init_all(backup=False)
    assert {r["status"] for r in db.q("SELECT status FROM market_orders WHERE order_no IN ('A900','A901')")} == {"done"}
    after = (db.q1("SELECT coins_earned, coins_spent FROM students WHERE id=?", (a.sid,)), db.q1("SELECT COUNT(*) AS n FROM coin_ledger")["n"])
    assert dict(before[0]) == dict(after[0]) and before[1] == after[1]
    assert len(os.listdir(os.path.join(config.data_dir(), "backups"))) > nb      # 바꾸기 전 자동 백업
    assert "2건" in db.q1("SELECT detail FROM admin_log WHERE action='market_waiting_done'")["detail"]
    assert market.migrate_waiting() == 0       # 멱등
    assert [x["status_label"] for x in a.get("/api/market/me").get_json()["orders"]] == ["완료", "완료"]


def test_kiosk_i18n_ui_texts(mk):
    c = mk.app.test_client()
    for lg, word in (("ko", "주문 시작하기"), ("ru", "Начать заказ"), ("zh", "开始点单")):
        ui = c.get(f"/api/help?lang={lg}").get_json()["ui"]
        assert ui["kiosk_start"]["text"] == word
        assert "{마켓}" in ui["kiosk_closed"]["text"]
    # 메뉴·카테고리 이름 번역(비어 있으면 한국어)
    k = mk.kiosk()
    m = k.post("/api/kiosk/menu", json={}).get_json()
    cat = [x for x in m["categories"] if x["name"] == "과자"][0]
    assert cat["name_ru"] == "Печенье" and cat["name_zh"] == ""
