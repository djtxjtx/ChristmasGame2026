"""v3.6 선물 교환 일괄 승인·수령 확인 (app/pickup.py)."""
import threading

from conftest import admin_client


def signup(app, name, grade="초3", pin="1234"):
    c = app.test_client()
    r = c.post("/api/signup", json={"name": name, "grade": grade, "pin": pin})
    assert r.get_json()["ok"], r.get_json()
    return c


def give_coins(name, coins):
    from app import db
    with db.tx() as c:
        c.execute("UPDATE students SET coins_earned=coins_earned+? WHERE name=?", (coins, name))


def product(adm, name, price, stock, limit=0):
    adm.post("/api/admin/products", data={"name": name, "price": str(price), "stock": str(stock), "per_student_limit": str(limit)})
    return {p["name"]: p for p in adm.get("/api/admin/products").get_json()["products"]}[name]


def me(c):
    return c.get("/api/me/status").get_json()["me"]


def pending_ids(adm, **params):
    qs = "&".join(f"{k}={v}" for k, v in params.items())
    return [o["id"] for o in adm.get("/api/admin/order_batch/list?" + qs).get_json()["orders"]]


def order(c, pid, qty=1):
    r = c.post("/api/shop/order", json={"product_id": pid, "qty": qty}).get_json()
    assert r["ok"], r
    return r


def setup_three(env):
    """학생 3명이 재고 2개인 곰인형을 차례로 신청."""
    app, clock = env
    adm = admin_client(app)
    bear = product(adm, "곰인형", 20, 3)
    kids = []
    for i, n in enumerate(["가나다", "라마바", "사아자"]):
        c = signup(app, n, grade=["초1", "초5", "중2"][i])
        give_coins(n, 50)
        order(c, bear["id"])
        clock.advance(1)
        kids.append(c)
    return app, adm, bear, kids


def test_bulk_approve_per_order_and_first_come(env):
    app, adm, bear, kids = setup_three(env)
    from app import db
    with db.tx() as c:   # 신청 후 실제 재고가 줄어든 상황(선생님이 재고 수정) → 2개만 남음
        c.execute("UPDATE products SET stock=2 WHERE id=?", (bear["id"],))
    ids = pending_ids(adm, status="pending")
    assert len(ids) == 3
    pv = adm.post("/api/admin/order_batch/preview", json={"ids": list(reversed(ids))}).get_json()
    assert pv["count"] == 2 and pv["coins"] == 40
    assert pv["products"][0]["deduct"] == 2 and pv["products"][0]["stock_after"] == 0
    assert pv["fails"][0]["kind"] == "stock"
    assert me(kids[0])["coins_balance"] == 50   # 미리보기는 아무것도 차감하지 않음
    r = adm.post("/api/admin/order_batch/approve", json={"ids": list(reversed(ids))}).get_json()   # 선택 순서와 무관하게 먼저 신청한 순
    assert r["ok"] and r["message"] == "승인 2건 / 실패 1건(재고 부족 1)", r
    assert me(kids[0])["coins_balance"] == 30 and me(kids[1])["coins_balance"] == 30
    m3 = me(kids[2])
    assert m3["coins_balance"] == 50 and m3["coins_reserved"] == 20          # 실패 = 대기 유지(예약 그대로)
    rows = adm.get("/api/admin/order_batch/list?status=pending").get_json()["orders"]
    assert len(rows) == 1 and rows[0]["student"] == "사아자" and rows[0]["fail_label"] == "재고 부족"
    p = [x for x in adm.get("/api/admin/products").get_json()["products"] if x["id"] == bear["id"]][0]
    assert p["stock"] == 0
    led = db.q("SELECT COUNT(*) AS n FROM coin_ledger WHERE kind='spend'")[0]["n"]
    assert led == 2                                                           # 주문마다 차감 1회
    assert app.test_client().get("/api/ranking").get_json()["rows"][0]["coins"] == 50   # 랭킹 감소 없음


def test_coin_short_stays_pending(env):
    app, clock = env
    adm = admin_client(app)
    bear = product(adm, "곰인형", 20, 5)
    candy = product(adm, "사탕", 5, 5)
    c = signup(app, "김산타")
    give_coins("김산타", 25)
    order(c, candy["id"])
    clock.advance(1)
    order(c, bear["id"])
    from app import db
    with db.tx() as x:   # 선생님이 코인을 회수해 보유 코인이 줄어든 상황
        x.execute("UPDATE students SET coins_spent=10 WHERE name='김산타'")
    ids = pending_ids(adm, status="pending")
    r = adm.post("/api/admin/order_batch/approve", json={"ids": ids}).get_json()
    assert r["message"] == "승인 1건 / 실패 1건(코인 부족 1)", r
    rows = adm.get("/api/admin/order_batch/list?status=pending").get_json()["orders"]
    assert [o["product"] for o in rows] == ["곰인형"] and rows[0]["fail_label"] == "코인 부족"


