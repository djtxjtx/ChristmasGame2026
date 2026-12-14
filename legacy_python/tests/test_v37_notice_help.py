"""v3.7 전체 공지 · 🙋 선생님 도와주세요 백엔드 테스트."""
import pytest

from conftest import admin_client

SAMPLE = "g_sample"


@pytest.fixture()
def env2(env, monkeypatch):
    app, clock = env
    from app import announce, helpreq
    monkeypatch.setattr(announce, "_clock", clock)
    monkeypatch.setattr(helpreq, "_clock", clock)
    return app, clock


def signup(app, name="김산타", grade="초3", pin="1234"):
    c = app.test_client()
    r = c.post("/api/signup", json={"name": name, "grade": grade, "pin": pin})
    assert r.get_json()["ok"], r.get_json()
    return c


def enable_sample(adm, mode="free"):
    adm.post("/api/admin/settings", json={"mode": mode})
    r = adm.post(f"/api/admin/games/{SAMPLE}/state", json={"active": True, "confirm": True})
    assert r.get_json()["ok"], r.get_json()


def ann_of(c, url="/api/map"):
    d = c.get(url).get_json()
    assert d["ok"], d
    return d["xnotice"]["announce"]


# ---------------------------------------------------------------- 전체 공지
def test_announce_send_reaches_existing_polls_as_plain_text(env2):
    app, _ = env2
    adm = admin_client(app)
    st = signup(app)
    assert ann_of(st) is None
    html = '<b>모여라</b><img src=x onerror=alert(1)>'
    r = adm.post("/api/admin/announce", json={"text": html, "target": "all", "duration": 0, "important": True}).get_json()
    assert r["ok"], r
    assert ann_of(st, "/api/ranking/bands") is None   # v4.3.3: 학생 랭킹 화면은 기본 공지 끔(표시 위치 설정)
    for url in ("/api/map", "/api/shop", "/api/me/status"):
        a = ann_of(st, url)
        assert a["text"] == html and a["important"] is True and a["target"] == "all", url
    # 교실 화면(로그인 없음): /board 의 기존 5초 조회, 시상 화면 2초 조회
    anon = app.test_client()
    for url in ("/api/ranking/bands?board=1", "/api/ranking?board=1"):   # v4.3.3: 랭킹판 맨 위는 기본 끔
        assert anon.get(url).get_json()["xnotice"]["board"] == [], url
    for url in ("/api/board/awards", "/api/board/stations"):
        b = anon.get(url).get_json()["xnotice"]["board"]
        assert b and b[0]["text"] == html, url
    # 로그인 안 한 학생 화면 요청에는 덧붙이지 않음, 관련 없는 API 에도 없음
    assert "xnotice" not in anon.get("/api/ranking/bands").get_json()
    assert "xnotice" not in st.get("/api/config").get_json()
    # 기록·admin_log
    d = adm.get("/api/admin/announce").get_json()
    assert d["live"][0]["text"] == html and d["history"][0]["target_name"] == "전체"
    from app import db
    assert db.q1("SELECT COUNT(*) AS c FROM admin_log WHERE action='announce'")["c"] == 1


def test_announce_band_targeting(env2):
    app, _ = env2
    adm = admin_client(app)
    low = signup(app, "이초둘", "초2")
    mid = signup(app, "박중일", "중1")
    bands = adm.get("/api/admin/announce").get_json()["bands"]
    g_low = [b for b in bands if "초2" in b["grades"]][0]
    r = adm.post("/api/admin/announce", json={"text": "저학년 모여요", "target": g_low["key"], "duration": 0}).get_json()
    assert r["ok"] and r["announcement"]["target_name"] == g_low["name"]
    assert ann_of(low)["text"] == "저학년 모여요"
    assert ann_of(mid) is None
    board = app.test_client().get("/api/board/stations").get_json()["xnotice"]["board"]   # v4.3.3: 현황판 랭킹 외 영역(기본 켬)
    assert board[0]["target_name"] == g_low["name"]
    # 학생 학년을 바꾸면(현재 학년 기준) 바로 대상이 됨
    sid = [s for s in adm.get("/api/admin/students").get_json()["students"] if s["name"] == "박중일"][0]["id"]
    adm.post(f"/api/admin/students/{sid}", json={"grade": "초1"})
    assert ann_of(mid)["text"] == "저학년 모여요"
    # 없는 학년대 → 거부
    assert not adm.post("/api/admin/announce", json={"text": "x", "target": "nope"}).get_json()["ok"]


