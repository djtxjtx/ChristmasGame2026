"""v3.8 NFC 태그 등록 간소화 — 휴대폰 한 대로 기록·확인·설치 장소 입력 (백엔드).

실제 NFC Tools 로 태그에 쓰기·실제 휴대폰으로 태그 찍기는 이 테스트로 검증하지 않는다(미검증).
여기서는 도우미 휴대폰이 /t/<코드> 로 접속하는 것(= 태그를 찍었을 때 휴대폰이 하는 일)을 HTTP 로 흉내 낸다.
"""
import csv
import io

import pytest

from conftest import admin_client

PHONE = "http://192.168.0.10:8080"     # 학원 Wi-Fi 에서 휴대폰이 접속하는 서버 주소(태그에 기록된 주소)
PHONE_NEW = "http://192.168.0.20:8080"


@pytest.fixture()
def ts(env, monkeypatch):
    app, clock = env
    from app import db, tag_setup
    monkeypatch.setattr(tag_setup, "_now", clock)
    db.set_setting("host_ip_override", "192.168.0.10")
    db.set_setting("port", 8080)
    adm = admin_client(app)
    return app, clock, adm


def new_token(adm):
    d = adm.post("/api/admin/tag_setup/new", json={}).get_json()
    assert d["ok"] and d["token"]["url"].startswith(PHONE + "/setup/")
    return d["token"]["url"].rsplit("/", 1)[1]


def helper_phone(app, tok):
    c = app.test_client()
    r = c.get("/setup/" + tok, base_url=PHONE)
    assert r.status_code == 302 and r.headers["Location"].endswith("/setup"), r.get_data(as_text=True)[:300]
    sc = r.headers.get("Set-Cookie", "")
    assert sc.startswith("xmas_helper=") and "HttpOnly" in sc and "Path=/" in sc
    return c


def state(c):
    return c.get("/api/setup/state", base_url=PHONE).get_json()


def hpost(c, url, data=None, base=PHONE):
    return c.post(url, json=data or {}, base_url=base, headers={"X-CG": "1"})


def tag_row(code):
    from app import db
    return db.q1("SELECT * FROM tags WHERE code=?", (code,))


# ---------------------------------------------------------------- 토큰: 만들기·만료·새로 만들기·휴대폰 1대
def test_token_create_bind_one_phone(ts):
    app, clock, adm = ts
    assert adm.get("/api/admin/tag_setup/status").get_json()["token"] is None
    tok = new_token(adm)
    assert len(tok) >= 20
    st = adm.get("/api/admin/tag_setup/status").get_json()
    assert st["token"]["bound"] is False
    assert adm.get("/api/admin/tag_setup/qr.png").mimetype == "image/png"
    phone = helper_phone(app, tok)
    assert adm.get("/api/admin/tag_setup/status").get_json()["token"]["bound"] is True
    # 같은 휴대폰이 다시 열면 그대로 통과, 다른 휴대폰은 거절
    assert phone.get("/setup/" + tok, base_url=PHONE).status_code == 302
    other = app.test_client()
    r = other.get("/setup/" + tok, base_url=PHONE)
    assert r.status_code == 403 and "이미 다른 휴대폰" in r.get_data(as_text=True)
    assert "xmas_helper" not in (r.headers.get("Set-Cookie") or "")
    assert other.get("/api/setup/state", base_url=PHONE).status_code == 401
    assert state(phone)["ok"]
    # 추측한 토큰·형식이 틀린 토큰
    assert app.test_client().get("/setup/AAAAAAAAAAAAAAAAAAAAAA", base_url=PHONE).status_code == 410
    assert app.test_client().get("/setup/<x>", base_url=PHONE).status_code == 404


def test_token_expire_with_clock(ts):
    app, clock, adm = ts
    tok = new_token(adm)
    clock.advance(31 * 60)   # 아무도 열지 않고 30분 지남 → 만료
    assert app.test_client().get("/setup/" + tok, base_url=PHONE).status_code == 410
    assert adm.get("/api/admin/tag_setup/status").get_json()["token"] is None
    # 연결 후: 계속 사용해도 연장하지 않음. 만든 때부터 30분이 지나면 만료 → 일반 휴대폰처럼 동작
    tok = new_token(adm)
    phone = helper_phone(app, tok)
    clock.advance(20 * 60)
    assert state(phone)["ok"]
    clock.advance(9 * 60)
    assert state(phone)["ok"]          # 만든 뒤 29분 → 아직 유효
    clock.advance(2 * 60)              # 만든 뒤 31분 (마지막 사용 뒤 2분이어도 만료)
    r = phone.get("/api/setup/state", base_url=PHONE)
    assert r.status_code == 401 and r.get_json()["helper_expired"]
    assert phone.get("/t/GAME01", base_url=PHONE).headers["Location"].startswith("/login")   # 학생 폰과 똑같이
    assert tag_row("GAME01")["verified_at"] is None
    # /setup 페이지는 열리고(작은 안내는 화면 JS 가 표시) 상태 API 는 401
    assert phone.get("/setup", base_url=PHONE).status_code == 200


