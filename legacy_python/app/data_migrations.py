"""데이터 교체 실행기 (게임 교체·태그 재연결을 공통 코드 수정 없이 '데이터 파일'로 처리).

app/seed/migrations/*.json 을 이름 순서로 읽어, 아직 적용하지 않은 것만 1회 적용한다(적용 전 DB 자동 백업).
지원하는 동작(op):
- add_game     : 게임이 없으면 추가(모듈 기본 설명·보상). active=true 면 결과 검증 규칙이 있는 모듈일 때만 켠다.
                 sort_like 게임이 있으면 그 지도 순서를 이어받는다.
- relink_tag   : 태그가 from 목록(null = 연결 없음)의 게임에 연결돼 있을 때만 to 게임으로 다시 연결.
                 관리자가 이미 다른 게임에 연결했으면 바꾸지 않고 관리자 알림(notice)만 남긴다. NFC 태그 재기록 불필요.
- archive_game : 게임을 삭제하지 않고 보관(이미 받은 별·코인·완료 기록 유지). unless_tagged=true 면 활성 태그가 연결된 동안은 보관하지 않고 알림.
학생 기록·별·코인·랭킹은 어떤 동작도 바꾸지 않는다.
"""
import json
import os
import time

from . import db, games_registry

MIG_DIR = os.path.join(os.path.dirname(__file__), "seed", "migrations")


def _notice(c, text, mig_id):
    notes = db.get_setting("admin_notices", []) or []
    if not any(n.get("text") == text for n in notes):
        notes.append({"id": f"{mig_id}:{len(notes)}", "text": text, "at": time.time()})
        db.set_setting("admin_notices", notes, c)


def _add_game(c, st, mig_id):
    if c.execute("SELECT 1 FROM games WHERE id=?", (st["id"],)).fetchone():
        return "있음"
    mod = games_registry.get_module(st["module"])
    if not mod:
        _notice(c, f"게임 모듈 '{st['module']}' 을(를) 찾을 수 없어 '{st.get('name')}' 을(를) 추가하지 못했습니다.", mig_id)
        return "모듈 없음"
    man = mod["manifest"]
    rw = man.get("default_rewards", {})
    like = c.execute("SELECT sort_order FROM games WHERE id=?", (st.get("sort_like"),)).fetchone()
    order = like["sort_order"] if like else (c.execute("SELECT COALESCE(MAX(sort_order),0)+10 FROM games").fetchone()[0])
    active = 1 if (st.get("active") and mod["valid"]) else 0
    now = time.time()
    c.execute("INSERT INTO games(id,module,name,description,howto,icon_emoji,orientation,coins_by_stars_json,reward_limit,"
              "min_stars_complete,active,sort_order,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
              (st["id"], mod["name"], st.get("name") or man.get("title", ""), man.get("description", ""), man.get("howto", ""),
               man.get("icon_emoji", "🎄"), man.get("orientation", "portrait"), json.dumps(rw.get("coins_by_stars", [0, 10, 20, 30])),
               int(rw.get("reward_limit", 1)), int(rw.get("min_stars_complete", 1)), active, order, now, now))
    return "추가" + (" · 켬" if active else "")


def _relink_tag(c, st, mig_id):
    t = c.execute("SELECT * FROM tags WHERE code=?", (st["code"],)).fetchone()
    if not t:
        return "태그 없음"
    if t["game_id"] == st["to"]:
        return "이미 연결"
    if t["kind"] == "GAME" and t["game_id"] in (st.get("from") or []):
        c.execute("UPDATE tags SET game_id=?, name=? WHERE code=?", (st["to"], st.get("name") or t["name"], st["code"]))
        return "다시 연결"
    if st.get("notice"):
        _notice(c, st["notice"], mig_id)
    return "알림만"


def _archive_game(c, st, mig_id):
    g = c.execute("SELECT * FROM games WHERE id=?", (st["id"],)).fetchone()
    if not g:
        return "없음"
    if g["archived"]:
        return "이미 보관"
    if st.get("unless_tagged") and c.execute("SELECT 1 FROM tags WHERE game_id=? AND active=1", (st["id"],)).fetchone():
        if st.get("notice"):
            _notice(c, st["notice"], mig_id)
        return "태그 연결 중 → 알림만"
    c.execute("UPDATE games SET archived=1, active=0, updated_at=? WHERE id=?", (time.time(), st["id"]))
    return "보관"


OPS = {"add_game": _add_game, "relink_tag": _relink_tag, "archive_game": _archive_game}


def run_all():
    if not os.path.isdir(MIG_DIR):
        return []
    done = db.get_setting("data_migrations_done", {}) or {}
    results = []
    for name in sorted(os.listdir(MIG_DIR)):
        if not name.endswith(".json"):
            continue
        with open(os.path.join(MIG_DIR, name), encoding="utf-8") as f:
            mig = json.load(f)
        mid = mig.get("id") or name
        if mid in done:
            continue
        backup = db.backup_db("before_" + "".join(ch if ch.isalnum() else "_" for ch in mid)[:40])
        log = []
        with db.tx() as c:
            for st in mig.get("steps", []):
                fn = OPS.get(st.get("op"))
                log.append(f"{st.get('op')}: " + (fn(c, st, mid) if fn else "알 수 없는 동작"))
            done[mid] = {"at": time.time(), "backup": backup, "log": log, "description": mig.get("description", "")}
            db.set_setting("data_migrations_done", done, c)
            db.log_admin("data_migration", f"{mid}: {log}", c)
        results.append((mid, log))
    return results
