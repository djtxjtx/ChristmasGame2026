"""v4.10.6 현장 게임 태그를 찍으면 다른 게임 기록이 남아 있어도 바로 참가·짝이 된다."""
import pytest

from conftest import admin_client
from st_helpers import Ctx

NEW_SETUP = True
BOARD, MONKEY, DARTS, BOWL = "st_board", "st_monkey", "st_darts", "st_bowling"


@pytest.fixture()
def B(env, monkeypatch):
    app, clock = env
    from app import event_state, helpreq
    monkeypatch.setattr(helpreq, "_clock", clock)
    monkeypatch.setattr(event_state, "_clock", clock)
    return Ctx(app, clock, admin_client(app))


def scan(st, sid):
    from app import db
    code = db.q1("SELECT code FROM tags WHERE kind='STATION' AND game_id=?", (sid,))["code"]
    r = st.get("/t/" + code)
    assert r.status_code == 302, r.data
    return r.headers["Location"]


def manage(B, sid):
    return B.adm.get("/api/manage/" + sid).get_json()


def team(B, sid):
    return [[p["name"] for p in m["people"]] for m in manage(B, sid)["playing"]]


def save(B, sid, **outcomes):
    m = manage(B, sid)["playing"][0]
    want = {p["student_id"]: outcomes[p["name"]] for p in m["people"]}
    return B.adm.post(f"/api/manage/{sid}/result", json={"match_id": m["match_id"], "outcomes": want}).get_json()


def role(st, sid):
    return st.get("/api/stations/" + sid).get_json()["me"]["role"]


def test_two_phones_scan_every_game_in_a_row(B):
    """선생님이 결과를 아직 안 넣었어도, 두 명이 게임마다 차례로 찍으면 모두 바로 시작한다."""
    from app import db
    a, b = B.student(), B.student()
    for s in db.q("SELECT id, max_players FROM stations WHERE active=1 AND archived=0 AND auto_match=1 ORDER BY sort_order"):
        assert scan(a, s["id"]).endswith("joined=1"), s["id"]
        second = scan(b, s["id"])
        assert role(a, s["id"]) == "playing", s["id"]
        assert second.endswith("queued=1" if s["max_players"] == 1 else "joined=1"), (s["id"], second)
        assert team(B, s["id"]) == ([[a.name]] if s["max_players"] == 1 else [[a.name, b.name]])


def test_waiting_student_moves_to_the_new_game(B):
    a, b = B.student(), B.student()
    assert scan(a, BOARD).endswith("joined=1")          # 짝을 기다리다가
    assert scan(a, MONKEY).endswith("joined=1")         # 다른 게임을 찍으면 옮겨 감
    assert not manage(B, BOARD)["waiting"]              # 보드게임에 유령 대기가 남지 않음
    assert scan(b, MONKEY).endswith("joined=1")
    assert team(B, MONKEY) == [[a.name, b.name]]


def test_unrecorded_result_is_kept_and_can_be_saved_later(B):
    from app import db
    a, b, c = B.student(), B.student(), B.student()
    scan(a, MONKEY), scan(b, MONKEY)
    assert scan(a, DARTS).endswith("joined=1")
    assert team(B, MONKEY) == [[a.name, b.name]] and team(B, DARTS) == [[a.name]]
    assert role(a, MONKEY) == "playing" and role(a, DARTS) == "playing"
    before = B.coins(a)["coins_earned"]
    assert save(B, MONKEY, **{a.name: "win", b.name: "lose"})["ok"]
    assert B.coins(a)["coins_earned"] > before
    assert role(a, DARTS) == "playing"                  # 새 게임은 그대로
    assert save(B, DARTS, **{a.name: "lose"})["ok"]
    assert not db.q("SELECT 1 FROM station_matches WHERE status IN ('gather','playing','result_wait')")
    assert scan(c, DARTS).endswith("joined=1")


def test_queued_student_with_unrecorded_result_is_called(B):
    a, b = B.student(), B.student()
    scan(b, BOWL)                                       # b 는 볼링 결과가 아직 없음
    scan(a, DARTS)
    assert scan(b, DARTS).endswith("queued=1") and role(b, DARTS) == "queue"
    assert b.get("/api/me/status").get_json()["ok"]
    assert save(B, DARTS, **{a.name: "win"})["ok"]
    assert role(b, DARTS) == "called"
    assert scan(b, DARTS).endswith("arrived=1") and team(B, DARTS) == [[b.name]]


def test_scan_again_is_harmless(B):
    a = B.student()
    scan(a, BOARD), scan(a, BOARD)
    assert len(manage(B, BOARD)["waiting"]) == 1 and len(manage(B, BOARD)["waiting"][0]["people"]) == 1


def test_signup_after_scan_comes_back_to_the_tag(B):
    r = B.app.test_client().get("/t/BOARD03?k=abc&q=1")
    loc = r.headers.get("Location", "")
    assert loc.startswith("/login?next=") and "&" not in loc      # 뒤 값(&q=1)이 잘리지 않음


SWING = "st_swing"


