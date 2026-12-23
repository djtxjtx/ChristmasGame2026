"""v4.6.0~v4.6.3 담당 선생님 · 승패 보상 · 볼링/포켓볼 · 산타 마켓 포인트 주기·빼기 (백엔드)."""
import io
import os

import pytest

from conftest import admin_client
from st_helpers import S, no_secret  # noqa: F401

D = "st_darts"      # BOARD01 승자 고르기
J = "st_jenga"      # BOARD06 패자 고르기
BONE = "st_bone"    # BOARD04 개수(많은 쪽)


def staff_id(no):
    from app import db
    return db.q1("SELECT id FROM staff_members WHERE no=?", (no,))["id"]


def setup_staff(S, no, name, pin, **kw):
    body = {"name": name, "pin": pin}
    body.update(kw)
    d = S.adm.post(f"/api/admin/staff/{staff_id(no)}", json=body).get_json()
    assert d["ok"], d
    return d


def staff_client(S, pin, no=None):
    c = S.app.test_client()
    c.environ_base["HTTP_X_CG"] = "1"
    r = c.post("/api/staff/login", json={"pin": pin, "no": no}).get_json()
    assert r["ok"], r
    return c


# ================================================================ A. 담당자 데이터
def test_seed_seven_rows_without_names(S):
    d = S.adm.get("/api/admin/staff").get_json()
    rows = d["staff"]
    assert [r["no"] for r in rows] == [1, 2, 3, 4, 5, 6, 7, 8]   # v4.6.4: 8번 NFC 등록 담당 추가
    assert all(r["name"] == "" and not r["has_pin"] and not r["registered"] for r in rows)
    assert rows[0]["market"] and rows[0]["stations"] == []
    assert rows[1]["stations"] == ["st_bowling"] and rows[2]["stations"] == ["st_monkey"]
    assert rows[3]["stations"] == ["st_darts"] and rows[4]["stations"] == ["st_stick"] and rows[5]["stations"] == ["st_swing"]
    assert sorted(rows[6]["stations"]) == sorted(["st_pool", "st_ice", "st_bone", "st_turtle", "st_jenga"])
    assert not d["staff_mode"]
    # 다시 시작해도 늘지 않고, 지운 줄을 되살리지 않는다
    from app import staff
    S.adm.post(f"/api/admin/staff/{rows[4]['id']}/delete", json={})
    staff.ensure()
    assert len(S.adm.get("/api/admin/staff").get_json()["staff"]) == 7   # v4.6.4: 8줄 - 1


def test_backup_before_v460_on_existing_install(env):
    from app import bootstrap, config, db
    db.set_setting("v460_backup_done", False)
    bootstrap.init_db() if hasattr(bootstrap, "init_db") else None
    from app import staff
    p = staff.prepare(False)
    assert p and "before_v460" in os.path.basename(p) and os.path.exists(p)
    assert staff.prepare(False) is None   # 한 번만


def test_pin_hashed_unique_and_no_secret_in_responses(S):
    setup_staff(S, 4, "박다트", "4821")
    from app import db
    r = db.q1("SELECT pin_hash FROM staff_members WHERE no=4")
    assert r["pin_hash"] and "4821" not in r["pin_hash"]
    d = S.adm.post(f"/api/admin/staff/{staff_id(5)}", json={"name": "이얼음", "pin": "4821"}).get_json()
    assert not d["ok"] and d.get("pin_taken")
    bad = S.adm.post(f"/api/admin/staff/{staff_id(5)}", json={"name": "이얼음", "pin": "12a4"}).get_json()
    assert not bad["ok"]
    no_secret(S.adm.get("/api/admin/staff").get_json(), "4821")


def test_staff_mode_replaces_old_pins(S):
    # 담당자 없음 → 예전 공통 비밀번호(1234)로 호출판 로그인 가능
    t = S.app.test_client()
    t.environ_base["HTTP_X_CG"] = "1"
    assert t.post("/api/teacher/login", json={"pin": "1234"}).get_json()["ok"]
    assert S.app.test_client().get("/teacher/calls").status_code == 200
    setup_staff(S, 4, "박다트", "4821")
    # 이제 예전 비밀번호는 안 되고, 예전 호출판 세션도 끊김(담당자 없는 세션)
    t2 = S.app.test_client()
    t2.environ_base["HTTP_X_CG"] = "1"
    assert not t2.post("/api/teacher/login", json={"pin": "1234"}).get_json()["ok"]
    assert t.get("/api/teacher/calls").status_code == 401
    assert t2.post("/api/teacher/login", json={"pin": "4821"}).get_json()["ok"]
    r = S.app.test_client().get("/teacher/calls")
    assert r.status_code == 302 and r.headers["Location"].endswith("/staff")
    # 산타 마켓 직원 PIN 도 담당자 비밀번호(산타 마켓 담당만)
    from app import db, market
    db.set_setting("market_enabled", True)
    S.adm.post("/api/admin/market/staff_pin", json={"pin": "7777"})
    m = S.app.test_client()
    m.environ_base["HTTP_X_CG"] = "1"
    assert not m.post("/api/market/staff/login", json={"pin": "7777"}).get_json()["ok"]
    assert not m.post("/api/market/staff/login", json={"pin": "4821"}).get_json()["ok"]   # 다트 담당은 마켓 아님
    setup_staff(S, 1, "김마켓", "3030")
    assert m.post("/api/market/staff/login", json={"pin": "3030"}).get_json()["ok"]
    assert market.staff_pin_set()


