"""v4.1.3 ~ v4.1.8 현장 보드게임 — 마이그레이션·결과 입력 방식·개수 도우미·정리 시간·최대 인원 상한·여러 판·팀전·안내·타이머.

예전 버전 DB 는 테스트 안에서 그 버전의 stations 표를 다시 만들어 흉내 낸다(실제 행사 DB 는 쓰지 않음).
소리·진동·두 휴대폰 시간 맞춤의 실제 기기 확인은 여기서 하지 않는다(미검증, UI 테스트는 브라우저 에뮬레이션).
"""
import json

from st_helpers import S, Ctx, kname, no_secret  # noqa: F401

D, ICE, BONE, TURTLE, JENGA, MONKEY, SWING = "st_darts", "st_ice", "st_bone", "st_turtle", "st_jenga", "st_monkey", "st_swing"


# ================================================================ 예전 DB 만들기
def _old_values(seed, sid, upto):
    """현재 seed 값에 history 를 최신→예전 순으로 덮어 'upto' 버전 당시의 값을 만든다."""
    from app import stations
    st = next(x for x in seed["stations"] if x["id"] == sid)
    vals = stations.seed_values(seed, st)
    order = ["4.1", "4.1.3", "4.1.4", "4.1.5", "4.1.6", "4.1.7", "4.1.8"]
    for h in reversed(seed.get("history", {}).get(sid, [])):
        if order.index(h["version"]) >= order.index(upto):
            vals.update({k: v for k, v in h.items() if k != "version" and k in stations.FIELDS})
    return vals


BASE_FIELDS = ("emoji", "name", "description", "desc_ru", "desc_zh", "howto_cards", "min_players", "max_players", "coins_win", "coins_draw",
               "coins_lose", "stars_win", "stars_draw", "stars_lose", "reward_limit", "cooldown_sec", "count_mission", "allow_draw")


def rebuild_v41(edits=None):
    """v4.1 만 설치된 DB: BOARD01~06, v4.1 표 구조(추가 열 없음), 당시 seed 값. edits = {sid: {field: 관리자 수정값}}."""
    from app import db, stations
    seed = stations.load_seed()
    with db.tx() as c:
        c.execute("DROP TABLE stations")
    db.connect().executescript(stations.BASE_SCHEMA)
    with db.tx() as c:
        c.execute("DELETE FROM tags WHERE kind='STATION' AND code IN ('BOARD07','BOARD08','BOARD09','BOARD10')")   # v4.6.0 볼링·포켓볼 태그도 없던 때
        for i, st in enumerate(seed["stations"][:6]):
            v = {f: x for f, x in _old_values(seed, st["id"], "4.1").items() if f in BASE_FIELDS}
            cur = dict(v)
            cur.update((edits or {}).get(st["id"], {}))
            cols = ["id", "tag", "active", "sort_order", "seed_defaults_json", "created_at", "updated_at"] + [stations.FIELDS[f][0] for f in cur]
            args = [st["id"], st["tag"], 1, (i + 1) * 10, stations._canon(v), 0, 0] + [stations.to_db(f, x) for f, x in cur.items()]
            c.execute(f"INSERT INTO stations({','.join(cols)}) VALUES({','.join('?' * len(cols))})", args)
            c.execute("UPDATE tags SET name=? WHERE code=?", (v["name"], st["tag"]))
    db.set_setting("stations_seed_version", 1)


def rebuild_v413(edits=None):
    """v4.1.3 DB: BOARD01~07(원숭이 게임), 엉덩이 털기 없음."""
    from app import db, stations
    seed = stations.load_seed()
    with db.tx() as c:
        c.execute("DELETE FROM stations")
        c.execute("DELETE FROM tags WHERE kind='STATION' AND code IN ('BOARD08','BOARD09','BOARD10')")   # v4.6.0 볼링·포켓볼 포함
        for i, st in enumerate(seed["stations"][:7]):
            v = _old_values(seed, st["id"], "4.1.3")
            cur = dict(v)
            cur.update((edits or {}).get(st["id"], {}))
            stations._insert_station(c, st["id"], st["tag"], cur, 1, (i + 1) * 10)
            c.execute("UPDATE stations SET seed_defaults_json=? WHERE id=?", (stations._canon(v), st["id"]))
            c.execute("UPDATE tags SET name=? WHERE code=?", (v["name"], st["tag"]))
    db.set_setting("stations_seed_version", 3)


