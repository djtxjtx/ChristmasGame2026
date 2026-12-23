"""v4.10.0 보드게임 합치기·2명 자동 매칭·게임별 관리자 화면·반복 횟수."""
import json
import os

import pytest

from conftest import admin_client
from st_helpers import Ctx

NEW_SETUP = True   # conftest: 새 구성(데이터 파일 적용)으로 시작
OLD = ["st_jenga", "st_ice", "st_bone", "st_turtle"]
SOLO = ["st_darts", "st_stick", "st_bowling", "st_pool"]      # 한 번에 한 명
MID = "v4.10.0-onsite"
ONE_TAG = "v4.10.1-board"
SPLIT = "v4.10.2-staff"


@pytest.fixture()
def B(env, monkeypatch):
    app, clock = env
    from app import db, event_state, helpreq
    monkeypatch.setattr(helpreq, "_clock", clock)
    monkeypatch.setattr(event_state, "_clock", clock)
    db.set_setting("station_win_mult", 3)
    with db.tx() as c:   # conftest 가 0 으로 돌린 게임별 보상을 실제 표 값으로
        c.execute("UPDATE stations SET reward_base=CASE WHEN id IN ('st_monkey','st_swing') THEN 40 WHEN id='st_board' THEN 80 ELSE 20 END")
    return Ctx(app, clock, admin_client(app))


def scan(c, code):
    r = c.get("/t/" + code)
    assert r.status_code == 302, r.data
    return r.headers["Location"]


def board(B, sid="st_board", client=None):
    d = (client or B.adm).get("/api/manage/" + sid).get_json()
    assert d["ok"], d
    return d


def act(B, action, sid="st_board", client=None, **kw):
    r = (client or B.adm).post(f"/api/manage/{sid}/{action}", json=kw)
    return r.get_json()


def ledger_ok():
    from app import db
    for s in db.q("SELECT id, coins_earned FROM students"):
        assert db.q1("SELECT COALESCE(SUM(delta),0) AS n FROM coin_ledger WHERE student_id=? AND kind<>'market'", (s["id"],))["n"] == s["coins_earned"]


def names(team):
    return [p["name"] for p in team["people"]]


# ---------------------------------------------------------------- 데이터 파일
def _old_app(db, monkeypatch, with_491):
    """합치기 전 DB 로 되돌린다: 새 게임 없음, 예전 네 게임 켜짐, (with_491=False 면) 포인트 표도 적용 전."""
    done = db.get_setting("data_migrations_done")
    done.pop(MID)
    done.pop(ONE_TAG)
    done.pop(SPLIT)
    with db.tx() as c:
        for r in c.execute("SELECT code, saved_json FROM tag_aliases").fetchall():   # 하나로 합치기 전 태그 줄
            old = json.loads(r["saved_json"])
            c.execute(f"INSERT INTO tags({','.join(old)}) VALUES({','.join('?' * len(old))})", list(old.values()))
        c.execute("DELETE FROM tag_aliases")
        c.execute("DELETE FROM stations WHERE id='st_board'")
        for i, sid in enumerate(OLD):
            c.execute("UPDATE stations SET active=1, archived=0 WHERE id=?", (sid,))
        for code, sid in (("BOARD03", "st_ice"), ("BOARD04", "st_bone"), ("BOARD05", "st_turtle"), ("BOARD06", "st_jenga")):
            c.execute("UPDATE tags SET game_id=? WHERE code=?", (sid, code))
        c.execute("UPDATE staff_members SET stations_json=? WHERE seed_no=7", (json.dumps(["st_pool"] + OLD),))
        c.execute("DELETE FROM staff_members WHERE role='포켓볼 담당'")
        c.execute("UPDATE stations SET auto_match=0, min_players=2, max_players=4, sets=1, reward_limit=2")
        c.execute("UPDATE games SET reward_limit=1, stop_at_limit=0")
        if not with_491:
            done.pop("v4.9.1-rewards")
            c.execute("UPDATE stations SET reward_base=0")
    db.set_setting("data_migrations_done", done)
    db.set_setting("station_win_mult", 3 if with_491 else 1.5)


