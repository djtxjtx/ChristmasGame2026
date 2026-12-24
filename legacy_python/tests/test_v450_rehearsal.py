"""v4.5.0 🧪 리허설 모드: 연습 표시(모든 기록 종류)·평소 제외/리허설 중 연습만·연습 학생 로그인 제한·숨김·띠,
연습 기록 지우기(정확성·재고 복구·다시 계산·확인 문장+비밀번호·백업·검증 실패 시 전체 취소·백업 안 연습 기록),
이전 기록을 연습으로 바꾸기(범위·학생·미리 보기 숫자), 행사 시작 경고·행사 시작 뒤 리허설 금지."""
import glob
import os
import sqlite3

import pytest

from conftest import admin_client
from st_helpers import S  # noqa: F401
from test_api import enable_sample, play_once, signup

PW = "teacher123"


@pytest.fixture()
def rv(env, monkeypatch):
    app, clock = env
    from app import event_state, practice
    monkeypatch.setattr(event_state, "_clock", clock)
    monkeypatch.setattr(practice, "_extra_check", None)
    adm = admin_client(app)
    enable_sample(adm)
    return app, clock, adm


def me(c):
    return c.get("/api/me/status").get_json()["me"]


def rstart(adm):
    d = adm.post("/api/admin/practice/start", json={}).get_json()
    assert d["ok"], d
    return d


def rstop(adm):
    d = adm.post("/api/admin/practice/stop", json={}).get_json()
    assert d["ok"], d
    return d


def wipe(adm, text="연습 기록 지우기", pw=PW):
    return adm.post("/api/admin/practice/wipe", json={"confirm_text": text, "password": pw}).get_json()


def real_snapshot():
    """실제 기록(연습 표시 0) 전체를 표별로 — 지우기 전후 비교용. 미션 진행·학생 합계는 다시 계산되므로 따로 본다."""
    from app import db, practice
    c = db.connect()
    out = {}
    for t, _, _ in practice._tables(c):
        if t in ("completions", "admin_log", "student_notices"):
            continue
        out[t] = [tuple(r) for r in c.execute(f"SELECT * FROM {t} WHERE is_practice=0 ORDER BY rowid")]
    return out


def practice_rows():
    from app import practice
    return sum(practice.counts()["tables"].values())


# ---------------------------------------------------------------- 연습 표시
def test_rehearsal_marks_all_new_records(rv):
    app, clock, adm = rv
    from app import db
    real = signup(app, "실제학생")
    play_once(real, clock, score=15)
    assert practice_rows() == 0
    rstart(adm)
    play_once(real, clock, score=12)                      # 플레이·미션·코인 내역
    sid = me(real)["id"]
    adm.post("/api/admin/awards", json={"student_ids": [sid], "coins": 5, "stars": 0, "activity": "칭찬", "request_key": "testkey5001"})
    adm.post("/api/admin/announce", json={"text": "연습 공지", "minutes": 5})
    adm.post("/api/admin/treasures", json={"code": "GIFT09", "name": "방울", "emoji": "🔔", "bonus_coins": 7, "first_come": 0, "found_msg": ""})
    real.get("/t/GIFT09")
    real.get("/api/notices")
    c = db.connect()
    for t in ("play_sessions", "coin_ledger", "treasure_finds", "student_notices", "admin_log"):
        assert c.execute(f"SELECT COUNT(*) FROM {t} WHERE is_practice=1").fetchone()[0] > 0, t
    # 리허설 전 기록은 그대로 실제
    assert c.execute("SELECT COUNT(*) FROM play_sessions WHERE is_practice=0").fetchone()[0] == 1
    # 켜기 로그는 실제 기록(감사 로그는 남겨야 함)
    assert db.q1("SELECT is_practice FROM admin_log WHERE action='rehearsal_start'")["is_practice"] == 0
    # 리허설 중 랭킹 = 연습 기록만 (실제 30 은 안 보이고 연습 코인만)
    rows = real.get("/api/ranking").get_json()["rows"]
    pc = db.q1("SELECT COALESCE(SUM(delta),0) AS s FROM coin_ledger WHERE student_id=? AND is_practice=1 AND kind<>'treasure'", (sid,))["s"]
    assert rows[0]["coins"] in (pc, pc + 7)
    rstop(adm)
    # 평소: 연습 코인은 랭킹·통계에서 빠짐
    rows = real.get("/api/ranking").get_json()["rows"]
    assert rows[0]["coins"] == 30
    assert db.q1("SELECT is_practice FROM admin_log WHERE action='rehearsal_end'")["is_practice"] == 0


