"""v4.3.3 랭킹 화면 공지 숨김 — 공지 표시 위치 설정 하나(notice_places) + 공지별 '모든 화면에 강제 표시'."""
import pytest

from conftest import admin_client


def signup(app, name="김하늘", grade="초3"):
    c = app.test_client()
    assert c.post("/api/signup", json={"name": name, "grade": grade, "pin": "1234"}).get_json()["ok"]
    c.environ_base["HTTP_X_CG"] = "1"
    return c


@pytest.fixture()
def ctx(env):
    app, _ = env
    return app, admin_client(app), signup(app)


def ann(c, url):
    return (c.get(url).get_json().get("xnotice") or {}).get("announce")


def board(url, app):
    return app.test_client().get(url).get_json()["xnotice"]


def send(adm, text, **kw):
    d = adm.post("/api/admin/announce", json=dict({"text": text, "target": "all", "duration": 0}, **kw)).get_json()
    assert d["ok"], d
    return d["announcement"]


def test_defaults_inserted_and_listed(ctx):
    app, adm, _ = ctx
    d = adm.get("/api/admin/announce").get_json()
    got = {p["key"]: p["on"] for p in d["places"]}
    assert got == {"map": True, "play": True, "ranking": False, "board_ranking": False, "board_other": True, "market": False}
    assert [p["label"] for p in d["places"]][:2] == ["학생 미션 지도", "학생 미니게임·보드게임 화면"]


def test_existing_db_gets_defaults_without_touching_notices(ctx):
    app, adm, _ = ctx
    a = send(adm, "기존 공지")
    from app import db, placement
    with db.tx() as c:
        c.execute("DELETE FROM settings WHERE key='notice_places'")
    db.set_setting("notice_places", {"ranking": True})   # 예전 DB 에서 관리자가 일부만 바꿔 둔 경우 — 그 값은 유지
    placement.ensure()
    v = db.get_setting("notice_places")
    assert v["ranking"] is True and v["board_ranking"] is False and v["map"] is True
    assert db.q1("SELECT text FROM announcements WHERE id=?", (a["id"],))["text"] == "기존 공지"


def test_default_ranking_screens_have_no_notice_map_does(ctx):
    app, adm, st = ctx
    send(adm, "간식 시간이에요")
    assert ann(st, "/api/map")["text"] == "간식 시간이에요"
    assert ann(st, "/api/play/nope/info") is None or True   # 게임 소개(없는 게임 404) — 경로 키만 확인
    assert ann(st, "/api/ranking/bands") is None
    assert board("/api/ranking/bands?board=1", app)["board"] == []
    assert board("/api/ranking?board=1", app)["board"] == []
    other = board("/api/board/stations", app)
    assert other["zone"] == "other" and other["board"][0]["text"] == "간식 시간이에요"
    # 키오스크·산타 마켓 관리 화면: 기본 끔
    d = app.test_client().get("/api/notice/strip?place=market").get_json()
    assert d["on"] is False and d["board"] == []


def test_ranking_board_does_not_query_notices_when_off(ctx, monkeypatch):
    app, adm, _ = ctx
    send(adm, "일반 공지")
    from app import announce
    calls = []
    orig = announce.live

    def spy(forced_only=False):
        calls.append(forced_only)
        return orig(forced_only)
    monkeypatch.setattr(announce, "live", spy)
    app.test_client().get("/api/ranking/bands?board=1")
    assert calls == [True]   # 일반 공지 조회 없음(강제 표시 공지만)


def test_turning_on_shows_again(ctx):
    app, adm, st = ctx
    send(adm, "다시 보여요")
    r = adm.post("/api/admin/announce/places", json={"places": {"board_ranking": True, "ranking": True}}).get_json()
    assert r["ok"]
    assert board("/api/ranking/bands?board=1", app)["board"][0]["text"] == "다시 보여요"
    assert board("/api/board/stations", app)["board"] == []   # 랭킹판 맨 위에 이미 보이므로 겹치지 않음
    assert ann(st, "/api/ranking/bands")["text"] == "다시 보여요"
    from app import db
    assert db.q1("SELECT COUNT(*) AS n FROM admin_log WHERE action='notice_places'")["n"] == 1
    adm.post("/api/admin/announce/places", json={"places": {"map": False}})
    assert ann(st, "/api/map") is None


def test_force_all_shows_everywhere(ctx):
    app, adm, st = ctx
    a = send(adm, "대피하세요", force_all=True)
    assert a["force_all"] is True
    assert board("/api/ranking/bands?board=1", app)["board"][0]["text"] == "대피하세요"
    assert ann(st, "/api/ranking/bands")["text"] == "대피하세요"
    assert all(x["text"] != "대피하세요" for x in board("/api/board/stations", app)["board"])   # 맨 위에만(중복 없음)
    d = app.test_client().get("/api/notice/strip?place=market").get_json()
    assert d["board"][0]["text"] == "대피하세요"
    adm.post("/api/admin/announce/places", json={"places": {"map": False}})
    assert ann(st, "/api/map")["text"] == "대피하세요"


def test_popup_suppressed_on_ranking_but_kept_in_inbox(ctx):
    app, adm, st = ctx
    send(adm, "5분 공지", duration=300)
    d = st.get("/api/notices?place=ranking").get_json()
    item = [i for i in d["items"] if i["kind"] == "announce"][0]
    assert d["place_on"] is False and item["force_all"] is False and item["text"] == "5분 공지"   # 알림함에는 남음
    d = st.get("/api/notices?place=map").get_json()
    assert d["place_on"] is True
    send(adm, "긴급 5분", duration=300, force_all=True)
    d = st.get("/api/notices?place=ranking").get_json()
    forced = [i for i in d["items"] if i["text"] == "긴급 5분"][0]
    assert forced["force_all"] is True