def test_change_assignment_or_pin_kills_sessions(S):
    setup_staff(S, 4, "박다트", "4821")
    c = staff_client(S, "4821", 4)
    assert c.get("/api/staff/home").get_json()["ok"]
    S.adm.post(f"/api/admin/staff/{staff_id(4)}", json={"stations": ["st_darts", "st_ice"]})
    r = c.get("/api/staff/home")
    assert r.status_code == 401 and r.get_json()["staff_login"]
    c = staff_client(S, "4821", 4)
    assert sorted(c.get("/api/staff/home").get_json()["me"]["stations"]) == ["st_darts", "st_ice"]
    S.adm.post(f"/api/admin/staff/{staff_id(4)}", json={"pin": "5555"})
    assert c.get("/api/staff/home").status_code == 401
    # 이름만 바꾸면 그대로
    c = staff_client(S, "5555", 4)
    S.adm.post(f"/api/admin/staff/{staff_id(4)}", json={"name": "박다트2"})
    assert c.get("/api/staff/home").get_json()["me"]["name"] == "박다트2"
    from app import db
    assert db.q1("SELECT COUNT(*) AS c FROM admin_log WHERE action='staff_logout_forced'")["c"] >= 2


def test_login_hint_lock_and_admin_warning(S):
    setup_staff(S, 4, "박다트", "4821")
    c = S.app.test_client()
    h = c.get("/api/staff/hint?n=4").get_json()
    assert h["staff"] == {"no": 4, "name": "박다트"}
    assert c.get("/api/staff/hint?n=5").get_json()["staff"] is None   # 이름·비밀번호 없는 줄은 이름을 보이지 않음
    c.environ_base["HTTP_X_CG"] = "1"
    for i in range(4):
        r = c.post("/api/staff/login", json={"pin": "0000", "no": 4})
        assert r.status_code == 403
    r = c.post("/api/staff/login", json={"pin": "0000", "no": 4})
    assert r.status_code == 429 and r.get_json()["locked"]
    assert c.post("/api/staff/login", json={"pin": "4821", "no": 4}).status_code == 429
    w = S.adm.get("/api/admin/dashboard").get_json()["staff_warnings"]
    assert any("담당 선생님 비밀번호 오류 5회" in x["text"] for x in w)
    S.clock.advance(301)
    assert c.post("/api/staff/login", json={"pin": "4821", "no": 4}).get_json()["ok"]
    # 번호가 다른 사람의 비밀번호로는 안 됨(QR 번호와 비밀번호가 같은 사람이어야)
    setup_staff(S, 5, "이얼음", "1357")
    c2 = S.app.test_client()
    c2.environ_base["HTTP_X_CG"] = "1"
    assert not c2.post("/api/staff/login", json={"pin": "1357", "no": 4}).get_json()["ok"]


def test_session_8h_persistent_cookie_and_expiry(S):
    setup_staff(S, 4, "박다트", "4821")
    c = S.app.test_client()
    c.environ_base["HTTP_X_CG"] = "1"
    r = c.post("/api/staff/login", json={"pin": "4821", "no": 4})
    sc = r.headers.get("Set-Cookie")
    assert "xmas_staff=" in sc and "Max-Age=28800" in sc and "HttpOnly" in sc   # 브라우저를 껐다 켜도 유지
    assert r.get_json()["first"] is True
    tok = c.get_cookie("xmas_staff").value
    # 새 브라우저(같은 쿠키)도 그대로
    c2 = S.app.test_client()
    c2.set_cookie("xmas_staff", tok)
    assert c2.get("/api/staff/home").get_json()["ok"]
    S.clock.advance(8 * 3600 - 60)
    assert c2.get("/api/staff/home").get_json()["ok"]
    S.clock.advance(120)
    assert c2.get("/api/staff/home").status_code == 401
    # 두 번째 로그인은 첫 안내 없음
    assert not staff_client(S, "4821", 4).post("/api/staff/login", json={"pin": "4821", "no": 4}).get_json()["first"]
    # 관리자 설정으로 바꿀 수 있음
    assert S.adm.post("/api/admin/staff/settings", json={"staff_session_hours": 2}).get_json()["ok"]
    r = S.app.test_client().post("/api/staff/login", json={"pin": "4821", "no": 4}, headers={"X-CG": "1"})
    assert "Max-Age=7200" in r.headers.get("Set-Cookie")