@pytest.mark.parametrize("with_491", [True, False])   # v4.9.1 을 먼저 배포했거나 건너뛰고 바로 새 버전
def test_upgrade_keeps_records_and_closes_open_games(env, monkeypatch, with_491):
    app, clock = env
    from app import bootstrap, db, stations
    _old_app(db, monkeypatch, with_491)
    if with_491:
        with db.tx() as c:
            c.execute("UPDATE stations SET reward_base=CASE WHEN id IN ('st_monkey','st_swing') THEN 40 WHEN id='st_board' THEN 80 ELSE 20 END")
    db.set_setting("mode", "free")
    B = Ctx(app, clock, admin_client(app))
    cs, mid = B.play("st_jenga")
    assert B.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})["ok"]
    stuck, _ = B.play("st_ice")                          # 업데이트할 때 열려 있던 경기
    waiter = B.student()
    assert B.post(waiter, "st_ice", "queue")["ok"]
    keep = {t: [tuple(r) for r in db.q(f"SELECT * FROM {t}")] for t in ("students", "coin_ledger", "station_participants", "completions")}
    bootstrap.init_all(backup=False)

    assert keep == {t: [tuple(r) for r in db.q(f"SELECT * FROM {t}")] for t in keep}
    s = stations.station_row("st_board")
    assert s["active"] and (s["min_players"], s["max_players"]) == (2, 2) and s["name"] == "보드게임" and "빙고" in s["subtitle"]
    assert (stations.reward_coins(s, "win"), stations.reward_coins(s, "lose")) == (240, 80)
    for sid in OLD:
        assert stations.station_row(sid)["archived"]
    assert {r["code"] for r in db.q("SELECT code FROM tags WHERE game_id='st_board' AND active=1")} == {"BOARD03"}
    assert stations.station_row("st_board")["tag"] == "BOARD03"
    assert json.loads(db.q1("SELECT stations_json FROM staff_members WHERE seed_no=7")["stations_json"]) == ["st_board"]
    assert [json.loads(r["stations_json"]) for r in db.q("SELECT * FROM staff_members WHERE role='포켓볼 담당'")] == [["st_pool"]]
    for sid in SOLO + ["st_board", "st_swing", "st_monkey"]:
        x = stations.station_row(sid)
        assert x["reward_limit"] == 0 and x["auto_match"]
        n = 1 if sid in SOLO else 2
        assert (x["min_players"], x["max_players"], x["sets"]) == (n, n, 4 if sid == "st_board" else 1)
    m = stations.station_row("st_monkey")
    assert (stations.reward_coins(m, "win"), stations.reward_coins(m, "lose")) == (120, 40)
    assert {(r["reward_limit"], r["stop_at_limit"]) for r in db.q("SELECT * FROM games")} == {(3, 1)}
    # 열려 있던 경기·줄에 묶이지 않고 바로 새 보드게임에 참가
    assert "합쳐졌어요" in waiter.get("/api/stations/me").get_json()["notices"][0]["text"]
    assert scan(stuck[0], "BOARD03").endswith("joined=1") and scan(waiter, "BOARD06").endswith("joined=1")
    assert names(board(B)["playing"][0]) == [stuck[0].name, waiter.name]
    # 다시 켜도 한 번만 — 관리자가 고친 값 유지
    B.setst("st_darts", reward_limit=5)
    bootstrap.init_all(backup=False)
    assert stations.station_row("st_darts")["reward_limit"] == 5