def test_regenerate_invalidates_old_token_and_cookie(ts):
    app, clock, adm = ts
    tok1 = new_token(adm)
    phone = helper_phone(app, tok1)
    tok2 = new_token(adm)
    assert tok2 != tok1
    assert phone.get("/api/setup/state", base_url=PHONE).status_code == 401      # 예전 쿠키 무효
    assert app.test_client().get("/setup/" + tok1, base_url=PHONE).status_code == 410   # 예전 QR 무효
    phone2 = helper_phone(app, tok2)
    assert state(phone2)["ok"]
    # [도우미 끝내기]
    adm.post("/api/admin/tag_setup/stop", json={})
    assert phone2.get("/api/setup/state", base_url=PHONE).status_code == 401


# ---------------------------------------------------------------- 도우미 권한 범위
def test_helper_cannot_reach_admin_or_student_data(ts):
    app, clock, adm = ts
    st = app.test_client()
    assert st.post("/api/signup", json={"name": "김비밀", "grade": "초3", "pin": "4826"}).get_json()["ok"]
    phone = helper_phone(app, new_token(adm))
    phone.environ_base["HTTP_X_CG"] = "1"
    for url in ("/api/admin/tags", "/api/admin/dashboard", "/api/admin/students", "/api/admin/orders",
                "/api/admin/tag_setup/status", "/api/admin/tags/urls.csv", "/api/admin/tags/order.csv",
                "/api/me/status", "/api/shop", "/api/map", "/api/admin/treasures"):
        r = phone.get(url, base_url=PHONE)
        assert r.status_code in (401, 403), (url, r.status_code)
    for url, data in (("/api/admin/tags/GAME01", {"name": "해킹"}), ("/api/admin/tag_setup/new", {}),
                      ("/api/admin/awards", {"student_ids": [1], "coins": 99}), ("/api/shop/order", {"product_id": 1})):
        assert phone.post(url, json=data, base_url=PHONE).status_code in (401, 403), url
    assert "관리자" in phone.get("/admin", base_url=PHONE).get_data(as_text=True)   # 로그인 화면만
    assert phone.get("/admin/print/tag_order", base_url=PHONE).status_code == 302
    # 도우미 상태 응답에는 태그 정보만 (학생 이름·코인·접속 수 없음)
    raw = phone.get("/api/setup/state", base_url=PHONE).get_data(as_text=True)
    assert "김비밀" not in raw and "coins" not in raw and "access_count" not in raw and "visitors" not in raw
    # 도우미 API 는 X-CG 헤더 없는 POST 거절, 도우미 쿠키 없는 관리자 세션도 거절
    assert phone.post("/api/setup/expect", json={"code": "GAME01"}, base_url=PHONE, headers={"X-CG": ""}).status_code == 403
    assert adm.get("/api/setup/state").status_code == 401
    # 학생 세션 쿠키와 별개(도우미 쿠키로 학생 로그인 상태가 되지 않음)
    assert phone.get("/api/me/status", base_url=PHONE).status_code == 401


