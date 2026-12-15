"""v4.1 / v4.1.1 / v4.1.2 현장 보드게임 — 참가·줄 서기·차례 알림·선생님 비밀번호·결과 입력·보상·관리자·선생님 호출(백엔드).

실제 게임 테이블에서 여러 휴대폰으로 동시에 참가·알림·도착 확인하는 것은 이 테스트로 검증하지 않는다(미검증).
태그를 '찍는 것'은 /t/<코드> 로 접속하는 것으로 흉내 낸다. 시간은 conftest 의 시계(clock.advance)로 앞당긴다.
"""
import json
import threading

from st_helpers import S, Ctx, kname, no_secret  # noqa: F401

D = "st_darts"     # BOARD01: 2~4명, 승자 고르기, 정리 0분
J = "st_jenga"     # BOARD06: 2~6명, 패자 고르기, 정리 2분


# ================================================================ 초기 구성안
def test_fresh_install_seed(S):
    from app import db
    rows = db.q("SELECT * FROM stations ORDER BY sort_order")
    # v4.6.0: 볼링(BOARD09)·포켓볼(BOARD10) 추가 → 10개
    assert [r["tag"] for r in rows] == [f"BOARD{i:02d}" for i in range(1, 11)]
    assert all(r["active"] for r in rows)
    tags = db.q("SELECT * FROM tags WHERE kind='STATION' ORDER BY code")
    assert [t["code"] for t in tags] == [f"BOARD{i:02d}" for i in range(1, 11)] and all(t["active"] for t in tags)
    assert all(r["photos_json"] == "[]" for r in rows)   # 제품·쇼핑몰 사진 없음
    names = {r["id"]: r["name"] for r in rows}
    assert names["st_bone"] == "개밥 뺏기" and names["st_monkey"] == "원숭이 꼬리 게임" and names["st_swing"] == "엉덩이 털기"
    z = S.student().get("/api/stations/zone").get_json()
    assert len(z["stations"]) == 10 and z["stations"][0]["state_text"] == "🟢 바로 가능"
    # 다시 실행해도 중복 없음
    from app import stations
    stations.ensure(False)
    assert db.q1("SELECT COUNT(*) AS c FROM stations")["c"] == 10


# ================================================================ 참가 흐름
def test_join_start_min_players_and_auto_start(S):
    a, b, c, d = (S.student() for _ in range(4))
    assert S.post(a, D, "join")["ok"]
    v = S.view(a, D)
    assert v["me"]["role"] == "gather" and v["state"]["key"] == "gather" and v["state"]["text"] == "🟡 모집 중 (1/4명)"
    # 최소 인원 미달: 시작·결과 입력 불가
    r = S.post(a, D, "start")
    assert not r["ok"] and "2명 이상" in r["error"]
    mid = S.match_id(D)
    r = S.save(mid, {a.sid: "win"})
    assert not r["ok"] and "2명 이상" in r["error"]
    for x in (b, c):
        assert S.post(x, D, "join")["ok"]
    assert [p["name"] for p in S.view(b, D)["match"]["participants"]] == [a.name, b.name, c.name]   # 실시간 이름 목록
    assert S.post(d, D, "join")["ok"]   # 최대 인원 → 자동 시작
    assert S.match_status(D) == "playing"
    v = S.view(a, D)
    assert v["state"]["key"] == "playing" and v["match"]["started_at"]


def test_full_table_goes_to_queue_not_new_match(S):
    cs, mid = S.play(D, 4, start=False)
    assert S.match_status(D) == "playing"
    e = S.student()
    r = S.post(e, D, "join")
    assert not r["ok"] and r.get("queue_instead")
    v = S.view(e, D)
    assert not v["can_join"] and v["can_queue"]
    assert S.post(e, D, "queue")["ok"]
    v = S.view(e, D)
    assert v["me"]["role"] == "queue" and v["me"]["pos"] == 1
    from app import db
    assert db.q1("SELECT COUNT(*) AS c FROM station_matches WHERE station_id=? AND status IN ('gather','playing')", (D,))["c"] == 1


def test_cancel_and_switch_table(S):
    a, b = S.student(), S.student()
    S.post(a, D, "join")
    S.post(b, D, "join")
    assert S.post(a, D, "leave")["ok"]
    assert S.view(a, D)["me"]["role"] == "none"
    # 다른 테이블 참가: 확인 후 이전 대기 자동 취소
    r = S.post(b, J, "join")
    assert not r["ok"] and r["need_switch"] and "다트" in r["error"] and "바꿀까요" in r["error"]
    assert S.post(b, J, "join", confirm=True)["ok"]
    assert S.view(b, D)["me"]["role"] == "elsewhere"
    assert S.view(b, J)["me"]["role"] == "gather"
    assert S.match_status(D) == "cancelled"   # 모두 나가서 닫힘


