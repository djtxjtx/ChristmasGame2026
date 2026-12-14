"""v35 붐비지 않는 미션 안내: 혼잡도 계산 · 한산한 미션 추천 · 색 기준 · 동시 접속 비율 · 이름 비공개 · 5분 붐빔 경고."""
import json

from conftest import admin_client
from test_api import SAMPLE, enable_sample, play_once, signup


def _active(adm):
    return [g for g in adm.get("/api/admin/games").get_json()["games"] if g["active"]]


def _tag_of(adm, gid):
    return [t for t in adm.get("/api/admin/tags").get_json()["tags"] if t["game_id"] == gid and t["kind"] == "GAME"][0]["code"]


def _students(app, n, prefix="가"):
    names = ["김" + prefix + x for x in "나다라마바사아자차카타파하"]
    return [signup(app, name=names[i]) for i in range(n)]


def _start(c, gid):
    s = c.post("/api/session/start", json={"game_id": gid}).get_json()
    assert s["ok"], s
    return s


def _snap():
    from app import crowd
    crowd.invalidate()
    return crowd.snapshot()


def _complete(app, name, gid):
    from app import db
    sid = db.q1("SELECT id FROM students WHERE name=?", (name,))["id"]
    with db.tx() as c:
        c.execute("INSERT INTO completions(student_id,game_id,best_score,best_stars,plays,rewarded_plays,coins_total,completed,first_completed_at,last_at)"
                  " VALUES(?,?,10,1,1,0,0,1,0,0)", (sid, gid))


def test_crowd_counts_sessions_recent_tags_window_and_preview(env):
    app, clock = env
    adm = admin_client(app)
    adm.post("/api/admin/settings", json={"mode": "free"})
    g0 = _active(adm)[0]["id"]
    a, b = _students(app, 2)
    s = _start(a, g0)                                   # 플레이 중
    assert b.get("/t/" + _tag_of(adm, g0)).status_code == 302   # 태그로 들어옴(아직 시작 전)
    pv = adm.post("/api/session/start", json={"game_id": g0, "preview": True}).get_json()   # 관리자 미리보기
    assert pv["ok"] and pv.get("preview")
    assert _snap()[g0]["count"] == 2                    # 미리보기는 제외
    # 2분 뒤 플레이 중 학생만 응답 → 다시 70초 뒤: 태그 방문(190초 전)은 빠지고 세션은 남음
    clock.advance(120)
    from app import play
    play.touch_session(s["session_id"])
    clock.advance(70)
    assert _snap()[g0]["count"] == 1
    clock.advance(200)                                   # 세션도 3분 넘게 응답 없음
    assert _snap()[g0]["count"] == 0


def test_one_student_counted_once(env):
    app, _ = env
    adm = admin_client(app)
    adm.post("/api/admin/settings", json={"mode": "free"})
    g = _active(adm)
    (a,) = _students(app, 1)
    a.get("/t/" + _tag_of(adm, g[0]["id"]))
    _start(a, g[1]["id"])        # 태그를 찍고 다른 미션을 시작 → 진행 중 미션에만 센다
    snap = _snap()
    assert snap[g[0]["id"]]["count"] == 0 and snap[g[1]["id"]]["count"] == 1


def test_recommend_least_crowded_incomplete_tie_by_order(env):
    app, clock = env
    adm = admin_client(app)
    enable_sample(adm, mode="free")
    g = [x["id"] for x in _active(adm)]
    others = _students(app, 3)
    for c in others:
        _start(c, g[0])                                   # 첫 미션 붐빔 시작
    me = signup(app, name="이추천")
    _complete(app, "이추천", g[1])                        # 두 번째 미션은 이미 완료
    code = _tag_of(adm, g[2])
    adm.post("/api/admin/tags/" + code, json={"location": "2층 라운지"})
    from app import crowd
    crowd.invalidate()
    d = me.get("/api/map").get_json()
    assert d["recommend"]["game_id"] == g[2]               # 0명 미션 중 표시 순서가 가장 앞
    assert d["recommend"]["text"].startswith("지금 ") and "한산해요" in d["recommend"]["text"]
    assert "📍 2층 라운지" in d["recommend"]["text"]
    # 결과 화면의 next_hint 도 같은 추천
    _, r = play_once(me, clock)
    j = r.get_json()
    assert j["ok"] and "한산해요" in j["next_hint"] and "2층 라운지" in j["next_hint"]
    # g[2] 에 사람이 몰리면 다음 0명 미션(g[3])으로 바뀐다
    for c in _students(app, 2, prefix="나"):
        _start(c, g[2])
    from app import play
    assert play.next_hint(json_sid(me)).startswith("지금 ")
    assert crowd.recommend(json_sid(me))["game_id"] == g[3]