def test_double_approve_deducts_once(env):
    app, clock = env
    adm = admin_client(app)
    bear = product(adm, "곰인형", 20, 5)
    c = signup(app, "김산타")
    give_coins("김산타", 100)
    order(c, bear["id"])
    oid = pending_ids(adm)[0]
    adm2 = admin_client(app)
    assert adm.post(f"/api/admin/orders/{oid}/approve").get_json()["ok"]
    assert not adm2.post(f"/api/admin/orders/{oid}/approve").get_json()["ok"]          # 두 번째 관리자
    r = adm.post("/api/admin/order_batch/approve", json={"ids": [oid, oid]}).get_json()  # 일괄 + 단건
    assert r["approved"] == [] and r["fails"][0]["kind"] == "done"
    assert me(c)["coins_balance"] == 80
    # 동시에 여러 번 눌러도 1회
    order(c, bear["id"])
    oid2 = pending_ids(adm)[0]
    from app import shop
    res = []
    ts = [threading.Thread(target=lambda: res.append(shop.approve(oid2)[0])) for _ in range(6)]
    [t.start() for t in ts]
    [t.join() for t in ts]
    assert res.count(True) == 1
    assert me(c)["coins_balance"] == 60
    p = [x for x in adm.get("/api/admin/products").get_json()["products"] if x["id"] == bear["id"]][0]
    assert p["stock"] == 3


def test_bulk_reject_reason_in_notification_and_mygifts(env):
    app, adm, bear, kids = setup_three(env)
    ids = pending_ids(adm, status="pending")[:2]
    long = "다른 선물로 다시 신청해 주세요<b>" + "가" * 100
    r = adm.post("/api/admin/order_batch/reject", json={"ids": ids, "reason": long}).get_json()
    assert r["ok"] and r["message"] == "거절 2건"
    assert len(r["reason"]) == 60
    n = kids[0].get("/api/me/status").get_json()["notifications"]
    assert n[0]["status"] == "rejected" and n[0]["reason"].startswith("다른 선물로 다시 신청해 주세요<b>")   # 일반 텍스트(화면은 textContent)
    g = kids[0].get("/api/shop/mygifts").get_json()["gifts"]
    assert g[0]["status"] == "rejected" and g[0]["reason"] == r["reason"]
    assert me(kids[0])["coins_balance"] == 50 and me(kids[0])["coins_reserved"] == 0   # 거절 = 차감 없음


def test_band_product_name_filters(env):
    app, adm, bear, kids = setup_three(env)
    candy = product(adm, "사탕", 5, 5)
    order(kids[1], candy["id"])
    bands = adm.get("/api/admin/order_batch/list").get_json()["bands"]
    low = [b for b in bands if "초1" in b["grades"]][0]["key"]
    assert [o["student"] for o in adm.get(f"/api/admin/order_batch/list?band={low}").get_json()["orders"]] == ["가나다"]
    assert len(adm.get(f"/api/admin/order_batch/list?product_id={candy['id']}").get_json()["orders"]) == 1
    assert len(adm.get("/api/admin/order_batch/list?q=마").get_json()["orders"]) == 2


def test_pickup_code_unique_many(env):
    app, _ = env
    from app import db, pickup
    with db.tx() as c:
        c.execute("INSERT INTO students(name,grade,pin_hash,created_at) VALUES('대량','초3','x',0)")
        sid = c.execute("SELECT id FROM students WHERE name='대량'").fetchone()[0]
        c.execute("INSERT INTO products(name,price,stock,created_at) VALUES('x',0,9999,0)")
        for _ in range(3000):
            c.execute("INSERT INTO orders(student_id,product_id,qty,price_each,status,created_at) VALUES(?,1,1,0,'approved',0)", (sid,))
        for oid in [r[0] for r in c.execute("SELECT id FROM orders")]:
            pickup.assign_code(c, oid)
    codes = [r["pickup_code"] for r in db.q("SELECT pickup_code FROM orders")]
    assert len(codes) == 3000 and len(set(codes)) == 3000
    assert all(len(x) == 5 and x.isdigit() for x in codes)
    # 데이터베이스도 미수령 번호 중복을 막는다(부분 고유 인덱스)
    import sqlite3
    try:
        with db.tx() as c:
            c.execute("UPDATE orders SET pickup_code=? WHERE id=2", (codes[0],))
        assert False, "duplicate allowed"
    except sqlite3.IntegrityError:
        pass


def _approved_code(adm, kid):
    g = [x for x in kid.get("/api/shop/mygifts").get_json()["gifts"] if x["status"] == "approved"]
    return g[0]


