"""붐비지 않는 미션 안내 (미션별 혼잡도 · 다음 미션 추천 · 관리자 '붐빔' 경고).

혼잡도 계산 (미션 = 활성 게임 1개):
- 지금 플레이 중인 학생: play_sessions 가 active/paused 이고 last_seen 이 최근 WINDOW_SEC(3분) 안, preview=0.
- 최근 태그로 들어온 학생: tag_visits.last_at 이 최근 3분 안(그 미션의 NFC 태그).
- 한 학생은 한 미션에만 센다: 진행 중 세션이 있으면 그 미션, 없으면 가장 최근에 찍은 태그의 미션.
  (태그를 찍고 다른 미션을 하러 간 학생이 두 곳에서 세어지지 않게 한다.)

색 단계 (관리자 설정 crowd_free_max / crowd_busy_min, 기본 2 / 6):
- 기준값 v ≤ crowd_free_max → 🟢 여유,  v ≥ crowd_busy_min → 🔴 붐빔,  그 사이 → 🟡 보통.
- 동시 접속 제한(max_concurrent > 0)이 있는 미션은 인원 대신 제한 대비 비율을 같은 눈금으로 옮긴다:
  v = 인원 / 제한 × crowd_busy_min  → 제한에 꽉 차면(100%) 붐빔, 기본값에서 제한의 1/3 이하면 여유.
  예) 제한 4명, 기본 기준: 1명=1.5 여유, 2명=3 보통, 4명=6 붐빔.

학생 화면에는 색·단계 글자만 보낸다(인원 수·이름은 보내지 않는다). 관리자 대시보드에만 인원 수가 나온다.
학생 지도용 혼잡도는 서버에서 CACHE_SEC(30초) 동안 재사용한다(지도는 15초마다 불러도 혼잡도는 최대 30초마다 갱신).
"""
import threading

from . import db, play

WINDOW_SEC = 180
CACHE_SEC = 30
RED_WARN_SEC = 300
LEVELS = {
    "free": {"level": "free", "label": "여유", "emoji": "🟢", "rank": 0},
    "normal": {"level": "normal", "label": "보통", "emoji": "🟡", "rank": 1},
    "busy": {"level": "busy", "label": "붐빔", "emoji": "🔴", "rank": 2},
}

_lock = threading.Lock()
_cache = {}       # db 경로 → {"at": 시각, "members": {game_id: set(student_id)}}
_red_since = {}   # db 경로 → {game_id: 붐빔이 시작된 시각}


def _now():
    # play 모듈의 시계를 함께 쓴다(테스트에서 시간을 앞당길 수 있게).
    return play.time.time()


def thresholds():
    try:
        free_max = int(db.get_setting("crowd_free_max", 2))
    except (TypeError, ValueError):
        free_max = 2
    try:
        busy_min = int(db.get_setting("crowd_busy_min", 6))
    except (TypeError, ValueError):
        busy_min = 6
    free_max = max(0, free_max)
    busy_min = max(free_max + 1, busy_min)
    return {"free_max": free_max, "busy_min": busy_min}


def _members(now):
    """game_id → 그 미션에 있는 학생 id 집합 (내부용, 밖으로 이름·id 를 내보내지 않는다)."""
    since = now - WINDOW_SEC
    where = {}   # student_id → (우선순위, 시각, game_id)
    for r in db.q("SELECT student_id, game_id, last_seen FROM play_sessions WHERE preview=0 AND student_id IS NOT NULL"
                  " AND status IN ('active','paused') AND last_seen>?", (since,)):
        cur = where.get(r["student_id"])
        cand = (1, r["last_seen"] or 0, r["game_id"])
        if not cur or cand > cur:
            where[r["student_id"]] = cand
    for r in db.q("SELECT student_id, game_id, last_at FROM tag_visits WHERE game_id IS NOT NULL AND last_at>?", (since,)):
        cur = where.get(r["student_id"])
        cand = (0, r["last_at"] or 0, r["game_id"])
        if not cur or cand > cur:
            where[r["student_id"]] = cand
    out = {}
    for sid, (_, _, gid) in where.items():
        out.setdefault(gid, set()).add(sid)
    return out


def level_for(count, limit, th=None):
    th = th or thresholds()
    if limit and limit > 0:
        v = count / float(limit) * th["busy_min"]
    else:
        v = float(count)
    if v >= th["busy_min"]:
        key = "busy"
    elif v <= th["free_max"]:
        key = "free"
    else:
        key = "normal"
    return key, v


def _track_red(states, now):
    """붐빔(🔴) 시작 시각 기록. states: {game_id: level}."""
    with _lock:
        rs = _red_since.setdefault(db.db_path(), {})
        for gid, lv in states.items():
            if lv == "busy":
                rs.setdefault(gid, now)
            else:
                rs.pop(gid, None)
        return dict(rs)