def test_queue_switch_and_playing_student_cannot_queue(S):
    cs, mid = S.play(D, 2)
    r = S.post(cs[0], J, "queue")
    assert not r["ok"] and r.get("playing")
    # 줄 서기 → 다른 게임 줄로 바꾸기(확인)
    cs2, _ = S.play(J, 2)
    q = S.student()
    assert S.post(q, D, "queue")["ok"]
    r = S.post(q, J, "queue")
    assert not r["ok"] and r["need_switch"] and "줄에 서" in r["error"]
    assert S.post(q, J, "queue", confirm=True)["ok"]
    assert S.view(q, J)["me"]["role"] == "queue" and S.view(q, D)["me"]["role"] == "elsewhere"
    assert S.post(q, J, "leave")["ok"]
    assert S.view(q, J)["me"]["role"] == "none"


def test_sets_limit_concurrent_matches(S):
    S.play(D, 2)
    x, y = S.student(), S.student()
    assert S.post(x, D, "join").get("queue_instead")   # 1세트: 경기 중엔 두 번째 경기 불가
    S.setst(D, sets=2)
    assert S.post(x, D, "join")["ok"] and S.post(y, D, "join")["ok"]
    assert S.post(x, D, "start")["ok"]
    from app import db
    rows = db.q("SELECT set_no FROM station_matches WHERE station_id=? AND status='playing' ORDER BY set_no", (D,))
    assert [r["set_no"] for r in rows] == [1, 2]
    z = S.student()
    assert S.post(z, D, "join").get("queue_instead")


# ================================================================ 비밀번호
def test_pin_global_and_table_lock_and_token_expiry(S):
    cs, mid = S.play(D, 2)
    anon = S.app.test_client()
    anon.environ_base["HTTP_X_CG"] = "1"
    r = anon.post(f"/api/stations/match/{mid}/pin", json={"pin": "9999"}).get_json()
    assert not r["ok"] and r["error"] == "비밀번호가 맞지 않아요"
    r = cs[0].post(f"/api/stations/match/{mid}/pin", json={"pin": "1234"}).get_json()
    assert r["ok"] and r["expires_in"] == 120
    tok = r["token"]
    h = {"X-Result-Token": tok}
    f = cs[0].get(f"/api/stations/match/{mid}/form", headers=h).get_json()
    assert f["ok"] and len(f["participants"]) == 2
    # X-CG 없으면 거절, 다른 경기 토큰 거절
    nocg = S.app.test_client()
    assert nocg.get(f"/api/stations/match/{mid}/form", headers=h).status_code == 403
    # 2분 지나면 다시 잠김
    S.clock.advance(121)
    assert cs[0].get(f"/api/stations/match/{mid}/form", headers=h).status_code == 403
    # 테이블별 비밀번호: 그 테이블은 테이블 비밀번호만
    assert S.adm.post(f"/api/admin/stations/{D}/pin", json={"pin": "5678"}).get_json()["ok"]
    assert not cs[0].post(f"/api/stations/match/{mid}/pin", json={"pin": "1234"}).get_json()["ok"]
    assert cs[0].post(f"/api/stations/match/{mid}/pin", json={"pin": "5678"}).get_json()["ok"]
    # 5번 연속 오류 → 5분 잠금 + 관리자 경고
    for i in range(4):
        assert cs[0].post(f"/api/stations/match/{mid}/pin", json={"pin": "0000"}).get_json()["error"] == "비밀번호가 맞지 않아요"
    r = cs[0].post(f"/api/stations/match/{mid}/pin", json={"pin": "0000"})
    assert r.status_code == 429 and "잠겼" in r.get_json()["error"]
    assert cs[0].post(f"/api/stations/match/{mid}/pin", json={"pin": "5678"}).status_code == 429
    w = S.adm.get("/api/admin/stations/dashboard").get_json()["warnings"]
    assert any("BOARD01 비밀번호 오류 5회" in x["text"] for x in w)
    S.clock.advance(301)
    assert cs[0].post(f"/api/stations/match/{mid}/pin", json={"pin": "5678"}).get_json()["ok"]


def test_student_responses_never_contain_pin_hash_or_tokens(S):
    cs, mid = S.play(D, 2)
    t = S.app.test_client()
    t.environ_base["HTTP_X_CG"] = "1"
    assert t.post("/api/teacher/login", json={"pin": "1234"}).get_json()["ok"]
    teacher_tok = t.get_cookie("xmas_teacher").value
    tok = cs[0].post(f"/api/stations/match/{mid}/pin", json={"pin": "1234"}).get_json()["token"]
    S.post(cs[0], D, "call", kind="finish")
    for url in ("/api/stations/zone", "/api/stations/me", f"/api/stations/{D}", "/api/map", "/api/me/status"):
        d = cs[1].get(url).get_json()
        no_secret(d, "1234", teacher_tok, tok)
    no_secret(S.app.test_client().get("/api/board/stations").get_json(), "1234", teacher_tok, tok)
    # 인쇄 카드에 비밀번호 없음
    html = S.adm.get("/admin/print/stations").get_data(as_text=True)
    assert "1234" not in html and "pbkdf2" not in html and "다트" in html and "선생님 결과 입력" in html


