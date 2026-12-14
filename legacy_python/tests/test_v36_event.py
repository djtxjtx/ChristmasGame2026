"""v3.6 (수정) 행사 진행 상태: 시간 제한 없음 — 선생님이 [행사 종료]를 누를 때만 종료."""
import glob
import os

import pytest

from conftest import admin_client
from test_api import SAMPLE, enable_sample, play_once, signup

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


@pytest.fixture()
def ev(env, monkeypatch):
    app, clock = env
    from app import event_state
    monkeypatch.setattr(event_state, "_clock", clock)
    adm = admin_client(app)
    enable_sample(adm)
    return app, clock, adm


def coins(c):
    return c.get("/api/me/status").get_json()["me"]["coins_earned"]


def test_no_automatic_end_however_long(ev):
    app, clock, adm = ev
    c = signup(app)
    clock.advance(3 * 24 * 3600)                       # 사흘이 지나도
    d = adm.get("/api/admin/dashboard").get_json()
    assert d["event"]["status"] == "running" and d["event"]["shop_open"] is True
    assert d["event"]["elapsed_sec"] >= 3 * 24 * 3600 - 5
    s, r = play_once(c, clock)
    assert r.get_json()["result"]["coins"] > 0         # 보상 계속
    m = c.get("/api/map").get_json()
    assert m["event"]["ended"] is False and m["event_remaining"] is None


def test_end_blocks_new_games_and_grace_rewards(ev):
    app, clock, adm = ev
    c1, c2 = signup(app, "김하나"), signup(app, "김두리")
    s1 = c1.post("/api/session/start", json={"game_id": SAMPLE}).get_json()
    s2 = c2.post("/api/session/start", json={"game_id": SAMPLE}).get_json()
    clock.advance(20)
    r = adm.post("/api/admin/event", json={"action": "end"}).get_json()
    assert r["ok"] and r["event"]["status"] == "ended"
    # 새 게임 시작 차단 + 안내
    x = c1.post("/api/session/start", json={"game_id": SAMPLE})
    assert x.status_code == 403 and "행사가 끝났어요! 선물 상점에서 선물을 교환하세요" in x.get_json()["error"]
    info = c1.get(f"/api/play/{SAMPLE}/info").get_json()
    assert info["playable"] is False and "행사가 끝났어요" in info["block_reason"]
    assert c1.get("/api/map").get_json()["event"]["ended"] is True
    # c2 는 일시정지(게임 시간은 멈추고 실제 시간만 흐름)
    c2.post("/api/session/pause", json={"session_id": s2["session_id"]})
    # 유예 2분 안 제출 → 보상 인정
    clock.advance(5)
    r1 = c1.post("/api/session/submit", json={"session_id": s1["session_id"], "submit_key": s1["submit_key"],
                                               "result": {"score": 12, "taps": 12}}).get_json()
    assert r1["ok"] and r1["result"]["coins"] > 0 and not r1.get("event_ended")
    # 유예가 지난 제출 → 보상 없음
    clock.advance(120)
    before = coins(c2)
    r2 = c2.post("/api/session/submit", json={"session_id": s2["session_id"], "submit_key": s2["submit_key"],
                                               "result": {"score": 12, "taps": 12}}).get_json()
    assert r2["ok"] and r2["event_ended"] and r2["result"]["coins"] == 0
    assert coins(c2) == before


def test_grace_is_admin_configurable(ev):
    app, clock, adm = ev
    assert adm.post("/api/admin/event", json={"action": "grace", "grace_sec": 300}).get_json()["ok"]
    assert adm.post("/api/admin/event", json={"action": "grace", "grace_sec": -1}).get_json()["ok"] is False
    c = signup(app)
    s = c.post("/api/session/start", json={"game_id": SAMPLE}).get_json()
    clock.advance(20)
    c.post("/api/session/pause", json={"session_id": s["session_id"]})
    adm.post("/api/admin/event", json={"action": "end"})
    clock.advance(250)                                 # 2분은 넘었지만 5분 유예 안
    r = c.post("/api/session/submit", json={"session_id": s["session_id"], "submit_key": s["submit_key"],
                                             "result": {"score": 12, "taps": 12}}).get_json()
    assert r["result"]["coins"] > 0


def test_resume_event_restores_rewards(ev):
    app, clock, adm = ev
    c = signup(app)
    adm.post("/api/admin/event", json={"action": "end"})
    assert c.post("/api/session/start", json={"game_id": SAMPLE}).status_code == 403
    r = adm.post("/api/admin/event", json={"action": "resume"}).get_json()
    assert r["event"]["status"] == "running"
    s, res = play_once(c, clock)
    assert res.get_json()["result"]["coins"] > 0


def test_shop_closes_only_by_button(ev):
    app, clock, adm = ev
    from app import event_state
    adm.post("/api/admin/event", json={"action": "end"})
    clock.advance(10 * 3600)
    assert event_state.shop_open() is True             # 종료 후 시간이 지나도 자동 마감 없음
    adm.post("/api/admin/event", json={"action": "close_shop"})
    assert event_state.shop_open() is False
    d = adm.get("/api/admin/dashboard").get_json()
    assert d["event"]["shop_open"] is False
    adm.post("/api/admin/event", json={"action": "open_shop"})
    assert event_state.shop_open() is True


def test_ended_state_survives_restart(ev):
    app, clock, adm = ev
    adm.post("/api/admin/event", json={"action": "end"})
    from app import bootstrap, event_state
    bootstrap.init_all(backup=False)
    assert event_state.is_ended()


def test_no_remaining_time_or_countdown_anywhere():
    """남은 시간·종료 10/5/1분 안내가 화면 어디에도 없음(학생·관리자·교사·프로그램 창)."""
    pats = ["남은 행사 시간", "남은 시간", "행사 타이머", "행사 시간(분)", "event_minutes", "분 전에 행사"]
    files = [p for p in glob.glob(os.path.join(ROOT, "static", "**", "*.*"), recursive=True) if p.endswith((".js", ".html"))]
    files.append(os.path.join(ROOT, "app", "main.py"))
    bad = []
    for p in files:
        t = open(p, encoding="utf-8").read()
        for s in pats:
            if s in t:
                bad.append((os.path.relpath(p, ROOT), s))
    assert not bad, bad