# ---------------------------------------------------------------- 찍기 → 확인 화면 / 학생 폰 → 게임
def test_helper_scan_confirmation_vs_student(ts):
    app, clock, adm = ts
    assert adm.post("/api/admin/tags/GAME03", json={"name": "미션 태그 3"}).get_json()["ok"]
    stu = app.test_client()
    assert stu.post("/api/signup", json={"name": "김학생", "grade": "초3", "pin": "4826"}, base_url=PHONE).get_json()["ok"]
    phone = helper_phone(app, new_token(adm))
    before = tag_row("GAME03")["access_count"]
    r = phone.get("/t/GAME03", base_url=PHONE)
    assert r.status_code == 302 and r.headers["Location"] == "/setup?scan=GAME03"
    s = state(phone)
    assert s["scan"]["code"] == "GAME03" and s["scan"]["verified"] is True
    assert s["scan"]["desc"] == "미션 태그 3 · 눈꽃 미로 탈출"   # DB 의 태그 이름 + 연결 게임 이름
    t = tag_row("GAME03")
    assert t["verified_at"] and t["verified_by"] == "helper" and t["verified_host"] == "192.168.0.10:8080"
    assert t["access_count"] == before   # 도우미 확인은 학생 접속 통계에 넣지 않음
    # 학생 폰은 지금과 똑같이 게임으로
    r = stu.get("/t/GAME03", base_url=PHONE)
    assert r.headers["Location"].endswith("/play/g_snow_maze")
    # 장소 저장 → 관리자 목록에 기록 확인됨(시각)·장소
    r = hpost(phone, "/api/setup/save", {"code": "GAME03", "location": "  2층 라운지 창가\n"}).get_json()
    assert r["ok"] and r["location"] == "2층 라운지 창가"
    assert state(phone)["scan"] is None
    tags = {x["code"]: x for x in adm.get("/api/admin/tags").get_json()["tags"]}
    assert tags["GAME03"]["verified_at"] == t["verified_at"] and tags["GAME03"]["setup_status"] == "verified"
    assert tags["GAME03"]["location"] == "2층 라운지 창가" and tags["GAME03"]["verified_host"] == "192.168.0.10:8080"
    assert tags["GAME01"]["setup_status"] == "unverified"
    p = adm.get("/api/admin/tag_setup/status").get_json()["progress"]
    assert p["verified"] == 1 and p["total"] >= 5 and p["unverified"] == p["total"] - 1


def test_never_verified_without_scan(ts):
    app, clock, adm = ts
    phone = helper_phone(app, new_token(adm))
    # [기록했어요, 확인하기] 만 누르고 찍지 않음 → 확인 안 됨
    assert hpost(phone, "/api/setup/expect", {"code": "GAME01"}).get_json()["ok"]
    assert state(phone)["expected"] == "GAME01"
    assert hpost(phone, "/api/setup/confirm_scan", {"code": "GAME01"}).status_code == 409
    assert tag_row("GAME01")["verified_at"] is None
    assert state(phone)["tags"][0]["status"] in ("unverified",)
    # 장소 저장만으로도 확인되지 않음
    assert hpost(phone, "/api/setup/save", {"code": "GAME01", "location": "1층"}).get_json()["ok"]
    assert tag_row("GAME01")["verified_at"] is None


def test_different_tag_prompt(ts):
    app, clock, adm = ts
    phone = helper_phone(app, new_token(adm))
    hpost(phone, "/api/setup/expect", {"code": "GAME03"})
    r = phone.get("/t/GAME05", base_url=PHONE)
    assert r.headers["Location"] == "/setup?scan=GAME05"
    s = state(phone)
    assert s["scan"]["code"] == "GAME05" and s["scan"]["verified"] is False and s["scan"]["expected"] == "GAME03"
    assert tag_row("GAME05")["verified_at"] is None and tag_row("GAME03")["verified_at"] is None
    # 찍지 않은 GAME03 으로는 확인 불가, [GAME05 확인] 만 가능
    assert hpost(phone, "/api/setup/confirm_scan", {"code": "GAME03"}).status_code == 409
    assert hpost(phone, "/api/setup/confirm_scan", {"code": "GAME05"}).get_json()["ok"]
    assert tag_row("GAME05")["verified_at"] and tag_row("GAME03")["verified_at"] is None
    assert state(phone)["scan"]["verified"] is True and state(phone)["expected"] is None
    # [취소] 흐름: 다른 태그를 찍고 취소하면 확인되지 않음
    hpost(phone, "/api/setup/expect", {"code": "GAME03"})
    phone.get("/t/GAME06", base_url=PHONE)
    assert hpost(phone, "/api/setup/cancel_scan").get_json()["ok"]
    assert state(phone)["scan"] is None and tag_row("GAME06")["verified_at"] is None
    # 10분 지나면 [확인] 불가(다시 찍어야 함)
    phone.get("/t/GAME06", base_url=PHONE)
    clock.advance(11 * 60)
    assert hpost(phone, "/api/setup/confirm_scan", {"code": "GAME06"}).status_code == 409
    assert tag_row("GAME06")["verified_at"] is None