# ================================================================ 결과 입력·보상
def test_result_multi_outcomes_confirm_and_idempotent(S):
    # v4.6.0: 무승부 없음(승리·패배만), 보상 = 기본 20 · 승리 20×1.5=30
    cs, mid = S.play(D, 4, start=False)
    a, b, c, d = cs
    before = [S.coins(x)["coins_earned"] for x in cs]
    # 미선택 → 저장 불가
    r = S.adm.post(f"/api/stations/match/{mid}/result", json={"outcomes": {str(a.sid): "win"}, "confirmed": True}).get_json()
    assert not r["ok"] and r.get("missing")
    outs = {a.sid: "win", b.sid: "win", c.sid: "lose", d.sid: "excluded"}
    r = S.adm.post(f"/api/stations/match/{mid}/result", json={"outcomes": {str(k): v for k, v in outs.items()}}).get_json()
    assert r["need_confirm"] and r["summary"] == f"승리: {a.name}, {b.name} / 패배: {c.name} / 제외: {d.name} — 저장할까요?"
    assert S.match_status(D) == "playing"
    r = S.save(mid, outs)
    assert r["ok"] and r["saved"]
    after = [S.coins(x)["coins_earned"] for x in cs]
    assert [x - y for x, y in zip(after, before)] == [30, 30, 20, 0]
    assert S.coins(a)["stars"] == 3 and S.coins(c)["stars"] == 1 and S.coins(d)["stars"] == 0
    r2 = S.save(mid, outs)   # 중복 저장 → 1회만 지급
    assert r2["ok"] and r2["duplicate"]
    assert [S.coins(x)["coins_earned"] for x in cs] == after
    from app import db
    assert db.q1("SELECT COUNT(*) AS c FROM coin_ledger WHERE kind='station'")["c"] == 3
    # 학생 결과 화면
    res = S.view(a, D)["result"]
    assert res["title"] == "🏆 승리!" and res["coin_line"] == "+30코인" and res["me"]["coins_earned"] == after[0]
    assert "rank_band" in res
    mr = a.get("/api/stations/me").get_json()["result"]   # 지도·게임 화면 결과 팝업
    assert mr["station_name"] == "다트" and mr["emoji"] == "🎯" and mr["title"] == "🏆 승리!"
    lose = S.play(D, 2)
    S.save(lose[1], {lose[0][0].sid: "win", lose[0][1].sid: "lose"})
    r = S.view(lose[0][1], D)["result"]
    assert r["title"] == "다음엔 이길 수 있어요!" and r["coin_line"] == "+20코인"
    # 결과 입력 뒤에는 참가 취소 불가
    assert not S.post(a, D, "leave")["ok"]


def test_draw_rejected_when_not_allowed(S):
    cs, mid = S.play(D, 2)
    r = S.save(mid, {cs[0].sid: "draw", cs[1].sid: "lose"})
    assert not r["ok"] and "무승부" in r["error"]


def test_reward_limit_practice_ranking_and_mission_option(S):
    a, b = S.student(), S.student()
    for i in range(3):
        for x in (a, b):
            S.post(x, D, "join")
        S.post(a, D, "start")
        r = S.save(S.match_id(D), {a.sid: "win", b.sid: "lose"})
        assert r["ok"]
    assert S.coins(a)["coins_earned"] == 60 and S.coins(b)["coins_earned"] == 40   # 보상 2회 제한(v4.6.0 패배 20)
    res = S.view(a, D)["result"]
    assert res["practice"] and res["note"] == "이 게임 보상은 모두 받았어요(연습 경기)" and res["coins"] == 0
    rk = a.get("/api/ranking").get_json()
    assert rk["rows"][0]["name"] == a.name and rk["rows"][0]["coins"] == 60
    # 미션 수 포함 옵션
    m0 = a.get("/api/map").get_json()["progress"]["total"]
    S.setst(D, count_mission=True)
    p = a.get("/api/map").get_json()["progress"]
    assert p["total"] == m0 + 1 and p["completed"] == 0   # 예전 경기는 옵션 켜기 전이라 미완료
    for x in (a, b):
        S.post(x, D, "join")
    S.post(a, D, "start")
    S.save(S.match_id(D), {a.sid: "lose", b.sid: "win"})   # 승패와 관계없이 완료
    assert a.get("/api/map").get_json()["progress"]["completed"] == 1
    S.setst(D, count_mission=False)
    assert a.get("/api/map").get_json()["progress"]["total"] == m0


