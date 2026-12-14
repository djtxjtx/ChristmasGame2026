"""v4.1.10 선물 상점 끄기 — 설정 하나(shop_enabled)로 학생·관리자 상점 기능 전체를 끄고 다시 켠다(데이터 삭제 없음).

conftest 는 기존 상점 테스트를 위해 '상점 켬'으로 시작하므로, 여기서는 직접 끄고(또는 설정을 지워 업데이트를 흉내 내고) 검사한다.
"""
import io
import json
import os

import pytest

from conftest import admin_client

BAD_WORDS = ("상점", "교환", "магазин", "обмен", "商店", "兑换")


def signup(app, name, pin="1234"):
    c = app.test_client()
    assert c.post("/api/signup", json={"name": name, "grade": "초3", "pin": pin}).get_json()["ok"]
    return c


@pytest.fixture()
def shop(env):
    """상점 켬 상태에서 상품 2개, 학생 3명(코인 100), 대기 1건·승인(미수령) 1건·수령 1건을 만든다."""
    app, clock = env
    from app import db
    adm = admin_client(app)
    for name in ("곰 인형", "산타 모자"):
        adm.post("/api/admin/products", data={"name": name, "price": "30", "stock": "10", "per_student_limit": "3"})
    prods = {p["name"]: p["id"] for p in adm.get("/api/admin/products").get_json()["products"]}
    kids = [signup(app, n) for n in ("가학생", "나학생", "다학생")]
    with db.tx() as c:
        c.execute("UPDATE students SET coins_earned=100")
    for k in kids:
        assert k.post("/api/shop/order", json={"product_id": prods["곰 인형"]}).get_json()["ok"]
    oids = [r["id"] for r in db.q("SELECT id FROM orders ORDER BY id")]
    assert adm.post(f"/api/admin/orders/{oids[1]}/approve", json={}).get_json()["ok"]
    assert adm.post(f"/api/admin/orders/{oids[2]}/approve", json={}).get_json()["ok"]
    assert adm.post(f"/api/admin/orders/{oids[2]}/deliver", json={}).get_json()["ok"]
    return app, clock, adm, kids, prods, oids


def snapshot():
    from app import db
    return {"students": [dict(r) for r in db.q("SELECT id,name,coins_earned,coins_spent,stars FROM students ORDER BY id")],
            "products": [dict(r) for r in db.q("SELECT id,name,price,stock,active FROM products ORDER BY id")],
            "ledger": db.q1("SELECT COUNT(*) AS c, COALESCE(SUM(delta),0) AS s FROM coin_ledger")["c"],
            "orders": db.q1("SELECT COUNT(*) AS c FROM orders")["c"]}


def test_default_off_on_fresh_install_with_backup_and_log(env):
    """새로 설치: 시작할 때 '끔'으로 넣고(변경 직전 백업) 감사 로그를 남긴다. (conftest 가 그 뒤에 테스트용으로 켬)"""
    from app import config, db
    log = db.q("SELECT * FROM admin_log WHERE action='shop_disable'")
    assert len(log) == 1 and "v4.1.10" in log[0]["detail"] and "대기 신청 0건 취소, 미수령 0건 남음" in log[0]["detail"]
    # 설정을 지우면(이전 버전 DB) 다시 '끔'으로 들어간다 — 1번만
    with db.tx() as c:
        c.execute("DELETE FROM settings WHERE key='shop_enabled'")
    from app import shopflag
    shopflag.ensure()
    shopflag.ensure()
    assert db.get_setting("shop_enabled") is False
    assert db.q1("SELECT COUNT(*) AS c FROM admin_log WHERE action='shop_disable'")["c"] == 2


