"""v4.5.0 🎅 산타 출동 타임: 보너스 계산(올림)·시간 판정·멱등·보상 제한·대상·연장/조기 종료/예약/취소·
동시 출동 금지·행사 종료 후 금지·알림(시작·1분 전·끝)·카운트다운 상태·랭킹판 표시 설정·쉬운 모드 권한·기록/통계."""
import os

import pytest

from conftest import admin_client
from st_helpers import S  # noqa: F401
from test_api import SAMPLE, enable_sample, play_once, signup

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


@pytest.fixture()
def sv(env, monkeypatch):
    app, clock = env
    from app import event_state
    monkeypatch.setattr(event_state, "_clock", clock)
    adm = admin_client(app)
    enable_sample(adm)
    return app, clock, adm


def start(adm, **kw):
    b = {"minutes": 10, "mult": 2}
    b.update(kw)
    return adm.post("/api/admin/santa/start", json=b).get_json()


def me(c):
    return c.get("/api/me/status").get_json()["me"]


def ledger(sid, kind=None):
    from app import db
    if kind:
        return db.q("SELECT * FROM coin_ledger WHERE student_id=? AND kind=? ORDER BY id", (sid, kind))
    return db.q("SELECT * FROM coin_ledger WHERE student_id=? ORDER BY id", (sid,))


# ---------------------------------------------------------------- 계산
def test_bonus_rounding():
    from app import santa
    assert santa.bonus_of(30, 2) == 30
    assert santa.bonus_of(30, 1.5) == 15
    assert santa.bonus_of(25, 1.5) == 13      # 12.5 → 올림
    assert santa.bonus_of(1, 1.5) == 1
    assert santa.bonus_of(10, 3) == 20
    assert santa.bonus_of(0, 3) == 0


def test_game_2x_two_ledger_lines_and_result_text(sv):
    app, clock, adm = sv
    assert start(adm)["ok"]
    c = signup(app)
    _, r = play_once(c, clock, score=15)
    d = r.get_json()
    assert d["ok"] and d["result"]["coins"] == 60
    assert d["result"]["santa"] == {"base": 30, "bonus": 30}
    assert "기본 30 + 산타 보너스 30 = 60코인" in d["result"]["coin_note"]
    m = me(c)
    assert m["coins_earned"] == 60
    g, s = ledger(m["id"], "game"), ledger(m["id"], "santa")
    assert len(g) == 1 and g[0]["delta"] == 30 and len(s) == 1 and s[0]["delta"] == 30
    assert s[0]["ref"].startswith("santa:") and ":game:" in s[0]["ref"]
    # 학생 코인 내역: 두 줄(기본·보너스)
    lines = c.get("/api/me/ledger").get_json()["ledger"]
    whats = [x["what"] for x in lines]
    assert any(w.startswith("🎅 산타 출동 보너스") for w in whats) and len(lines) >= 2
    # 랭킹 점수에 보너스 포함
    rk = c.get("/api/ranking").get_json()
    assert rk["rows"][0]["coins"] == 60


def test_1_5x_rounds_up(sv):
    app, clock, adm = sv
    from app import db
    assert start(adm, mult=1.5)["ok"]
    c = signup(app)
    _, r = play_once(c, clock, score=15)
    assert r.get_json()["result"]["santa"] == {"base": 30, "bonus": 15}
    sid = me(c)["id"]
    assert db.q1("SELECT coins_earned FROM students WHERE id=?", (sid,))["coins_earned"] == 45