def test_event_end_blocks_new_and_allows_result(S):
    cs, mid = S.play(D, 2)
    q = S.student()
    S.post(q, D, "queue")
    assert S.adm.post("/api/admin/event", json={"action": "end"}).get_json()["ok"]
    n = S.student()
    r = S.post(n, J, "join")
    assert not r["ok"] and r.get("event_ended")
    assert not S.post(n, J, "queue")["ok"]
    me = q.get("/api/stations/me").get_json()
    assert me["entry"] is None and any("줄이 닫혔어요" in x["text"] for x in me["notices"])
    r = S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})   # 진행 중 경기는 결과 입력만 허용
    assert r["ok"] and S.coins(cs[0])["coins_earned"] == 30


# ================================================================ 관리자: 결과 취소
def test_admin_cancel_result_within_30min(S):
    cs, mid = S.play(D, 2)
    S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})
    r = S.adm.post(f"/api/admin/stations/match/{mid}/cancel_result").get_json()
    assert r["ok"]
    assert S.coins(cs[0])["coins_earned"] == 0 and S.coins(cs[0])["stars"] == 0
    from app import db
    led = db.q("SELECT * FROM coin_ledger WHERE student_id=? ORDER BY id", (cs[0].sid,))
    assert [x["delta"] for x in led] == [30, -30] and led[-1]["memo"] == "현장 게임 결과 취소" and led[-1]["kind"] == "admin"
    assert db.q1("SELECT 1 AS x FROM admin_log WHERE action='station_result_cancel'")
    rec = S.adm.get("/api/admin/stations/records").get_json()["records"][0]
    assert rec["status"] == "result_cancelled"
    # 30분 지나면 불가
    cs2, mid2 = S.play(D, 2)
    S.save(mid2, {cs2[0].sid: "win", cs2[1].sid: "lose"})
    S.clock.advance(1801)
    r = S.adm.post(f"/api/admin/stations/match/{mid2}/cancel_result").get_json()
    assert not r["ok"] and "30분" in r["error"]


def test_admin_cancel_refused_when_coins_spent(S):
    cs, mid = S.play(D, 2)
    S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})
    from app import db
    with db.tx() as c:
        c.execute("UPDATE students SET coins_spent=25 WHERE id=?", (cs[0].sid,))
    r = S.adm.post(f"/api/admin/stations/match/{mid}/cancel_result").get_json()
    assert not r["ok"] and "되돌릴 수 없는" in r["error"] and cs[0].name in r["error"]
    assert S.coins(cs[0])["coins_earned"] == 30


# ================================================================ 줄 서기·예상 시간·차례 알림
def test_estimate_default_and_learned_average(S):
    from app import db
    cs, mid = S.play(D, 4, start=False)
    qs = [S.student() for _ in range(6)]
    for q in qs:
        assert S.post(q, D, "queue")["ok"]
    v = S.view(qs[5], D)
    # 앞 5명, 최대 4명 → 지금 경기 남은 시간(5분) + 다음 경기 1번(5분) = 약 10분
    assert v["me"]["pos"] == 6 and v["me"]["est_text"] == "약 10분"
    assert S.view(qs[0], D)["me"]["est_text"] == "약 5분"
    z = S.student().get("/api/stations/zone").get_json()["stations"][0]
    assert z["state_text"].startswith("🔴 경기 중 · 대기 6명 · 약")
    # 기록 5건(실제 2분짜리) 이후 평균으로
    S.post(qs[0], D, "leave")
    for q in qs[1:]:
        S.post(q, D, "leave")
    S.adm.post(f"/api/admin/stations/match/{mid}/force_end")
    for i in range(5):
        cs, mid = S.play(D, 2)
        S.clock.advance(120)
        S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})
    row = [x for x in S.adm.get("/api/admin/stations").get_json()["stations"] if x["id"] == D][0]
    assert row["avg_learned"] and abs(row["avg_effective"] - 2.0) < 0.1