def test_update_existing_db_cancels_pending_keeps_unpicked(shop):
    app, clock, adm, kids, prods, oids = shop
    from app import bootstrap, config, db, shopflag
    before = snapshot()
    with db.tx() as c:
        c.execute("DELETE FROM settings WHERE key='shop_enabled'")   # v4.1.9 이하 DB 흉내
    bootstrap.init_all()
    assert shopflag.enabled() is False
    st = {r["id"]: dict(r) for r in db.q("SELECT * FROM orders")}
    assert st[oids[0]]["status"] == "cancelled" and st[oids[0]]["reject_reason"] == "운영 종료로 취소"
    assert st[oids[1]]["status"] == "approved" and st[oids[2]]["status"] == "delivered"
    after = snapshot()
    assert after == before   # 코인(획득·사용)·별·상품·재고·코인 내역·교환 기록 수 그대로(대기 신청은 승인 전이라 코인 변화 없음)
    log = db.q("SELECT detail FROM admin_log WHERE action='shop_disable' ORDER BY id DESC")[0]["detail"]
    assert "대기 신청 1건 취소, 미수령 1건 남음" in log
    notes = adm.get("/api/admin/dashboard").get_json()
    assert any("대기 신청 1건 취소, 미수령 1건 남음" in n["text"] for n in notes["notices"])
    assert notes["shop_enabled"] is False and notes["unpicked_orders"] == 1
    assert any(f.endswith("_shop_off.db") for f in os.listdir(os.path.join(config.data_dir(), "backups")))
    # 학생 사용 가능 코인: 예약이 풀려 '가학생'은 100 그대로, 랭킹 점수(누적)도 그대로
    me = kids[0].get("/api/me/status").get_json()["me"]
    assert me["coins_earned"] == 100 and me["coins_available"] == 100 and me["coins_shown"] == 100
    assert me["coin_suffix"] == " 코인 · 랭킹에 반영돼요" and me["shop_enabled"] is False
    me2 = kids[1].get("/api/me/status").get_json()["me"]
    assert me2["coins_shown"] == 100 and me2["coins_available"] == 70   # 끔: 누적 코인(랭킹 점수)을 보여 줌
    rows = {r["name"]: r["coins"] for r in app.test_client().get("/api/ranking").get_json()["rows"]}
    assert rows == {"가학생": 100, "나학생": 100, "다학생": 100}


def test_student_api_403_and_admin_read_only(shop):
    app, clock, adm, kids, prods, oids = shop
    from app import db, shopflag
    r = shopflag.set_enabled(False)
    assert r["cancelled"] == 1 and r["unpicked"] == 1 and r["message"] == "선물 상점을 껐습니다. 대기 신청 1건 취소, 미수령 1건 남음"
    k = kids[0]
    for method, path, body in (("get", "/api/shop", None), ("post", "/api/shop/order", {"product_id": prods["곰 인형"]}),
                               ("post", "/api/shop/cancel", {"order_id": oids[0]}), ("get", "/api/shop/mygifts", None),
                               ("get", f"/api/shop/pickup_qr/{oids[1]}.png", None)):
        x = getattr(k, method)(path, json=body) if body else getattr(k, method)(path)
        assert x.status_code == 403 and x.get_json()["error"] == "상점 운영 안 함", path
    assert db.q1("SELECT COUNT(*) AS c FROM orders")["c"] == 3
    # 관리자: 읽기는 됨
    assert adm.get("/api/admin/products").get_json()["ok"]
    assert len(adm.get("/api/admin/orders").get_json()["orders"]) == 3
    assert adm.get("/api/admin/order_batch/list?status=").get_json()["ok"]
    assert adm.get("/api/admin/pickup/unpicked").get_json()["ok"]
    csv_text = adm.get("/api/admin/shop/orders.csv").get_data(as_text=True)
    assert "운영 종료로 취소" in csv_text and "가학생" in csv_text and "pin" not in csv_text.lower()
    # 쓰기는 403
    for path, body in (("/api/admin/products", None), (f"/api/admin/products/{prods['곰 인형']}", {"price": 1}),
                       (f"/api/admin/orders/{oids[0]}/approve", {}), (f"/api/admin/orders/{oids[0]}/reject", {}),
                       ("/api/admin/order_batch/approve", {"ids": [oids[0]]}), ("/api/admin/order_batch/reject", {"ids": [oids[0]]}),
                       ("/api/admin/event", {"action": "close_shop"}), ("/api/admin/event", {"action": "open_shop"})):
        x = adm.post(path, json=body) if body is not None else adm.post(path, data={"name": "새 상품", "price": "1", "stock": "1"})
        assert x.status_code == 403 and "상점 운영 안 함" in x.get_json()["error"], path
    assert db.q1("SELECT COUNT(*) AS c FROM products")["c"] == 2
    # 이미 승인된 선물의 수령 처리(미수령 목록)는 선생님이 직접 할 수 있다
    code = db.q1("SELECT pickup_code FROM orders WHERE id=?", (oids[1],))["pickup_code"]
    assert adm.post("/api/admin/pickup/complete", json={"code": code, "order_id": oids[1]}).get_json()["ok"]
    # 행사 종료 등 상점과 무관한 관리자 동작은 그대로
    assert adm.post("/api/admin/event", json={"action": "end"}).get_json()["ok"]