def test_yesterdays_match_does_not_block_today(B):
    """결과를 안 넣은 엉덩이 털기 경기가 남아 있어도 새로 찍은 두 명이 바로 짝이 되고, 예전 경기 결과도 넣을 수 있다."""
    a, b, c, d = (B.student() for _ in range(4))
    scan(a, SWING), scan(b, SWING)
    assert scan(c, SWING).endswith("queued=1")          # 방금 시작한 경기는 자리를 지킴
    B.clock.advance(3600)
    assert role(c, SWING) in ("called", "queue", "none")
    c.post(f"/api/stations/{SWING}/leave", json={})
    for x in (c, d):
        assert scan(x, SWING).endswith("joined=1")
    assert team(B, SWING) == [[a.name, b.name], [c.name, d.name]]
    assert save(B, SWING, **{a.name: "win", b.name: "lose"})["ok"]
    assert team(B, SWING) == [[c.name, d.name]] and role(c, SWING) == "playing"


def test_same_two_students_can_play_again_after_forgotten_result(B):
    a, b = B.student(), B.student()
    scan(a, SWING), scan(b, SWING)
    B.clock.advance(3600)
    assert scan(a, SWING).endswith("joined=1") and role(a, SWING) == "gather"
    assert scan(b, SWING).endswith("joined=1") and role(b, SWING) == "playing"
    assert len(team(B, SWING)) == 2


def test_no_ghost_partner(B):
    a, b, c = B.student(), B.student(), B.student()
    scan(a, SWING)
    B.clock.advance(3600)
    assert scan(b, SWING).endswith("joined=1") and role(b, SWING) == "gather" and role(a, SWING) == "none"
    assert scan(c, SWING).endswith("joined=1")
    assert team(B, SWING) == [[b.name, c.name]]


def test_next_pair_starts_with_one_tap(B):
    a, b, c, d = (B.student() for _ in range(4))
    for x in (a, b, c, d):
        scan(x, SWING)
    assert save(B, SWING, **{a.name: "win", b.name: "lose"})["ok"]
    assert role(c, SWING) == role(d, SWING) == "called"
    for x in (c, d):
        assert x.post(f"/api/stations/{SWING}/arrive", json={}).get_json()["arrived"]
    assert team(B, SWING) == [[c.name, d.name]]


def test_page_without_tag_says_how_to_scan(B):
    """지도 등에서 태그 없이 연 화면은 눌러도 안 되는 [참가하기] 대신 찍는 방법을 보여 준다."""
    a = B.student()
    assert a.get("/api/stations/" + SWING).get_json()["need_tag"]
    assert a.post(f"/api/stations/{SWING}/join", json={}).get_json()["need_tag"]
    assert scan(a, SWING).endswith("joined=1")
    a.post(f"/api/stations/{SWING}/leave", json={})
    d = a.get("/api/stations/" + SWING).get_json()
    assert d["can_join"] and not d["need_tag"]


@pytest.mark.parametrize("q", ["", "?q=1"])      # NFC 태그 / 인쇄한 QR
def test_every_game_scan_match_result_and_next(B, q):
    """모든 현장 게임: 찍기 → 짝(또는 혼자) 시작 → 자리가 차면 줄 → 결과 → 다음 차례 → 결과를 잊은 경기가 있어도 새로 시작."""
    from app import db
    games = db.q("SELECT s.id, s.max_players AS n, s.sets, t.code FROM stations s JOIN tags t ON t.game_id=s.id AND t.kind='STATION' "
                 "WHERE s.active=1 AND s.archived=0 ORDER BY s.sort_order")
    assert len(games) == len({g["id"] for g in games}) >= 7
    for g in games:
        sid, n = g["id"], g["n"]

        def go(st):
            r = st.get("/t/" + g["code"] + q)
            assert r.status_code == 302, (sid, r.data)
            return r.headers["Location"].split("?")[1]
        full = [B.student() for _ in range(n * g["sets"])]
        assert [go(x) for x in full] == ["joined=1"] * len(full), sid
        assert team(B, sid) == [[x.name for x in full[i:i + n]] for i in range(0, len(full), n)], sid
        nxt = [B.student() for _ in range(n)]
        assert [go(x) for x in nxt] == ["queued=1"] * n, sid
        outcome = {x.name: ("win" if i == 0 else "lose") for i, x in enumerate(full[:n])}
        assert save(B, sid, **outcome)["ok"], sid
        assert B.coins(full[0])["coins_earned"] > 0, sid
        assert [role(x, sid) for x in nxt] == ["called"] * n, sid
        for x in nxt:
            assert x.post(f"/api/stations/{sid}/arrive", json={}).get_json()["arrived"], sid
        assert [x.name for x in nxt] in team(B, sid), sid
        B.clock.advance(3600)      # 결과를 하나도 안 넣고 한 시간
        late = [B.student() for _ in range(n)]
        assert [go(x) for x in late] == ["joined=1"] * n and role(late[0], sid) == "playing", sid
        for _ in range(len(team(B, sid))):
            names = team(B, sid)[0]
            assert save(B, sid, **{x: ("win" if i == 0 else "lose") for i, x in enumerate(names)})["ok"], sid
        assert not team(B, sid)