# ---------------------------------------------------------------- 2명씩 자동 매칭
def test_scan_pairs_in_order_then_queue(B):
    kids = [B.student() for _ in range(9)]
    codes = ["BOARD03", "BOARD04", "BOARD05", "BOARD06"]      # 어느 태그를 찍어도 같은 순서
    for i, k in enumerate(kids[:8]):
        assert scan(k, codes[i % 4]).endswith("joined=1")
    assert scan(kids[0], "BOARD03") == "/station/st_board"     # 두 번 찍어도 그대로
    d = board(B)
    assert [names(t) for t in d["playing"]] == [[kids[i].name, kids[i + 1].name] for i in (0, 2, 4, 6)]
    assert [t["set_no"] for t in d["playing"]] == [1, 2, 3, 4]
    assert scan(kids[8], "BOARD03").endswith("queued=1")
    assert board(B)["queue"] == [kids[8].name]
    # 한 팀이 끝나면 줄 선 학생을 부르고, 태그를 다시 찍으면 짝을 기다린다
    t = d["playing"][0]
    r = act(B, "result", match_id=t["match_id"], outcomes={kids[0].sid: "win", kids[1].sid: "lose"})
    assert r["ok"], r
    assert r["waiting"][0]["coming"] == [kids[8].name]
    assert scan(kids[8], "BOARD05").endswith("arrived=1")
    assert names(board(B)["waiting"][0]) == [kids[8].name]
    assert scan(kids[0], "BOARD03").endswith("joined=1")       # 방금 한 학생이 또 할 수 있음
    assert [kids[8].name, kids[0].name] in [names(x) for x in board(B)["playing"]]
    assert B.coins(kids[0])["coins_earned"] == 240 and B.coins(kids[1])["coins_earned"] == 80


def test_pair_result_rules_and_auth(B):
    a, b = B.student(), B.student()
    scan(a, "BOARD03"), scan(b, "BOARD03")
    mid = board(B)["playing"][0]["match_id"]
    for bad in ({a.sid: "win", b.sid: "win"}, {a.sid: "win"}, {}, {a.sid: "draw", b.sid: "win"}, None):
        assert not act(B, "result", match_id=mid, outcomes=bad)["ok"]
    assert a.get("/api/manage/st_board").status_code == 401 and a.get("/manage/st_board").status_code == 403
    assert a.post("/api/manage/st_board/result", json={"match_id": mid, "outcomes": {a.sid: "win", b.sid: "lose"}}).status_code == 401
    assert not act(B, "result", sid="st_darts", match_id=mid, outcomes={a.sid: "win", b.sid: "lose"})["ok"]
    assert B.coins(a)["coins_earned"] == 0
    assert act(B, "result", match_id=mid, outcomes={a.sid: "win", b.sid: "lose"})["ok"]
    again = act(B, "result", match_id=mid, outcomes={a.sid: "lose", b.sid: "win"})
    assert not again["ok"] and "이미" in again["error"]
    assert (B.coins(a)["coins_earned"], B.coins(b)["coins_earned"]) == (240, 80)
    ledger_ok()


def test_staff_sees_only_own_board(B):
    from app import db
    rid = db.q1("SELECT id FROM staff_members WHERE seed_no=4")["id"]   # 다트 담당
    assert B.adm.post(f"/api/admin/staff/{rid}", json={"name": "박다트", "pin": "4826"}).get_json()["ok"]
    t = B.app.test_client()
    t.environ_base["HTTP_X_CG"] = "1"
    assert t.post("/api/staff/login", json={"pin": "4826"}).get_json()["ok"]
    k = B.student()
    scan(k, "BOARD01")
    d = board(B, "st_darts", t)
    assert not d["station"]["versus"] and names(d["playing"][0]) == [k.name]
    assert t.get("/api/manage/st_board").status_code == 403
    assert [b["id"] for b in t.get("/api/manage").get_json()["boards"]] == ["st_darts"]
    card = t.get("/api/staff/home").get_json()["cards"][0]
    assert card["auto_match"] and card["task"]["state"] == "playing" and not card["task"]["button"]
    assert act(B, "result", "st_darts", t, match_id=d["playing"][0]["match_id"], outcomes={k.sid: "win"})["ok"]
    assert db.q1("SELECT saved_by FROM station_matches ORDER BY id DESC")["saved_by"] == "담당 박다트"