def test_station_and_santa_records_marked(S):
    from app import db
    assert S.adm.post("/api/admin/practice/start", json={}).get_json()["ok"]
    assert S.adm.post("/api/admin/santa/start", json={"minutes": 10, "mult": 2}).get_json()["ok"]
    cs, mid = S.play("st_darts", n=2)
    assert S.save(mid, {cs[0].sid: "win", cs[1].sid: "lose"})["ok"]
    for t in ("station_matches", "station_participants", "santa_runs"):
        assert db.q1(f"SELECT COUNT(*) AS n FROM {t} WHERE is_practice=0")["n"] == 0, t
        assert db.q1(f"SELECT COUNT(*) AS n FROM {t} WHERE is_practice=1")["n"] > 0, t
    assert db.q1("SELECT COUNT(*) AS n FROM coin_ledger WHERE kind='santa' AND is_practice=1")["n"] > 0


# ---------------------------------------------------------------- 연습 학생
def test_practice_students_login_and_hidden(rv):
    app, clock, adm = rv
    # 리허설 전에는 만들 수 없음
    d = adm.post("/api/admin/practice/students", json={"count": 3}).get_json()
    assert not d["ok"]
    rstart(adm)
    d = adm.post("/api/admin/practice/students", json={"count": 4, "pin": "4321"}).get_json()
    assert d["ok"] and [m["name"] for m in d["made"]] == ["연습학생01", "연습학생02", "연습학생03", "연습학생04"]
    assert len({m["grade"] for m in d["made"]}) >= 3        # 학년대 고루
    # 기본 10명
    d10 = adm.post("/api/admin/practice/students", json={}).get_json()
    assert len(d10["made"]) == 10 and d10["made"][0]["name"] == "연습학생05"
    c = app.test_client()
    assert c.post("/api/login", json={"name": "연습학생01", "pin": "4321"}).get_json()["ok"]
    assert c.get("/api/me/status").status_code == 200
    # 리허설 중에는 관리자 학생 목록에도 보임
    names = [s["name"] for s in adm.get("/api/admin/students").get_json()["students"]]
    assert "연습학생01" in names
    rstop(adm)
    # 리허설 밖: 로그인 불가, 기존 로그인도 끊김, 목록·랭킹에서 숨김
    assert c.get("/api/me/status").status_code == 401
    r = app.test_client().post("/api/login", json={"name": "연습학생01", "pin": "4321"})
    assert r.status_code == 403 and "리허설" in r.get_json()["error"]
    names = [s["name"] for s in adm.get("/api/admin/students").get_json()["students"]]
    assert not any(n.startswith("연습학생") for n in names)
    real = signup(app, "실제학생")
    rows = real.get("/api/ranking").get_json()["rows"]
    assert not any(r["name"].startswith("연습학생") for r in rows)
    dash = adm.get("/api/admin/dashboard").get_json()
    assert dash["total_students"] == 1


def test_print_cards_link_and_easy_mode_cannot_toggle(rv):
    app, clock, adm = rv
    from test_v440_easy import login
    c, _ = login(app)
    r = c.post("/api/admin/practice/start", json={})
    assert r.status_code == 403
    assert c.post("/api/admin/practice/wipe", json={"confirm_text": "연습 기록 지우기", "password": PW}).status_code == 403


def test_banner_on_all_screens(rv):
    app, clock, adm = rv
    pub = app.test_client()
    st = pub.get("/api/practice/state").get_json()
    assert st == {"ok": True, "on": False, "banner": "🧪 연습 중 — 기록은 나중에 지워져요"}
    page = pub.get("/board").get_data(as_text=True)
    assert 'data-rehearsal="off"' in page and "/static/common/rehearsal.js" in page
    rstart(adm)
    assert pub.get("/api/practice/state").get_json()["on"] is True
    for path in ("/", "/board", "/ranking", "/kiosk", "/santa-market", "/teacher", "/admin"):
        c = adm if path == "/admin" else pub
        r = c.get(path)
        if r.status_code in (301, 302):
            continue
        t = r.get_data(as_text=True)
        assert 'data-rehearsal="on"' in t and "rehearsal.js" in t, path
    js = open(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "static", "common", "rehearsal.js"), encoding="utf-8").read()
    assert "innerHTML" not in js and "textContent" in js