def json_sid(c):
    return c.get("/api/me/status").get_json()["me"]["id"]


def test_recommend_when_all_busy_picks_least(env):
    app, _ = env
    adm = admin_client(app)
    adm.post("/api/admin/settings", json={"mode": "free", "crowd_free_max": 0, "crowd_busy_min": 1})
    g = [x["id"] for x in _active(adm)]
    studs = _students(app, len(g) + 1)
    # 모든 미션에 1명, 마지막 미션 제외 첫 미션에 1명 더
    for i, gid in enumerate(g):
        _start(studs[i], gid)
    _start(studs[len(g)], g[0])
    me = signup(app, name="박혼자")
    from app import crowd
    r = crowd.recommend(json_sid(me))
    assert r["game_id"] == g[1] and r["level"] == "busy" and "붐비고" in r["text"]


def test_ordered_mode_keeps_order(env):
    app, _ = env
    adm = admin_client(app)
    adm.post("/api/admin/settings", json={"mode": "ordered"})
    g = _active(adm)
    for c in _students(app, 4):
        c.get("/t/" + _tag_of(adm, g[0]["id"]))       # 첫 미션이 붐벼도
    me = signup(app, name="최순서")
    from app import crowd, play
    crowd.invalidate()
    d = me.get("/api/map").get_json()
    assert d["recommend"]["game_id"] == g[0]["id"] and d["recommend"]["text"].startswith("다음 미션: " + g[0]["name"])
    assert play.next_hint(json_sid(me)).startswith("다음 미션: " + g[0]["name"])


def test_threshold_settings_change_colors(env):
    app, _ = env
    adm = admin_client(app)
    adm.post("/api/admin/settings", json={"mode": "free"})
    g0 = _active(adm)[0]["id"]
    for c in _students(app, 3):
        _start(c, g0)
    me = signup(app, name="정색깔")
    from app import crowd
    crowd.invalidate()

    def lvl():
        return {x["id"]: x["crowd"] for x in me.get("/api/map").get_json()["games"]}[g0]
    assert lvl() == {"level": "normal", "label": "보통", "emoji": "🟡"}       # 기본: 3명 = 보통
    s = adm.get("/api/admin/settings").get_json()["settings"]
    assert s["crowd_free_max"] == 2 and s["crowd_busy_min"] == 6
    adm.post("/api/admin/settings", json={"crowd_free_max": 3, "crowd_busy_min": 6})
    assert lvl()["level"] == "free"
    adm.post("/api/admin/settings", json={"crowd_free_max": 1, "crowd_busy_min": 3})
    assert lvl() == {"level": "busy", "label": "붐빔", "emoji": "🔴"}
    # 잘못된 값(붐빔 ≤ 여유)은 서버에서 보정
    adm.post("/api/admin/settings", json={"crowd_free_max": 5, "crowd_busy_min": 2})
    assert crowd.thresholds() == {"free_max": 5, "busy_min": 6}