def test_not_assigned_is_403_and_staff_cookie_cannot_open_admin(S):
    setup_staff(S, 4, "박다트", "4821")
    c = staff_client(S, "4821", 4)
    assert c.get("/api/staff/station/st_jenga").status_code == 403
    assert c.post("/api/staff/station/st_jenga/call_next", json={}).status_code == 403
    assert c.get("/api/staff/market/config").status_code == 403
    assert c.post("/api/staff/market/adjust", json={"kind": "give", "student_id": 1, "amount": 5, "request_id": "abcdefgh12"}).status_code == 403
    cs, mid = S.play(J, 2)
    assert c.get(f"/api/stations/match/{mid}/form").status_code == 403   # 담당 아닌 게임 결과
    for url in ("/api/admin/dashboard", "/api/admin/staff", "/api/admin/students"):
        r = c.get(url)
        assert r.status_code == 403 and "담당 선생님 화면" in r.get_json()["error"]
    # 화면만 보임: 맡은 게임 카드만
    h = c.get("/api/staff/home").get_json()
    assert [x["id"] for x in h["cards"]] == ["st_darts"]
    no_secret(h, "4821", c.get_cookie("xmas_staff").value)


def test_nostaff_warning_on_dashboard(S):
    w = [x["text"] for x in S.adm.get("/api/admin/dashboard").get_json()["staff_warnings"]]
    assert "👩‍🏫 🎯 다트 담당자 없음" in w
    setup_staff(S, 4, "박다트", "4821")
    w = [x["text"] for x in S.adm.get("/api/admin/dashboard").get_json()["staff_warnings"]]
    assert "👩‍🏫 🎯 다트 담당자 없음" not in w and any("젠가" in x for x in w)


# ================================================================ v4.6.1 지금 할 일(7가지 상태) · 결과 · 되돌리기
def task(c, sid):
    return c.get(f"/api/staff/station/{sid}").get_json()["card"]["task"]


def test_now_task_seven_states(S):
    setup_staff(S, 7, "최테이블", "2468")
    c = staff_client(S, "2468", 7)
    J_ = J
    t = task(c, J_)
    assert t["state"] == "free" and t["button"] == "" and t["text"] == "기다리는 학생이 없어요"
    # 학생 오는 중(1명 참가)
    a = S.student("김하늘")
    S.post(a, J_, "join")
    t = task(c, J_)
    assert t["state"] == "coming" and t["button"] == "▶ 경기 시작" and t["text"] == "김하늘 학생이 왔어요"
    # 최소 인원 안 됨 → 시작 거부
    r = c.post(f"/api/staff/station/{J_}/start", json={"match_id": t["match_id"]}).get_json()
    assert not r["ok"] and "더 와야" in r["error"]
    b = S.student("이도윤")
    S.post(b, J_, "join")
    t = task(c, J_)
    assert t["text"] == "김하늘, 이도윤 학생이 왔어요"
    assert c.post(f"/api/staff/station/{J_}/start", json={"match_id": t["match_id"]}).get_json()["started"]
    t = task(c, J_)
    assert t["state"] == "playing" and t["button"] == "🏁 경기 끝 · 결과 입력" and t["text"].startswith("경기 중이에요 · ")
    S.clock.advance(4 * 60 + 5)
    assert task(c, J_)["text"] == "경기 중이에요 · 4분 지났어요"
    # 결과 기다림(학생이 [끝났어요])
    S.post(a, J_, "call", kind="finish")
    t = task(c, J_)
    assert t["state"] == "result_wait" and t["button"] == "🏁 결과 입력하기" and t["blink"] and t["text"] == "학생들이 기다려요"
    mid = t["match_id"]
    # 결과 저장(담당 선생님 세션) → 정리 중
    r = c.post(f"/api/stations/match/{mid}/result", json={"outcomes": {str(a.sid): "lose", str(b.sid): "win"}, "confirmed": True}).get_json()
    assert r["ok"] and r["saved"]
    t = task(c, J_)
    assert t["state"] == "cleanup" and t["button"] == "✅ 정리 다 했어요" and t["text"] == "도구를 다시 놓아 주세요"
    # 줄 선 학생이 있으면 정리 끝 뒤 "다음 학생 부르기"
    q1, q2 = S.student(), S.student()
    S.setst(J_, sets=1)
    from app import db
    db.q  # noqa
    assert c.post(f"/api/staff/station/{J_}/cleanup_done", json={}).get_json()["ok"]
    t = task(c, J_)
    assert t["state"] in ("free", "coming")
    # 잠시 멈춤 → 다시 열기
    assert c.post(f"/api/staff/station/{J_}/pause", json={}).get_json()["paused"]
    t = task(c, J_)
    assert t["state"] == "paused" and t["button"] == "▶ 다시 열기" and t["text"] == "지금 멈춰 있어요"
    assert c.post(f"/api/staff/station/{J_}/reopen", json={}).get_json()["ok"]
    assert task(c, J_)["state"] != "paused"