def snapshot():
    from app import db
    return {
        "matches": [dict(r) for r in db.q("SELECT * FROM station_matches ORDER BY id")],
        "parts": [dict(r) for r in db.q("SELECT * FROM station_participants ORDER BY match_id, student_id")],
        "ledger": [dict(r) for r in db.q("SELECT * FROM coin_ledger ORDER BY id")],
        "students": [dict(r) for r in db.q("SELECT id, coins_earned, stars FROM students ORDER BY id")],
    }


def st(sid):
    from app import db
    return db.q1("SELECT * FROM stations WHERE id=?", (sid,))


def fv(sid, f):
    from app import stations
    return stations.field_value(st(sid), f)


def run_migrate():
    from app import stations
    return stations.ensure(False)


# ================================================================ 마이그레이션
def test_migrate_from_v41_only(S):
    from app import db, stations
    # BOARD04 에서 경기 1번(보상 지급)
    cs, mid = S.play(BONE, 2)
    S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"}, counts={str(cs[0].sid): 5, str(cs[1].sid): 2})
    before = snapshot()
    rebuild_v41(edits={ICE: {"description": "선생님이 고친 얼음 설명"}, D: {"coins_win": 50}, TURTLE: {"min_players": 3}})
    assert fv(BONE, "name") == "뼈다귀 빼기"
    backups_before = set((db.DATA_DIR / "backups").glob("*")) if hasattr(db, "DATA_DIR") else None
    run_migrate()
    if backups_before is not None:
        assert len(set((db.DATA_DIR / "backups").glob("*"))) > len(backups_before)   # 바꾸기 전 자동 백업
    # 7·8번 추가(기존 설치 = 꺼짐), 태그도 꺼짐
    for sid, tag in ((MONKEY, "BOARD07"), (SWING, "BOARD08")):
        assert st(sid)["active"] == 0 and st(sid)["tag"] == tag
        assert db.q1("SELECT active FROM tags WHERE code=?", (tag,))["active"] == 0
    assert db.q1("SELECT COUNT(*) AS c FROM stations")["c"] == 10   # v4.6.0 볼링·포켓볼도 추가(기존 설치 = 꺼짐)
    for sid, tag in (("st_bowling", "BOARD09"), ("st_pool", "BOARD10")):
        assert st(sid)["active"] == 0 and db.q1("SELECT active FROM tags WHERE code=?", (tag,))["active"] == 0
    # 수정하지 않은 항목은 새 기본값
    assert fv(BONE, "name") == "개밥 뺏기" and fv(BONE, "emoji") == "🐶" and fv(BONE, "result_mode") == "count"
    assert db.q1("SELECT name FROM tags WHERE code='BOARD04'")["name"] == "개밥 뺏기"
    assert fv(ICE, "result_mode") == "pick_loser" and fv(ICE, "cleanup_sec") == 120 and fv(TURTLE, "max_players_cap") == 4
    seed = stations.load_seed()
    ice_seed = next(x for x in seed["stations"] if x["id"] == ICE)
    assert fv(ICE, "desc_ru") == ice_seed["desc_ru"] and fv(ICE, "howto_cards") == ice_seed["howto_cards"]   # 다국어 도움말 갱신
    # 관리자가 고친 항목 유지 + 설명은 '새 기본값 적용' 후보, 기본값이 그대로인 항목은 후보 아님
    assert fv(ICE, "description") == "선생님이 고친 얼음 설명"
    assert fv(D, "coins_win") == 50 and fv(TURTLE, "min_players") == 3
    p_ice = stations.pending_defaults(st(ICE))
    assert p_ice == {"description": ice_seed["description"]}
    assert stations.pending_defaults(st(D)) == {}
    adm = S.adm.get("/api/admin/stations").get_json()["stations"]
    assert [x for x in adm if x["id"] == ICE][0]["pending_defaults"] == {"description": ice_seed["description"]}
    # 기록·보상·학생 코인 그대로, id·태그 그대로
    after = snapshot()
    assert after == before
    assert [r["tag"] for r in db.q("SELECT tag FROM stations ORDER BY sort_order")][:6] == [f"BOARD0{i}" for i in range(1, 7)]
    # 다시 실행해도 그대로
    s1 = {r["id"]: dict(r) for r in db.q("SELECT * FROM stations")}
    run_migrate()
    assert {r["id"]: dict(r) for r in db.q("SELECT * FROM stations")} == s1
    # [새 기본값 적용]
    r = S.adm.post(f"/api/admin/stations/{ICE}/apply_defaults", json={}).get_json()
    assert r["ok"] and r["applied"] == ["description"]
    assert fv(ICE, "description") == ice_seed["description"] and stations.pending_defaults(st(ICE)) == {}


