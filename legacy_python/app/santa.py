"""v4.5.0 🎅 산타 출동 타임 — 정해진 시간 동안 게임 코인 보너스.

- 배수·시간·적용 대상은 설정(santa_*)과 관리자 화면으로 바꾼다. 코드에는 기본값만 둔다.
- 보너스 = 올림(기본 코인 × (배수 − 1)). 기존 보상 규칙(별·보상 횟수 제한·검증)으로 정해진 기본 코인에만 곱한다.
  기본 코인이 0 이면(보상 횟수 초과·연습 경기·행사 종료 등) 보너스도 없다.
- 적용 판단은 서버 시각: 미니게임은 플레이 시작 또는 결과 제출 시각, 보드게임은 경기 시작 또는 결과 저장 시각이 출동 시간 안이면.
- 코인 내역은 두 줄(기본 + "🎅 산타 출동 보너스"), 보너스도 랭킹 점수(coins_earned)에 포함.
  같은 보상(플레이·경기 참가자 ID)에는 한 번만(ref = santa:<출동 번호>:<보상 ID>, 어느 출동이든 같은 보상 ID 는 1번).
- 관리자 직접 지급·코인 차감·마켓 결제·환불에는 적용하지 않는다(그 코드에서 부르지 않음).
- 한 번에 하나만. 예약 가능(취소 가능). 행사 종료 후 시작 불가. 리허설 중에는 연습 기록(practice 트리거)으로 남는다.
- 화면 알림: 학생 알림 상자(start·1분 전·끝, student_notices), 카운트다운 띠(GET /api/santa/state, 서버 시각 포함).
"""
import json
import math
import time

from . import db

SCHEMA = """
CREATE TABLE IF NOT EXISTS santa_runs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  start_at REAL NOT NULL,
  end_at REAL NOT NULL,
  mult REAL NOT NULL,
  minutes INTEGER NOT NULL DEFAULT 0,
  targets_json TEXT NOT NULL,
  started_by TEXT,
  status TEXT NOT NULL DEFAULT 'scheduled',
  created_at REAL NOT NULL,
  ended_early_at REAL,
  extended_sec INTEGER NOT NULL DEFAULT 0,
  is_practice INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS ix_santa_time ON santa_runs(start_at, end_at);
"""
TARGETS = ("game", "station", "treasure")
TARGET_LABEL = {"game": "미니게임 보상", "station": "현장 보드게임 보상", "treasure": "보물 태그 보상"}
DEFAULTS = {
    "santa_multipliers": [1.5, 2, 3],
    "santa_default_mult": 2,
    "santa_durations": [5, 10, 15],
    "santa_default_min": 10,
    "santa_targets": {"game": True, "station": True, "treasure": False},
    "santa_board_show": True,
    "santa_extend_min": 5,
}
WARN_SEC = 60
TEXT = {   # 알림 문장(화면에 그대로) — {min} {mult} 는 출동마다 채움
    "start": "🎅 산타 출동! {min}분 동안 코인 {mult}배!",
    "warn": "🎅 1분 남았어요! 코인 {mult}배가 곧 끝나요",
    "end": "🎅 산타가 돌아갔어요. 다음 출동을 기다려요!",
}


class SantaError(Exception):
    def __init__(self, msg, status=400):
        super().__init__(msg)
        self.status = status


def now():
    from . import play
    return play.time.time()


def ensure():
    c = db.connect()
    c.executescript(SCHEMA)
    for k, v in DEFAULTS.items():
        if db.get_setting(k, "__missing__") == "__missing__":
            db.set_setting(k, v)


def mult_text(m):
    m = float(m)
    return str(int(m)) if m == int(m) else ("%g" % m)


def bonus_of(base, mult):
    """올림(기본 × (배수 − 1)). 부동소수 오차(예: 0.1×3) 때문에 아주 작은 값은 빼고 올린다."""
    base = int(base or 0)
    if base <= 0:
        return 0
    return max(0, int(math.ceil(base * (float(mult) - 1) - 1e-9)))