def test_student_pages_shop_page_and_tag(shop):
    app, clock, adm, kids, prods, oids = shop
    from app import db, shopflag
    shopflag.set_enabled(False)
    k = kids[0]
    html = k.get("/map").get_data(as_text=True)
    assert 'data-shop="off"' in html and 'class="btn btn-green shop-only" href="/shop" id="nav-shop"' in html
    assert "정말 대단해요! 모은 코인은 랭킹에 반영돼요." in html and "{{shop:" not in html
    assert "선물 상점에서" not in html
    assert "내 코인" in k.get("/me").get_data(as_text=True)
    page = k.get("/shop").get_data(as_text=True)
    assert "지금은 선물 상점을 운영하지 않아요" in page and 'href="/map"' in page and 'data-auto-go="3"' in page
    tag = db.q1("SELECT code FROM tags WHERE kind='SHOP'")["code"]
    r = k.get("/t/" + tag)
    assert r.status_code == 302 and r.headers["Location"].endswith("/shop")
    assert "지금은 선물 상점을 운영하지 않아요" in k.get(r.headers["Location"]).get_data(as_text=True)
    assert db.q1("SELECT COUNT(*) AS c FROM tags WHERE kind='SHOP'")["c"] == 1   # 태그는 지우지 않음
    # 학생 안내 문구(행사 종료·전체 완료 다음 안내)
    assert adm.post("/api/admin/event", json={"action": "end"}).get_json()["ok"]
    st = k.get("/api/me/status").get_json()["event"]
    assert st.get("ended_msg") and "상점" not in st["ended_msg"]
    from app import event_state, play
    assert "상점" not in event_state.ended_msg()
    assert "상점" not in shopflag.text("play_all_complete")


def test_help_texts_have_no_shop_wording_in_ko_ru_zh(shop):
    app, clock, adm, kids, prods, oids = shop
    from app import shopflag
    c = app.test_client()
    on = {lg: c.get(f"/api/help?lang={lg}").get_json() for lg in ("ko", "ru", "zh")}
    assert any(x["key"] == "gift_exchange" for x in on["ko"]["items"])
    shopflag.set_enabled(False)
    for lg in ("ko", "ru", "zh"):
        d = c.get(f"/api/help?lang={lg}").get_json()
        blob = json.dumps(d, ensure_ascii=False)
        for w in BAD_WORDS:
            assert w not in blob, (lg, w)
        keys = [x["key"] for x in d["items"]]
        assert "gift_exchange" not in keys and "stars_coins" in keys and "stars_coins_noshop" not in keys
        sc = [x for x in d["items"] if x["key"] == "stars_coins"][0]
        assert {"ko": "랭킹", "ru": "рейтинг", "zh": "排行榜"}[lg] in sc["text"]
        assert "ui_helpreq_gift" not in d["ui"]
    # 지도 도움말처럼 키를 골라 받을 때도 같은 키로 '랭킹' 문구
    d = c.get("/api/help?lang=ko&keys=map_read,stars_coins").get_json()
    assert [x["key"] for x in d["items"]] == ["map_read", "stars_coins"] and "랭킹" in d["items"][1]["text"]


def test_promo_tags_helper_print_and_dashboard(shop):
    app, clock, adm, kids, prods, oids = shop
    from app import db, shopflag, tag_setup
    shopflag.set_enabled(False)
    d = kids[0].get("/api/promo?slots=shop_top,product_badge,map_banner").get_json()
    keys = list(d["slots"].keys()) if isinstance(d["slots"], dict) else [s.get("key") for s in d["slots"]]
    assert "shop_top" not in keys and "product_badge" not in keys
    assert db.q1("SELECT COUNT(*) AS c FROM promo_slots WHERE key IN ('shop_top','product_badge')")["c"] == 2   # 슬롯·협찬 데이터 그대로
    assert all(t["kind"] != "SHOP" for t in tag_setup.ordered_tags())
    pr = adm.get("/admin/print/tags")
    assert pr.status_code == 200 and "회원가입" in pr.get_data(as_text=True) and "선물 상점이 열려요" not in pr.get_data(as_text=True)
    shopflag.set_enabled(True)
    assert "선물 상점이 열려요" in adm.get("/admin/print/tags").get_data(as_text=True)   # 다시 켜면 인쇄 목록에 다시 나옴
    assert any(t["kind"] == "SHOP" for t in tag_setup.ordered_tags())
    shopflag.set_enabled(False)
    tags = adm.get("/api/admin/tags").get_json()["tags"]
    shop_tag = [t for t in tags if t["kind"] == "SHOP"][0]
    assert shop_tag["shop_off"] is True
    html = adm.get("/admin").get_data(as_text=True)
    assert 'data-shop="off"' in html