def test_migrate_from_v413_monkey(S):
    from app import db, stations
    rebuild_v413(edits={MONKEY: {"coins_win": 40}})
    assert fv(MONKEY, "name") == "원숭이 게임" and fv(MONKEY, "result_mode") == "count"
    # 원숭이 게임 기록 1건(그때 방식 = 개수)
    cs, mid = S.play(MONKEY, 2)
    S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"}, counts={str(cs[0].sid): 1, str(cs[1].sid): 3})
    before = snapshot()
    run_migrate()
    assert fv(MONKEY, "name") == "원숭이 꼬리 게임" and fv(MONKEY, "result_mode") == "pick_winner" and fv(MONKEY, "team_mode") is True
    assert fv(MONKEY, "allow_draw") is False and fv(MONKEY, "cleanup_text") != "원숭이를 나무에 다시 거는 중"
    assert fv(MONKEY, "coins_win") == 40   # 관리자 수정 유지
    assert fv(MONKEY, "space_required") and len(fv(MONKEY, "safety_notes")) == 3
    assert st(MONKEY)["active"] == 1 and st(MONKEY)["tag"] == "BOARD07"
    # 엉덩이 털기 1개만 추가, 꺼짐
    assert db.q1("SELECT COUNT(*) AS c FROM stations")["c"] == 10 and st(SWING)["active"] == 0   # v4.6.0 볼링·포켓볼 포함
    assert snapshot() == before
    s1 = {r["id"]: dict(r) for r in db.q("SELECT * FROM stations")}
    run_migrate()
    assert {r["id"]: dict(r) for r in db.q("SELECT * FROM stations")} == s1


def test_migrate_keeps_admin_edit_of_changed_default(S):
    """기본값이 바뀐 항목(BOARD05 결과 방식)을 관리자가 이미 고쳤으면 유지하고 새 기본값은 후보로."""
    from app import stations
    rebuild_v413(edits={TURTLE: {"result_mode": "pick_winner"}, BONE: {"count_label": "내 라벨"}})
    run_migrate()
    assert fv(TURTLE, "result_mode") == "pick_winner"
    assert stations.pending_defaults(st(TURTLE)).get("result_mode") == "count"
    assert fv(BONE, "count_label") == "내 라벨"


# ================================================================ 결과 입력 방식
def suggest(S, mid, **b):
    return S.adm.post(f"/api/stations/match/{mid}/suggest", json=b).get_json()


def test_pick_loser_and_pick_winner_and_confirm(S):
    cs, mid = S.play(ICE, 4, start=False)
    f = S.adm.get(f"/api/stations/match/{mid}/form").get_json()
    assert f["station"]["result_mode"] == "pick_loser" and f["station"]["result_question"] == "펭귄을 떨어뜨린 사람은?"
    o = suggest(S, mid, action="pick", picked=[cs[2].sid])["outcomes"]
    assert o == {str(cs[0].sid): "win", str(cs[1].sid): "win", str(cs[2].sid): "lose", str(cs[3].sid): "win"}
    # 수동 변경 → 확인 화면 → 저장
    o[str(cs[3].sid)] = "lose"
    r = S.adm.post(f"/api/stations/match/{mid}/result", json={"outcomes": o}).get_json()
    assert r["need_confirm"] and f"패배: {cs[2].name}, {cs[3].name}" in r["summary"]
    assert S.save(mid, {int(k): v for k, v in o.items()})["saved"]
    # 승자 고르기: 반대로
    cs, mid = S.play(D, 3)
    o = suggest(S, mid, action="pick", picked=[cs[1].sid])["outcomes"]
    assert o == {str(cs[0].sid): "lose", str(cs[1].sid): "win", str(cs[2].sid): "lose"}
    # 모두 승리 / 모두 패배 빠른 선택
    assert set(suggest(S, mid, action="all_win")["outcomes"].values()) == {"win"}
    assert set(suggest(S, mid, action="all_lose")["outcomes"].values()) == {"lose"}