# ---------------------------------------------------------------- 혼자 하는 현장 게임
@pytest.mark.parametrize("sid,code,win,lose", [("st_darts", "BOARD01", 60, 20), ("st_pool", "BOARD10", 60, 20)])
def test_solo_repeat_many_times(B, sid, code, win, lose):
    k = B.student()
    total = 0
    for i in range(6):
        assert scan(k, code).endswith("joined=1")
        m = board(B, sid)["playing"][0]
        o = "win" if i % 2 == 0 else "lose"
        assert act(B, "result", sid, match_id=m["match_id"], outcomes={k.sid: o})["ok"]
        total += win if o == "win" else lose
        assert B.coins(k)["coins_earned"] == total             # 계속 반복, 할 때마다 포인트
    assert len(board(B, sid)["recent"]) == 5
    ledger_ok()


# ---------------------------------------------------------------- 최근 5명 고치기
def test_change_recent_moves_points_and_stars(B):
    a, b = B.student(), B.student()
    scan(a, "BOARD03"), scan(b, "BOARD03")
    mid = board(B)["playing"][0]["match_id"]
    act(B, "result", match_id=mid, outcomes={a.sid: "win", b.sid: "lose"})
    a.post("/api/stations/me/seen", json={"result_match": mid})
    r = act(B, "change", match_id=mid, outcomes={a.sid: "lose", b.sid: "win"})
    assert r["ok"], r
    assert {p["name"]: (p["outcome"], p["coins"]) for p in r["recent"][0]["people"]} == {a.name: ("lose", 80), b.name: ("win", 240)}
    assert tuple(B.coins(a)) == (80, 1) and tuple(B.coins(b)) == (240, 3)
    assert a.get("/api/stations/me").get_json()["result"]["coins"] == 80    # 학생 휴대폰에도 고친 결과
    assert not act(B, "change", match_id=mid, outcomes={a.sid: "win", b.sid: "win"})["ok"]
    assert act(B, "change", match_id=mid, outcomes={a.sid: "win", b.sid: "lose"})["ok"]
    assert tuple(B.coins(a)) == (240, 3) and tuple(B.coins(b)) == (80, 1)
    # 고친 뒤 관리자 [결과 취소] 도 정확히 되돌아감
    assert B.adm.post(f"/api/admin/stations/match/{mid}/cancel_result", json={}).get_json()["ok"]
    assert tuple(B.coins(a)) == (0, 0) and tuple(B.coins(b)) == (0, 0)
    ledger_ok()


def test_change_only_last_five_and_not_when_spent(B):
    from app import db
    kids, mids = [B.student() for _ in range(6)], []
    for k in kids:
        scan(k, "BOARD01")
        m = board(B, "st_darts")["playing"][0]["match_id"]
        act(B, "result", "st_darts", match_id=m, outcomes={k.sid: "win"})
        mids.append(m)
        B.clock.advance(1)
    assert [r["match_id"] for r in board(B, "st_darts")["recent"]] == mids[:0:-1]
    r = act(B, "change", "st_darts", match_id=mids[0], outcomes={kids[0].sid: "lose"})
    assert not r["ok"] and B.coins(kids[0])["coins_earned"] == 60
    with db.tx() as c:   # 산타 마켓에서 이미 50 을 씀 → 40 을 돌려받을 수 없음
        c.execute("UPDATE students SET coins_spent=50 WHERE id=?", (kids[1].sid,))
    r = act(B, "change", "st_darts", match_id=mids[1], outcomes={kids[1].sid: "lose"})
    assert not r["ok"] and r["short"] and B.coins(kids[1])["coins_earned"] == 60
    assert board(B, "st_darts")["recent"][-1]["people"][0]["outcome"] == "win"


