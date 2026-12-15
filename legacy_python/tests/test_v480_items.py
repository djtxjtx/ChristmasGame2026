"""v4.8.0 협찬 아이템: 관리자 추가·검증, 주기(한도), 미션 성공 시 획득(재전송 1번), 가방·도감, 사용 1회·사용 취소,
코인·별·랭킹 영향 없음, 협찬 간판 자리 추가, 리허설 연습 기록 표 등록."""
import io

import pytest
from PIL import Image

from conftest import admin_client
from test_api import SAMPLE, enable_sample, play_once, signup


@pytest.fixture()
def iv(env):
    app, clock = env
    return app, clock, admin_client(app)


def png():
    buf = io.BytesIO()
    Image.new("RGBA", (64, 64), (200, 30, 30, 255)).save(buf, "PNG")
    return buf.getvalue()


def make_sponsor(adm, name="샘플상점"):
    r = adm.post("/api/admin/promo/sponsors", json={"name": name, "active": 1, "slots": ["map_top", "item_bag"]}).get_json()
    assert r["ok"], r
    return r["id"]


def make_item(adm, **kw):
    b = {"name": "쿠키 쿠폰", "emoji": "🍪", "description": "맛있는 쿠키", "use_text": "부스에서 교환", "rarity": "legendary",
         "drop_pct": 0, "total_limit": 0, "per_student": 1, "usable": 1, "show_locked": 1, "active": 1}
    b.update(kw)
    r = adm.post("/api/admin/sponsor_items", json=b).get_json()
    assert r["ok"], r
    return r["id"]


def items(c):
    d = c.get("/api/items").get_json()
    assert d["ok"], d
    return d


def test_new_slots_and_tables_exist(iv):
    from app import db, practice
    keys = {r["key"] for r in db.q("SELECT key FROM promo_slots")}
    assert {"map_top", "item_bag"} <= keys
    assert db.q1("SELECT COUNT(*) AS c FROM sponsor_items")["c"] == 0
    assert "student_items" in {t for t, _, _ in practice._tables()}
    cols = [r["name"] for r in db.connect().execute("PRAGMA table_info(student_items)")]
    assert "is_practice" in cols


def test_admin_validation_and_image(iv):
    app, _, adm = iv
    assert not adm.post("/api/admin/sponsor_items", json={"name": ""}).get_json()["ok"]
    assert not adm.post("/api/admin/sponsor_items", json={"name": "x", "rarity": "mythic"}).get_json()["ok"]
    assert not adm.post("/api/admin/sponsor_items", json={"name": "x", "sponsor_id": 999}).get_json()["ok"]
    sp = make_sponsor(adm)
    r = adm.post("/api/admin/sponsor_items", data={"name": "<b>스티커</b>", "sponsor_id": str(sp), "rarity": "epic", "drop_pct": "250",
                                                   "active": "1", "image": (io.BytesIO(png()), "a.png")},
                 content_type="multipart/form-data").get_json()
    assert r["ok"], r
    svg = adm.post("/api/admin/sponsor_items/" + str(r["id"]), data={"image": (io.BytesIO(b"<svg></svg>"), "a.svg")},
                   content_type="multipart/form-data").get_json()
    assert not svg["ok"] and "SVG" in svg["error"]
    row = [x for x in adm.get("/api/admin/sponsor_items").get_json()["items"] if x["id"] == r["id"]][0]
    assert row["name"] == "<b>스티커</b>" and row["drop_pct"] == 100 and row["image"] and row["sponsor_name"] == "샘플상점"


def test_grant_limits_and_view(iv):
    app, _, adm = iv
    sp = make_sponsor(adm)
    iid = make_item(adm, sponsor_id=sp, total_limit=2, per_student=1)
    a, b, c3 = signup(app), signup(app, "이루돌프"), signup(app, "박눈사람", grade="초5")
    r = adm.post(f"/api/admin/sponsor_items/{iid}/grant", json={"names": ["김산타", "김산타", "없는사람"]}).get_json()
    assert r["got"] == 1 and r["skipped"] == 1 and r["missing"] == ["없는사람"]
    r = adm.post(f"/api/admin/sponsor_items/{iid}/grant", json={"all": True}).get_json()
    assert r["got"] == 1 and r["skipped"] == 2          # 전체 수량 2개에서 멈춤
    d = items(a)
    assert d["enabled"] and len(d["owned"]) == 1 and d["owned"][0]["sponsor"]["name"] == "샘플상점"
    assert len(d["unseen"]) == 1
    a.post("/api/items/seen", json={})
    assert items(a)["unseen"] == []
    # 받지 못한 학생: 도감에는 그림자(owned False)로 보인다
    bk = items(c3)["book"]
    assert len(bk) == 1 and bk[0]["owned"] is False and items(c3)["owned"] == []