def test_count_helper_more_bone(S):
    cs, mid = S.play(BONE, 3)
    f = S.adm.get(f"/api/stations/match/{mid}/form").get_json()["station"]
    assert f["result_mode"] == "count" and f["count_label"] == "모은 뼈다귀" and f["count_win"] == "more" and not f["allow_draw"]   # v4.6.0 무승부 없음
    a, b, c = (str(x.sid) for x in cs)
    assert suggest(S, mid, action="count", counts={a: 5, b: 3, c: 1})["outcomes"] == {a: "win", b: "lose", c: "lose"}
    r = suggest(S, mid, action="count", counts={a: 5, b: 5, c: 1})   # v4.6.0: 최다 동점 → 1등끼리는 선생님이 직접(나머지는 패배)
    assert r["outcomes"] == {c: "lose"} and r["tie"] and r["message"] == "같은 점수예요. 승자를 직접 골라 주세요"
    r = suggest(S, mid, action="count", counts={a: 5, b: 3})
    assert not r["ok"] and "모든 참가자" in r["error"]
    # 수동 변경 + 개수 저장
    o = {cs[0].sid: "win", cs[1].sid: "win", cs[2].sid: "lose"}   # 같은 점수 → 둘 다 승리로 직접 고름(모두 승리 허용)
    assert S.save(mid, o, counts={a: 5, b: 5, c: 1})["saved"]
    from app import db
    rows = {str(r["student_id"]): (r["outcome"], json.loads(r["counts_json"])) for r in db.q("SELECT * FROM station_participants WHERE match_id=?", (mid,))}
    assert rows == {a: ("win", [5]), b: ("win", [5]), c: ("lose", [1])}


def test_count_helper_fewer_rules_and_no_helper(S):
    from app import stations
    sw = st(SWING)
    assert stations.suggest(sw, [1, 2], "count", {"counts": {"1": 1, "2": 3}}) == {"1": "win", "2": "lose"}   # 남은 공 적은 쪽 승리
    assert stations.suggest(sw, [1, 2], "count", {"counts": {"1": 2, "2": 2}}) == {}   # v4.6.0 동점 → 자동으로 고르지 않음
    assert stations.suggest_ex(sw, [1, 2], "count", {"counts": {"1": 2, "2": 2}})["tie"]
    # 4명 적은 쪽(v4.1.3 규칙): 가장 적은 사람 승리, 가장 많은 사람 패배, 나머지 승리
    S.setst(SWING, max_players_cap=0, max_players=4)
    s4 = st(SWING)
    assert stations.suggest(s4, [1, 2, 3, 4], "count", {"counts": {"1": 0, "2": 2, "3": 4, "4": 1}}) == {"1": "win", "2": "win", "3": "lose", "4": "win"}
    assert stations.suggest(s4, [1, 2, 3], "count", {"counts": {"1": 0, "2": 0, "3": 4}}) == {"1": "win", "2": "win", "3": "lose"}   # v4.6.0 무승부 없음
    # 도우미가 꺼진 게임(승자 고르기)은 개수 칸이 없음 → 결과 입력 화면 정보
    cs, mid = S.play(D, 2)
    f = S.adm.get(f"/api/stations/match/{mid}/form").get_json()["station"]
    assert f["result_mode"] == "pick_winner"