def test_free_with_queue_call_next(S):
    setup_staff(S, 4, "박다트", "4821")
    c = staff_client(S, "4821", 4)
    cs, mid = S.play(D, 4)   # 다트 최대 4명 → 경기 중
    q = S.student()
    assert S.post(q, D, "queue")["ok"]
    S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose", cs[2].sid: "lose", cs[3].sid: "lose"})
    t = task(c, D)
    # 다트는 정리 0분 → 바로 다음 차례(자동 부르기) 또는 "다음 학생 부르기"
    assert t["state"] in ("coming", "free_queue")
    if t["state"] == "free_queue":
        assert t["button"] == "📣 다음 학생 부르기" and t["text"] == "줄 선 학생 1명이 기다려요"


def test_home_cards_sorted_by_urgency(S):
    setup_staff(S, 7, "최테이블", "2468")
    c = staff_client(S, "2468", 7)
    a, b = S.student(), S.student()
    S.post(a, J, "join")
    S.post(b, J, "join")
    S.post(a, J, "start")
    S.post(a, J, "call", kind="finish")   # 젠가 = 결과 기다림
    x = S.student()
    S.post(x, "st_turtle", "join")         # 거북이 = 학생 오는 중
    h = c.get("/api/staff/home").get_json()
    ids = [k["id"] for k in sorted(h["cards"], key=lambda k: k["urgency"])]
    assert ids[0] == J and ids[1] == "st_turtle"
    assert h["calls"] and h["calls"][0]["station_id"] == J and h["calls"][0]["kind_label"] == "끝났어요"
    # [확인] → 호출 확인(ack), 열린 호출 목록에서 빠짐
    cid = "c" + str(h["calls"][0]["call_id"])
    assert c.post(f"/api/staff/station/{J}/ack", json={"call_id": cid}).get_json()["ok"]
    assert not c.get("/api/staff/home").get_json()["calls"]


def test_result_undo_within_5_minutes_only(S):
    setup_staff(S, 4, "박다트", "4821")
    c = staff_client(S, "4821", 4)
    cs, mid = S.play(D, 2)
    r = c.post(f"/api/stations/match/{mid}/result", json={"outcomes": {str(cs[0].sid): "win", str(cs[1].sid): "lose"}, "confirmed": True}).get_json()
    assert r["saved"]
    # 같은 결과 다시 보내도 1번만
    r2 = c.post(f"/api/stations/match/{mid}/result", json={"outcomes": {str(cs[0].sid): "win", str(cs[1].sid): "lose"}, "confirmed": True}).get_json()
    assert r2["duplicate"]
    assert S.coins(cs[0])["coins_earned"] == 30 and S.coins(cs[1])["coins_earned"] == 20
    d = c.get(f"/api/staff/station/{D}").get_json()
    assert d["undo"]["match_id"] == mid
    assert c.post(f"/api/staff/station/{D}/undo_result", json={"match_id": mid}).get_json()["ok"]
    assert S.coins(cs[0])["coins_earned"] == 0
    cs, mid = S.play(D, 2)
    c.post(f"/api/stations/match/{mid}/result", json={"outcomes": {str(cs[0].sid): "win", str(cs[1].sid): "lose"}, "confirmed": True})
    S.clock.advance(301)
    assert c.get(f"/api/staff/station/{D}").get_json()["undo"] is None
    r = c.post(f"/api/staff/station/{D}/undo_result", json={"match_id": mid})
    assert r.status_code == 409 and r.get_json()["too_late"]