# ---------------------------------------------------------------- 설정
def settings():
    ms = db.get_setting("santa_multipliers", DEFAULTS["santa_multipliers"])
    try:
        ms = sorted({float(x) for x in ms if 1 < float(x) <= 10})
    except (TypeError, ValueError):
        ms = [1.5, 2.0, 3.0]
    ms = ms or [2.0]
    dm = float(db.get_setting("santa_default_mult", 2) or 2)
    if dm not in ms:
        dm = ms[min(len(ms) - 1, len(ms) // 2)]
    durs = db.get_setting("santa_durations", DEFAULTS["santa_durations"])
    try:
        durs = sorted({int(x) for x in durs if 1 <= int(x) <= 60})
    except (TypeError, ValueError):
        durs = [5, 10, 15]
    t = db.get_setting("santa_targets", DEFAULTS["santa_targets"])
    t = t if isinstance(t, dict) else {}
    return {"multipliers": ms, "default_mult": dm, "durations": durs or [10],
            "default_min": max(1, min(60, int(db.get_setting("santa_default_min", 10) or 10))),
            "targets": {k: bool(t.get(k, DEFAULTS["santa_targets"][k])) for k in TARGETS},
            "board_show": bool(db.get_setting("santa_board_show", True)),
            "extend_min": max(1, min(30, int(db.get_setting("santa_extend_min", 5) or 5))),
            "target_labels": TARGET_LABEL}


def save_settings(b):
    with db.tx() as c:
        if "multipliers" in b:
            try:
                ms = sorted({float(x) for x in b["multipliers"]})
            except (TypeError, ValueError):
                raise SantaError("배수는 숫자로 넣어 주세요. (예: 1.5, 2, 3)")
            if not ms or any(not 1 < x <= 10 for x in ms) or len(ms) > 6:
                raise SantaError("배수는 1보다 크고 10 이하인 숫자 1~6개로 넣어 주세요.")
            db.set_setting("santa_multipliers", ms, c)
        if "default_mult" in b:
            db.set_setting("santa_default_mult", float(b["default_mult"]), c)
        if "durations" in b:
            try:
                ds = sorted({int(x) for x in b["durations"]})
            except (TypeError, ValueError):
                raise SantaError("시간 버튼은 분 단위 숫자로 넣어 주세요.")
            if not ds or any(not 1 <= x <= 60 for x in ds) or len(ds) > 6:
                raise SantaError("시간 버튼은 1~60분 숫자 1~6개로 넣어 주세요.")
            db.set_setting("santa_durations", ds, c)
        if "default_min" in b:
            v = int(b["default_min"])
            if not 1 <= v <= 60:
                raise SantaError("기본 시간은 1~60분이에요.")
            db.set_setting("santa_default_min", v, c)
        if "targets" in b and isinstance(b["targets"], dict):
            db.set_setting("santa_targets", {k: bool(b["targets"].get(k)) for k in TARGETS}, c)
        if "board_show" in b:
            db.set_setting("santa_board_show", bool(b["board_show"]), c)
        db.log_admin("santa_settings", json.dumps(b, ensure_ascii=False)[:500], c)
    return settings()


# ---------------------------------------------------------------- 출동 상태
def _row(r, t=None):
    t = now() if t is None else t
    d = dict(r)
    d["targets"] = json.loads(r["targets_json"] or "{}")
    if r["status"] == "cancelled":
        d["state"] = "cancelled"
    elif t < r["start_at"]:
        d["state"] = "scheduled"
    elif t < r["end_at"]:
        d["state"] = "running"
    else:
        d["state"] = "done"
    d["mult_text"] = mult_text(r["mult"])
    d["minutes"] = round((r["end_at"] - r["start_at"]) / 60, 1)
    return d


def _runs(c, where="1=1", args=()):
    return c.execute(f"SELECT * FROM santa_runs WHERE {where} ORDER BY start_at", args).fetchall()


def current(t=None, c=None):
    t = now() if t is None else t
    c = c or db.connect()
    r = c.execute("SELECT * FROM santa_runs WHERE status<>'cancelled' AND start_at<=? AND end_at>? ORDER BY start_at LIMIT 1", (t, t)).fetchone()
    return _row(r, t) if r else None


def scheduled(t=None):
    t = now() if t is None else t
    return [_row(r, t) for r in _runs(db.connect(), "status<>'cancelled' AND start_at>?", (t,))]


def _overlap(c, a, b, skip=None):
    for r in c.execute("SELECT * FROM santa_runs WHERE status<>'cancelled' AND start_at<? AND end_at>?", (b, a)).fetchall():
        if r["id"] != skip:
            return r
    return None


def start(minutes, mult=None, targets=None, at=None, by="관리자"):
    from . import event_state
    t = now()
    s = settings()
    if event_state.is_ended():
        raise SantaError("행사가 끝나 산타 출동을 시작할 수 없어요.", 409)
    try:
        minutes = int(minutes)
    except (TypeError, ValueError):
        raise SantaError("시간은 1~60분 숫자로 넣어 주세요.")
    if not 1 <= minutes <= 60:
        raise SantaError("시간은 1~60분 사이로 골라 주세요.")
    mult = s["default_mult"] if mult in (None, "") else mult
    try:
        mult = float(mult)
    except (TypeError, ValueError):
        raise SantaError("배수를 골라 주세요.")
    if mult not in s["multipliers"]:
        raise SantaError("고를 수 있는 배수가 아니에요: " + ", ".join(mult_text(m) + "배" for m in s["multipliers"]))
    tg = dict(s["targets"])
    if isinstance(targets, dict):
        tg = {k: bool(targets.get(k, tg[k])) for k in TARGETS}
    if not any(tg.values()):
        raise SantaError("적용 대상을 하나 이상 골라 주세요.")
    if at in (None, "", 0):
        st = t
    else:
        try:
            st = float(at)
        except (TypeError, ValueError):
            raise SantaError("예약 시각을 다시 골라 주세요.")
        if st < t - 5:
            raise SantaError("지난 시각으로는 예약할 수 없어요.")
        st = max(st, t)
    en = st + minutes * 60
    with db.tx() as c:
        o = _overlap(c, st, en)
        if o:
            raise SantaError("산타 출동은 한 번에 하나만 할 수 있어요. " +
                             ("지금 진행 중인 출동이 끝난 뒤에 시작해 주세요." if o["start_at"] <= t else "예약된 출동과 시간이 겹쳐요."), 409)
        cur = c.execute("INSERT INTO santa_runs(start_at,end_at,mult,minutes,targets_json,started_by,status,created_at) VALUES(?,?,?,?,?,?,?,?)",
                        (st, en, mult, minutes, json.dumps(tg), by, "scheduled" if st > t else "running", t))
        rid = cur.lastrowid
        db.log_admin("santa_start" if st <= t else "santa_schedule",
                     json.dumps({"id": rid, "minutes": minutes, "mult": mult, "targets": tg, "at": st, "by": by}, ensure_ascii=False), c)
        return _row(c.execute("SELECT * FROM santa_runs WHERE id=?", (rid,)).fetchone(), t)


def extend(run_id, by="관리자"):
    t = now()
    s = settings()
    with db.tx() as c:
        r = c.execute("SELECT * FROM santa_runs WHERE id=?", (run_id,)).fetchone()
        if not r or _row(r, t)["state"] != "running":
            raise SantaError("진행 중인 산타 출동이 아니에요.", 409)
        add = s["extend_min"] * 60
        if _overlap(c, r["end_at"], r["end_at"] + add, skip=r["id"]):
            raise SantaError("다음 예약된 출동과 겹쳐서 연장할 수 없어요.", 409)
        c.execute("UPDATE santa_runs SET end_at=end_at+?, extended_sec=extended_sec+? WHERE id=?", (add, add, run_id))
        db.log_admin("santa_extend", json.dumps({"id": run_id, "add_sec": add, "by": by}, ensure_ascii=False), c)
        return _row(c.execute("SELECT * FROM santa_runs WHERE id=?", (run_id,)).fetchone(), t)


def end_now(run_id, by="관리자"):
    t = now()
    with db.tx() as c:
        r = c.execute("SELECT * FROM santa_runs WHERE id=?", (run_id,)).fetchone()
        if not r or _row(r, t)["state"] != "running":
            raise SantaError("진행 중인 산타 출동이 아니에요.", 409)
        c.execute("UPDATE santa_runs SET end_at=?, ended_early_at=?, status='done' WHERE id=?", (t, t, run_id))
        db.log_admin("santa_end_early", json.dumps({"id": run_id, "by": by}, ensure_ascii=False), c)
        return _row(c.execute("SELECT * FROM santa_runs WHERE id=?", (run_id,)).fetchone(), t)


def cancel(run_id, by="관리자"):
    t = now()
    with db.tx() as c:
        r = c.execute("SELECT * FROM santa_runs WHERE id=?", (run_id,)).fetchone()
        if not r or _row(r, t)["state"] != "scheduled":
            raise SantaError("취소할 수 있는 예약이 아니에요.", 409)
        c.execute("UPDATE santa_runs SET status='cancelled' WHERE id=?", (run_id,))
        db.log_admin("santa_cancel", json.dumps({"id": run_id, "by": by}, ensure_ascii=False), c)
    return True


# ---------------------------------------------------------------- 보너스
def run_for(c, kind, times):
    """times(서버 시각들) 중 하나라도 출동 시간 안이고 대상이 켜져 있는 출동(먼저 시작한 것)."""
    for tt in sorted(x for x in times if x):
        r = c.execute("SELECT * FROM santa_runs WHERE status<>'cancelled' AND start_at<=? AND end_at>? ORDER BY start_at LIMIT 1",
                      (tt, tt)).fetchone()
        if r and json.loads(r["targets_json"] or "{}").get(kind):
            return r
    return None


def apply(c, kind, student_id, base, ref, times, label=""):
    """기본 보상 기록을 넣은 같은 트랜잭션(c) 안에서 부른다. 반환: 보너스 코인(없으면 0)."""
    if kind not in TARGETS or int(base or 0) <= 0:
        return 0
    for x in c.execute("SELECT ref, delta FROM coin_ledger WHERE student_id=? AND kind='santa'", (student_id,)):
        if (x["ref"] or "").split(":", 2)[-1] == ref:
            return x["delta"]   # 같은 보상에는 한 번만
    r = run_for(c, kind, times)
    if not r:
        return 0
    amt = bonus_of(base, r["mult"])
    if amt <= 0:
        return 0
    c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,memo,activity,student_seen,created_at) VALUES(?,?,'santa',?,?,?,1,?)",
              (student_id, amt, f"santa:{r['id']}:{ref}", f"🎅 산타 출동 보너스 (×{mult_text(r['mult'])})",
               (label or TARGET_LABEL[kind])[:30], now()))
    c.execute("UPDATE students SET coins_earned=coins_earned+? WHERE id=?", (amt, student_id))
    return amt