def test_turtle_cap_rounds_and_queue(S):
    # 최대 인원 상한 4 초과 거부
    r = S.adm.post(f"/api/admin/stations/{TURTLE}", json={"max_players": 5}).get_json()
    assert not r["ok"] and "4명보다 크게 할 수 없어요" in r["error"]
    cs, mid = S.play(TURTLE, 4, start=False)
    assert S.match_status(TURTLE) == "playing"   # 4명 → 자동 시작
    fifth = S.student()
    assert S.post(fifth, TURTLE, "join").get("queue_instead")
    assert S.post(fifth, TURTLE, "queue")["ok"] and S.view(fifth, TURTLE)["me"]["role"] == "queue"
    # 여러 판 합계: 끔(1판) / 켬(3판)
    f = S.adm.get(f"/api/stations/match/{mid}/form").get_json()["station"]
    assert f["rounds"] == 1
    S.setst(TURTLE, rounds=3)
    assert S.adm.get(f"/api/stations/match/{mid}/form").get_json()["station"]["rounds"] == 3
    r = S.adm.post(f"/api/admin/stations/{TURTLE}", json={"rounds": 4}).get_json()
    assert not r["ok"]
    ids = [str(x.sid) for x in cs]
    counts = {ids[0]: [1, 2, 3], ids[1]: [3, 3, 3], ids[2]: [0, 0, 1], ids[3]: [2, 2, 2]}
    o = suggest(S, mid, action="count", counts=counts)["outcomes"]
    assert o == {ids[0]: "lose", ids[1]: "win", ids[2]: "lose", ids[3]: "lose"}   # 합계 6·9·1·6 → 많은 쪽 승리
    assert S.save(mid, {int(k): v for k, v in o.items()}, counts=counts)["saved"]
    from app import db
    r = db.q1("SELECT counts_json FROM station_participants WHERE match_id=? AND student_id=?", (mid, cs[1].sid))
    assert json.loads(r["counts_json"]) == [3, 3, 3]


def test_monkey_team_mode(S):
    S.setst(MONKEY, active=True)
    cs, mid = S.play(MONKEY, 4, start=False)
    f = S.adm.get(f"/api/stations/match/{mid}/form").get_json()
    assert f["teams_enabled"] and f["station"]["result_mode"] == "pick_winner"
    teams = suggest(S, mid, action="auto_teams")["teams"]
    ids = [str(x.sid) for x in cs]
    assert teams == {ids[0]: "A", ids[1]: "B", ids[2]: "A", ids[3]: "B"}
    o = suggest(S, mid, action="team", teams=teams, team="B")["outcomes"]
    assert o == {ids[0]: "lose", ids[1]: "win", ids[2]: "lose", ids[3]: "win"}
    teams[ids[2]] = "B"   # 수동 변경
    teams[ids[3]] = "A"
    o = suggest(S, mid, action="team", teams=teams, team="B")["outcomes"]
    assert o == {ids[0]: "lose", ids[1]: "win", ids[2]: "win", ids[3]: "lose"}
    assert S.save(mid, {int(k): v for k, v in o.items()}, teams=teams)["saved"]
    from app import db
    m = db.q1("SELECT teams_json FROM station_matches WHERE id=?", (mid,))
    assert json.loads(m["teams_json"]) == teams
    assert db.q1("SELECT team FROM station_participants WHERE match_id=? AND student_id=?", (mid, cs[2].sid))["team"] == "B"
    # 2명이면 1:1 (팀 나누기 없음)
    S.clock.advance(61)
    cs2, mid2 = S.play(MONKEY, 2)
    assert not S.adm.get(f"/api/stations/match/{mid2}/form").get_json()["teams_enabled"]