# ---------------------------------------------------------------- 연습 기록 지우기
def _rehearse_scenario(app, clock, adm):
    """실제 기록 → 리허설(실제 학생 참여 + 연습 학생 + 상품 교환 승인) → 리허설 끝."""
    from app import db
    adm.post("/api/admin/products", data={"name": "곰인형", "price": "10", "stock": "5", "per_student_limit": "0"})
    pid = adm.get("/api/admin/products").get_json()["products"][0]["id"]
    real = signup(app, "실제학생")
    play_once(real, clock, score=15)          # 실제 30
    sid = me(real)["id"]
    before = dict(db.q1("SELECT coins_earned, coins_spent, stars FROM students WHERE id=?", (sid,)))
    best_before = db.q1("SELECT best_stars, rewarded_plays FROM completions WHERE student_id=?", (sid,))
    rstart(adm)
    adm.post("/api/admin/awards", json={"student_ids": [sid], "coins": 25, "stars": 1, "activity": "칭찬", "request_key": "testkey5002"})
    ps = adm.post("/api/admin/practice/students", json={"count": 2}).get_json()["made"]
    pc = app.test_client()
    assert pc.post("/api/login", json={"name": ps[0]["name"], "pin": "1234"}).get_json()["ok"]
    play_once(pc, clock, score=15)
    assert real.post("/api/shop/order", json={"product_id": pid}).get_json()["ok"]
    o = adm.get("/api/admin/orders?status=pending").get_json()["orders"][0]
    assert adm.post(f"/api/admin/orders/{o['id']}/approve").get_json()["ok"]
    assert db.q1("SELECT stock FROM products WHERE id=?", (pid,))["stock"] == 4
    rstop(adm)
    return real, sid, pid, before, best_before


def test_ranking_ignores_practice_stars_before_wipe(rv):   # v4.10.7 별이 순위 기준이 되어 연습 별도 빼야 한다
    app, clock, adm = rv
    from app import db, rank_groups
    real = signup(app, "실제학생")
    play_once(real, clock, score=5)
    sid = me(real)["id"]
    row = lambda: db.q1("SELECT stars FROM students WHERE id=?", (sid,))["stars"]
    before = row()
    assert 0 < before < 3
    rstart(adm)
    assert rank_groups.position(sid)["stars"] == 0            # 리허설 중: 연습으로 얻은 별만
    adm.post("/api/admin/awards", json={"student_ids": [sid], "coins": 5, "stars": 4, "activity": "칭찬", "request_key": "testkey5011"})
    play_once(real, clock, score=15)                          # 연습으로 최고 별이 3개로 오름
    assert row() == before + 4 + (3 - before)
    assert rank_groups.position(sid)["stars"] == 4 + (3 - before)
    rstop(adm)
    assert rank_groups.position(sid)["stars"] == before        # 지우기 전에도 연습 별은 순위에 안 들어감
    assert wipe(adm)["ok"]
    assert row() == before == rank_groups.position(sid)["stars"]


def test_wipe_preview_confirm_and_exact_result(rv):
    app, clock, adm = rv
    from app import db, config
    real, sid, pid, before, best_before = _rehearse_scenario(app, clock, adm)
    snap = real_snapshot()
    # 리허설 중에는 지울 수 없음
    rstart(adm)
    assert not wipe(adm)["ok"]
    rstop(adm)
    p = adm.get("/api/admin/practice/preview").get_json()["preview"]
    tabs = {t["key"]: t["count"] for t in p["tables"]}
    assert p["practice_students"] == 2 and p["real_students"] == 1 and p["real_names"] == ["실제학생"]
    assert tabs["coin_ledger"] >= 3 and tabs["orders"] == 1 and tabs["play_sessions"] == 1
    assert p["stock"] == [{"name": "곰인형", "qty": 1, "kind": "product"}]
    # 확인 문장·비밀번호가 틀리면 아무것도 안 지움
    n0 = practice_rows()
    assert not wipe(adm, text="연습기록지우기")["ok"]
    assert not wipe(adm, pw="wrong")["ok"]
    assert practice_rows() == n0
    d = wipe(adm)
    assert d["ok"], d
    s = d["summary"]
    assert s["practice_students"] == 2 and s["real_students"] == 1 and "before_practice_reset" in s["backup"]
    # 연습 기록·연습 학생이 모두 사라짐, 실제 기록은 한 줄도 안 바뀜
    assert practice_rows() == 0
    assert db.q1("SELECT COUNT(*) AS n FROM students WHERE is_practice=1")["n"] == 0
    assert real_snapshot() == snap
    # 다시 계산: 잔액·랭킹 코인·별·최고 별·보상 횟수 = 리허설 전
    after = dict(db.q1("SELECT coins_earned, coins_spent, stars FROM students WHERE id=?", (sid,)))
    assert after == before
    best = db.q1("SELECT best_stars, rewarded_plays FROM completions WHERE student_id=?", (sid,))
    assert tuple(best) == tuple(best_before)
    assert db.q1("SELECT stock FROM products WHERE id=?", (pid,))["stock"] == 5
    assert real.get("/api/ranking").get_json()["rows"][0]["coins"] == 30
    # 감사 로그는 실제 기록으로 남음
    lg = db.q1("SELECT * FROM admin_log WHERE action='practice_reset'")
    assert lg and lg["is_practice"] == 0 and "연습 기록 지우기" in lg["detail"]
    # 백업 파일에는 연습 기록이 들어 있음(되돌리기 가능)
    path = os.path.join(config.data_dir(), "backups", s["backup"])
    assert os.path.exists(path)
    b = sqlite3.connect(path)
    assert b.execute("SELECT COUNT(*) FROM students WHERE is_practice=1").fetchone()[0] == 2
    assert b.execute("SELECT COUNT(*) FROM coin_ledger WHERE is_practice=1").fetchone()[0] >= 3
    b.close()