def test_use_once_and_undo(iv):
    app, _, adm = iv
    iid = make_item(adm)
    keep = make_item(adm, name="모으기 배지", usable=0)
    a = signup(app)
    adm.post(f"/api/admin/sponsor_items/{iid}/grant", json={"names": ["김산타"]})
    adm.post(f"/api/admin/sponsor_items/{keep}/grant", json={"names": ["김산타"]})
    own = {x["name"]: x["owned_id"] for x in items(a)["owned"]}
    r1 = a.post(f"/api/items/{own['쿠키 쿠폰']}/use").get_json()
    assert r1["ok"] and len(r1["use_code"]) == 4 and not r1["already"]
    r2 = a.post(f"/api/items/{own['쿠키 쿠폰']}/use").get_json()
    assert r2["already"] and r2["use_code"] == r1["use_code"]
    assert not a.post(f"/api/items/{own['모으기 배지']}/use").get_json()["ok"]
    other = signup(app, "이루돌프")
    assert other.post(f"/api/items/{own['쿠키 쿠폰']}/use").status_code == 404
    uses = adm.get("/api/admin/sponsor_items").get_json()["uses"]
    assert len(uses) == 1 and uses[0]["use_code"] == r1["use_code"]
    assert adm.post(f"/api/admin/sponsor_items/uses/{uses[0]['id']}/undo").get_json()["ok"]
    assert [x for x in items(a)["owned"] if x["name"] == "쿠키 쿠폰"][0]["used_at"] is None


def test_mission_drop_once_and_no_coin_effect(iv):
    app, clock, adm = iv
    enable_sample(adm)
    iid = make_item(adm, drop_pct=100, per_student=5)
    c = signup(app)
    s, r = play_once(c, clock)
    d = r.get_json()
    assert d["ok"] and d["result"]["stars"] > 0
    assert d["result"]["item"]["id"] == iid
    coins = d["result"]["coins"]
    # 같은 제출 재전송 → 같은 응답, 아이템 1개 그대로
    r2 = c.post("/api/session/submit", json={"session_id": s["session_id"], "submit_key": s["submit_key"],
                                             "result": {"score": 12, "taps": 12}}).get_json()
    assert r2["result"]["item"]["owned_id"] == d["result"]["item"]["owned_id"]
    assert len(items(c)["owned"]) == 1
    me = c.get("/api/me/status").get_json()["me"]
    assert me["coins_earned"] == coins                    # 아이템은 코인과 무관
    from app import db
    assert db.q1("SELECT COUNT(*) AS c FROM coin_ledger WHERE kind NOT IN ('game','santa','bonus')")["c"] == 0


def test_failed_mission_or_zero_pct_no_drop(iv):
    app, clock, adm = iv
    enable_sample(adm)
    make_item(adm, drop_pct=0)
    c = signup(app)
    _, r = play_once(c, clock)
    assert "item" not in r.get_json()["result"]
    make_item(adm, name="확률 아이템", drop_pct=100)
    _, r = play_once(c, clock, score=0)
    assert r.get_json()["result"]["stars"] == 0 and "item" not in r.get_json()["result"]


def test_inactive_item_hidden_and_feature_flag(iv):
    app, _, adm = iv
    c = signup(app)
    assert items(c)["enabled"] is False
    iid = make_item(adm, active=0)
    assert items(c)["enabled"] is False and items(c)["book"] == []
    adm.post(f"/api/admin/sponsor_items/{iid}", json={"active": True})
    assert items(c)["enabled"] is True and len(items(c)["book"]) == 1


def test_bag_page_requires_login(iv):
    app, _, _ = iv
    r = app.test_client().get("/bag")
    assert r.status_code == 302 and "/login?next=/bag" in r.headers["Location"]
    c = signup(app)
    page = c.get("/bag").get_data(as_text=True)
    assert 'data-slot="item_bag"' in page and "items.js" in page


def test_roll_drop_respects_total_limit(iv):
    app, _, adm = iv
    iid = make_item(adm, drop_pct=100, total_limit=1, per_student=3)
    signup(app)
    signup(app, "이루돌프")
    from app import db, sponsor_items
    ids = [r["id"] for r in db.q("SELECT id FROM students ORDER BY id")]
    with db.tx() as c:
        first = sponsor_items.roll_drop(c, ids[0], "t1")
        second = sponsor_items.roll_drop(c, ids[1], "t2")
    assert first and first["id"] == iid and second is None