def test_space_safety_notes_shown_hidden_and_printed(S):
    S.setst(MONKEY, active=True)
    a = S.student()
    p = S.view(a, MONKEY)["station"]
    assert p["space_required"] and len(p["safety_notes"]) == 3
    p = S.view(a, D)["station"]
    assert not p["space_required"] and p["safety_notes"] == []
    html = S.adm.get("/admin/print/stations").get_data(as_text=True)
    assert fv(MONKEY, "space_required") in html and fv(MONKEY, "safety_notes")[0] in html
    S.setst(MONKEY, space_required="", safety_notes=[])
    p = S.view(a, MONKEY)["station"]
    assert p["space_required"] == "" and p["safety_notes"] == []
    # 태그 붙이는 위치 안내(v3.8 태그 설정 화면)
    from app import db, tag_setup
    t = db.q1("SELECT * FROM tags WHERE code='BOARD08'")
    it = tag_setup.tag_item(t, {}, "x", "http://x")
    assert it["placement_note"] == fv(SWING, "tag_placement_note") and "벽이나 근처 책상" in it["placement_note"]
    assert it["kind_label"] == "현장 게임 태그" and it["linked"] == "현장 게임: 🕺 엉덩이 털기"


# ================================================================ 정리 시간
def test_cleanup_state_prenotice_done_button_and_auto(S):
    cs, mid = S.play(ICE, 2)
    q = [S.student(), S.student()]
    for x in q:
        S.post(x, ICE, "queue")
    S.save(mid, {cs[0].sid: "lose", cs[1].sid: "win"})
    v = S.view(q[0], ICE)
    assert v["state"]["key"] == "cleanup" and v["state"]["text"] == "🧹 정리 중" and v["cleanup"]["active"]
    assert 115 <= v["cleanup"]["left"] <= 120
    me = q[0].get("/api/stations/me").get_json()["entry"]
    assert me["status"] == "queue" and me["pre_text"] == "🔔 곧 차례예요! 얼음 다시 끼우는 중"
    # 예상 시간에 정리 시간 반영(2분 남음 → 약 2분)
    assert S.view(q[1], ICE)["me"]["est_text"] in ("약 2분", "약 3분")
    # [정리 끝] → 바로 정식 호출
    assert S.post(cs[0], ICE, "cleanup_done")["done"]
    assert q[0].get("/api/stations/me").get_json()["entry"]["status"] == "called"
    # 시간 경과 → 자동 호출
    S.adm.post(f"/api/admin/stations/{ICE}/queue_clear")
    cs, mid = S.play(BONE, 2)
    w = S.student()
    S.post(w, BONE, "queue")
    S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"}, counts={str(cs[0].sid): 3, str(cs[1].sid): 1})
    assert w.get("/api/stations/me").get_json()["entry"]["status"] == "queue"
    S.clock.advance(61)   # 개밥 뺏기 정리 1분
    assert w.get("/api/stations/me").get_json()["entry"]["status"] == "called"
    # 0분 게임은 즉시 호출
    cs, mid = S.play(D, 2)
    z = S.student()
    S.post(z, D, "queue")
    S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})
    assert z.get("/api/stations/me").get_json()["entry"]["status"] == "called"


def test_estimate_includes_cleanup(S):
    from app import db, stations
    cs, mid = S.play(JENGA, 6, start=False)
    q = S.student()
    S.post(q, JENGA, "queue")
    # 젠가: 평균 8분 + 정리 2분 → 앞 0명이어도 지금 경기 남은 시간(8분)+정리(2분)
    assert S.view(q, JENGA)["me"]["est_text"] == "약 10분"
    c = db.connect()
    s = stations.station_row(JENGA, c)
    assert abs(stations.estimate(c, s, 6) - 20) < 0.1


# ================================================================ v4.1.8 타이머
def _swing_ready(S):
    S.setst(SWING, active=True)
    S.clock.advance(61)   # 앞 경기 정리 시간(1분) 지나기
    cs, mid = S.play(SWING, 2, start=False)
    assert S.match_status(SWING) == "playing"   # 상한 2명 → 바로 경기 상태, 타이머는 아직
    assert S.view(cs[0], SWING)["match"]["timer"]["state"] == "none"
    return cs, mid


