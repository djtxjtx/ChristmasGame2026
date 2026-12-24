"""v4.5.0 리허설 모드 · 연습 기록 (v4.3.1 에서 만든 최소 도우미를 확장).

- 기록이 생기는 표마다 is_practice 열(기본 0)을 추가하고(추가 전 자동 백업),
  SQLite 트리거로 "리허설 중(settings.rehearsal_on = true)에 새로 생긴 줄"에 is_practice=1 을 붙인다.
  → 기존 코드의 INSERT 를 하나하나 고치지 않아도 모든 기록에 연습 표시가 붙는다.
- 학생 계정의 students.is_practice = "연습 학생"(연습 학생 만들기로 만든 가짜 학생).
- 리허설이 아닐 때: 랭킹·통계·대시보드·내보내기에서 연습 기록·연습 학생을 뺀다(score_sql, real_students, and_real).
  리허설 중: 랭킹판은 연습 기록만(연습 중 얻은 코인만으로 순위).
- [연습 기록 지우기]: 한 트랜잭션 — 백업(before_practice_reset) → 연습 기록·연습 학생 삭제 → 재고 복구 →
  남은 실제 기록으로 잔액·랭킹 점수·최고 별·보상 횟수 다시 계산 → 실제 기록이 한 줄도 바뀌지 않았는지·다시 계산한 값이
  실제 코인 기록과 맞는지 검증(어긋나면 전부 취소, 백업은 남김) → 감사 로그(실제 기록).
  CLAUDE.md 규칙 7 의 예외: 지우는 것은 is_practice=1 기록과 연습 학생뿐이다.
- [이전 테스트 기록을 연습으로 바꾸기]: 범위·학생을 골라 is_practice=1 만 붙인다(지우지 않음). 지우기는 따로.
"""
import hashlib
import json
import os
import time

from . import db

# (표, 시각 열, 학생 열들) — 연습 표시 대상. 시각 열이 없는 표는 '이전 기록을 연습으로 바꾸기' 범위 선택에서 빠진다.
RECORD_TABLES = [
    ("play_sessions", "started_at", ["student_id"]),
    ("completions", "last_at", ["student_id"]),
    ("coin_ledger", "created_at", ["student_id"]),
    ("duels", "created_at", ["a_id", "b_id"]),
    ("station_matches", "created_at", []),
    ("station_participants", "joined_at", ["student_id"]),
    ("station_queue", "joined_at", ["student_id"]),
    ("station_calls", "created_at", ["student_id"]),
    ("market_orders", "created_at", ["student_id"]),
    ("market_order_lines", None, []),
    ("market_shortages", "created_at", ["student_id"]),
    ("market_points", "created_at", ["student_id"]),
    ("student_notices", "created_at", ["student_id"]),
    ("announcements", "created_at", []),
    ("tag_visits", "first_at", ["student_id"]),
    ("promo_stats", None, []),
    ("admin_log", "at", []),
    ("orders", "created_at", ["student_id"]),
    ("treasure_finds", "found_at", ["student_id"]),
    ("help_requests", "created_at", ["student_id"]),
    ("santa_runs", "created_at", []),
    ("student_items", "got_at", ["student_id"]),   # v4.8.0 협찬 아이템
]
LABELS = {
    "play_sessions": "미니게임 플레이", "completions": "미션 진행", "coin_ledger": "코인 내역", "duels": "코인 대결",
    "station_matches": "보드게임 경기", "station_participants": "보드게임 참가", "station_queue": "보드게임 줄",
    "station_calls": "선생님 호출", "market_orders": "산타 마켓 결제", "market_order_lines": "결제 품목",
    "market_shortages": "코인 부족 기록", "market_points": "산타 마켓 포인트 주기·빼기", "student_notices": "학생 알림", "announcements": "전체 공지",
    "tag_visits": "태그 방문", "promo_stats": "홍보 노출 집계", "admin_log": "감사 로그", "orders": "선물 교환 신청",
    "treasure_finds": "보물 발견", "help_requests": "도움 요청", "santa_runs": "산타 출동",
    "student_items": "협찬 아이템",
}
CONFIRM_WIPE = "연습 기록 지우기"
CONFIRM_CONVERT = "연습으로 바꾸기"
DEFAULTS = {"rehearsal_on": False, "practice_pin": "1234", "practice_count": 10, "practice_prefix": "연습학생", "event_started_at": None,
            "practice_banner": "🧪 연습 중 — 기록은 나중에 지워져요"}