def test_max_concurrent_ratio(env):
    app, _ = env
    adm = admin_client(app)
    adm.post("/api/admin/settings", json={"mode": "free"})
    g0 = _active(adm)[0]["id"]
    assert adm.post("/api/admin/games/" + g0, json={"max_concurrent": 4}).get_json()["ok"]
    from app import crowd
    assert crowd.level_for(1, 4)[0] == "free"       # 1/4 × 6 = 1.5
    assert crowd.level_for(2, 4)[0] == "normal"     # 3
    assert crowd.level_for(4, 4)[0] == "busy"       # 100% = 6
    assert crowd.level_for(4, 0)[0] == "normal"     # 제한 없음: 인원 그대로
    studs = _students(app, 4)
    for c in studs[:2]:
        _start(c, g0)
    assert _snap()[g0]["level"] == "normal"
    for c in studs[2:]:
        _start(c, g0)
    snap = _snap()
    assert snap[g0]["count"] == 4 and snap[g0]["limit"] == 4 and snap[g0]["level"] == "busy"
    dash = adm.get("/api/admin/dashboard").get_json()
    row = [x for x in dash["games"] if x["id"] == g0][0]
    assert row["crowd"]["count"] == 4 and row["crowd"]["limit"] == 4 and row["crowd"]["level"] == "busy"


def test_student_api_has_no_names_or_counts(env):
    app, _ = env
    adm = admin_client(app)
    enable_sample(adm, mode="free")
    g = _active(adm)
    hidden = _students(app, 3, prefix="비")
    for c in hidden:
        _start(c, g[0]["id"])
    me = signup(app, name="한학생")
    from app import crowd
    crowd.invalidate()
    d = me.get("/api/map").get_json()
    raw = json.dumps(d, ensure_ascii=False)
    for c in hidden:
        nm = c.get("/api/me/status").get_json()["me"]["name"]
        assert nm not in raw
    for gm in d["games"]:
        assert set(gm["crowd"].keys()) == {"level", "label", "emoji"}
    assert set(d["recommend"].keys()) == {"game_id", "text"}
    assert d["crowd_refresh_sec"] == 30


def test_map_crowd_cached_30s(env):
    app, clock = env
    adm = admin_client(app)
    adm.post("/api/admin/settings", json={"mode": "free", "crowd_free_max": 0, "crowd_busy_min": 2})
    g0 = _active(adm)[0]["id"]
    me = signup(app, name="윤캐시")
    from app import crowd
    crowd.invalidate()

    def lvl():
        return {x["id"]: x["crowd"]["level"] for x in me.get("/api/map").get_json()["games"]}[g0]
    assert lvl() == "free"
    (a,) = _students(app, 1)
    _start(a, g0)
    clock.advance(15)
    assert lvl() == "free"          # 15초 뒤: 아직 이전 값(30초 캐시)
    clock.advance(16)
    assert lvl() == "normal"        # 30초 지나면 갱신


def test_dashboard_red_warning_after_5_minutes(env):
    app, clock = env
    adm = admin_client(app)
    adm.post("/api/admin/settings", json={"mode": "free"})
    g = _active(adm)
    g0, gname = g[0]["id"], g[0]["name"]
    sess = [_start(c, g0)["session_id"] for c in _students(app, 6)]
    from app import play

    def tick(sec):
        clock.advance(sec)
        for s in sess:
            play.touch_session(s)
    d = adm.get("/api/admin/dashboard").get_json()
    row = [x for x in d["games"] if x["id"] == g0][0]
    assert row["crowd"]["level"] == "busy" and row["crowd"]["count"] == 6 and row["crowd"]["emoji"] == "🔴"
    assert d["crowd_warnings"] == [] and d["crowd_thresholds"] == {"free_max": 2, "busy_min": 6}
    tick(150)
    assert adm.get("/api/admin/dashboard").get_json()["crowd_warnings"] == []
    tick(160)                        # 붐빔 310초째
    w = adm.get("/api/admin/dashboard").get_json()["crowd_warnings"]
    assert len(w) == 1 and w[0]["game_id"] == g0 and (gname + " 미션이 5분 넘게 붐빕니다") in w[0]["text"]
    # 붐빔이 풀리면 경고도 사라지고, 다시 붐비면 처음부터 잰다
    for s in sess[:3]:
        play.abandon_session(s, lambda _s: True)
    assert adm.get("/api/admin/dashboard").get_json()["crowd_warnings"] == []