def reverse_for(c, student_id, ref_prefix, memo, t):
    """보드게임 결과 취소 등: 그 보상에 붙은 보너스도 같은 방법(관리자 조정 −)으로 되돌린다. 반환: 되돌린 코인."""
    total = 0
    for x in c.execute("SELECT * FROM coin_ledger WHERE student_id=? AND kind='santa' AND cancelled=0", (student_id,)).fetchall():
        if (x["ref"] or "").split(":", 2)[-1].startswith(ref_prefix):
            c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,memo,created_at) VALUES(?,?,'admin',?,?,?)",
                      (student_id, -x["delta"], f"santa_cancel:{x['id']}", memo, t))
            c.execute("UPDATE coin_ledger SET cancelled=1 WHERE id=?", (x["id"],))
            c.execute("UPDATE students SET coins_earned=coins_earned-? WHERE id=?", (x["delta"], student_id))
            total += x["delta"]
    return total


def bonus_pending(c, student_id, ref_prefix):
    return sum(x["delta"] for x in c.execute("SELECT ref, delta FROM coin_ledger WHERE student_id=? AND kind='santa' AND cancelled=0", (student_id,))
               if (x["ref"] or "").split(":", 2)[-1].startswith(ref_prefix))


# ---------------------------------------------------------------- 기록·통계
def _day_start(t):
    lt = time.localtime(t)
    return time.mktime((lt.tm_year, lt.tm_mon, lt.tm_mday, 0, 0, 0, 0, 0, -1))