def test_announce_auto_expire_and_clear(env2):
    app, clock = env2
    adm = admin_client(app)
    st = signup(app)
    adm.post("/api/admin/announce", json={"text": "1분 공지", "duration": 60})
    assert ann_of(st)["text"] == "1분 공지"
    clock.advance(59)
    assert ann_of(st)["text"] == "1분 공지"
    clock.advance(2)
    assert ann_of(st) is None
    adm.post("/api/admin/announce", json={"text": "5분 공지", "duration": 300})
    clock.advance(299)
    assert ann_of(st)["text"] == "5분 공지"
    clock.advance(2)
    assert ann_of(st) is None
    hist = adm.get("/api/admin/announce").get_json()["history"]
    assert [h["text"] for h in hist] == ["5분 공지", "1분 공지"] and not any(h["live"] for h in hist)
    # 내릴 때까지 → [공지 내리기]
    adm.post("/api/admin/announce", json={"text": "계속 공지", "duration": 0})
    clock.advance(3600)
    assert ann_of(st)["text"] == "계속 공지"
    r = adm.post("/api/admin/announce/clear", json={}).get_json()
    assert r["ok"] and r["cleared"] == 1
    assert ann_of(st) is None
    # 하나만 내리기 + 새 공지는 다시 보임(학생 기기의 ✕ 닫기와 무관하게 새 id)
    a1 = adm.post("/api/admin/announce", json={"text": "첫째"}).get_json()["announcement"]
    a2 = adm.post("/api/admin/announce", json={"text": "둘째"}).get_json()["announcement"]
    assert a2["id"] > a1["id"] and ann_of(st)["text"] == "둘째"
    adm.post("/api/admin/announce/clear", json={"id": a2["id"]})
    assert ann_of(st)["text"] == "첫째"
    hist = adm.get("/api/admin/announce").get_json()["history"]
    assert len(hist) == 5   # 기록은 지우지 않음


def test_announce_validation_and_quick_texts(env2):
    app, _ = env2
    adm = admin_client(app)
    assert not adm.post("/api/admin/announce", json={"text": "  "}).get_json()["ok"]
    assert not adm.post("/api/admin/announce", json={"text": "가" * 61}).get_json()["ok"]
    assert adm.post("/api/admin/announce", json={"text": "가" * 60}).get_json()["ok"]
    assert not adm.post("/api/admin/announce", json={"text": "x", "duration": 120}).get_json()["ok"]
    # 학생·익명은 보낼 수 없음
    st = signup(app)
    assert st.post("/api/admin/announce", json={"text": "x"}, headers={"X-CG": "1"}).status_code == 401
    q = adm.get("/api/admin/announce").get_json()["quick"]
    assert q == ["5분 뒤 시상합니다. 3층으로 모여 주세요", "선물 교환 신청이 곧 마감됩니다", "잠시 게임을 멈추고 선생님 말씀을 들어 주세요"]
    r = adm.post("/api/admin/announce/quick", json={"texts": ["간식 시간이에요", "", "간식 시간이에요", "1층으로"]}).get_json()
    assert r["ok"] and r["quick"] == ["간식 시간이에요", "1층으로"]
    assert adm.get("/api/admin/announce").get_json()["quick"] == ["간식 시간이에요", "1층으로"]
    assert not adm.post("/api/admin/announce/quick", json={"texts": ["가" * 61]}).get_json()["ok"]


def test_announce_on_play_screens(env2):
    """게임 소개·일시정지·결과 응답에 실린다(게임 조작 중에는 요청이 없으므로 끼어들지 않음)."""
    app, clock = env2
    adm = admin_client(app)
    enable_sample(adm)
    st = signup(app)
    adm.post("/api/admin/announce", json={"text": "게임 중 공지"})
    assert st.get(f"/api/play/{SAMPLE}/info").get_json()["xnotice"]["announce"]["text"] == "게임 중 공지"
    s = st.post("/api/session/start", json={"game_id": SAMPLE}).get_json()
    assert "xnotice" not in s
    assert st.post("/api/session/pause", json={"session_id": s["session_id"]}).get_json()["xnotice"]["announce"]["text"] == "게임 중 공지"
    st.post("/api/session/resume", json={"session_id": s["session_id"]})
    clock.advance(20)
    r = st.post("/api/session/submit", json={"session_id": s["session_id"], "submit_key": s["submit_key"], "result": {"score": 12, "taps": 12}}).get_json()
    assert r["ok"] and r["xnotice"]["announce"]["text"] == "게임 중 공지"
    # 관리자 미리보기에는 덧붙이지 않음
    assert "xnotice" not in adm.get(f"/api/play/{SAMPLE}/info?preview=1").get_json()