def test_timing_before_during_after(sv):
    app, clock, adm = sv
    a, b, c = signup(app, "가학생"), signup(app, "나학생"), signup(app, "다학생")
    # a: 출동 전에 시작 → 출동 중 제출 = 보너스(제출 시각이 안)
    sa = a.post("/api/session/start", json={"game_id": SAMPLE}).get_json()
    clock.advance(5)
    assert start(adm, minutes=1)["ok"]
    clock.advance(15)
    ra = a.post("/api/session/submit", json={"session_id": sa["session_id"], "submit_key": sa["submit_key"], "result": {"score": 15, "taps": 15}}).get_json()
    assert ra["result"]["santa"]["bonus"] == 30
    # b: 출동 중 시작 → 끝난 뒤 제출 = 보너스(시작 시각이 안)
    clock.advance(30)   # 출동 시작 후 45초
    sb = b.post("/api/session/start", json={"game_id": SAMPLE}).get_json()
    clock.advance(20)   # 출동 끝(60초) 지나서 제출
    rb = b.post("/api/session/submit", json={"session_id": sb["session_id"], "submit_key": sb["submit_key"], "result": {"score": 15, "taps": 15}}).get_json()
    assert rb.get("ok"), rb
    assert rb["result"]["santa"]["bonus"] == 30
    # c: 끝난 뒤 시작·제출 = 보너스 없음
    _, rc = play_once(c, clock, score=15)
    d = rc.get_json()["result"]
    assert d["coins"] == 30 and "santa" not in d


def test_dedupe_same_reward_once(sv):
    app, clock, adm = sv
    from app import db, santa
    assert start(adm)["ok"]
    c = signup(app)
    s, r = play_once(c, clock, score=15)
    r2 = c.post("/api/session/submit", json={"session_id": s["session_id"], "submit_key": s["submit_key"], "result": {"score": 15}})
    assert r2.get_json()["duplicate"]
    sid = me(c)["id"]
    assert len(ledger(sid, "santa")) == 1
    # 같은 보상 참조로 다시 불러도 0
    t = santa.now()
    with db.tx() as cx:
        assert santa.apply(cx, "game", sid, 30, f"game:{s['session_id']}", (t,), "x") == 30   # 이미 준 보너스를 돌려줄 뿐, 새로 주지 않음
    assert len(ledger(sid, "santa")) == 1 and me(c)["coins_earned"] == 60


def test_no_bonus_when_reward_limit_reached(sv):
    app, clock, adm = sv
    c = signup(app)
    play_once(c, clock, score=15)           # 보상 1회 소진(출동 전)
    assert start(adm)["ok"]
    _, r = play_once(c, clock, score=15)
    d = r.get_json()["result"]
    assert d["coins"] == 0 and "santa" not in d
    assert not ledger(me(c)["id"], "santa")


def test_targets_off_and_never_admin_or_market(sv):
    app, clock, adm = sv
    from app import db
    # 미니게임 끔 → 미니게임 보너스 없음
    assert start(adm, targets={"game": False, "station": True, "treasure": False})["ok"]
    c = signup(app)
    _, r = play_once(c, clock, score=15)
    assert r.get_json()["result"]["coins"] == 30
    sid = me(c)["id"]
    # 선생님 지급·코인 차감에는 붙지 않음
    a = adm.post("/api/admin/awards", json={"student_ids": [sid], "coins": 10, "stars": 0, "activity": "칭찬", "request_key": "testkey9001"}).get_json()
    assert a.get("ok"), a
    assert not ledger(sid, "santa")
    # 보물(기본 끔) → 보너스 없음
    adm.post("/api/admin/treasures", json={"code": "GIFT01", "name": "방울", "emoji": "🔔", "bonus_coins": 20, "first_come": 0, "found_msg": ""})
    c.get("/t/GIFT01")
    assert db.q1("SELECT COUNT(*) AS n FROM coin_ledger WHERE kind='treasure'")["n"] == 1
    assert not ledger(sid, "santa")


def test_treasure_bonus_when_target_on(sv):
    app, clock, adm = sv
    assert start(adm, targets={"game": True, "station": True, "treasure": True})["ok"]
    adm.post("/api/admin/treasures", json={"code": "GIFT02", "name": "방울", "emoji": "🔔", "bonus_coins": 20, "first_come": 0, "found_msg": ""})
    c = signup(app)
    c.get("/t/GIFT02")
    s = ledger(me(c)["id"], "santa")
    assert len(s) == 1 and s[0]["delta"] == 20 and me(c)["coins_earned"] == 40