def test_wipe_restore_from_backup(rv):
    app, clock, adm = rv
    from app import config, db
    _rehearse_scenario(app, clock, adm)
    n0 = practice_rows()
    d = wipe(adm)
    assert d["ok"]
    path = os.path.join(config.data_dir(), "backups", d["summary"]["backup"])
    # [백업으로 되돌리기] = 백업 파일을 christmas.db 로 복사해 다시 켜기 → 연습 기록이 돌아옴
    restored = os.path.join(config.data_dir(), "restored.db")
    import shutil
    shutil.copy2(path, restored)
    old = db.db_path()
    db.set_db_path(restored)
    try:
        assert practice_rows() == n0
    finally:
        db.set_db_path(old)


def test_wipe_verification_failure_rolls_back(rv, monkeypatch):
    app, clock, adm = rv
    from app import config, db, practice
    real, sid, pid, before, _ = _rehearse_scenario(app, clock, adm)
    n0 = practice_rows()
    snap_students = [tuple(r) for r in db.q("SELECT id, coins_earned, coins_spent, stars FROM students ORDER BY id")]

    def boom(c):
        raise practice.PracticeError("검증 실패(테스트)", 500)
    monkeypatch.setattr(practice, "_extra_check", boom)
    d = wipe(adm)
    assert not d["ok"] and "검증 실패" in d["error"]
    assert practice_rows() == n0
    assert [tuple(r) for r in db.q("SELECT id, coins_earned, coins_spent, stars FROM students ORDER BY id")] == snap_students
    assert db.q1("SELECT stock FROM products WHERE id=?", (pid,))["stock"] == 4
    assert glob.glob(os.path.join(config.data_dir(), "backups", "*before_practice_reset*.db"))   # 백업은 남아 있음
    assert not db.q1("SELECT 1 FROM admin_log WHERE action='practice_reset'")


def test_wipe_backup_kept_by_rotation(rv):
    from app import config, db
    d = os.path.join(config.data_dir(), "backups")
    os.makedirs(d, exist_ok=True)
    keep = os.path.join(d, "christmas_20000101_000000_before_practice_reset.db")
    open(keep, "wb").close()
    for i in range(20):
        open(os.path.join(d, f"christmas_20000101_0001{i:02d}_x.db"), "wb").close()
    db.backup_db("startup")
    assert os.path.exists(keep)


