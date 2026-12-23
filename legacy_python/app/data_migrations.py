"""데이터 교체 실행기 (게임 교체·태그 재연결을 공통 코드 수정 없이 '데이터 파일'로 처리).

app/seed/migrations/*.json 을 이름 순서로 읽어, 아직 적용하지 않은 것만 1회 적용한다(적용 전 DB 자동 백업).
지원하는 동작(op):
- add_game     : 게임이 없으면 추가(모듈 기본 설명·보상). active=true 면 결과 검증 규칙이 있는 모듈일 때만 켠다.
                 sort_like 게임이 있으면 그 지도 순서를 이어받는다.
- relink_tag   : 태그가 from 목록(null = 연결 없음)의 게임에 연결돼 있을 때만 to 게임으로 다시 연결.
                 관리자가 이미 다른 게임에 연결했으면 바꾸지 않고 관리자 알림(notice)만 남긴다. NFC 태그 재기록 불필요.
- archive_game : 게임을 삭제하지 않고 보관(이미 받은 별·코인·완료 기록 유지). unless_tagged=true 면 활성 태그가 연결된 동안은 보관하지 않고 알림.
- set_rewards  : 게임별 보상 숫자를 한 번에 바꾼다. games = {게임 id: [별0,별1,별2,별3 코인]}, stations = {현장 게임 id: 기본 보상(패배)},
                 win_mult = 현장 게임 승리 배수, game_limit·station_limit = 보상 받는 횟수. 적용한 뒤 관리자가 고친 값은 다시 덮어쓰지 않는다(1회만).
                 없는 게임은 건너뛰고 관리자 알림만 남긴다. 이미 지급된 코인은 다시 계산하지 않는다.
- set_play_limit : 모든 미니게임의 횟수(limit)를 바꾸고, stop=true 면 그 횟수만큼 성공한 뒤에는 더 할 수 없게 한다.
- update_station : 현장 게임 여러 개(ids)의 설정(set, stations.FIELDS 이름)을 바꾼다.
- merge_stations : 현장 게임 여러 개(from)를 새 게임(id, values) 하나로 합친다. from 의 태그·담당 선생님을 새 게임으로 옮기고
                 from 은 보관한다(경기 기록·포인트는 예전 게임 id 에 그대로). 열려 있던 경기·줄은 닫고 학생에게 안내한다. NFC 태그 재기록 불필요.
- merge_tags     : 현장 게임(station)에 연결된 태그가 여러 개면 하나만 남긴다(확인·기록한 태그 우선, 없으면 코드 순 첫 번째).
                 나머지 코드는 tag_aliases 로 옮겨 목록에서만 빠지고, 이미 쓴 태그·인쇄한 QR 은 찍으면 그대로 열린다.
- split_staff    : 두 현장 게임(keep, move)을 함께 맡은 담당 자리를 나눈다. 원래 자리는 keep 을 계속 맡고(이름·비밀번호 그대로), move 는 새 빈 자리로.
                 관리자가 이미 한쪽을 다른 선생님에게 맡겼으면 새 자리를 만들지 않고 겹친 쪽만 뺀다. 둘 다 따로 있으면 그대로 둔다.
파일의 phase 가 "after_stations" 이면 현장 게임·담당 선생님 설정이 만들어진 뒤(bootstrap)에 적용한다. 없으면 "base".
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


def _set_rewards(c, st, mig_id):
    now, missing = time.time(), []
    for gid, table in (st.get("games") or {}).items():
        n = c.execute("UPDATE games SET coins_by_stars_json=?, reward_limit=?, updated_at=? WHERE id=?",
                      (json.dumps([int(x) for x in table]), int(st["game_limit"]), now, gid)).rowcount
        if not n:
            missing.append(gid)
    for sid, base in (st.get("stations") or {}).items():
        n = c.execute("UPDATE stations SET reward_base=?, reward_limit=?, updated_at=? WHERE id=?",
                      (int(base), int(st["station_limit"]), now, sid)).rowcount
        if not n:
            missing.append(sid)
    if "win_mult" in st:
        db.set_setting("station_win_mult", st["win_mult"], c)
    if missing:
        _notice(c, "포인트를 바꾸지 못한 게임이 있어요(게임을 찾을 수 없음): " + ", ".join(missing), mig_id)
    return "적용" + (f" · 없음 {missing}" if missing else "")


def _set_play_limit(c, st, mig_id):
    n = c.execute("UPDATE games SET reward_limit=?, stop_at_limit=?, updated_at=?",
                  (int(st["limit"]), 1 if st.get("stop") else 0, time.time())).rowcount
    return f"적용 {n}개"


def _update_station(c, st, mig_id):
    from . import stations
    sets = {stations.FIELDS[f][0]: stations.to_db(f, v) for f, v in st["set"].items()}
    missing = []
    for sid in st["ids"]:
        if not c.execute(f"UPDATE stations SET {','.join(k + '=?' for k in sets)}, updated_at=? WHERE id=?",
                         list(sets.values()) + [time.time(), sid]).rowcount:
            missing.append(sid)
    if missing:
        _notice(c, "설정을 바꾸지 못한 현장 게임이 있어요(게임을 찾을 수 없음): " + ", ".join(missing), mig_id)
    return "적용" + (f" · 없음 {missing}" if missing else "")


def _merge_stations(c, st, mig_id):
    from . import stations
    if stations.station_row(st["id"], c):
        return "있음"
    olds = [s for s in (stations.station_row(x, c) for x in st["from"]) if s]
    if not olds:
        return "합칠 게임 없음"
    live = [s for s in olds if s["active"] and not s["archived"]]
    t, ids = time.time(), [s["id"] for s in olds]
    marks = ",".join("?" * len(ids))
    vals = dict(stations.load_seed().get("defaults", {}))
    vals.update(st["values"])
    vals["count_mission"] = any(s["count_mission"] for s in live)
    tags = c.execute(f"SELECT * FROM tags WHERE kind='STATION' AND game_id IN ({marks}) ORDER BY code", ids).fetchall()
    stations._insert_station(c, st["id"], tags[0]["code"] if tags else "", {k: v for k, v in vals.items() if k in stations.SEEDABLE},
                             1 if live else 0, min(s["sort_order"] for s in olds))
    c.execute(f"UPDATE tags SET game_id=?, name=? WHERE kind='STATION' AND game_id IN ({marks})", [st["id"], vals["name"]] + ids)
    # 열려 있던 경기·줄을 닫는다(닫지 않으면 그 학생이 다른 게임에 참가할 수 없음)
    c.execute(f"UPDATE station_queue SET status='closed', notice=?, notice_seen=0, updated_at=? WHERE station_id IN ({marks}) "
              "AND status IN ('waiting','called')", [st.get("closed_text") or "", t] + ids)
    c.execute(f"UPDATE station_calls SET status='resolved', resolved_at=?, resolved_by='자동' WHERE station_id IN ({marks}) AND status<>'resolved'",
              [t] + ids)
    n = c.execute(f"UPDATE station_matches SET status='forced', ended_at=?, end_reason='merged' WHERE station_id IN ({marks}) "
                  f"AND status IN ({','.join('?' * len(stations.OPEN_MATCH))})", [t] + ids + list(stations.OPEN_MATCH)).rowcount
    c.execute(f"UPDATE stations SET archived=1, active=0, updated_at=? WHERE id IN ({marks})", [t] + ids)
    for r in c.execute("SELECT id, stations_json FROM staff_members").fetchall():
        have = json.loads(r["stations_json"] or "[]")
        new = []
        for x in have:
            x = st["id"] if x in ids else x
            if x not in new:
                new.append(x)
        if new != have:
            c.execute("UPDATE staff_members SET stations_json=?, updated_at=? WHERE id=?", (json.dumps(new), t, r["id"]))
    return f"합침 {ids} · 태그 {[x['code'] for x in tags]} · 닫은 경기 {n}"


def _merge_tags(c, st, mig_id):
    rows = c.execute("SELECT * FROM tags WHERE kind='STATION' AND game_id=? ORDER BY code", (st["station"],)).fetchall()
    if len(rows) < 2:
        return "합칠 태그 없음"
    keep = min(rows, key=lambda r: (not r["verified_at"], not r["written_at"], r["code"]))
    rest = [r for r in rows if r["code"] != keep["code"]]
    t = time.time()
    for r in rest:
        c.execute("INSERT OR REPLACE INTO tag_aliases(code,to_code,token,require_token,saved_json,created_at) VALUES(?,?,?,?,?,?)",
                  (r["code"], keep["code"], r["token"], r["require_token"], json.dumps(dict(r), ensure_ascii=False), t))
        c.execute("DELETE FROM tags WHERE code=?", (r["code"],))
    sets = {"active": max(r["active"] for r in rows), "access_count": sum(r["access_count"] for r in rows)}
    for k in ("location", "planned_location"):
        sets[k] = keep[k] or next((r[k] for r in rest if r[k]), keep[k])
    for k in ("last_access_at", "last_nfc_at"):
        sets[k] = max((r[k] for r in rows if r[k]), default=None)
    c.execute(f"UPDATE tags SET {','.join(k + '=?' for k in sets)} WHERE code=?", list(sets.values()) + [keep["code"]])
    c.execute("UPDATE stations SET tag=? WHERE id=?", (keep["code"], st["station"]))
    return f"{keep['code']} 하나로 · 예전 코드 {[r['code'] for r in rest]}"


def _split_staff(c, st, mig_id):
    keep, move, t = st["keep"], st["move"], time.time()

    def load():
        return [(r, json.loads(r["stations_json"] or "[]")) for r in c.execute("SELECT * FROM staff_members WHERE active=1 ORDER BY no, id").fetchall()]

    log = []
    for rid in [r["id"] for r, have in load() if keep in have and move in have]:
        rows = load()
        row, have = next((r, h) for r, h in rows if r["id"] == rid)
        others = [h for r, h in rows if r["id"] != rid]
        keep_only = any(keep in h and move not in h for h in others)
        move_only = any(move in h and keep not in h for h in others)
        if keep_only and move_only:
            continue
        drop = keep if keep_only else move
        role = st["role_new"] if drop == keep else st["role_keep"]
        c.execute("UPDATE staff_members SET stations_json=?, role=?, updated_at=? WHERE id=?",
                  (json.dumps([x for x in have if x != drop]), role if row["role"] == st["role_from"] else row["role"], t, rid))
        log.append(f"#{rid} 에서 {drop} 뺌")
        if not any(drop in h for h in others):
            no = c.execute("SELECT COALESCE(MAX(no),0)+1 FROM staff_members").fetchone()[0]
            c.execute("INSERT INTO staff_members(no,role,name,stations_json,created_at,updated_at) VALUES(?,?,'',?,?,?)",
                      (no, st["role_new"], json.dumps([drop]), t, t))
            log.append(f"새 자리 {no}번 {drop}")
    return " · ".join(log) or "나눌 자리 없음"


def _initial_staff_pin(c, st, mig_id):
    """비밀번호가 없는 담당자에게만 처음 비밀번호를 넣는다. 이미 정한 비밀번호는 그대로."""
    from . import security
    pin = str(st["pin"])
    db.set_setting("staff_initial_pin", pin, c)
    ids = [r["id"] for r in c.execute("SELECT id FROM staff_members WHERE pin_hash IS NULL OR pin_hash=''").fetchall()]
    for i in ids:
        c.execute("UPDATE staff_members SET pin_hash=?, pin_initial=1, updated_at=? WHERE id=?", (security.hash_secret(pin), time.time(), i))
    return f"담당자 {len(ids)}명"


OPS = {"add_game": _add_game, "relink_tag": _relink_tag, "archive_game": _archive_game, "set_rewards": _set_rewards,
       "set_play_limit": _set_play_limit, "update_station": _update_station, "merge_stations": _merge_stations, "merge_tags": _merge_tags,
       "split_staff": _split_staff, "initial_staff_pin": _initial_staff_pin}


def run_all(phase="base"):
    if not os.path.isdir(MIG_DIR):
        return []
    done = db.get_setting("data_migrations_done", {}) or {}
    skip = os.environ.get("CG_SKIP_MIGRATIONS", "").split(",")   # 자동 테스트용: 예전 구성으로 검사할 때만
    results = []
    for name in sorted(os.listdir(MIG_DIR)):
        if not name.endswith(".json"):
            continue
        with open(os.path.join(MIG_DIR, name), encoding="utf-8") as f:
            mig = json.load(f)
        if mig.get("phase", "base") != phase:
            continue
        mid = mig.get("id") or name
        if mid in done or mid in skip:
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