def test_require_token_tag_wrong_url_not_verified(ts):
    app, clock, adm = ts
    adm.post("/api/admin/tags/GAME02", json={"require_token": True})
    phone = helper_phone(app, new_token(adm))
    r = phone.get("/t/GAME02", base_url=PHONE)
    assert r.status_code == 200 and "토큰" in r.get_data(as_text=True)
    assert tag_row("GAME02")["verified_at"] is None
    tok = tag_row("GAME02")["token"]
    assert phone.get("/t/GAME02?k=" + tok, base_url=PHONE).headers["Location"] == "/setup?scan=GAME02"
    assert tag_row("GAME02")["verified_at"]


# ---------------------------------------------------------------- 주소 변경 → 재기록 필요
def test_address_change_needs_rewrite(ts):
    app, clock, adm = ts
    from app import db, supervisor
    phone = helper_phone(app, new_token(adm))
    phone.get("/t/GAME01", base_url=PHONE)
    phone.get("/t/GAME02", base_url=PHONE)
    assert supervisor.status_snapshot()["tag_rewrite_warning"] == ""
    db.set_setting("host_ip_override", "192.168.0.20")    # 서버 IP 가 바뀜
    tags = {x["code"]: x for x in adm.get("/api/admin/tags").get_json()["tags"]}
    assert tags["GAME01"]["setup_status"] == "rewrite" and tags["GAME03"]["setup_status"] == "unverified"
    assert tags["GAME01"]["url"].startswith(PHONE_NEW)
    d = adm.get("/api/admin/dashboard").get_json()
    assert d["tag_setup"]["rewrite"] == 2
    assert supervisor.status_snapshot()["tag_rewrite_warning"].startswith("태그 2개 재기록 필요")
    # 예전 주소가 써 있는 태그를 찍으면(같은 서버에 예전 주소로 닿는 경우) 확인되지만 '재기록 필요' 안내
    phone.get("/t/GAME01", base_url=PHONE)
    sc = state(phone)["scan"]
    assert sc["address_changed"] is True
    # 주소가 바뀌면 관리자 화면의 등록 도우미 QR 도 새 주소 → 새로 만들어 찍는다
    tok = adm.post("/api/admin/tag_setup/new", json={}).get_json()["token"]["url"]
    assert tok.startswith(PHONE_NEW + "/setup/")
    phone2 = app.test_client()
    assert phone2.get("/setup/" + tok.rsplit("/", 1)[1], base_url=PHONE_NEW).status_code == 302
    s = phone2.get("/api/setup/state", base_url=PHONE_NEW).get_json()
    st = {t["code"]: t for t in s["tags"]}
    assert st["GAME01"]["status"] == "rewrite" and st["GAME01"]["status_label"] == "주소 변경으로 재기록 필요"
    assert st["GAME01"]["url"] == PHONE_NEW + "/t/GAME01"
    assert s["progress"]["rewrite"] == 2
    # 새 주소로 다시 기록 → 찍으면 확인됨
    r = phone2.get("/t/GAME01", base_url=PHONE_NEW)
    assert r.headers["Location"] == "/setup?scan=GAME01"
    assert phone2.get("/api/setup/state", base_url=PHONE_NEW).get_json()["scan"]["address_changed"] is False
    assert {x["code"]: x for x in adm.get("/api/admin/tags").get_json()["tags"]}["GAME01"]["setup_status"] == "verified"
    assert supervisor.status_snapshot()["tag_rewrite_warning"].startswith("태그 1개")


def test_admin_phone_verify_records_host(ts):
    """기존 관리자 휴대폰 확인(v3.2 카드 등록)도 같은 방식으로 주소를 남긴다. 도우미 쿠키 없음 → 지금과 같은 화면."""
    app, clock, adm = ts
    adm = app.test_client()   # 학원 Wi-Fi 에서 관리자 로그인한 휴대폰
    assert adm.post("/api/admin/login", json={"password": "teacher123"}, base_url=PHONE).get_json()["ok"]
    adm.environ_base["HTTP_X_CG"] = "1"
    r = adm.get("/t/GAME04", base_url=PHONE)
    assert "카드 확인" in r.get_data(as_text=True)
    t = tag_row("GAME04")
    assert t["verified_at"] and t["verified_by"] == "admin" and t["verified_host"] == "192.168.0.10:8080"
    cards = adm.post("/api/admin/tags/new", json={"count": 1}, base_url=PHONE).get_json()["cards"]
    code = cards[0]["code"]
    assert "카드 등록 확인" in adm.get("/t/" + code, base_url=PHONE).get_data(as_text=True)
    assert tag_row(code)["verified_by"] == "admin"
    # 새 카드(NEW)도 도우미 목록에 '미지정 카드'로 나온다
    tok = adm.post("/api/admin/tag_setup/new", json={}, base_url=PHONE).get_json()["token"]["url"].rsplit("/", 1)[1]
    phone = helper_phone(app, tok)
    st = {t["code"]: t for t in state(phone)["tags"]}
    assert st[code]["kind_label"] == "미지정 카드" and st[code]["status"] == "verified"