def test_next_called_after_result_and_noshow_rules(S):
    cs, mid = S.play(D, 2)
    q = [S.student() for _ in range(5)]
    for x in q:
        S.post(x, D, "queue")
    S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})   # 결과 저장 직후 다음 차례 호출
    for x in q[:4]:
        me = x.get("/api/stations/me").get_json()["entry"]
        assert me["status"] == "called" and me["deadline"]
    assert q[4].get("/api/stations/me").get_json()["entry"]["status"] == "queue"
    # q0·q1 도착(태그 다시 찍기), q2·q3 은 2분 안에 안 옴
    for x in q[:2]:
        r = x.get("/t/BOARD01")
        assert r.status_code == 302 and "/station/st_darts?arrived=1" in r.headers["Location"]
    S.clock.advance(121)
    me2 = q[2].get("/api/stations/me").get_json()
    assert any("줄 뒤로 갔어요" in n["text"] for n in me2["notices"])
    # 빈자리 보충: 줄 앞에 있던 q4 가 먼저 불림(뒤로 간 q2 는 그 다음)
    assert q[4].get("/api/stations/me").get_json()["entry"]["status"] == "called"
    assert me2["entry"]["status"] == "called"   # 줄이 짧아 바로 다시 불림
    assert q[3].get("/api/stations/me").get_json()["entry"]["status"] == "queue"
    v = S.view(q[0], D)["match"]
    assert v["arrived"] == 2
    # 2회째 미도착 → 줄에서 빠짐 (q4 는 1회째라 뒤로)
    S.clock.advance(121)
    n2 = q[2].get("/api/stations/me").get_json()
    assert n2["entry"] is None and any("줄에서 빠졌어요" in n["text"] for n in n2["notices"])
    # 도착한 학생끼리 먼저 시작 → 아직 안 온 학생은 줄 맨 앞으로
    called = [x for x in q if (x.get("/api/stations/me").get_json()["entry"] or {}).get("status") == "called"]
    assert called
    S.post(q[0], D, "start")
    assert S.match_status(D) == "playing"
    for x in called:
        assert x.get("/api/stations/me").get_json()["entry"]["status"] == "queue"
    assert min(x.get("/api/stations/me").get_json()["entry"]["pos"] for x in called) == 1


def test_overtime_warning_force_end_no_reward_and_next(S):
    cs, mid = S.play(J, 2)
    q = S.student()
    S.post(q, J, "queue")
    S.clock.advance(17 * 60)
    w = S.adm.get("/api/admin/stations/dashboard").get_json()["warnings"]
    assert any(x["text"] == "🧱 젠가 경기 17분째" for x in w)
    assert S.view(cs[0], J)["match"]["over_max"]
    r = S.adm.post(f"/api/admin/stations/match/{mid}/force_end").get_json()
    assert r["ok"]
    assert S.coins(cs[0])["coins_earned"] == 0
    from app import db
    assert db.q1("SELECT 1 AS x FROM admin_log WHERE action='station_force_end'")
    assert q.get("/api/stations/me").get_json()["entry"]["status"] == "called"


def test_all_cancel_closes_match_and_calls_next(S):
    cs, mid = S.play(D, 2)
    q = S.student()
    S.post(q, D, "queue")
    S.post(cs[0], D, "call", kind="finish")
    for c in cs:
        assert S.post(c, D, "leave")["ok"]
    assert S.match_status(D) in ("gather",)
    assert q.get("/api/stations/me").get_json()["entry"]["status"] == "called"
    from app import db
    assert db.q1("SELECT status FROM station_calls ORDER BY id DESC")["status"] == "resolved"


def test_admin_pause_reopen_reorder_priority(S):
    cs, mid = S.play(D, 2)
    a, b, c = S.student(), S.student(), S.student()
    # b 는 이 게임 보상을 다 받은 학생(연습) → 우선순위가 켜져 있으면 뒤로
    S.setst(D, reward_limit=1)
    from app import db
    with db.tx() as cc:
        cc.execute("INSERT INTO station_matches(station_id,set_no,status,created_at,ended_at) VALUES(?,9,'done',0,0)", (D,))
        m9 = cc.execute("SELECT MAX(id) FROM station_matches").fetchone()[0]
        cc.execute("INSERT INTO station_participants(match_id,student_id,name,status,joined_at,outcome,rewarded) VALUES(?,?,?,'arrived',0,'win',1)",
                   (m9, b.sid, b.name))
    for x in (b, a, c):
        S.post(x, D, "queue")
    adm = S.adm.get("/api/admin/stations").get_json()["stations"][0]
    assert [x["name"] for x in adm["queue"]] == [a.name, c.name, b.name]
    # 순서 위로
    qid_c = adm["queue"][1]["id"]
    assert S.adm.post(f"/api/admin/stations/queue/{qid_c}/move", json={"dir": "up"}).get_json()["moved"]
    adm = S.adm.get("/api/admin/stations").get_json()["stations"][0]
    assert [x["name"] for x in adm["queue"]][:2] == [c.name, a.name]
    # 멈춤: 새 참가·줄 서기 막음, 이미 선 학생 유지
    S.adm.post(f"/api/admin/stations/{D}/pause", json={"paused": True})
    n = S.student()
    assert S.post(n, D, "queue").get("paused")
    v = S.view(a, D)
    assert v["state"]["key"] == "paused" and v["me"]["role"] == "queue" and not v["can_queue"]
    assert any(x["kind"] == "paused" for x in S.adm.get("/api/admin/stations/dashboard").get_json()["warnings"])
    S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})
    assert a.get("/api/stations/me").get_json()["entry"]["status"] == "queue"   # 멈춤 중엔 부르지 않음
    S.adm.post(f"/api/admin/stations/{D}/pause", json={"paused": False})
    assert c.get("/api/stations/me").get_json()["entry"]["status"] == "called"
    # 줄에서 빼기·전체 비우기
    adm = S.adm.get("/api/admin/stations").get_json()["stations"][0]
    S.adm.post(f"/api/admin/stations/queue/{adm['queue'][0]['id']}/remove") if adm["queue"] else None
    S.adm.post(f"/api/admin/stations/{D}/queue_clear")
    assert S.adm.get("/api/admin/stations").get_json()["stations"][0]["queue"] == []