# ================================================================ B. 승리·패배만 · 보상
def test_win_lose_only_rewards_and_ceil(S):
    cs, mid = S.play(D, 2)
    r = S.save(mid, {cs[0].sid: "draw", cs[1].sid: "lose"})
    assert not r["ok"] and "무승부" in r["error"]
    S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})
    assert S.coins(cs[0])["coins_earned"] == 30 and S.coins(cs[1])["coins_earned"] == 20
    # 게임별 기본 보상 25 → 승리 ceil(37.5)=38
    S.setst(D, reward_base=25)
    cs, mid = S.play(D, 2)
    S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})
    assert S.coins(cs[0])["coins_earned"] == 38 and S.coins(cs[1])["coins_earned"] == 25
    # 전체 설정: 기본 10, 배수 2 (게임별 0 = 전체 설정)
    S.setst(D, reward_base=0)
    assert S.adm.post("/api/admin/staff/settings", json={"station_reward_base": 10, "station_win_mult": 2}).get_json()["ok"]
    cs, mid = S.play(D, 2)
    f = S.adm.get(f"/api/stations/match/{mid}/form").get_json()["station"]
    assert f["coins_win_now"] == 20 and f["coins_lose_now"] == 10 and f["allow_draw"] is False
    S.save(mid, {cs[0].sid: "win", cs[1].sid: "win"})   # 모두 승리 허용
    assert S.coins(cs[0])["coins_earned"] == 20 and S.coins(cs[1])["coins_earned"] == 20
    # 예전 30/20/10 값은 지우지 않고 남겨 둠(쓰지 않음)
    from app import db
    r = db.q1("SELECT coins_win, coins_draw, coins_lose FROM stations WHERE id=?", (D,))
    assert (r["coins_draw"], r["coins_lose"]) == (20, 10)


def test_existing_draw_records_unchanged_and_draw_off(S):
    from app import db
    assert db.q1("SELECT COUNT(*) AS c FROM stations WHERE allow_draw=1")["c"] == 0
    # 무승부를 켜려고 해도 꺼짐
    S.setst(BONE, allow_draw=True)
    assert db.q1("SELECT allow_draw FROM stations WHERE id=?", (BONE,))["allow_draw"] == 0


def test_quick_buttons_tie_message_and_limit_and_santa(S):
    cs, mid = S.play(D, 3)
    a, b, c = (str(x.sid) for x in cs)
    o = S.adm.post(f"/api/stations/match/{mid}/suggest", json={"action": "pick", "picked": [b], "as": "lose"}).get_json()["outcomes"]
    assert o == {a: "win", b: "lose", c: "win"}   # 이 사람만 패배, 나머지 승리
    o = S.adm.post(f"/api/stations/match/{mid}/suggest", json={"action": "pick", "picked": [c], "as": "win"}).get_json()["outcomes"]
    assert o == {a: "lose", b: "lose", c: "win"}
    S.save(mid, {cs[0].sid: "lose", cs[1].sid: "lose", cs[2].sid: "win"})
    # 개수 도우미 같은 점수
    cs, mid = S.play(BONE, 2)
    x, y = (str(q.sid) for q in cs)
    r = S.adm.post(f"/api/stations/match/{mid}/suggest", json={"action": "count", "counts": {x: 3, y: 3}}).get_json()
    assert r["outcomes"] == {} and r["tie"] and r["message"] == "같은 점수예요. 승자를 직접 골라 주세요"
    # 저장은 모두 고르기 전엔 안 됨
    r = S.adm.post(f"/api/stations/match/{mid}/result", json={"outcomes": {x: "win"}, "confirmed": True}).get_json()
    assert not r["ok"] and r["missing"]
    S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})
    # 산타 출동 배수 적용(기본 보상과 따로 한 줄)
    assert S.adm.post("/api/admin/santa/start", json={"minutes": 10, "mult": 2}).get_json()["ok"]
    cs, mid = S.play(D, 2)
    S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})
    assert S.coins(cs[0])["coins_earned"] == 60 and S.coins(cs[1])["coins_earned"] == 40