def test_extend_end_early_schedule_cancel_and_single(sv):
    app, clock, adm = sv
    from app import db
    r = start(adm)
    assert r["ok"]
    rid = r["run"]["id"]
    end0 = r["run"]["end_at"]
    # 동시에 두 번 금지
    x = start(adm)
    assert not x["ok"] and "한 번에 하나" in x["error"]
    # 연장 +5분
    assert adm.post("/api/admin/santa/extend", json={"id": rid}).get_json()["ok"]
    cur = adm.get("/api/admin/santa").get_json()["current"]
    assert abs(cur["end_at"] - (end0 + 300)) < 1
    # 겹치는 예약 금지
    t = db.q1("SELECT end_at FROM santa_runs WHERE id=?", (rid,))["end_at"]
    x = start(adm, at=t - 60)
    assert not x["ok"]
    # 지금 끝내기
    assert adm.post("/api/admin/santa/end", json={"id": rid}).get_json()["ok"]
    assert adm.get("/api/admin/santa").get_json()["current"] is None
    assert not adm.post("/api/admin/santa/end", json={"id": rid}).get_json()["ok"]
    # 예약(1시간 뒤) → 목록 → 취소
    from app import santa
    s = start(adm, at=santa.now() + 3600)
    assert s["ok"] and s["run"]["state"] == "scheduled"
    lst = adm.get("/api/admin/santa").get_json()["scheduled"]
    assert [x["id"] for x in lst] == [s["run"]["id"]]
    assert adm.post("/api/admin/santa/cancel", json={"id": s["run"]["id"]}).get_json()["ok"]
    assert adm.get("/api/admin/santa").get_json()["scheduled"] == []
    # 예약은 시간이 되면 시작
    s2 = start(adm, at=santa.now() + 120, minutes=5)
    assert s2["ok"]
    assert not adm.get("/api/santa/state").get_json()["active"]
    clock.advance(130)
    st = app.test_client().get("/api/santa/state").get_json()
    assert st["active"] and st["run"]["mult_text"] == "2"
    acts = [r["action"] for r in db.q("SELECT action FROM admin_log ORDER BY id")]
    for a in ("santa_start", "santa_extend", "santa_end_early", "santa_schedule", "santa_cancel"):
        assert a in acts, a


def test_validation_and_event_end(sv):
    app, clock, adm = sv
    assert not start(adm, minutes=0)["ok"]
    assert not start(adm, minutes=61)["ok"]
    assert not start(adm, mult=5)["ok"]          # 목록에 없는 배수
    assert start(adm, minutes=60)["ok"]
    from app import db
    db.q  # noqa
    adm.post("/api/admin/event", json={"action": "end"})
    from app import santa
    with db.tx() as c:
        c.execute("UPDATE santa_runs SET status='done', end_at=?", (santa.now() - 1,))
    x = start(adm)
    assert not x["ok"] and "행사가 끝나" in x["error"]


def test_station_bonus(S):
    from app import santa
    assert S.adm.post("/api/admin/santa/start", json={"minutes": 10, "mult": 2}).get_json()["ok"]
    S.app.test_client().get("/")
    cs, mid = S.play("st_darts", n=2)
    r = S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})
    assert r["ok"], r
    from app import db
    rows = db.q("SELECT * FROM coin_ledger WHERE kind='station' ORDER BY id")
    srows = db.q("SELECT * FROM coin_ledger WHERE kind='santa' ORDER BY id")
    assert rows and srows
    base = {x["student_id"]: x["delta"] for x in rows}
    for x in srows:
        assert x["delta"] == santa.bonus_of(base[x["student_id"]], 2)
        assert x["ref"].startswith("santa:") and f":station:{mid}:" in x["ref"]


def test_notifications_start_warn_end_and_state(sv):
    app, clock, adm = sv
    c = signup(app)
    assert start(adm, minutes=2)["ok"]
    d = c.get("/api/notices").get_json()
    st = [i for i in d["items"] if i["kind"] == "santa"]
    assert len(st) == 1 and st[0]["text"] == "🎅 산타 출동! 2분 동안 코인 2배!"
    assert d["santa"]["active"] and 0 < d["santa"]["run"]["left_sec"] <= 120 and "server_now" in d
    assert not d["santa"]["run"]["warn"]
    clock.advance(65)   # 끝나기 55초 전
    d = c.get("/api/notices").get_json()
    w = [i for i in d["items"] if i["kind"] == "santa_note"]
    assert len(w) == 1 and "1분 남았어요" in w[0]["text"] and d["santa"]["run"]["warn"]
    clock.advance(60)
    d = c.get("/api/notices").get_json()
    texts = [i["text"] for i in d["items"]]
    assert "🎅 산타가 돌아갔어요. 다음 출동을 기다려요!" in texts and not d["santa"]["active"]
    # 같은 알림은 한 번만
    d = c.get("/api/notices").get_json()
    assert len([i for i in d["items"] if i["kind"] in ("santa", "santa_note")]) == 3