def history(limit=30):
    from . import practice
    t = now()
    c = db.connect()
    out = []
    for r in c.execute(f"SELECT * FROM santa_runs WHERE 1=1{practice.and_real()} ORDER BY start_at DESC LIMIT ?", (limit,)).fetchall():
        d = _row(r, t)
        rows = [x for x in c.execute("SELECT student_id, delta FROM coin_ledger WHERE kind='santa' AND ref LIKE ?", (f"santa:{r['id']}:%",))]
        d["bonus_total"] = sum(x["delta"] for x in rows)
        d["participants"] = len({x["student_id"] for x in rows})
        out.append(d)
    return out


def today_stats(t=None):
    from . import practice
    t = now() if t is None else t
    c = db.connect()
    runs = c.execute(f"SELECT id FROM santa_runs WHERE status<>'cancelled' AND start_at>=? AND start_at<=?{practice.and_real()}",
                     (_day_start(t), t)).fetchall()
    total = 0
    for r in runs:
        total += c.execute("SELECT COALESCE(SUM(delta),0) FROM coin_ledger WHERE kind='santa' AND cancelled=0 AND ref LIKE ?",
                           (f"santa:{r['id']}:%",)).fetchone()[0]
    return {"count": len(runs), "bonus": total}


def public_state(t=None):
    """학생·현황판·관리자 공통(학생 정보 없음). server_now 로 기기 시계와 상관없이 카운트다운을 그린다."""
    t = now() if t is None else t
    cur = current(t)
    s = settings()
    d = {"ok": True, "server_now": t, "board_show": s["board_show"], "active": bool(cur)}
    if cur:
        d["run"] = {"id": cur["id"], "mult": cur["mult"], "mult_text": cur["mult_text"], "start_at": cur["start_at"],
                    "end_at": cur["end_at"], "left_sec": max(0, int(cur["end_at"] - t)), "targets": cur["targets"],
                    "text": f"🎅 코인 {cur['mult_text']}배", "warn": cur["end_at"] - t <= WARN_SEC}
    nxt = [r for r in scheduled(t)][:1]
    if nxt:
        d["next"] = {"start_at": nxt[0]["start_at"], "mult_text": nxt[0]["mult_text"], "minutes": nxt[0]["minutes"]}
    return d


def notice_events(t=None, since=None):
    """학생 알림 상자용 사건(start·warn·end) — (ref, text, at). 최근 것만(늦게 들어온 학생에게 지난 출동을 쏟아내지 않음)."""
    t = now() if t is None else t
    since = t - 15 * 60 if since is None else since
    out = []
    for r in db.connect().execute("SELECT * FROM santa_runs WHERE status<>'cancelled' AND start_at<=? AND end_at>=?", (t, since)).fetchall():
        mins = r["minutes"] or int(round((r["end_at"] - r["start_at"]) / 60))
        mt = mult_text(r["mult"])
        if r["start_at"] >= since:
            out.append((f"santa:{r['id']}:start", TEXT["start"].format(min=max(1, mins), mult=mt), r["start_at"]))
        w = r["end_at"] - WARN_SEC
        if not r["ended_early_at"] and r["end_at"] - r["start_at"] > WARN_SEC and w <= t and w >= since:
            out.append((f"santa:{r['id']}:warn:{int(r['end_at'])}", TEXT["warn"].format(mult=mt), w))
        if r["end_at"] <= t and r["end_at"] >= since:
            out.append((f"santa:{r['id']}:end", TEXT["end"], r["end_at"]))
    return out