def test_phone_result_default_off(env):
    app, clock = env
    from app import db
    adm = admin_client(app)
    db.set_setting("mode", "free")
    assert db.get_setting("station_phone_result") is False
    adm.post("/api/admin/stations/pin", json={"pin": "1234"})
    from st_helpers import Ctx
    S = Ctx(app, clock, adm)
    cs, mid = S.play(D, 2)
    assert S.view(cs[0], D)["pin_ready"] is False
    r = cs[0].post(f"/api/stations/match/{mid}/pin", json={"pin": "1234"})
    assert r.status_code == 403 and r.get_json()["phone_off"]
    # 켜고 담당자 모드면 그 게임 담당자 비밀번호만
    adm.post("/api/admin/staff/settings", json={"station_phone_result": True})
    adm.post(f"/api/admin/staff/{staff_id(4)}", json={"name": "박다트", "pin": "4821"})
    adm.post(f"/api/admin/staff/{staff_id(5)}", json={"name": "이얼음", "pin": "1357"})
    assert S.view(cs[0], D)["pin_ready"] is True
    assert not cs[0].post(f"/api/stations/match/{mid}/pin", json={"pin": "1234"}).get_json()["ok"]
    assert not cs[0].post(f"/api/stations/match/{mid}/pin", json={"pin": "1357"}).get_json()["ok"]   # 다른 게임 담당
    assert cs[0].post(f"/api/stations/match/{mid}/pin", json={"pin": "4821"}).get_json()["ok"]


# ================================================================ C. 볼링 · 포켓볼
def test_bowling_and_pool_seed(S):
    from app import db, stations
    bw, pl = stations.station_row("st_bowling"), stations.station_row("st_pool")
    assert bw["tag"] == "BOARD09" and pl["tag"] == "BOARD10" and bw["active"] and pl["active"]
    assert (bw["min_players"], stations.eff_max(bw), bw["result_mode"], bw["avg_min"], bw["cleanup_sec"], bw["sets"]) == (2, 4, "pick_winner", 5, 60, 1)
    assert (pl["min_players"], stations.eff_max(pl), pl["result_mode"], pl["avg_min"], pl["cleanup_sec"], pl["sets"]) == (2, 2, "pick_winner", 7, 60, 1)
    assert "핀" in bw["cleanup_text"] and "공" in pl["cleanup_text"]
    assert "공을 던질 때 앞에 사람이 없는지 확인해요" in stations.field_value(bw, "safety_notes")
    assert "큐대를 뒤로 뺄 때 뒤를 확인해요" in stations.field_value(pl, "safety_notes")
    for s in (bw, pl):
        cards = stations.field_value(s, "howto_cards")
        assert cards and all(c.get("text_ru") and c.get("text_zh") for c in cards)
        assert s["desc_ru"] and s["desc_zh"]
    for code in ("BOARD09", "BOARD10"):
        t = db.q1("SELECT * FROM tags WHERE code=?", (code,))
        assert t["kind"] == "STATION" and t["active"] == 1
    # 다시 실행해도 중복 없음
    stations.ensure(False)
    assert db.q1("SELECT COUNT(*) AS c FROM stations WHERE id IN ('st_bowling','st_pool')")["c"] == 2
    # 현장 게임 영역·현황판·인쇄물에 보임
    z = S.student().get("/api/stations/zone").get_json()
    assert {"st_bowling", "st_pool"} <= {x["id"] for x in z["stations"]}
    assert {"st_bowling", "st_pool"} <= {x["id"] for x in S.app.test_client().get("/api/board/stations").get_json()["stations"]}
    p = S.adm.get("/admin/print/stations").get_data(as_text=True)
    assert "볼링" in p and "포켓볼" in p and "이기면 30포인트" in p
    # 포켓볼 2명 경기
    cs, mid = S.play("st_pool", 2)
    assert S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})["saved"]


# ================================================================ 인쇄물
def test_staff_card_print_has_qr_no_pin(S):
    setup_staff(S, 4, "박다트", "4821")
    html = S.adm.get("/admin/print/staff").get_data(as_text=True)
    assert "박다트 선생님" in html and "/staff?n=4" in html and "4821" not in html
    assert "휴대폰 카메라로 QR" in html and "비밀번호 없이 바로 들어가요" in html and "#k=" not in html
    assert S.adm.get(f"/api/admin/staff/{staff_id(4)}/qr.png").mimetype == "image/png"
    g = S.adm.get("/admin/print/staff_guide").get_data(as_text=True)
    assert "한 게임 담당 선생님 안내" in g and "화면 자동 꺼짐을 10분으로" in g and "4821" not in g
    g = S.adm.get("/admin/print/staff_guide?kind=market").get_data(as_text=True)
    assert "산타 마켓 담당 선생님 안내" in g
    assert S.app.test_client().get("/admin/print/staff").status_code == 302


# ================================================================ D. 산타 마켓 포인트 주기·빼기 (v4.6.3)
@pytest.fixture()
def M(S):
    setup_staff(S, 1, "김마켓", "3030")
    S.mc = staff_client(S, "3030", 1)
    return S


def give(c, sid, amount, kind="give", rid=None, reason=""):
    import uuid
    return c.post("/api/staff/market/adjust", json={"kind": kind, "student_id": sid, "amount": amount, "reason": reason,
                                                    "request_id": rid or uuid.uuid4().hex}).get_json()


