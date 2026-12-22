"""v4.9.1 게임별 포인트 표(데이터 파일)가 이미 쓰던 DB 에도 한 번만 들어가고, 학생 기록은 그대로인지."""
import json
import os

from conftest import admin_client

MIG = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "app", "seed", "migrations", "2026-12_v4.9.1_rewards.json")


def _step():
    with open(MIG, encoding="utf-8") as f:
        m = json.load(f)
    return m["id"], m["steps"][0]


def _old_state(db, mid):
    """v4.9.0 까지 쓰던 DB 모양: 예전 보상 값, 표 적용 기록 없음."""
    done = db.get_setting("data_migrations_done")
    done.pop(mid)
    db.set_setting("data_migrations_done", done)
    db.set_setting("station_win_mult", 1.5)
    with db.tx() as c:
        c.execute("UPDATE games SET coins_by_stars_json='[0,10,20,30]', reward_limit=1")
        c.execute("UPDATE stations SET reward_base=0, reward_limit=2")


def _dump(db):
    tables = ("students", "completions", "coin_ledger", "play_sessions", "station_matches", "station_participants", "market_items")
    return {t: [tuple(r) for r in db.q(f"SELECT * FROM {t}")] for t in tables}


def test_table_applied_once_and_student_records_untouched(env):
    app, clock = env
    from app import bootstrap, db, stations
    mid, st = _step()
    _old_state(db, mid)
    kid = app.test_client()
    assert kid.post("/api/signup", json={"name": "김하늘", "grade": "초3", "pin": "1111"}).get_json()["ok"]
    sid = db.q1("SELECT id FROM students")["id"]
    with db.tx() as c:
        c.execute("UPDATE students SET coins_earned=30, stars=3, coins_spent=5 WHERE id=?", (sid,))
        c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,created_at) VALUES(?,30,'game','g_elf_tap:1',1)", (sid,))
        c.execute("INSERT INTO completions(student_id,game_id,best_score,best_stars,plays,rewarded_plays,coins_total,completed,first_completed_at,last_at)"
                  " VALUES(?,'g_elf_tap',9,3,1,1,30,1,1,1)", (sid,))
    before = _dump(db)
    other = [tuple(r) for r in db.q("SELECT id,module,name,active,archived,min_stars_complete,sort_order FROM games ORDER BY id")]
    bootstrap.init_all(backup=False)   # 새 버전으로 서버 다시 시작

    assert _dump(db) == before
    assert [tuple(r) for r in db.q("SELECT id,module,name,active,archived,min_stars_complete,sort_order FROM games ORDER BY id")] == other
    games = {r["id"]: r for r in db.q("SELECT * FROM games")}
    assert len(st["games"]) == 10 and len(st["stations"]) == 10
    for gid, table in st["games"].items():
        assert json.loads(games[gid]["coins_by_stars_json"]) == table and games[gid]["reward_limit"] == 1
    total = sum(t[3] for t in st["games"].values())
    want = {40: 120, 20: 60}
    for s_id, lose in st["stations"].items():
        row = stations.station_row(s_id)
        assert (stations.reward_coins(row, "lose"), stations.reward_coins(row, "win")) == (lose, want[lose])
        total += want[lose] * row["reward_limit"]
    assert total == 2040
    assert os.path.exists(db.get_setting("data_migrations_done")[mid]["backup"])   # 바꾸기 직전 백업

    # 나중에 관리자가 고친 값은 서버를 다시 켜도 그대로
    adm = admin_client(app)
    assert adm.post("/api/admin/games/g_elf_tap", json={"coins_by_stars": [0, 1, 2, 3]}).get_json()["ok"]
    assert adm.post("/api/admin/stations/st_jenga", json={"reward_base": 7}).get_json()["ok"]
    bootstrap.init_all(backup=False)
    assert json.loads(db.q1("SELECT coins_by_stars_json AS j FROM games WHERE id='g_elf_tap'")["j"]) == [0, 1, 2, 3]
    assert stations.station_row("st_jenga")["reward_base"] == 7


def test_missing_game_is_reported_not_fatal(env):
    app, clock = env
    from app import bootstrap, db
    mid, _ = _step()
    _old_state(db, mid)
    with db.tx() as c:
        c.execute("DELETE FROM games WHERE id='g_elf_tap'")
    bootstrap.init_all(backup=False)
    assert any("g_elf_tap" in n["text"] for n in db.get_setting("admin_notices"))
    assert json.loads(db.q1("SELECT coins_by_stars_json AS j FROM games WHERE id='g_snow_maze'")["j"])[3] == 60