def test_pickup_flow_messages_and_no_extra_deduction(env):
    app, adm, bear, kids = setup_three(env)
    ids = pending_ids(adm, status="pending")
    adm.post("/api/admin/order_batch/approve", json={"ids": ids[:2]})
    gift = _approved_code(adm, kids[0])
    code = gift["code"]
    assert len(code) == 5
    # QR: 본인만
    assert kids[0].get(f"/api/shop/pickup_qr/{gift['id']}.png").headers["Content-Type"] == "image/png"
    assert kids[1].get(f"/api/shop/pickup_qr/{gift['id']}.png").status_code == 404
    assert app.test_client().get(f"/api/shop/pickup_qr/{gift['id']}.png").status_code == 401
    lk = adm.get(f"/api/admin/pickup/lookup?code={code}").get_json()
    assert lk["ok"] and lk["info"]["student"] == "가나다" and lk["info"]["grade"] == "초1" and lk["info"]["product"] == "곰인형"
    before = me(kids[0])
    r = adm.post("/api/admin/pickup/complete", json={"code": code}).get_json()
    assert r["ok"] and r["unpicked"] == 1
    assert me(kids[0])["coins_balance"] == before["coins_balance"] == 30            # 수령 시 추가 차감 없음
    again = adm.post("/api/admin/pickup/complete", json={"code": code}).get_json()
    assert not again["ok"] and again["error"].startswith("이미 받은 선물입니다(받은 시각 ") and again["error"].endswith(")")
    assert adm.get("/api/admin/pickup/lookup?code=00000").get_json()["error"] == "수령 번호를 찾을 수 없습니다"
    assert adm.get("/api/admin/pickup/lookup?code=abc").get_json()["error"] == "수령 번호를 찾을 수 없습니다"
    pend = pending_ids(adm, status="pending")[0]
    assert adm.get(f"/api/admin/pickup/lookup?code=%23{pend}").get_json()["error"] == "아직 승인되지 않았습니다"
    adm.post("/api/admin/order_batch/reject", json={"ids": [pend], "reason": "품절"})
    assert adm.get(f"/api/admin/pickup/lookup?code=%23{pend}").get_json()["error"].startswith("거절된 신청입니다")
    g = kids[0].get("/api/shop/mygifts").get_json()["gifts"]
    assert g[0]["status"] == "delivered" and g[0]["code"] is None
    p = [x for x in adm.get("/api/admin/products").get_json()["products"] if x["id"] == bear["id"]][0]
    assert p["stock"] == 1
    d = adm.get("/api/admin/dashboard").get_json()
    assert d["unpicked_orders"] == 1 and d["unpicked_alert"] is False


def test_unpicked_list_sorted_and_print(env):
    app, clock = env
    adm = admin_client(app)
    bear = product(adm, "곰<인형>", 1, 10)
    for n in ["하늘", "가람", "다솜", "나래"]:
        c = signup(app, n)
        give_coins(n, 5)
        order(c, bear["id"])
    adm.post("/api/admin/order_batch/approve", json={"ids": pending_ids(adm)})
    rows = adm.get("/api/admin/pickup/unpicked").get_json()["rows"]
    assert [r["student"] for r in rows] == ["가람", "나래", "다솜", "하늘"]
    html = adm.get("/admin/print/unpicked").get_data(as_text=True)
    assert "곰&lt;인형&gt;" in html and "곰<인형>" not in html and "A4" in html
    assert app.test_client().get("/admin/print/unpicked").status_code == 302


def test_shop_closed_refuses_but_approve_pickup_continue(env):
    app, clock = env
    adm = admin_client(app)
    bear = product(adm, "곰인형", 10, 5)
    c = signup(app, "김산타")
    give_coins("김산타", 50)
    order(c, bear["id"])
    from app import event_state
    event_state.set_shop_closed(True)
    r = c.post("/api/shop/order", json={"product_id": bear["id"]}).get_json()
    assert not r["ok"] and r["error"] == "교환 신청이 마감되었어요"
    assert c.get("/api/shop").get_json()["shop_open"] is False
    mg = c.get("/api/shop/mygifts").get_json()
    assert mg["shop_open"] is False and mg["shop_closed_msg"] == "교환 신청이 마감되었어요"
    r = adm.post("/api/admin/order_batch/approve", json={"ids": pending_ids(adm)}).get_json()
    assert r["message"] == "승인 1건"
    code = _approved_code(adm, c)["code"]
    event_state.end_event()
    assert adm.get("/api/admin/dashboard").get_json()["unpicked_alert"] is True
    assert adm.post("/api/admin/pickup/complete", json={"code": code}).get_json()["ok"]
    assert me(c)["coins_balance"] == 40


def test_pickup_requires_admin(env):
    app, _ = env
    c = app.test_client()
    assert c.get("/api/admin/pickup/lookup?code=12345").status_code == 401
    assert c.post("/api/admin/order_batch/approve", json={"ids": [1]}).status_code == 401
    assert c.get("/admin/pickup").status_code == 302