# ---------------------------------------------------------------- 이전 테스트 기록을 연습으로 바꾸기
def test_convert_range_students_preview_and_wipe(rv, monkeypatch):
    app, clock, adm = rv
    from app import awards, db, play
    monkeypatch.setattr(awards, "time", play.time)   # 지급 시각도 테스트 시계로(범위 판정)
    a, b = signup(app, "가학생"), signup(app, "나학생")
    play_once(a, clock, score=15)
    play_once(b, clock, score=15)
    t_mid = db.q1("SELECT MAX(created_at) AS t FROM coin_ledger")["t"] + 1
    clock.advance(100)
    play_once(a, clock, score=15)          # 보상 소진 → 0코인
    adm.post("/api/admin/awards", json={"student_ids": [me(a)["id"]], "coins": 7, "stars": 0, "activity": "칭찬", "request_key": "testkey5003"})
    aid, bid = me(a)["id"], me(b)["id"]
    # 범위: 처음 ~ t_mid, 학생: 가학생만
    p = adm.post("/api/admin/practice/convert_preview", json={"to": t_mid, "student_ids": [aid]}).get_json()["preview"]
    assert p["student_ids"] == [aid]
    st = {x["name"]: x for x in p["students"]}
    assert list(st) == ["가학생"] and st["가학생"]["earned_before"] == 37 and st["가학생"]["earned_after"] == 7
    assert {t["key"]: t["count"] for t in p["tables"]}["play_sessions"] == 1
    # 확인 문장 틀리면 거절
    bad = adm.post("/api/admin/practice/convert", json={"to": t_mid, "student_ids": [aid], "confirm_text": "연습", "password": PW}).get_json()
    assert not bad["ok"]
    d = adm.post("/api/admin/practice/convert", json={"to": t_mid, "student_ids": [aid], "confirm_text": "연습으로 바꾸기", "password": PW}).get_json()
    assert d["ok"], d
    assert db.q1("SELECT COUNT(*) AS n FROM play_sessions WHERE is_practice=1")["n"] == 1
    assert db.q1("SELECT COUNT(*) AS n FROM coin_ledger WHERE student_id=? AND is_practice=1", (bid,))["n"] == 0
    # 감사 로그는 바꾸지 않음
    assert db.q1("SELECT COUNT(*) AS n FROM admin_log WHERE is_practice=1")["n"] == 0
    # 랭킹에서 바로 빠짐(2단계: 지우기 전에도)
    rows = {r["name"]: r["coins"] for r in a.get("/api/ranking").get_json()["rows"]}
    assert rows["가학생"] == 7 and rows["나학생"] == 30
    w = wipe(adm)
    assert w["ok"], w
    assert db.q1("SELECT coins_earned FROM students WHERE id=?", (aid,))["coins_earned"] == 7
    assert db.q1("SELECT coins_earned FROM students WHERE id=?", (bid,))["coins_earned"] == 30
    # 가학생 미션은 실제 기록(두 번째 플레이, 0코인)으로 다시 계산
    comp = db.q1("SELECT best_stars, rewarded_plays FROM completions WHERE student_id=?", (aid,))
    assert comp["best_stars"] == 3 and comp["rewarded_plays"] == 0


def test_convert_all_default(rv):
    app, clock, adm = rv
    a = signup(app, "가학생")
    play_once(a, clock, score=15)
    p = adm.post("/api/admin/practice/convert_preview", json={}).get_json()["preview"]
    assert p["from"] is None and p["to"] is None and p["student_ids"] == []
    assert p["students"][0]["balance_after"] == 0


# ---------------------------------------------------------------- 행사 시작
def test_event_start_warning_and_no_rehearsal_after(rv):
    app, clock, adm = rv
    from app import db
    rstart(adm)
    d = adm.post("/api/admin/event/start", json={}).get_json()
    assert not d["ok"] and d["need_choice"] and d["message"] == "리허설 중이에요. 끝내고 연습 기록을 지운 뒤 시작할까요?"
    assert [x["label"] for x in d["choices"]] == ["리허설 끝내고 지우기", "그냥 시작", "취소"]
    # 지우기 확인을 틀리면 리허설 그대로
    x = adm.post("/api/admin/event/start", json={"choice": "end_and_wipe", "confirm_text": "x", "password": PW}).get_json()
    assert not x["ok"]
    assert adm.get("/api/admin/practice").get_json()["state"]["on"] is True
    x = adm.post("/api/admin/event/start", json={"choice": "end_and_wipe", "confirm_text": "연습 기록 지우기", "password": PW}).get_json()
    assert x["ok"] and x["state"]["on"] is False and x["state"]["event_started"] and "backup" in x["wipe"]
    r = adm.post("/api/admin/practice/start", json={})
    assert r.status_code == 409 and "행사가 이미 시작" in r.get_json()["error"]
    assert db.q1("SELECT 1 FROM admin_log WHERE action='event_start'")


def test_event_start_just(rv):
    app, clock, adm = rv
    rstart(adm)
    real = signup(app, "실제학생")
    play_once(real, clock, score=15)
    x = adm.post("/api/admin/event/start", json={"choice": "just"}).get_json()
    assert x["ok"] and not x["state"]["on"] and x["state"]["practice_records"] > 0
    assert real.get("/api/ranking").get_json()["rows"][0]["coins"] == 0   # 연습 기록은 계속 빠짐
    # 리허설이 아니면 경고 없이 바로
    assert adm.post("/api/admin/event/start", json={}).get_json()["ok"]


def test_rehearsal_not_after_event_end(rv):
    app, clock, adm = rv
    adm.post("/api/admin/event", json={"action": "end"})
    r = adm.post("/api/admin/practice/start", json={})
    assert r.status_code == 409


def test_non_admin_blocked(rv):
    app, clock, adm = rv
    c = signup(app)
    c.environ_base["HTTP_X_CG"] = "1"
    assert c.post("/api/admin/practice/wipe", json={}).status_code == 401
    assert c.get("/api/admin/practice/preview").status_code == 401