def test_change_recalculates_santa_bonus(B):
    from app import db, stations
    t = stations.now()
    with db.tx() as c:
        c.execute("INSERT INTO santa_runs(status,start_at,end_at,mult,targets_json,created_at) VALUES('on',?,?,2,?,?)",
                  (t - 10, t + 600, json.dumps({"game": True, "station": True}), t))
    k = B.student()
    scan(k, "BOARD01")
    mid = board(B, "st_darts")["playing"][0]["match_id"]
    act(B, "result", "st_darts", match_id=mid, outcomes={k.sid: "win"})
    assert B.coins(k)["coins_earned"] == 120
    for o, want in (("lose", 40), ("win", 120), ("lose", 40)):
        assert act(B, "change", "st_darts", match_id=mid, outcomes={k.sid: o})["ok"]
        assert B.coins(k)["coins_earned"] == want
    ledger_ok()


def test_cancel_and_pause(B):
    a, b = B.student(), B.student()
    scan(a, "BOARD03"), scan(b, "BOARD03")
    r = act(B, "cancel", match_id=board(B)["playing"][0]["match_id"])
    assert r["ok"] and not r["playing"] and not r["recent"] and B.coins(a)["coins_earned"] == 0
    assert act(B, "pause")["station"]["paused"]
    assert scan(a, "BOARD03") == "/station/st_board"
    assert not act(B, "reopen")["station"]["paused"]
    assert scan(a, "BOARD03").endswith("joined=1")


# ---------------------------------------------------------------- 미니게임 3번
def test_minigame_stops_after_three_successes(B):
    from app import db, play
    k = B.student()
    db.set_setting("mode", "free")
    g = play.active_games()[0]
    for done, ok in ((None, True), (1, True), (2, True), (3, False)):
        if done == 1:
            with db.tx() as c:
                c.execute("INSERT INTO completions(student_id,game_id,best_score,best_stars,plays,rewarded_plays,coins_total,completed,first_completed_at,last_at)"
                          " VALUES(?,?,1,1,9,1,10,1,1,1)", (k.sid, g["id"]))
        elif done:
            with db.tx() as c:
                c.execute("UPDATE completions SET rewarded_plays=? WHERE student_id=?", (done, k.sid))
        info = k.get(f"/api/play/{g['id']}/info").get_json()
        assert info["playable"] is ok, (done, info)
        r = k.post("/api/session/start", json={"game_id": g["id"]})
        assert r.get_json()["ok"] is ok
    assert "3번" in info["block_reason"]
    assert B.adm.post(f"/api/admin/games/{g['id']}", json={"stop_at_limit": False, "confirm": True}).get_json()["ok"]
    assert k.get(f"/api/play/{g['id']}/info").get_json()["playable"]


# ---------------------------------------------------------------- 시간을 재는 2명 게임(엉덩이 털기)도 관리자 화면
def test_timer_game_pairs_and_shows_timer(B):
    kids = [B.student() for _ in range(3)]
    assert scan(kids[0], "BOARD08").endswith("joined=1")
    assert board(B, "st_swing")["waiting"] and scan(kids[1], "BOARD08").endswith("joined=1")
    assert scan(kids[2], "BOARD08").endswith("queued=1")       # 공 통은 한 벌
    m = board(B, "st_swing")["playing"][0]
    assert names(m) == [kids[0].name, kids[1].name] and m["timer"] == "none"
    r = B.post(kids[0], "st_swing", "start", timer=True)
    assert r["ok"], r
    assert board(B, "st_swing")["playing"][0]["timer"] == "running"
    B.clock.advance(70)
    m = board(B, "st_swing")["playing"][0]
    assert m["timer"] == "ended" and m["called"]
    r = act(B, "result", "st_swing", match_id=m["match_id"], outcomes={kids[0].sid: "win", kids[1].sid: "lose"})
    assert r["ok"] and r["waiting"][0]["coming"] == [kids[2].name], r
    assert [B.coins(k)["coins_earned"] for k in kids] == [120, 40, 0]
    r = act(B, "change", "st_swing", match_id=m["match_id"], outcomes={kids[0].sid: "lose", kids[1].sid: "win"})
    assert r["ok"] and [B.coins(k)["coins_earned"] for k in kids] == [40, 120, 0]
    ledger_ok()