def test_priority_off_keeps_join_order(S):
    S.setst(D, priority=False, reward_limit=1)
    S.play(D, 2)
    a, b = S.student(), S.student()
    from app import db
    with db.tx() as cc:
        cc.execute("INSERT INTO station_matches(station_id,set_no,status,created_at,ended_at) VALUES(?,9,'done',0,0)", (D,))
        m9 = cc.execute("SELECT MAX(id) FROM station_matches").fetchone()[0]
        cc.execute("INSERT INTO station_participants(match_id,student_id,name,status,joined_at,outcome,rewarded) VALUES(?,?,?,'arrived',0,'win',1)",
                   (m9, b.sid, b.name))
    S.post(b, D, "queue")
    S.post(a, D, "queue")
    assert [x["name"] for x in S.adm.get("/api/admin/stations").get_json()["stations"][0]["queue"]] == [b.name, a.name]


def test_concurrent_30_queue_joins_and_restart_restore(S):
    S.play(D, 4, start=False)
    cs = [S.student() for _ in range(30)]
    errs = []

    def go(c):
        try:
            r = c.post(f"/api/stations/{D}/queue", json={})
            if not r.get_json()["ok"]:
                errs.append(r.get_json())
        except Exception as e:   # pragma: no cover
            errs.append(str(e))
    th = [threading.Thread(target=go, args=(c,)) for c in cs]
    for t in th:
        t.start()
    for t in th:
        t.join()
    assert not errs
    pos = sorted(c.get("/api/stations/me").get_json()["entry"]["pos"] for c in cs)
    assert pos == list(range(1, 31))
    from app import db
    assert db.q1("SELECT COUNT(*) AS c FROM station_queue WHERE station_id=? AND status='waiting'", (D,))["c"] == 30
    # 서버 재시작(같은 DB 로 앱 다시 만들기) → 줄·경기 그대로
    from app.server import create_app
    app2 = create_app()
    names = [x["name"] for x in admin_from(app2).get("/api/admin/stations").get_json()["stations"][0]["queue"]]
    order = sorted(cs, key=lambda c: c.get("/api/stations/me").get_json()["entry"]["pos"])
    assert names == [c.name for c in order] and len(set(names)) == 30
    assert S.match_status(D) == "playing"


def admin_from(app):
    c = app.test_client()
    assert c.post("/api/admin/login", json={"password": "teacher123"}).get_json()["ok"]
    c.environ_base["HTTP_X_CG"] = "1"
    return c


def test_tour_mode_requires_tag(S):
    from app import db
    db.set_setting("mode", "tour")
    a = S.student()
    r = S.post(a, D, "join")
    assert not r["ok"] and r.get("need_tag")
    r = a.get("/t/BOARD01")
    assert r.status_code == 302 and r.headers["Location"].endswith("/station/st_darts")
    assert S.post(a, D, "join")["ok"]
    # 로그인 안 한 학생 → 로그인 후 같은 화면
    r = S.app.test_client().get("/t/BOARD01")
    assert r.status_code == 302 and "/login?next=/t/BOARD01" in r.headers["Location"]
    assert S.app.test_client().get("/station/st_darts").headers["Location"].endswith("/login?next=/station/st_darts")


def test_board_view_and_map_banner_data(S):
    cs, mid = S.play(D, 2)
    q = S.student()
    S.post(q, D, "queue")
    b = S.app.test_client().get("/api/board/stations").get_json()
    d = [x for x in b["stations"] if x["id"] == D][0]
    assert d["state_text"] == "🔴 경기 중" and sorted(d["playing"]) == sorted([c.name for c in cs]) and d["next"] == [q.name]
    from app import db
    db.set_setting("board_name_mask", True)
    d = [x for x in S.app.test_client().get("/api/board/stations").get_json()["stations"] if x["id"] == D][0]
    assert all("*" in n for n in d["playing"])
    me = q.get("/api/stations/me").get_json()["entry"]
    assert me["status"] == "queue" and me["pos"] == 1 and me["name"] == "다트" and me["est_text"].startswith("약")
    m = q.get("/api/stations/zone").get_json()
    assert any("젠가" in f for f in m["free"])