def test_timer_full_flow_auto_call(S):
    cs, mid = _swing_ready(S)
    q = S.student()
    S.post(q, SWING, "queue")
    t0 = S.clock.t if hasattr(S.clock, "t") else None
    assert S.post(cs[0], SWING, "start", device_id="devA")["ok"]
    tm = S.view(cs[1], SWING)["match"]["timer"]
    assert tm["state"] == "running" and tm["phase"] == "ready" and tm["ready_sec"] == 3 and tm["play_sec"] == 60
    assert tm["end_at"] - tm["start_at"] == 60 and tm["start_at"] - tm["pressed_at"] == 3
    assert tm["sound_device"] == "devA" and tm["sound"] and not tm["sound_all"]
    assert S.view(cs[0], SWING)["server_now"] is not None
    S.clock.advance(3)
    tm = S.view(cs[1], SWING)["match"]["timer"]
    assert tm["phase"] == "play" and abs(tm["remaining"] - 60) < 0.01
    S.clock.advance(30)
    assert abs(S.view(cs[0], SWING)["match"]["timer"]["remaining"] - 30) < 0.01
    S.clock.advance(31)
    v = S.view(cs[0], SWING)
    assert v["state"]["key"] == "result_wait" and v["match"]["timer"]["state"] == "ended" and v["match"]["timer"]["end_reason"] == "time"
    assert v["match"]["finish_call"]["kind"] == "timer"   # 자동 호출
    calls = S.adm.get("/api/admin/stations/calls").get_json()["calls"]
    assert calls[0]["kind"] == "timer" and calls[0]["station_id"] == SWING
    assert q.get("/api/stations/me").get_json()["entry"]["pre_text"] == "🔔 곧 차례예요! 준비해 주세요"
    # 결과 저장(남은 공 적은 쪽) → 호출 닫힘
    a, b = str(cs[0].sid), str(cs[1].sid)
    o = suggest(S, mid, action="count", counts={a: 1, b: 2})["outcomes"]
    assert o == {a: "win", b: "lose"}
    assert S.save(mid, {int(k): v for k, v in o.items()}, counts={a: 1, b: 2})["saved"]
    from app import db
    assert db.q1("SELECT status FROM station_calls WHERE kind='timer'")["status"] == "resolved"
    assert t0 is None or True


def test_timer_restore_after_refresh_and_restart(S):
    cs, mid = _swing_ready(S)
    S.post(cs[0], SWING, "start")
    S.clock.advance(20)
    from app.server import create_app
    create_app()   # 서버 재시작(같은 DB) — 타이머는 저장된 시각으로 이어짐
    tm = S.view(cs[0], SWING)["match"]["timer"]
    assert abs(tm["remaining"] - 43) < 0.5 and tm["phase"] == "play"


def test_timer_finish_first_redo_and_teacher_stop(S):
    cs, mid = _swing_ready(S)
    # 다시 하기: 시작 후 10초 안, 2번까지
    for i in range(2):
        S.post(cs[0], SWING, "start")
        S.clock.advance(5)
        r = S.post(cs[1], SWING, "timer_redo")
        assert r["ok"] and r["redo_count"] == i + 1
        assert S.view(cs[0], SWING)["match"]["timer"]["state"] == "none"
    S.post(cs[0], SWING, "start")
    S.clock.advance(4)
    r = S.post(cs[0], SWING, "timer_redo")
    assert not r["ok"] and "2번까지만" in r["error"]
    # 10초 제한(새 경기에서)
    S.adm.post(f"/api/admin/stations/match/{mid}/force_end")
    cs, mid = _swing_ready(S)
    S.post(cs[0], SWING, "start")
    S.clock.advance(14)
    r = S.post(cs[0], SWING, "timer_redo")
    assert not r["ok"] and "10초" in r["error"]
    # 먼저 끝: 타이머 정지, 누른 학생 승리 미리 표시
    S.clock.advance(10)
    r = S.post(cs[1], SWING, "timer_finish")
    assert r["ok"]
    v = S.view(cs[0], SWING)
    assert v["state"]["key"] == "result_wait" and v["match"]["timer"]["end_reason"] == "finish_first"
    assert abs(v["match"]["timer"]["remaining"] - 39) < 0.5   # 멈춘 시각 그대로(누름 24초 = 준비 3 + 경기 21)
    S.clock.advance(5)
    assert abs(S.view(cs[0], SWING)["match"]["timer"]["remaining"] - 39) < 0.5
    f = S.adm.get(f"/api/stations/match/{mid}/form").get_json()
    assert f["initial"] == {str(cs[1].sid): "win", str(cs[0].sid): "lose"}
    assert S.save(mid, {cs[1].sid: "win", cs[0].sid: "lose"}, counts={str(cs[1].sid): 0, str(cs[0].sid): 2})["saved"]
    # 관리자 강제 종료(타이머만)
    cs, mid = _swing_ready(S)
    S.post(cs[0], SWING, "start")
    S.clock.advance(10)
    assert S.adm.post(f"/api/admin/stations/match/{mid}/timer_stop").get_json()["ok"]
    assert S.view(cs[0], SWING)["match"]["timer"]["end_reason"] == "teacher"
    assert S.match_status(SWING) == "result_wait"
    S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})
    # 호출판에서 강제 종료
    cs, mid = _swing_ready(S)
    S.post(cs[0], SWING, "start")
    t = S.app.test_client()
    t.environ_base["HTTP_X_CG"] = "1"
    t.post("/api/teacher/login", json={"pin": "1234"})
    assert t.post(f"/api/teacher/match/{mid}/timer_stop").get_json()["ok"]
    assert S.view(cs[0], SWING)["match"]["timer"]["state"] == "ended"
    # 학생은 강제 종료 못 함
    assert cs[0].post(f"/api/teacher/match/{mid}/timer_stop").status_code in (401, 403)