def test_helper_end_restores_normal(ts):
    app, clock, adm = ts
    phone = helper_phone(app, new_token(adm))
    r = hpost(phone, "/api/setup/end")
    assert r.get_json()["ok"] and "xmas_helper=;" in r.headers.get("Set-Cookie", "")
    assert phone.get("/t/GAME01", base_url=PHONE).headers["Location"].startswith("/login")


# ---------------------------------------------------------------- 장소 목록·인쇄·업체 CSV
def test_location_presets(ts):
    app, clock, adm = ts
    phone = helper_phone(app, new_token(adm))
    locs = state(phone)["locations"]
    assert "2층 라운지" in locs and "3층 강의실" in locs
    r = adm.post("/api/admin/tag_setup/presets", json={"presets": "강당 무대, 1층 신발장, 강당 무대, =cmd"}).get_json()
    assert r["ok"] and r["presets"] == ["강당 무대", "1층 신발장", "=cmd"]
    hpost(phone, "/api/setup/save", {"code": "GAME01", "location": "옥상 정원"})
    locs = state(phone)["locations"]
    assert locs[:3] == ["강당 무대", "1층 신발장", "=cmd"] and "옥상 정원" in locs and "2층 라운지" not in locs


def test_print_order_sheet_and_stickers(ts):
    app, clock, adm = ts
    r = adm.get("/admin/print/tag_order")
    html = r.get_data(as_text=True)
    assert r.status_code == 200 and "태그 기록 순서표" in html and "번호 스티커" in html
    assert html.count('class="sk"') >= 5 and "<b>GAME01</b>" in html
    assert "/api/admin/tags/GAME01/qr.png" in html and PHONE + "/t/GAME01" in html
    assert "설치 장소" in html and "☐" in html
    assert app.test_client().get("/admin/print/tag_order").status_code == 302


def test_vendor_order_csv(ts):
    app, clock, adm = ts
    assert adm.post("/api/admin/tags", json={"code": "GAME99", "name": "=HYPERLINK(\"x\")", "kind": "GAME"}).get_json()["ok"]
    adm.post("/api/admin/treasures", json={"code": "GIFT01", "name": "비밀 보물 위치", "bonus_coins": 5})
    r = adm.get("/api/admin/tags/order.csv")
    raw = r.get_data(as_text=True)
    assert raw.startswith("﻿") and "attachment" in r.headers["Content-Disposition"]
    rows = list(csv.reader(io.StringIO(raw.lstrip("﻿"))))
    assert rows[0] == ["순번", "태그 코드", "기록할 URL", "태그 종류", "라벨 문구"]
    body = rows[1:]
    assert [int(x[0]) for x in body] == list(range(1, len(body) + 1))
    assert all(x[3] == "NTAG215 권장" for x in body)
    by = {x[1]: x for x in body}
    assert by["GAME01"][2] == PHONE + "/t/GAME01"
    assert by["GIFT01"][4] == "GIFT01"   # 보물은 라벨에 이름 없음
    for x in body:
        for cell in x:
            assert cell[:1] not in ("=", "+", "-", "@"), cell
    from app.tag_setup import csv_safe
    assert csv_safe("=1+1") == "'=1+1" and csv_safe("@SUM") == "'@SUM" and csv_safe("GAME01") == "GAME01"
    assert app.test_client().get("/api/admin/tags/order.csv").status_code == 401


def test_schema_added_only(ts):
    from app import db
    cols = [r["name"] for r in db.q("PRAGMA table_info(tags)")]
    assert "verified_host" in cols and "verified_by" in cols and "verified_at" in cols
    assert db.q1("SELECT name FROM sqlite_master WHERE name='tag_setup_tokens'")