# ================================================================ v4.1.2 선생님 호출
def test_finish_call_flow(S):
    cs, mid = S.play(D, 3)
    q = [S.student() for _ in range(2)]
    for x in q:
        S.post(x, D, "queue")
    out = S.student()
    assert S.post(out, D, "call", kind="finish")["ok"] is False   # 참가자가 아니면 호출 불가
    r = S.post(cs[0], D, "call", kind="finish")   # 경기 시작 직후에도 가능
    assert r["ok"] and r["called"]
    for c in cs:   # 참가자 모두 같은 화면
        v = S.view(c, D)
        assert v["state"]["key"] == "result_wait" and v["match"]["finish_call"]["caller"] == cs[0].name
        assert not v["match"]["finish_call"]["acked"]
    me = q[0].get("/api/stations/me").get_json()["entry"]
    assert me["pre_text"] == "🔔 곧 차례예요! 준비해 주세요" and me["status"] == "queue"
    assert S.view(q[0], D)["state"]["text"] == "🟠 결과 입력 대기"
    # 30초 안 다시 → 이미 불렀어요
    r = S.post(cs[1], D, "call", kind="finish")
    assert r["already"] and r["message"] == "이미 불렀어요"
    S.clock.advance(60)
    assert S.post(cs[1], D, "call", kind="finish")["already"]
    S.clock.advance(61)   # 2분 동안 확인 없음 → 다시 부르기 = 급함
    r = S.post(cs[1], D, "call", kind="finish")
    assert r["recalled"] and r["urgent"]
    calls = S.adm.get("/api/admin/stations/calls").get_json()["calls"]
    assert calls[0]["urgent"] and calls[0]["red"] and calls[0]["kind_label"] == "끝났어요 · 급함"
    # 확인 → 학생 화면 '선생님이 오고 계세요'
    S.adm.post(f"/api/admin/stations/calls/{calls[0]['id']}/ack")
    assert S.view(cs[2], D)["match"]["finish_call"]["acked"]
    # 도움 요청: 상태 안 바꿈, [해결]로 닫힘
    r = S.post(cs[0], D, "call", kind="help")
    assert r["called"]
    hc = [x for x in S.adm.get("/api/admin/stations/calls").get_json()["calls"] if x["kind"] == "help"][0]
    assert hc["red"] and hc["can_resolve"]
    # 결과 저장 → 끝났어요 호출 자동 완료(도움은 남음)
    S.save(mid, {c.sid: "win" for c in cs})
    from app import db
    rows = db.q("SELECT kind, status, acked_by, resolved_by FROM station_calls ORDER BY id")
    assert rows[0]["status"] == "resolved" and rows[0]["acked_by"] == "관리자 PC" and rows[1]["status"] == "open"
    S.adm.post(f"/api/admin/stations/calls/{hc['id']}/resolve")
    assert db.q1("SELECT status FROM station_calls WHERE kind='help'")["status"] == "resolved"
    st = S.adm.get("/api/admin/stations/dashboard").get_json()["calls"]
    assert st["avg_response_sec"] is not None


def test_force_end_resolves_calls_and_late_warning(S):
    cs, mid = S.play(D, 2)
    S.post(cs[0], D, "call", kind="finish")
    S.clock.advance(301)
    w = S.adm.get("/api/admin/stations/dashboard").get_json()["warnings"]
    assert any("확인되지 않았어요" in x["text"] for x in w)
    S.adm.post(f"/api/admin/stations/match/{mid}/force_end")
    from app import db
    assert db.q1("SELECT status FROM station_calls")["status"] == "resolved"


def test_unified_list_includes_v37_help_requests(S):
    a = S.student()
    assert a.post("/api/help_request", json={"reason": "tag", "screen": "map"}).get_json()["ok"]
    calls = S.adm.get("/api/admin/stations/calls").get_json()["calls"]
    h = [x for x in calls if x["type"] == "help"][0]
    assert h["kind_label"] == "학생 도움 요청 · 태그가 안 돼요" and h["caller"] == a.name
    t = S.app.test_client()
    t.environ_base["HTTP_X_CG"] = "1"
    t.post("/api/teacher/login", json={"pin": "1234"})
    assert t.post(f"/api/teacher/calls/{h['id']}/ack").get_json()["ok"]
    from app import db
    r = db.q1("SELECT status, handled_by FROM help_requests")
    assert r["status"] == "going" and r["handled_by"] == "호출판"