# ---------------------------------------------------------------- 도와주세요
def test_help_request_flow(env2):
    app, clock = env2
    adm = admin_client(app)
    enable_sample(adm, mode="tour")
    r = adm.post("/api/admin/tags", json={"code": "GAME77", "name": "눈사람 카드", "kind": "GAME", "game_id": SAMPLE, "location": "2층 복도"}).get_json()
    assert r["ok"], r
    from app import db
    db.connect().execute("UPDATE tags SET location='2층 복도' WHERE code='GAME77'")
    # 로그인 필수
    anon = app.test_client()
    assert anon.post("/api/help_request", json={"reason": "tag", "screen": "map"}).status_code == 401
    st = signup(app, "최도움", "초4")
    st.get("/t/GAME77")
    assert not st.post("/api/help_request", json={"reason": "nope", "screen": "map"}).get_json()["ok"]
    r = st.post("/api/help_request", json={"reason": "tag", "screen": "intro"}).get_json()
    assert r["ok"] and r["help"]["status"] == "open" and r["message"] == "선생님께 알렸어요. 지금 있는 곳에서 기다려 주세요"
    # 중복: 열린 요청은 1건
    d = st.post("/api/help_request", json={"reason": "game", "screen": "map"})
    assert d.status_code == 409 and d.get_json()["help"]["status"] == "open"
    lst = adm.get("/api/admin/helpreq").get_json()
    assert lst["open_count"] == 1
    q = lst["open"][0]
    assert q["name"] == "최도움" and q["grade"] == "초4" and q["reason"] == "tag" and q["reason_label"] == "태그가 안 돼요"
    assert q["screen"] == "intro" and q["tag_code"] == "GAME77" and q["tag_location"] == "2층 복도" and q["tag_at"]
    assert q["created_at"]
    # 학생 화면: 기존 주기 조회(지도)에 상태
    assert st.get("/api/map").get_json()["xnotice"]["help"]["status"] == "open"
    # [가는 중]
    assert adm.post(f"/api/admin/helpreq/{q['id']}", json={"action": "going"}).get_json()["request"]["status"] == "going"
    assert st.get("/api/map").get_json()["xnotice"]["help"]["status"] == "going"
    assert st.get("/api/shop").get_json()["xnotice"]["help"]["status"] == "going"
    # [해결] → 기록으로
    assert adm.post(f"/api/admin/helpreq/{q['id']}", json={"action": "resolve"}).get_json()["request"]["status"] == "resolved"
    lst = adm.get("/api/admin/helpreq").get_json()
    assert lst["open_count"] == 0 and lst["history"][0]["id"] == q["id"] and lst["history"][0]["resolved_at"]
    assert st.get("/api/map").get_json()["xnotice"]["help"]["status"] == "resolved"
    # 해결 후 1분 동안은 새 요청 불가
    r = st.post("/api/help_request", json={"reason": "game", "screen": "map"})
    assert r.status_code == 429 and r.get_json()["retry_after"] > 0
    clock.advance(59)
    assert st.post("/api/help_request", json={"reason": "game", "screen": "map"}).status_code == 429
    clock.advance(2)
    r = st.post("/api/help_request", json={"reason": "game", "screen": "result"}).get_json()
    assert r["ok"]
    assert adm.get("/api/admin/helpreq").get_json()["open"][0]["screen"] == "result"
    # 해결 기록은 지우지 않음, admin_log
    assert db.q1("SELECT COUNT(*) AS c FROM help_requests")["c"] == 2
    assert db.q1("SELECT COUNT(*) AS c FROM admin_log WHERE action LIKE 'helpreq_%'")["c"] == 2


def test_help_request_without_tag_and_per_student(env2):
    app, _ = env2
    adm = admin_client(app)
    a = signup(app, "가나다", "초1")
    b = signup(app, "라마바", "고2")
    assert a.post("/api/help_request", json={"reason": "login", "screen": "weird"}).get_json()["ok"]
    assert b.post("/api/help_request", json={"reason": "other", "screen": "pause"}).get_json()["ok"]   # 다른 학생은 따로
    lst = adm.get("/api/admin/helpreq").get_json()["open"]
    assert [x["name"] for x in lst] == ["가나다", "라마바"]
    assert lst[0]["tag_code"] is None and lst[0]["screen"] == "other" and lst[1]["screen_label"] == "게임 일시정지"
    # 학생은 관리자 API 불가
    assert a.get("/api/admin/helpreq").status_code == 401
    # 해결된 요청에 [가는 중] 불가
    rid = lst[0]["id"]
    adm.post(f"/api/admin/helpreq/{rid}", json={"action": "resolve"})
    assert not adm.post(f"/api/admin/helpreq/{rid}", json={"action": "going"}).get_json()["ok"]
    assert adm.post("/api/admin/helpreq/9999", json={"action": "resolve"}).status_code == 404


def test_help_reason_translations_are_data(env2):
    app, _ = env2
    c = app.test_client()
    ru = c.get("/api/help?lang=ru&keys=_").get_json()
    zh = c.get("/api/help?lang=zh&keys=_").get_json()
    for k in ("tag", "game", "login", "gift", "other", "sent", "going", "button"):
        assert ru["ui"]["ui_helpreq_" + k]["lang"] == "ru" and zh["ui"]["ui_helpreq_" + k]["lang"] == "zh"
    assert ru["items"] == []
    # 관리자 번역 수정이 반영됨(settings.help_texts)
    adm = admin_client(app)
    assert adm.post("/api/admin/help_texts", json={"items": {"ui_helpreq_tag": {"ru": "Метка!"}}}).get_json()["ok"]
    assert c.get("/api/help?lang=ru&keys=_").get_json()["ui"]["ui_helpreq_tag"]["text"] == "Метка!"


def test_schema_is_additive(env2):
    from app import bootstrap, db
    bootstrap.init_all(backup=False)   # 두 번 실행해도 안전 (CREATE IF NOT EXISTS)
    names = {r["name"] for r in db.q("SELECT name FROM sqlite_master WHERE type='table'")}
    assert {"announcements", "help_requests"} <= names