SPENT_KINDS = ("spend", "market", "market_refund", "deduct", "deduct_undo")
_extra_check = None   # 테스트용: 검증 단계에 끼워 넣는 함수(c) — 예외를 내면 전체 취소


class PracticeError(Exception):
    def __init__(self, msg, status=400):
        super().__init__(msg)
        self.status = status


def _tables(c=None):
    c = c or db.connect()
    have = {r["name"] for r in c.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    return [t for t in RECORD_TABLES if t[0] in have]


def ensure():
    """열·트리거·기본 설정(없는 것만). 열 추가 전 자동 백업(db.ensure_columns)."""
    for k, v in DEFAULTS.items():
        if db.get_setting(k, "__missing__") == "__missing__":
            db.set_setting(k, v)
    tables = _tables()
    db.ensure_columns([(t, "is_practice", "is_practice INTEGER NOT NULL DEFAULT 0") for t, _, _ in tables] +
                      [("students", "is_practice", "is_practice INTEGER NOT NULL DEFAULT 0")], "practice_v450")
    c = db.connect()
    for t, _, _ in tables:
        c.execute(f"CREATE TRIGGER IF NOT EXISTS trg_practice_{t} AFTER INSERT ON {t} "
                  f"WHEN (SELECT value FROM settings WHERE key='rehearsal_on')='true' "
                  f"BEGIN UPDATE {t} SET is_practice=1 WHERE rowid=NEW.rowid; END")
    c.execute("CREATE INDEX IF NOT EXISTS ix_cl_practice ON coin_ledger(student_id, is_practice)")


# ---------------------------------------------------------------- 조회 도우미
def rehearsing():
    return bool(db.get_setting("rehearsal_on", False))


def event_started():
    return bool(db.get_setting("event_started_at"))


def and_real(alias=""):
    """통계·기록 목록 SQL 에 덧붙일 조건: 평소에는 실제 기록만, 리허설 중에는 연습 기록만."""
    p = (alias + ".") if alias else ""
    return f" AND {p}is_practice={1 if rehearsing() else 0}"


def real_students(alias=""):
    """학생 목록 조건: 평소에는 연습 학생을 뺀다(리허설 중에는 모두)."""
    if rehearsing():
        return ""
    p = (alias + ".") if alias else ""
    return f" AND {p}is_practice=0"


def _practice_coins_sql(exclude_treasure):
    kinds = "','".join(SPENT_KINDS + (("treasure",) if exclude_treasure else ()))
    return ("(SELECT COALESCE(SUM(pl.delta),0) FROM coin_ledger pl WHERE pl.student_id=students.id AND pl.is_practice=1 "
            f"AND pl.kind NOT IN ('{kinds}'))")


def score_wrap(expr, exclude_treasure=False):
    """랭킹 점수 식(students 표 기준): 평소 = 점수 − 연습 중 얻은 코인, 리허설 중 = 연습 중 얻은 코인만."""
    p = _practice_coins_sql(exclude_treasure)
    return p if rehearsing() else f"({expr}-{p})"


def star_sql():
    """랭킹용 별 수 식(students 표 기준, v4.10.7): 평소 = 별 − 연습 중 얻은 별, 리허설 중 = 연습 중 얻은 별만.
    연습 별은 wipe() 가 빼는 값과 같은 방식으로 센다: 별 지급 기록 + 현장 게임에서 늘어난 별 + 미션마다 연습으로 올라간 최고 별."""
    # 미션 최고 별은 학생마다 다시 찾지 않게 한 번에 묶어서 센다(지도 화면이 자주 부름)
    games = ("SELECT student_id, SUM(b-r) AS d FROM (SELECT student_id, game_id, MAX(COALESCE(stars,0)) AS b, "
             "MAX(CASE WHEN is_practice=0 THEN COALESCE(stars,0) ELSE 0 END) AS r FROM play_sessions "
             "WHERE status='completed' AND preview=0 GROUP BY student_id, game_id HAVING MAX(is_practice)=1) GROUP BY student_id")
    p = ("(COALESCE((SELECT SUM(pl.stars) FROM coin_ledger pl WHERE pl.student_id=students.id AND pl.is_practice=1 AND pl.kind<>'station'),0)"
         "+COALESCE((SELECT g.d FROM (SELECT student_id, SUM(star_gain) AS d FROM station_participants WHERE is_practice=1 GROUP BY student_id) g "
         "WHERE g.student_id=students.id),0)"
         f"+COALESCE((SELECT g.d FROM ({games}) g WHERE g.student_id=students.id),0))")
    return p if rehearsing() else f"(students.stars-{p})"


def banner_text():
    return str(db.get_setting("practice_banner") or DEFAULTS["practice_banner"])


def public_state():
    """모든 화면의 🧪 띠용(로그인 필요 없음, 학생 정보 없음)."""
    return {"ok": True, "on": rehearsing(), "banner": banner_text()}


def state():
    c = db.connect()
    n_students = c.execute("SELECT COUNT(*) FROM students WHERE is_practice=1").fetchone()[0]
    return {"on": rehearsing(), "event_started": event_started(), "practice_students": n_students,
            "practice_records": sum(v for v in counts(c)["tables"].values()),
            "pin": str(db.get_setting("practice_pin", "1234") or "1234"),
            "count": int(db.get_setting("practice_count", 10) or 10),
            "prefix": db.get_setting("practice_prefix", "연습학생") or "연습학생"}


# ---------------------------------------------------------------- 켜기·끄기
def start(by="관리자"):
    if rehearsing():
        return state()
    if event_started():
        raise PracticeError("행사가 이미 시작되어 리허설을 켤 수 없어요.", 409)
    from . import event_state
    if event_state.is_ended():
        raise PracticeError("행사가 끝나 리허설을 켤 수 없어요.", 409)
    with db.tx() as c:
        db.log_admin("rehearsal_start", f"리허설 시작 by {by}", c)   # 이 로그는 실제 기록(켜기 전)
        db.set_setting("rehearsal_on", True, c)
    return state()


def stop(by="관리자"):
    with db.tx() as c:
        was = rehearsing()
        db.set_setting("rehearsal_on", False, c)
        if was:
            db.log_admin("rehearsal_end", f"리허설 끝내기 by {by}", c)   # 끈 뒤 → 실제 기록
    return state()


# ---------------------------------------------------------------- 연습 학생
def make_students(n=None, band_keys=None, pin=None):
    from . import levels, rank_groups, roster, security
    if not rehearsing():
        raise PracticeError("연습 학생은 리허설 중에만 만들 수 있어요. 먼저 [🧪 리허설 시작]을 눌러 주세요.", 409)
    try:
        n = int(n if n is not None else db.get_setting("practice_count", 10))
    except (TypeError, ValueError):
        raise PracticeError("인원은 숫자로 넣어 주세요.")
    if not 1 <= n <= 100:
        raise PracticeError("연습 학생은 한 번에 1~100명까지 만들 수 있어요.")
    pin = str(pin if pin is not None else db.get_setting("practice_pin", "1234")).strip()
    if not security.valid_pin(pin):
        raise PracticeError("연습 학생 비밀번호는 숫자 4~8자리여야 해요.")
    groups = [g for g in rank_groups.get_groups() if g["grades"]]
    if band_keys:
        groups = [g for g in groups if g["key"] in band_keys] or groups
    if not groups:
        groups = [{"key": "all", "name": "전체", "grades": list(levels.ALL_GRADES)}]
    prefix = db.get_setting("practice_prefix", "연습학생") or "연습학생"
    ph, pe = security.hash_secret(pin), security.enc_pin(pin)
    made = []
    t = time.time()
    with db.tx() as c:
        names = {r["name"] for r in c.execute("SELECT name FROM students")}
        i = 1
        for k in range(n):
            while f"{prefix}{i:02d}" in names:
                i += 1
            name = f"{prefix}{i:02d}"
            names.add(name)
            g = groups[k % len(groups)]["grades"]
            grade = g[len(g) // 2]
            cur = c.execute("INSERT INTO students(name,grade,pin_hash,pin_enc,created_at,login_token,is_practice) VALUES(?,?,?,?,?,?,1)",
                            (name, grade, ph, pe, t, roster.new_token()))
            made.append({"id": cur.lastrowid, "name": name, "grade": grade})
        db.set_setting("practice_pin", pin, c)
        db.log_admin("practice_students", json.dumps({"count": len(made)}, ensure_ascii=False), c)
    return made


def practice_students():
    return [dict(r) for r in db.q("SELECT id, name, grade, coins_earned, coins_spent FROM students WHERE is_practice=1 ORDER BY name")]


def login_allowed(st):
    try:
        return not st["is_practice"] or rehearsing()
    except (IndexError, KeyError):
        return True


# ---------------------------------------------------------------- 미리보기
def _student_ids(c, where="is_practice=1"):
    ids = set()
    for t, _, cols in _tables(c):
        for col in cols:
            ids |= {r[0] for r in c.execute(f"SELECT DISTINCT {col} FROM {t} WHERE {where} AND {col} IS NOT NULL")}
    return ids


def counts(c=None):
    c = c or db.connect()
    out = {}
    for t, _, _ in _tables(c):
        out[t] = c.execute(f"SELECT COUNT(*) FROM {t} WHERE is_practice=1").fetchone()[0]
    return {"tables": out}


def _stock_restore(c):
    items = {}
    for r in c.execute("SELECT l.item_id, l.name, SUM(l.qty) AS q FROM market_order_lines l JOIN market_orders o ON o.id=l.order_id "
                       "JOIN market_items i ON i.id=l.item_id WHERE o.is_practice=1 AND o.status='done' AND i.stock IS NOT NULL "
                       "GROUP BY l.item_id"):
        items[("market", r["item_id"])] = {"name": r["name"], "qty": r["q"]}
    for r in c.execute("SELECT o.product_id, p.name, SUM(o.qty) AS q FROM orders o JOIN products p ON p.id=o.product_id "
                       "WHERE o.is_practice=1 AND o.status IN ('approved','delivered') GROUP BY o.product_id"):
        items[("product", r["product_id"])] = {"name": r["name"], "qty": r["q"]}
    return items


def preview():
    c = db.connect()
    pids = {r[0] for r in c.execute("SELECT id FROM students WHERE is_practice=1")}
    tc = counts(c)["tables"]
    real = _student_ids(c) - pids
    stock = _stock_restore(c)
    return {"tables": [{"key": t, "label": LABELS.get(t, t), "count": n} for t, n in tc.items() if n],
            "practice_students": len(pids), "real_students": len(real),
            "real_names": [r["name"] for r in c.execute(
                f"SELECT name FROM students WHERE id IN ({','.join('?' * len(real))}) ORDER BY name", list(real))] if real else [],
            "stock": [{"name": v["name"], "qty": v["qty"], "kind": k[0]} for k, v in stock.items()],
            "rehearsing": rehearsing(), "confirm_text": CONFIRM_WIPE}


# ---------------------------------------------------------------- 연습 기록 지우기
def _check_confirm(text, password, expect):
    from . import security
    if str(text or "").strip() != expect:
        raise PracticeError(f'확인 칸에 "{expect}" 를 그대로 입력해 주세요.')
    if not security.check_secret(str(password or ""), db.get_setting("admin_pw_hash") or ""):
        raise PracticeError("관리자 비밀번호가 맞지 않아요. 대문자/한글 입력 상태를 확인해 주세요", 401)


def _checksum(c, pids):
    """실제 기록(is_practice=0, 연습 학생 것 제외)의 지문. 미션 진행(completions)은 다시 계산하는 값이라 뺀다."""
    out = {}
    pl = ",".join(str(i) for i in sorted(pids)) or "-1"
    for t, _, cols in _tables(c):
        if t == "completions":
            continue
        w = "is_practice=0" + "".join(f" AND ({col} IS NULL OR {col} NOT IN ({pl}))" for col in cols)
        h = hashlib.sha256()
        n = 0
        for r in c.execute(f"SELECT * FROM {t} WHERE {w} ORDER BY rowid"):
            h.update(repr(tuple(r)).encode("utf-8"))
            n += 1
        out[t] = (n, h.hexdigest())
    return out


def _ledger_sums(c, sid, where):
    e = s = tr = st = 0
    for r in c.execute(f"SELECT kind, delta, stars FROM coin_ledger WHERE student_id=? AND {where}", (sid,)):
        if r["kind"] in SPENT_KINDS:
            s += -int(r["delta"] or 0)
        else:
            e += int(r["delta"] or 0)
        if r["kind"] == "treasure":
            tr += int(r["delta"] or 0)
        if r["kind"] != "station":
            st += int(r["stars"] or 0)
    return e, s, tr, st


def _recompute_pair(c, sid, gid):
    """미션 진행 한 줄을 남은 실제 기록으로 다시 만든다(없으면 지움)."""
    c.execute("DELETE FROM completions WHERE student_id=? AND game_id=?", (sid, gid))
    g = c.execute("SELECT * FROM games WHERE id=?", (gid,)).fetchone()
    if g:
        rows = c.execute("SELECT * FROM play_sessions WHERE student_id=? AND game_id=? AND status='completed' AND preview=0 AND is_practice=0",
                         (sid, gid)).fetchall()
        if not rows:
            return
        need = max(0, g["min_stars_complete"])
        done = [r for r in rows if (r["stars"] or 0) >= need]
        led = c.execute("SELECT COUNT(*) AS n, COALESCE(SUM(delta),0) AS s FROM coin_ledger WHERE student_id=? AND kind='game' "
                        "AND ref LIKE ? AND is_practice=0", (sid, gid + ":%")).fetchone()
        c.execute("INSERT INTO completions(student_id,game_id,best_score,best_stars,plays,rewarded_plays,coins_total,completed,first_completed_at,last_at)"
                  " VALUES(?,?,?,?,?,?,?,?,?,?)",
                  (sid, gid, max(r["score"] or 0 for r in rows), max(r["stars"] or 0 for r in rows), len(rows), led["n"], led["s"],
                   1 if done else 0, min(r["ended_at"] or 0 for r in done) if done else None, max(r["ended_at"] or 0 for r in rows)))
        return
    s = c.execute("SELECT * FROM stations WHERE id=?", (gid,)).fetchone()
    if not s or not s["count_mission"]:
        return
    rows = c.execute("SELECT p.*, m.ended_at AS m_end FROM station_participants p JOIN station_matches m ON m.id=p.match_id "
                     "WHERE m.station_id=? AND p.student_id=? AND m.status='done' AND p.status='arrived' AND p.outcome<>'excluded' "
                     "AND p.is_practice=0 AND m.is_practice=0", (gid, sid)).fetchall()
    if rows:
        c.execute("INSERT INTO completions(student_id,game_id,best_score,best_stars,plays,rewarded_plays,coins_total,completed,first_completed_at,last_at)"
                  " VALUES(?,?,0,?,?,?,?,1,?,?)",
                  (sid, gid, max(r["stars"] or 0 for r in rows), len(rows), sum(r["rewarded"] or 0 for r in rows),
                   sum(r["coins"] or 0 for r in rows), min(r["m_end"] or 0 for r in rows), max(r["m_end"] or 0 for r in rows)))


def wipe(confirm_text, password, by="관리자"):
    if rehearsing():
        raise PracticeError("리허설 중에는 지울 수 없어요. 먼저 [리허설 끝내기]를 눌러 주세요.", 409)
    _check_confirm(confirm_text, password, CONFIRM_WIPE)
    with db.tx() as c:
        backup = db.backup_db("before_practice_reset")   # 1. 지우기 직전 DB 전체 백업(트랜잭션 안: 다른 쓰기는 기다림)
        if not backup:
            raise PracticeError("백업을 만들지 못해 지우지 않았어요. 디스크 공간을 확인해 주세요.", 500)
        tables = _tables(c)
        pids = {r[0] for r in c.execute("SELECT id FROM students WHERE is_practice=1")}
        affected = _student_ids(c) - pids
        before_sum = _checksum(c, pids)
        tcounts = counts(c)["tables"]
        # 학생별로 빼야 할 값과 '실제 코인 기록과 맞던 학생' 목록(지우기 전에 계산)
        plan = {}
        for sid in affected:
            st = c.execute("SELECT * FROM students WHERE id=?", (sid,)).fetchone()
            if not st:
                continue
            ae, asp, atr, _ = _ledger_sums(c, sid, "1=1")
            pe, ps, ptr, pst = _ledger_sums(c, sid, "is_practice=1")
            gain = c.execute("SELECT COALESCE(SUM(star_gain),0) FROM station_participants WHERE student_id=? AND is_practice=1", (sid,)).fetchone()[0]
            pairs = {r[0] for r in c.execute("SELECT DISTINCT game_id FROM play_sessions WHERE student_id=? AND is_practice=1 AND preview=0", (sid,))}
            pairs |= {r[0] for r in c.execute("SELECT DISTINCT m.station_id FROM station_participants p JOIN station_matches m ON m.id=p.match_id "
                                              "WHERE p.student_id=? AND (p.is_practice=1 OR m.is_practice=1)", (sid,))}
            pairs |= {r[0] for r in c.execute("SELECT game_id FROM completions WHERE student_id=? AND is_practice=1", (sid,))}
            game_delta = 0
            for gid in pairs:
                if not c.execute("SELECT 1 FROM games WHERE id=?", (gid,)).fetchone():
                    continue
                old = c.execute("SELECT best_stars FROM completions WHERE student_id=? AND game_id=?", (sid, gid)).fetchone()
                new = c.execute("SELECT COALESCE(MAX(stars),0) FROM play_sessions WHERE student_id=? AND game_id=? AND status='completed' "
                                "AND preview=0 AND is_practice=0", (sid, gid)).fetchone()[0]
                game_delta += max(0, (old[0] if old else 0) - (new or 0))
            plan[sid] = {"earned": pe, "spent": ps, "treasure": ptr, "stars": pst + gain + game_delta, "pairs": pairs,
                         "consistent": st["coins_earned"] == ae and st["coins_spent"] == asp,
                         "treasure_ok": (st["treasure_coins"] if "treasure_coins" in st.keys() else 0) == atr}
        # 4. 재고 복구(연습 결제로 줄어든 만큼)
        stock = _stock_restore(c)
        for (kind, iid), v in stock.items():
            if kind == "market":
                c.execute("UPDATE market_items SET stock=stock+? WHERE id=? AND stock IS NOT NULL", (v["qty"], iid))
            else:
                c.execute("UPDATE products SET stock=stock+? WHERE id=?", (v["qty"], iid))
        # 2. 연습 기록 삭제 (결제 품목은 결제를 따라감) + 3. 연습 학생 계정 삭제
        names = {t for t, _, _ in tables}
        if "market_order_lines" in names:
            c.execute("DELETE FROM market_order_lines WHERE is_practice=1 OR order_id IN (SELECT id FROM market_orders WHERE is_practice=1)")
        if "station_participants" in names:
            c.execute("DELETE FROM station_participants WHERE is_practice=1 OR match_id IN (SELECT id FROM station_matches WHERE is_practice=1)")
        for t, _, cols in tables:
            if t in ("market_order_lines", "station_participants"):
                continue
            c.execute(f"DELETE FROM {t} WHERE is_practice=1")
            if pids:
                pl = ",".join(str(i) for i in pids)
                for col in cols:
                    c.execute(f"DELETE FROM {t} WHERE {col} IN ({pl})")
        if pids:
            c.execute(f"DELETE FROM station_participants WHERE student_id IN ({','.join(str(i) for i in pids)})")
            c.execute(f"DELETE FROM students WHERE id IN ({','.join(str(i) for i in pids)})")
        # 5. 다시 계산: 잔액·랭킹 점수·보물 코인·별, 미션 진행(최고 별·보상 횟수)
        for sid, p in plan.items():
            c.execute("UPDATE students SET coins_earned=coins_earned-?, coins_spent=coins_spent-?, stars=MAX(0, stars-?) WHERE id=?",
                      (p["earned"], p["spent"], p["stars"], sid))
            if p["treasure"]:
                c.execute("UPDATE students SET treasure_coins=treasure_coins-? WHERE id=?", (p["treasure"], sid))
            for gid in p["pairs"]:
                _recompute_pair(c, sid, gid)
        # 검증: 실제 기록이 한 줄도 바뀌지 않았는가, 다시 계산한 값이 실제 코인 기록과 맞는가
        if _checksum(c, pids) != before_sum:
            raise PracticeError("검증 실패: 실제 기록이 바뀌어 전체를 취소했어요. 백업은 남아 있어요: " + os.path.basename(backup), 500)
        bad = []
        for sid, p in plan.items():
            st = c.execute("SELECT * FROM students WHERE id=?", (sid,)).fetchone()
            e, s, tr, _ = _ledger_sums(c, sid, "1=1")
            if st["coins_earned"] < 0 or st["coins_spent"] < 0 or st["coins_earned"] - st["coins_spent"] < 0:
                bad.append(st["name"])
            elif p["consistent"] and (st["coins_earned"] != e or st["coins_spent"] != s):
                bad.append(st["name"])
            elif p["treasure_ok"] and "treasure_coins" in st.keys() and st["treasure_coins"] != tr:
                bad.append(st["name"])
        if bad:
            raise PracticeError("검증 실패: 다시 계산한 코인이 실제 기록과 맞지 않아 전체를 취소했어요(" + ", ".join(bad[:5]) +
                                "). 백업은 남아 있어요: " + os.path.basename(backup), 500)
        if _extra_check:
            _extra_check(c)
        summary = {"deleted": {LABELS.get(t, t): n for t, n in tcounts.items() if n}, "practice_students": len(pids),
                   "real_students": len(plan), "stock": [{"name": v["name"], "qty": v["qty"]} for v in stock.values()],
                   "backup": os.path.basename(backup)}
        db.log_admin("practice_reset", json.dumps(dict(summary, by=by, label="연습 기록 지우기"), ensure_ascii=False)[:1500], c)
    return summary


# ---------------------------------------------------------------- 이전 테스트 기록을 연습으로 바꾸기
def _scope(t, tcol, cols, t_from, t_to, ids):
    w, args = "is_practice=0", []
    if t_from is not None:
        w += f" AND {tcol}>=?"
        args.append(t_from)
    if t_to is not None:
        w += f" AND {tcol}<=?"
        args.append(t_to)
    if ids:
        marks = ",".join("?" * len(ids))
        w += " AND (" + " OR ".join(f"{col} IN ({marks})" for col in cols) + ")"
        for _ in cols:
            args += list(ids)
    return w, args


CONVERT_SKIP = ("admin_log", "completions", "promo_stats", "market_order_lines")   # 감사 로그는 남김, 미션 진행은 다시 계산, 집계·품목은 따라감


def _convert_tables(c, ids):
    out = []
    for t, tcol, cols in _tables(c):
        if t in CONVERT_SKIP or not tcol:
            continue
        if ids and not cols and t != "station_matches":
            continue   # 학생을 고르면 학생과 관계없는 기록(공지 등)은 바꾸지 않는다
        out.append((t, tcol, cols))
    return out


def _parse_range(t_from, t_to):
    def num(v):
        if v in (None, ""):
            return None
        try:
            return float(v)
        except (TypeError, ValueError):
            raise PracticeError("날짜·시각 범위를 다시 골라 주세요.")
    a, b = num(t_from), num(t_to)
    if a is not None and b is not None and a > b:
        raise PracticeError("시작 시각이 끝 시각보다 늦어요.")
    return a, b


def _ids(student_ids):
    out = []
    for i in student_ids or []:
        try:
            out.append(int(i))
        except (TypeError, ValueError):
            continue
    return sorted(set(out))


def convert_preview(t_from=None, t_to=None, student_ids=None):
    t_from, t_to = _parse_range(t_from, t_to)
    ids = _ids(student_ids)
    c = db.connect()
    tables = []
    for t, tcol, cols in _convert_tables(c, ids):
        if t == "station_matches":
            n = _match_scope(c, t_from, t_to, ids, count=True)
        else:
            w, a = _scope(t, tcol, cols, t_from, t_to, ids)
            n = c.execute(f"SELECT COUNT(*) FROM {t} WHERE {w}", a).fetchone()[0]
        if n:
            tables.append({"key": t, "label": LABELS.get(t, t), "count": n})
    w, a = _scope("coin_ledger", "created_at", ["student_id"], t_from, t_to, ids)
    students = []
    for r in c.execute(f"SELECT student_id FROM coin_ledger WHERE {w} GROUP BY student_id", a).fetchall():
        sid = r[0]
        st = c.execute("SELECT name, grade, coins_earned, coins_spent FROM students WHERE id=?", (sid,)).fetchone()
        if not st:
            continue
        e = s = 0
        for x in c.execute(f"SELECT kind, delta FROM coin_ledger WHERE {w} AND student_id=?", a + [sid]):
            if x["kind"] in SPENT_KINDS:
                s += -x["delta"]
            else:
                e += x["delta"]
        students.append({"student_id": sid, "name": st["name"], "grade": st["grade"],
                         "earned_before": st["coins_earned"], "earned_after": st["coins_earned"] - e,
                         "balance_before": st["coins_earned"] - st["coins_spent"],
                         "balance_after": (st["coins_earned"] - e) - (st["coins_spent"] - s)})
    students.sort(key=lambda x: x["name"])
    return {"tables": tables, "students": students, "confirm_text": CONFIRM_CONVERT, "from": t_from, "to": t_to, "student_ids": ids}


def _match_scope(c, t_from, t_to, ids, count=False):
    """경기: 범위 안 + (학생을 골랐다면) 참가자가 모두 고른 학생인 경기만."""
    w, a = "is_practice=0", []
    if t_from is not None:
        w += " AND created_at>=?"
        a.append(t_from)
    if t_to is not None:
        w += " AND created_at<=?"
        a.append(t_to)
    mids = []
    for m in c.execute(f"SELECT id FROM station_matches WHERE {w}", a).fetchall():
        ps = {r[0] for r in c.execute("SELECT student_id FROM station_participants WHERE match_id=?", (m[0],))}
        if not ids or (ps and ps <= set(ids)):
            mids.append(m[0])
    return len(mids) if count else mids


def convert(t_from=None, t_to=None, student_ids=None, confirm_text="", password="", by="관리자"):
    if rehearsing():
        raise PracticeError("리허설 중에는 바꿀 수 없어요. 먼저 [리허설 끝내기]를 눌러 주세요.", 409)
    _check_confirm(confirm_text, password, CONFIRM_CONVERT)
    t_from, t_to = _parse_range(t_from, t_to)
    ids = _ids(student_ids)
    done = {}
    with db.tx() as c:
        for t, tcol, cols in _convert_tables(c, ids):
            if t == "station_matches":
                mids = _match_scope(c, t_from, t_to, ids)
                if mids:
                    ml = ",".join(str(i) for i in mids)
                    c.execute(f"UPDATE station_matches SET is_practice=1 WHERE id IN ({ml})")
                    c.execute(f"UPDATE station_participants SET is_practice=1 WHERE match_id IN ({ml})")
                    c.execute(f"UPDATE station_calls SET is_practice=1 WHERE match_id IN ({ml})")
                done[t] = len(mids)
                continue
            w, a = _scope(t, tcol, cols, t_from, t_to, ids)
            done[t] = c.execute(f"UPDATE {t} SET is_practice=1 WHERE {w}", a).rowcount
        c.execute("UPDATE market_order_lines SET is_practice=1 WHERE order_id IN (SELECT id FROM market_orders WHERE is_practice=1)")
        db.log_admin("practice_convert", json.dumps({"from": t_from, "to": t_to, "students": ids,
                                                     "counts": {k: v for k, v in done.items() if v}, "by": by}, ensure_ascii=False)[:1500], c)
    return {"converted": {LABELS.get(k, k): v for k, v in done.items() if v}}



# ---------------------------------------------------------------- 행사 시작
START_WARN = "리허설 중이에요. 끝내고 연습 기록을 지운 뒤 시작할까요?"


def start_event(choice=None, confirm_text="", password="", by="관리자"):
    """[행사 시작] — 리허설 중이면 먼저 고르게 한다: end_and_wipe(끝내고 지우기) / just(그냥 시작) / 취소(호출 안 함).
    행사 시작 뒤에는 리허설을 다시 켤 수 없다(start() 가 거절). 시작 표시는 event_started_at 하나만 쓴다."""
    out = {"ok": True}
    if rehearsing():
        if choice not in ("end_and_wipe", "just"):
            return {"ok": False, "need_choice": True, "message": START_WARN,
                    "choices": [{"key": "end_and_wipe", "label": "리허설 끝내고 지우기"}, {"key": "just", "label": "그냥 시작"},
                                {"key": "cancel", "label": "취소"}]}
        if choice == "end_and_wipe":
            _check_confirm(confirm_text, password, CONFIRM_WIPE)   # 잘못 입력하면 리허설은 그대로
        stop(by)
        if choice == "end_and_wipe":
            out["wipe"] = wipe(confirm_text, password, by)
    if not event_started():
        with db.tx() as c:
            db.set_setting("event_started_at", time.time(), c)
            db.log_admin("event_start", f"행사 시작 by {by}", c)
    out["state"] = state()
    return out