def test_new_shop_notices_stop_old_ones_stay(shop):
    app, clock, adm, kids, prods, oids = shop
    from app import db, shopflag
    k = kids[1]   # 승인 1건(미수령)
    items = k.get("/api/notices").get_json()["items"]
    assert any(n["kind"] == "order" for n in items)
    shopflag.set_enabled(False)
    with db.tx() as c:   # 끈 뒤에 생긴(것처럼 보이는) 교환 결과 → 새 알림 없음
        c.execute("UPDATE orders SET student_seen=0 WHERE id=?", (oids[2],))
    items2 = k.get("/api/notices").get_json()["items"]
    assert len([n for n in items2 if n["kind"] == "order"]) == len([n for n in items if n["kind"] == "order"])   # 지난 알림은 그대로
    assert not any(n["link"] == "/shop" for n in items2)   # 상점 화면으로 가는 링크는 없앰
    assert not [n for n in k.get("/api/me/status").get_json()["notifications"] if n["type"] == "order"]


def test_final_export_without_shop_sheet_unless_records(env):
    app, clock = env
    from app import final_results, shopflag
    openpyxl = pytest.importorskip("openpyxl")
    shopflag.set_enabled(False)
    wb = openpyxl.load_workbook(io.BytesIO(final_results.export_xlsx()))
    assert "상품 교환 내역" not in wb.sheetnames


def test_final_export_keeps_past_records(shop):
    app, clock, adm, kids, prods, oids = shop
    from app import final_results, shopflag
    openpyxl = pytest.importorskip("openpyxl")
    shopflag.set_enabled(False)
    wb = openpyxl.load_workbook(io.BytesIO(final_results.export_xlsx()))
    assert "상품 교환 내역" in wb.sheetnames and wb["상품 교환 내역"].max_row == 4


def test_reenable_restores_everything(shop):
    app, clock, adm, kids, prods, oids = shop
    from app import db, shopflag
    before = snapshot()
    shopflag.set_enabled(False)
    r = adm.post("/api/admin/shop", json={"enabled": True}).get_json()
    assert r["ok"] and r["enabled"] is True and shopflag.enabled()
    assert db.q1("SELECT COUNT(*) AS c FROM admin_log WHERE action='shop_enable'")["c"] == 1
    k = kids[0]
    d = k.get("/api/shop").get_json()
    assert d["ok"] and len(d["products"]) == 2
    assert k.post("/api/shop/order", json={"product_id": prods["산타 모자"]}).get_json()["ok"]
    oid = db.q1("SELECT MAX(id) AS m FROM orders")["m"]
    assert adm.post(f"/api/admin/orders/{oid}/approve", json={}).get_json()["ok"]
    html = k.get("/map").get_data(as_text=True)
    assert 'data-shop="on"' in html and "선물 상점에서 선물을 골라 보세요" in html
    assert "/shop" in k.get("/shop").get_data(as_text=True) or k.get("/shop").status_code == 200
    assert any(x["key"] == "gift_exchange" for x in app.test_client().get("/api/help?lang=ru").get_json()["items"])
    me = k.get("/api/me/status").get_json()["me"]
    assert me["coins_shown"] == me["coins_available"] and me["coin_suffix"] == ""
    after = snapshot()
    assert after["students"][0]["coins_spent"] == before["students"][0]["coins_spent"] + 30   # 다시 켠 뒤 승인은 정상 차감
    assert after["products"][0] == before["products"][0]
    # 관리자 화면 쓰기 다시 허용
    assert adm.post(f"/api/admin/products/{prods['곰 인형']}", json={"price": 25}).get_json()["ok"]