def snapshot(games=None, cached=False, now=None):
    """{game_id: {"count", "limit", "value", "level"}} — cached=True 면 30초 캐시 사용."""
    now = _now() if now is None else now
    key = db.db_path()
    members = None
    if cached:
        with _lock:
            c = _cache.get(key)
            if c and 0 <= now - c["at"] < CACHE_SEC:
                members = c["members"]
    if members is None:
        members = _members(now)
        with _lock:
            _cache[key] = {"at": now, "members": members}
    games = play.active_games() if games is None else games
    th = thresholds()
    out = {}
    for g in games:
        n = len(members.get(g["id"], ()))
        lim = g["max_concurrent"] if g["max_concurrent"] and g["max_concurrent"] > 0 else 0
        lv, v = level_for(n, lim, th)
        out[g["id"]] = {"count": n, "limit": lim, "value": round(v, 2), "level": lv, "_members": members.get(g["id"], set())}
    _track_red({gid: s["level"] for gid, s in out.items()}, now)
    return out


def invalidate():
    with _lock:
        _cache.pop(db.db_path(), None)


def public_badge(state):
    """학생용: 색·단계 글자만."""
    lv = LEVELS[state["level"]]
    return {"level": lv["level"], "label": lv["label"], "emoji": lv["emoji"]}


def place_of(game, tbg=None):
    tbg = play.tags_by_game() if tbg is None else tbg
    loc = ", ".join(t["location"] for t in tbg.get(game["id"], []) if t["location"])
    return loc or (game["hint"] or "")


def recommend(student_id, prog=None, snap=None, games=None):
    """완료하지 않은 활성 미션 중 가장 한산한 미션. 같으면 표시 순서(sort_order).
    본인 자신은 인원에서 뺀다. 반환: {"game_id", "name", "level", "text"} 또는 None."""
    prog = prog or play.progress(student_id)
    games = play.active_games() if games is None else games
    snap = snapshot(games) if snap is None else snap
    th = thresholds()
    best = None
    for idx, g in enumerate(games):
        if g["id"] in prog["done_ids"] or g["paused"]:
            continue
        st = snap.get(g["id"])
        mem = st["_members"] if st else set()
        n = len(mem - {student_id})
        lim = g["max_concurrent"] if g["max_concurrent"] and g["max_concurrent"] > 0 else 0
        lv, v = level_for(n, lim, th)
        cand = (v, idx, g, lv)
        if best is None or cand[:2] < best[:2]:
            best = cand
    if not best:
        return None
    _, _, g, lv = best
    place = place_of(g)
    tail = f" 📍 {place}" if place else ""
    if lv == "free":
        text = f"지금 {g['name']} 미션이 한산해요!{tail}"
    elif lv == "normal":
        text = f"지금은 {g['name']} 미션이 가장 덜 붐벼요.{tail}"
    else:
        text = f"모든 미션이 붐비고 있어요. {g['name']} 미션이 그나마 여유 있어요.{tail}"
    return {"game_id": g["id"], "name": g["name"], "level": lv, "text": text}


def map_info(student_id, mode, prog, games):
    """학생 지도용: 미션별 배지(색·글자만)와 추천. 혼잡도는 30초 캐시."""
    snap = snapshot(games, cached=True)
    badges = {gid: public_badge(s) for gid, s in snap.items()}
    rec = None
    if not prog["all_complete"]:
        if mode == "ordered":
            for g in games:
                if g["id"] not in prog["done_ids"]:
                    place = place_of(g)
                    rec = {"game_id": g["id"], "text": f"다음 미션: {g['name']}" + (f" 📍 {place}" if place else "")}
                    break
        else:
            r = recommend(student_id, prog, snap, games)
            if r:
                rec = {"game_id": r["game_id"], "text": r["text"]}
    return badges, rec


def dashboard_info(rows, now=None):
    """관리자 대시보드 rows(게임별 dict)에 crowd 를 붙이고 5분 넘게 붐비는 미션 경고를 돌려준다."""
    now = _now() if now is None else now
    ids = [r["id"] for r in rows]
    games = [play.game_row(i) for i in ids]
    snap = snapshot([g for g in games if g], now=now)
    with _lock:
        rs = dict(_red_since.get(db.db_path(), {}))
    warnings = []
    for r in rows:
        s = snap.get(r["id"])
        if not s:
            continue
        lv = LEVELS[s["level"]]
        since = rs.get(r["id"]) if s["level"] == "busy" else None
        r["crowd"] = {"level": lv["level"], "label": lv["label"], "emoji": lv["emoji"], "count": s["count"],
                      "limit": s["limit"], "busy_since": since, "busy_sec": round(now - since) if since else 0}
        if since and now - since >= RED_WARN_SEC and r.get("active"):
            mins = int((now - since) // 60)
            warnings.append({"game_id": r["id"], "minutes": mins,
                             "text": f"{r['name']} 미션이 5분 넘게 붐빕니다 (약 {mins}분째, {s['count']}명). 다른 미션으로 안내해 주세요."})
    return warnings, thresholds()