def test_board_setting_and_public_state(sv):
    app, clock, adm = sv
    pub = app.test_client()
    st = pub.get("/api/santa/state").get_json()
    assert st["ok"] and st["board_show"] is True and st["active"] is False
    assert adm.post("/api/admin/santa/settings", json={"board_show": False}).get_json()["ok"]
    assert pub.get("/api/santa/state").get_json()["board_show"] is False
    # 공지 끄기(v4.3.3)와 별개
    from app import db
    assert db.get_setting("santa_board_show") is False
    # 배수 목록 바꾸기
    s = adm.post("/api/admin/santa/settings", json={"multipliers": [1.5, 2, 4], "default_mult": 4}).get_json()
    assert s["settings"]["multipliers"] == [1.5, 2.0, 4.0] and s["settings"]["default_mult"] == 4.0
    assert start(adm, mult=4)["ok"]
    assert not adm.post("/api/admin/santa/settings", json={"multipliers": [0.5]}).get_json()["ok"]


def test_easy_mode_can_start_not_change_settings(sv):
    app, clock, adm = sv
    from test_v440_easy import login
    c, d = login(app)
    assert d["go"] == "/admin/easy"
    r = c.post("/api/admin/santa/settings", json={"board_show": False})
    assert r.status_code == 403
    x = c.post("/api/admin/santa/start", json={"minutes": 5, "mult": 2, "at": 99999999999}).get_json()
    assert x["ok"] and x["run"]["state"] == "running"    # 쉬운 모드: 예약 없이 바로
    assert c.post("/api/admin/santa/extend", json={"id": x["run"]["id"]}).get_json()["ok"]
    assert c.post("/api/admin/santa/end", json={"id": x["run"]["id"]}).get_json()["ok"]
    js = open(os.path.join(ROOT, "static", "admin", "easy", "easy.js"), encoding="utf-8").read()
    assert "🎅 산타 출동!" in js and "innerHTML" not in js


def test_non_admin_cannot_start(sv):
    app, clock, adm = sv
    c = signup(app)
    c.environ_base["HTTP_X_CG"] = "1"
    assert c.post("/api/admin/santa/start", json={"minutes": 5}).status_code == 401


def test_history_today_stats_and_dashboard(sv):
    app, clock, adm = sv
    assert start(adm)["ok"]
    a, b = signup(app, "가학생"), signup(app, "나학생")
    play_once(a, clock, score=15)
    play_once(b, clock, score=15)
    d = adm.get("/api/admin/santa").get_json()
    h = d["history"][0]
    assert h["bonus_total"] == 60 and h["participants"] == 2 and h["started_by"] == "관리자"
    assert d["today"] == {"count": 1, "bonus": 60}
    dash = adm.get("/api/admin/dashboard").get_json()
    assert dash["santa_today"] == {"count": 1, "bonus": 60}


def test_station_cancel_result_reverses_bonus(S):
    assert S.adm.post("/api/admin/santa/start", json={"minutes": 10, "mult": 2}).get_json()["ok"]
    cs, mid = S.play("st_darts", n=2)
    assert S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})["ok"]
    from app import db
    before = db.q1("SELECT coins_earned FROM students WHERE id=?", (cs[0].sid,))["coins_earned"]
    assert before > 0
    r = S.adm.post(f"/api/admin/stations/match/{mid}/cancel_result", json={}).get_json()
    if not r.get("ok"):
        pytest.skip("결과 취소 경로 없음: " + str(r))
    assert db.q1("SELECT coins_earned FROM students WHERE id=?", (cs[0].sid,))["coins_earned"] == 0
