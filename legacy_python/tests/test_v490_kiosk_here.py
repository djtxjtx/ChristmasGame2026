"""v4.9.0 관리자로 들어온 기기를 바로 키오스크로 열기 + 학생 아이디 입력. 실제 아이패드는 미검증(TEST_REPORT.md)."""
import unicodedata

import pytest

from test_v420_market import mk, rid  # noqa: F401  (mk = 마켓이 켜진 환경)


def _admin(app):
    c = app.test_client()
    c.environ_base["HTTP_X_CG"] = "1"
    assert c.post("/api/admin/login", json={"password": "teacher123"}).get_json()["ok"]
    return c


def _open(c, screen):
    return c.post("/api/admin/market/open_here", json={"screen": screen})


def test_open_here_needs_admin(mk):  # noqa: F811
    c = mk.app.test_client()
    c.environ_base["HTTP_X_CG"] = "1"
    for s in ("kiosk", "staff"):
        assert _open(c, s).status_code == 401
    assert _open(mk.kiosk(), "staff").status_code == 403      # 학생용 키오스크 기기에서는 선생님용을 열 수 없다
    assert _open(_admin(mk.app), "x").status_code == 400


def test_student_kiosk_ends_admin_login_and_buys_with_id(mk):  # noqa: F811
    s = mk.student("김하늘")
    ipad = _admin(mk.app)
    assert _open(ipad, "staff").get_json()["ok"]              # 먼저 선생님용으로 쓰던 아이패드라도
    d = _open(ipad, "kiosk").get_json()
    assert d["ok"] and d["url"] == "/kiosk"
    assert ipad.get("/api/kiosk/config").get_json()["ok"]
    assert ipad.get("/api/admin/market").status_code == 403   # 학생이 관리자·선생님 화면을 쓸 수 없다
    assert ipad.get("/api/market/staff/config").status_code == 403
    for typed in ("김하늘", " 김하늘 ", unicodedata.normalize("NFD", "김하늘")):
        f = ipad.post("/api/kiosk/find", json={"login_id": typed}).get_json()
        assert f["student"] == {"id": s.sid, "name": "김하늘", "label": "김하늘"}   # 코인은 비밀번호 확인 전에 보이지 않는다
    for typed in ("김하", "", None, "없는아이"):
        assert ipad.post("/api/kiosk/find", json={"login_id": typed}).get_json().get("no_student")
    assert not mk.verify(ipad, s.sid, "9999")["ok"]           # 아이디만으로는 남의 코인을 쓸 수 없다
    assert mk.order(ipad, "", [{"id": mk.choco, "qty": 1}])["need_auth"]
    v = mk.verify(ipad, s.sid)
    assert mk.order(ipad, v["auth"], [{"id": mk.choco, "qty": 1}])["ok"] and mk.coins(s.sid) == 45


def test_reopen_keeps_one_device(mk):  # noqa: F811
    from app import market
    ipad = _admin(mk.app)
    _open(ipad, "kiosk")
    assert ipad.post("/api/admin/login", json={"password": "teacher123"}).get_json()["ok"]
    _open(ipad, "kiosk")
    assert len(market.devices()) == 1


def test_teacher_kiosk_without_pin_lasts_all_day(mk):  # noqa: F811
    s = mk.student("박서준")
    ipad = _admin(mk.app)
    d = _open(ipad, "staff").get_json()
    assert d["ok"] and d["url"] == "/santa-market"
    assert ipad.get("/api/market/staff/config").get_json()["admin"] is True
    found = ipad.get("/api/market/staff/students?q=박서준").get_json()["students"]
    assert found[0]["coins"] == 60
    assert mk.pay(ipad, s.sid, 25)["ok"] and mk.coins(s.sid) == 35 and mk.earned(s.sid) == 60   # 랭킹 기준은 그대로
    mk.clock.advance(11 * 3600)
    assert ipad.get("/api/market/staff/config").status_code == 200
    mk.clock.advance(2 * 3600)
    assert ipad.get("/api/market/staff/config").status_code == 401
    assert mk.staff().get("/api/market/staff/config").get_json()["admin"] is False


@pytest.mark.parametrize("before,screen,after", [("staff", "kiosk", "both"), ("kiosk", "staff", "both"), ("kiosk", "kiosk", "kiosk")])
def test_open_here_turns_the_screen_on(mk, before, screen, after):  # noqa: F811
    from app import market
    mk.adm.post("/api/admin/market/settings", json={"market_enabled": False, "market_mode": before})
    ipad = _admin(mk.app)
    d = _open(ipad, screen).get_json()
    assert d["ok"] and market.enabled() and market.mode() == after
    assert ipad.get(d["url"]).status_code == 200


def test_ready_items_sell_only_after_price(mk):  # noqa: F811
    d = mk.adm.get("/api/admin/market").get_json()
    before = d["presets"]
    assert before and all(mk.adm.get(x["image"]).status_code == 200 for x in before)
    names = {i["name"] for i in d["items"]}
    p = next(x for x in before if x["name"] not in names)
    assert not mk.adm.post("/api/admin/market/items", json={"name": p["name"], "preset": p["key"]}).get_json()["ok"]   # 가격 없이는 안 됨
    r = mk.adm.post("/api/admin/market/items", json={"name": p["name"], "price": 7, "on_sale": True, "preset": p["key"]}).get_json()
    item = next(i for i in r["items"] if i["id"] == r["id"])
    assert item["price"] == 7 and mk.adm.get(item["image"]).status_code == 200
    assert p["key"] not in [x["key"] for x in r["presets"]] and len(r["presets"]) == len(before) - 1
    assert mk.adm.post("/api/admin/market/items", json={"name": "x", "price": 1, "preset": "../market"}).status_code == 404
    assert mk.app.test_client().get(p["image"]).status_code == 401