# ---------------------------------------------------------------- v4.10.1 태그도 하나로
def test_one_tag_everywhere_and_old_codes_open(B):
    from app import db
    rows = [t for t in B.adm.get("/api/admin/tags").get_json()["tags"] if t["game_id"] == "st_board"]
    assert [t["code"] for t in rows] == ["BOARD03"]
    d = B.adm.get("/api/admin/stations").get_json()
    assert [t["code"] for s in d["stations"] if s["id"] == "st_board" for t in s["tags"]] == ["BOARD03"]
    cards = B.adm.get("/admin/print/stations").data.decode()
    assert "BOARD03" in cards and "BOARD04" not in cards
    k = B.student()
    r = B.app.test_client().get("/t/BOARD05")                       # 로그인 전에 찍어도
    assert r.headers["Location"] == "/login?next=/t/BOARD03"
    assert scan(k, "board06").endswith("joined=1")
    assert db.q1("SELECT access_count AS n FROM tags WHERE code='BOARD03'")["n"] == 2
    # 예전 코드를 다른 게임에 다시 쓰면 그 게임이 열린다
    assert B.adm.post("/api/admin/stations/st_darts/tag", json={"code": "BOARD04"}).get_json()["ok"]
    assert scan(B.student(), "BOARD04").startswith("/station/st_darts")


def test_one_tag_keeps_the_one_in_use(B, monkeypatch):
    """이미 4.10.0 이 배포되어 네 줄이 있을 때: 확인한 태그를 남기고 위치·토큰을 잃지 않는다."""
    from app import bootstrap, db
    done = db.get_setting("data_migrations_done")
    done.pop(ONE_TAG)
    with db.tx() as c:
        for r in c.execute("SELECT saved_json FROM tag_aliases").fetchall():
            old = json.loads(r["saved_json"])
            c.execute(f"INSERT INTO tags({','.join(old)}) VALUES({','.join('?' * len(old))})", list(old.values()))
        c.execute("DELETE FROM tag_aliases")
        c.execute("UPDATE tags SET verified_at=5 WHERE code='BOARD05'")
        c.execute("UPDATE tags SET location='3층', require_token=1, token='abc' WHERE code='BOARD03'")
    db.set_setting("data_migrations_done", done)
    bootstrap.init_all(backup=False)
    t = db.q("SELECT * FROM tags WHERE game_id='st_board'")
    assert [(x["code"], x["location"], x["active"]) for x in t] == [("BOARD05", "3층", 1)]
    k = B.student()
    assert scan(k, "BOARD03?k=abc").endswith("joined=1")
    bootstrap.init_all(backup=False)
    assert len(db.q("SELECT 1 FROM tag_aliases")) == 3


# ---------------------------------------------------------------- v4.10.1 한 번에 한 명 / 두 명이 겨루기
@pytest.mark.parametrize("sid,code", [("st_darts", "BOARD01"), ("st_stick", "BOARD02"), ("st_bowling", "BOARD09"), ("st_pool", "BOARD10")])
def test_one_at_a_time_in_scan_order(B, sid, code):
    a, b, c = B.student(), B.student(), B.student()
    assert scan(a, code).endswith("joined=1")
    assert scan(b, code).endswith("queued=1") and scan(c, code).endswith("queued=1")
    d = board(B, sid)
    assert [names(m) for m in d["playing"]] == [[a.name]] and d["queue"] == [b.name, c.name]
    r = act(B, "result", sid, match_id=d["playing"][0]["match_id"], outcomes={a.sid: "lose"})
    assert not r["playing"] and r["waiting"][0]["coming"] == [b.name]      # 다음 한 명만 부른다
    assert scan(a, code).endswith("queued=1")                              # 새치기 없음
    assert scan(b, code).endswith("arrived=1")
    d = board(B, sid)
    assert [names(m) for m in d["playing"]] == [[b.name]] and d["queue"] == [c.name, a.name]