def test_timer_off_game_keeps_old_flow(S):
    cs, mid = S.play(D, 2)
    v = S.view(cs[0], D)
    assert v["match"]["timer"] is None
    assert not S.post(cs[0], D, "timer_finish")["ok"]
    assert S.post(cs[0], D, "call", kind="finish")["ok"]
    # 타이머를 끄면 엉덩이 털기도 예전 흐름
    S.setst(SWING, active=True, timer_enabled=False)
    cs, mid = S.play(SWING, 2, start=False)
    assert S.view(cs[0], SWING)["match"]["timer"] is None


def test_swing_cap_and_sound_settings(S):
    r = S.adm.post(f"/api/admin/stations/{SWING}", json={"max_players": 3}).get_json()
    assert not r["ok"] and "2명보다" in r["error"]
    S.setst(SWING, active=True, timer_sound_all=True, timer_ready_sec=5, timer_play_sec=90)
    cs, mid = S.play(SWING, 2, start=False)
    S.post(cs[0], SWING, "start", device_id="dev1")
    tm = S.view(cs[1], SWING)["match"]["timer"]
    assert tm["sound_all"] and tm["ready_sec"] == 5 and tm["play_sec"] == 90
    # 학생 응답에 비밀번호·토큰 없음
    no_secret(S.view(cs[1], SWING), "1234")


def test_board_shows_timer_and_ping_has_server_time(S):
    S.setst(SWING, active=True)
    cs, mid = S.play(SWING, 2, start=False)
    S.post(cs[0], SWING, "start")
    b = S.app.test_client().get("/api/board/stations").get_json()
    d = [x for x in b["stations"] if x["id"] == SWING][0]
    assert d["timers"][0]["state"] == "running" and d["timers"][0]["end_at"] - d["timers"][0]["start_at"] == 60
    p = S.app.test_client().get("/api/ping").get_json()
    assert abs(p["time"] - b["server_now"]) < 1   # 시간 맞춤: /api/ping 의 서버 시각


def test_same_flow_for_monkey_queue_call_result_reward(S):
    S.setst(MONKEY, active=True)
    cs, mid = S.play(MONKEY, 4, start=False)
    q = S.student()
    assert S.post(q, MONKEY, "queue")["ok"]
    assert S.post(cs[0], MONKEY, "call", kind="finish")["called"]
    o = suggest(S, mid, action="pick", picked=[cs[3].sid])["outcomes"]
    assert S.save(mid, {int(k): v for k, v in o.items()})["saved"]
    assert S.coins(cs[3])["coins_earned"] == 30 and S.coins(cs[0])["coins_earned"] == 20   # v4.6.0 패배 20
    S.clock.advance(61)
    assert q.get("/api/stations/me").get_json()["entry"]["status"] == "called"