def test_teacher_board_scope_security_logout_lock(S):
    cs_d, mid_d = S.play(D, 2)
    cs_j, mid_j = S.play(J, 2)
    S.post(cs_d[0], D, "call", kind="finish")
    S.post(cs_j[0], J, "call", kind="finish")
    S.adm.post(f"/api/admin/stations/{J}/pin", json={"pin": "4321"})
    t = S.app.test_client()
    t.environ_base["HTTP_X_CG"] = "1"
    assert t.get("/api/teacher/calls").status_code == 401
    r = t.post("/api/teacher/login", json={"pin": "1234"})
    sc = r.headers.get("Set-Cookie", "")
    assert r.get_json()["ok"] and "HttpOnly" in sc and "SameSite=Strict" in sc and "1234" not in r.get_data(as_text=True)
    d = t.get("/api/teacher/calls").get_json()
    assert d["scope_all"] and {x["station_id"] for x in d["calls"]} == {D, J}
    # X-CG 없으면 거절
    assert t.get("/api/teacher/calls", headers={"X-CG": "0"}).status_code == 403
    # 관리자 기능 접근 차단(학생·코인·설정)
    for url in ("/api/admin/students", "/api/admin/settings", "/api/admin/stations", "/api/admin/dashboard"):
        assert t.get(url).status_code == 403, url
    for url, b in (("/api/admin/awards", {"student_ids": [cs_d[0].sid], "coins": 100}), ("/api/admin/settings", {"mode": "free"}),
                   (f"/api/admin/students/{cs_d[0].sid}", {"disabled": True}), ("/api/admin/stations/pin", {"pin": "0000"})):
        assert t.post(url, json=b).status_code == 403, url
    # 테이블별 비밀번호 → 그 테이블 호출만
    t2 = S.app.test_client()
    t2.environ_base["HTTP_X_CG"] = "1"
    assert t2.post("/api/teacher/login", json={"pin": "4321"}).get_json()["ok"]
    d2 = t2.get("/api/teacher/calls").get_json()
    assert {x["station_id"] for x in d2["calls"]} == {J} and d2["scope_label"] == "🧱 젠가"
    assert t2.get(f"/api/stations/match/{mid_d}/form").status_code == 403
    # 호출판에서 결과 입력(비밀번호 다시 안 묻기) → 1회만 지급
    f = t2.get(f"/api/stations/match/{mid_j}/form").get_json()
    assert f["ok"]
    for _ in range(2):
        r = S.save(mid_j, {cs_j[0].sid: "win", cs_j[1].sid: "lose"}, client=t2)
        assert r["ok"]
    assert S.coins(cs_j[0])["coins_earned"] == 30
    from app import db
    assert db.q1("SELECT saved_by FROM station_matches WHERE id=?", (mid_j,))["saved_by"] == "호출판"
    # 비밀번호 변경 → 기존 호출판 로그인 모두 끊김
    S.adm.post(f"/api/admin/stations/{J}/pin", json={"pin": "8765"})
    assert t.get("/api/teacher/calls").status_code == 401 and t2.get("/api/teacher/calls").status_code == 401
    # 5회 오류 잠금
    t3 = S.app.test_client()
    t3.environ_base["HTTP_X_CG"] = "1"
    for i in range(4):
        assert t3.post("/api/teacher/login", json={"pin": "0000"}).status_code == 403
    assert t3.post("/api/teacher/login", json={"pin": "0000"}).status_code == 429
    assert t3.post("/api/teacher/login", json={"pin": "1234"}).status_code == 429
    S.clock.advance(301)
    assert t3.post("/api/teacher/login", json={"pin": "1234"}).get_json()["ok"]
    # 나가기
    t3.post("/api/teacher/logout")
    assert t3.get("/api/teacher/calls").status_code == 401
    # 2시간 뒤 만료
    t4 = S.app.test_client()
    t4.environ_base["HTTP_X_CG"] = "1"
    t4.post("/api/teacher/login", json={"pin": "1234"})
    S.clock.advance(7201)
    assert t4.get("/api/teacher/calls").status_code == 401


def test_teacher_page_and_board_call_area(S):
    cs, mid = S.play(D, 2)
    S.post(cs[0], D, "call", kind="finish")
    b = S.app.test_client().get("/api/board/stations").get_json()
    assert b["calls"][0]["station_name"] == "다트" and b["calls"][0]["kind_label"] == "끝났어요" and "participants" not in b["calls"][0]
    assert S.app.test_client().get("/teacher/calls").status_code == 200
    d = S.adm.get("/api/admin/stations/calls").get_json()
    assert d["sound"] is True
    S.adm.post("/api/admin/stations/settings", json={"station_admin_sound": False})
    assert S.adm.get("/api/admin/stations/calls").get_json()["sound"] is False


def test_teacher_board_lan_only(S):
    """호출판 로그인·호출 조회는 사설/루프백 주소에서만(외부 주소는 403)."""
    t = S.app.test_client()
    t.environ_base["HTTP_X_CG"] = "1"
    t.environ_base["REMOTE_ADDR"] = "8.8.8.8"
    r = t.post("/api/teacher/login", json={"pin": "1234"})
    assert r.status_code == 403 and "Set-Cookie" not in r.headers
    assert t.get("/api/teacher/calls").status_code == 403
    t.environ_base["REMOTE_ADDR"] = "192.168.0.23"
    assert t.post("/api/teacher/login", json={"pin": "1234"}).get_json()["ok"]
    t.environ_base["REMOTE_ADDR"] = "8.8.8.8"
    assert t.get("/api/teacher/calls").status_code == 403     # 쿠키가 있어도 외부 주소면 거절