def test_monkey_is_two_player_match(B):
    a, b, c = B.student(), B.student(), B.student()
    assert scan(a, "BOARD07").endswith("joined=1") and not board(B, "st_monkey")["playing"]
    assert scan(b, "BOARD07").endswith("joined=1") and scan(c, "BOARD07").endswith("queued=1")
    d = board(B, "st_monkey")
    assert d["station"]["versus"] and names(d["playing"][0]) == [a.name, b.name]
    mid = d["playing"][0]["match_id"]
    assert not act(B, "result", "st_monkey", match_id=mid, outcomes={a.sid: "win", b.sid: "win"})["ok"]
    assert act(B, "result", "st_monkey", match_id=mid, outcomes={a.sid: "win", b.sid: "lose"})["ok"]
    assert (B.coins(a)["coins_earned"], B.coins(b)["coins_earned"]) == (120, 40)
    ledger_ok()


# ---------------------------------------------------------------- v4.10.2 보드게임 담당·포켓볼 담당 따로
def _duties(db):
    return [(r["name"], json.loads(r["stations_json"])) for r in db.q("SELECT * FROM staff_members ORDER BY no, id")
            if {"st_board", "st_pool"} & set(json.loads(r["stations_json"]))]


@pytest.mark.parametrize("extra,want", [
    (None, [("한보드", ["st_board"]), ("", ["st_pool"])]),                                      # 이름을 넣은 선생님은 보드게임, 포켓볼은 빈 자리
    (("이포켓", ["st_pool"]), [("한보드", ["st_board"]), ("이포켓", ["st_pool"])]),                # 이미 포켓볼 선생님을 추가함
    (("이보드", ["st_board"]), [("한보드", ["st_pool"]), ("이보드", ["st_board"])]),
])
def test_split_board_and_pool_staff(B, extra, want):
    from app import bootstrap, db
    rid = db.q1("SELECT id FROM staff_members WHERE seed_no=7")["id"]
    with db.tx() as c:
        c.execute("DELETE FROM staff_members WHERE role='포켓볼 담당'")
        c.execute("UPDATE staff_members SET role='테이블 게임 담당' WHERE id=?", (rid,))
    assert B.adm.post(f"/api/admin/staff/{rid}", json={"name": "한보드", "pin": "7391", "stations": ["st_pool", "st_board"]}).get_json()["ok"]
    if extra:
        assert B.adm.post("/api/admin/staff", json={"name": extra[0], "pin": "4826", "stations": extra[1]}).get_json()["ok"]
    t = B.app.test_client()
    t.environ_base["HTTP_X_CG"] = "1"
    assert t.post("/api/staff/login", json={"pin": "7391"}).get_json()["ok"]
    done = db.get_setting("data_migrations_done")
    done.pop(SPLIT)
    db.set_setting("data_migrations_done", done)
    n = len(db.q("SELECT 1 FROM staff_members"))
    bootstrap.init_all(backup=False)
    bootstrap.init_all(backup=False)
    assert _duties(db) == want
    assert len(db.q("SELECT 1 FROM staff_members")) == n + (0 if extra else 1)
    assert [b["id"] for b in t.get("/api/manage").get_json()["boards"]] == want[0][1]      # 로그인·비밀번호 그대로, 화면은 하나만