def bal(sid):
    from app import db
    r = db.q1("SELECT coins_earned, coins_spent FROM students WHERE id=?", (sid,))
    return r["coins_earned"] - r["coins_spent"], r["coins_earned"]


def test_give_take_balance_ranking_ledger_notice(M):
    a = M.student("김하늘")
    r = give(M.mc, a.sid, 30, reason="보드게임")
    assert r["ok"] and r["coins"] == 30 and r["before"] == 0 and r["after"] == 30
    assert bal(a.sid) == (30, 30)   # 주기 = 잔액·랭킹 모두 +
    r = give(M.mc, a.sid, 25, kind="take", reason="간식 구매")
    assert r["ok"] and r["coins"] == 5
    assert bal(a.sid) == (5, 30)    # 빼기 = 랭킹 그대로
    from app import db
    led = db.q("SELECT * FROM coin_ledger WHERE student_id=? ORDER BY id", (a.sid,))
    assert [x["memo"] for x in led] == ["산타 마켓 주기(+30) · 보드게임 · 김마켓", "산타 마켓 빼기(-25) · 간식 구매 · 김마켓"]
    n = a.get("/api/notices").get_json() if a.get("/api/notices").status_code == 200 else None
    texts = [x["text"] for x in db.q("SELECT text FROM student_notices WHERE student_id=? ORDER BY id", (a.sid,))]
    assert "🎅 포인트 30을 받았어요 · 지금 30" in texts and "🎅 포인트 25를 썼어요 · 지금 5" in texts
    assert db.q1("SELECT COUNT(*) AS c FROM admin_log WHERE action IN ('market_points_give','market_points_take')")["c"] == 2
    # 학생 내역에도 같은 글
    lg = [x["what"] for x in a.get("/api/me/ledger").get_json()["ledger"]]
    assert "산타 마켓 주기(+30) · 보드게임 · 김마켓" in lg
    rk = a.get("/api/ranking").get_json()
    assert rk["rows"][0]["coins"] == 30
    del n


def test_max_insufficient_and_bad_amounts(M):
    a = M.student()
    r = give(M.mc, a.sid, 51)
    assert not r["ok"] and r["error"] == "한 번에 50까지 줄 수 있어요" and r["over_max"]
    assert give(M.mc, a.sid, 50)["ok"]
    r = give(M.mc, a.sid, 60, kind="take")
    assert not r["ok"] and r["error"] == "포인트가 10 부족해요" and r["insufficient"] and r["short"] == 10
    for bad in (0, -5, 1.5, "1.5", "abc", "", None, True, "-3", "1e2"):
        r = give(M.mc, a.sid, bad)
        assert not r["ok"] and r.get("bad_amount"), bad
    assert bal(a.sid) == (50, 50)
    # 최대값은 관리자 설정
    assert M.adm.post("/api/admin/staff/settings", json={"market_give_max": 100}).get_json()["ok"]
    assert give(M.mc, a.sid, 80)["ok"]


def test_request_id_idempotent(M):
    a = M.student()
    r1 = give(M.mc, a.sid, 20, rid="same-request-1")
    r2 = give(M.mc, a.sid, 20, rid="same-request-1")
    assert r1["ok"] and r2["ok"] and r2["duplicate"] and r1["id"] == r2["id"]
    assert bal(a.sid) == (20, 20)
    assert not give(M.mc, a.sid, 20, rid="bad")["ok"]   # 너무 짧은 요청 ID


def test_undo_appends_reverse_row_5min_then_admin_only(M):
    a = M.student()
    r = give(M.mc, a.sid, 40)
    t = give(M.mc, a.sid, 15, kind="take")
    from app import db
    n0 = db.q1("SELECT COUNT(*) AS c FROM coin_ledger")["c"]
    u = M.mc.post("/api/staff/market/undo", json={"id": t["id"]}).get_json()
    assert u["ok"] and u["coins"] == 40
    assert db.q1("SELECT COUNT(*) AS c FROM coin_ledger")["c"] == n0 + 1   # 덮어쓰지 않고 한 줄 더함
    assert not M.mc.post("/api/staff/market/undo", json={"id": t["id"]}).get_json()["ok"]   # 두 번 안 됨
    M.clock.advance(5 * 60 + 1)
    x = M.mc.post("/api/staff/market/undo", json={"id": r["id"]})
    assert x.status_code == 403 and x.get_json()["admin_only"]
    assert M.adm.post(f"/api/admin/market/points/{r['id']}/undo", json={}).get_json()["ok"]
    assert bal(a.sid) == (0, 0)
    rec = M.mc.get("/api/staff/market/recent").get_json()["records"]
    assert all(x["undone"] for x in rec)


def test_market_points_admin_records_xlsx_dashboard(M):
    a = M.student("김하늘")
    give(M.mc, a.sid, 30, reason="착한 행동")
    give(M.mc, a.sid, 10, kind="take")
    d = M.adm.get("/api/admin/market/points?q=ㄱㅎ").get_json()
    assert len(d["records"]) == 2 and d["records"][0]["staff_name"] == "김마켓"
    assert d["today"]["text"] == "오늘 산타 마켓: 주기 1건 +30 / 빼기 1건 -10"
    assert M.adm.get("/api/admin/dashboard").get_json()["market_points_today"]["text"] == d["today"]["text"]
    assert len(M.adm.get("/api/admin/market/points?kind=give").get_json()["records"]) == 1
    assert len(M.adm.get("/api/admin/market/points?staff=없는사람").get_json()["records"]) == 0
    x = M.adm.get("/api/admin/market/points.xlsx")
    assert x.status_code == 200
    from openpyxl import load_workbook
    ws = load_workbook(io.BytesIO(x.data)).active
    rows = list(ws.values)
    assert rows[0][:6] == ("번호", "시각", "이름", "학년", "종류", "포인트") and len(rows) == 3
    assert M.mc.get("/api/admin/market/points").status_code == 403


def test_market_search_hides_disabled_and_practice_and_recent(M):
    from app import db
    a = M.student("김하늘")
    b = M.student("김하준")
    c = M.student("김하율")
    db.connect().execute("UPDATE students SET disabled=1 WHERE id=?", (c.sid,))
    d = M.mc.get("/api/staff/market/search?q=" + "김ㅎ").get_json()
    assert {x["name"] for x in d["students"]} == {"김하늘", "김하준"}
    assert all("coins" in x and "grade" in x for x in d["students"])
    d = M.mc.get("/api/staff/market/search?q=ㄱㅎㄴ").get_json()
    assert [x["name"] for x in d["students"]] == ["김하늘"]
    assert M.mc.get("/api/staff/market/search?q=없는이름").get_json()["students"] == []
    # 비어 있으면 최근 5명(이 선생님이 처리한 학생)만
    assert M.mc.get("/api/staff/market/search?q=").get_json() == {"ok": True, "students": [], "recent": []}
    give(M.mc, a.sid, 5)
    give(M.mc, b.sid, 5)
    rec = M.mc.get("/api/staff/market/search?q=").get_json()["recent"]
    assert [x["name"] for x in rec] == ["김하준", "김하늘"]
    st = M.mc.get(f"/api/staff/market/student/{a.sid}").get_json()["student"]
    assert st["coins"] == 5
    assert M.mc.get(f"/api/staff/market/student/{c.sid}").status_code == 404
    cfg = M.mc.get("/api/staff/market/config").get_json()
    assert cfg["give_max"] == 50 and cfg["reasons"] == {"give": ["보드게임", "착한 행동", "기타"], "take": ["간식 구매", "기타"]}
    assert cfg["point_name"] == "포인트" and cfg["undo_min"] == 5


def test_point_name_on_pages_and_notices(M):
    a = M.student()
    html = a.get("/map").get_data(as_text=True)
    assert 'data-point-name="포인트"' in html and "/static/common/pointname.js" in html
    assert 'data-point-name' in M.app.test_client().get("/board").get_data(as_text=True)
    assert 'data-point-name' in M.app.test_client().get("/staff").get_data(as_text=True)
    adm_html = M.adm.get("/admin").get_data(as_text=True)
    assert "pointname.js" not in adm_html
    assert M.adm.post("/api/admin/staff/settings", json={"point_name": "별"}).get_json()["ok"]
    assert not M.adm.post("/api/admin/staff/settings", json={"point_name": "별코인"}).get_json()["ok"]
    give(M.mc, a.sid, 30)
    from app import db
    t = db.q1("SELECT text FROM student_notices WHERE student_id=? ORDER BY id DESC", (a.sid,))["text"]
    assert t == "🎅 별 30을 받았어요 · 지금 30"
    r = give(M.mc, a.sid, 40, kind="take")
    assert r["error"] == "별이 10 부족해요"
    assert M.adm.post("/api/admin/staff/settings", json={"point_name": "코인"}).get_json()["ok"]
    assert "pointname.js" not in a.get("/map").get_data(as_text=True)


def test_practice_wipe_includes_market_points(M):
    from app import practice
    assert "market_points" in [t[0] for t in practice.RECORD_TABLES]
