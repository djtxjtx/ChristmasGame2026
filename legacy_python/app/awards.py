"""선생님 직접 지급: 현실(오프라인) 게임·활동 결과로 코인·별을 주거나 회수한다.

- 지급 기록은 coin_ledger(kind='teacher')에 남고, 학생 화면에 알림으로 표시된다.
- 코인 지급은 누적 획득 코인(coins_earned)에 더해져 랭킹에도 반영된다. 별은 students.stars 에 더해진다.
- 회수(음수)는 보유 코인(획득-사용-예약)과 별을 0 아래로 만들 수 없다.
- 같은 요청이 두 번 와도(더블클릭·재전송) request_key 로 한 번만 처리한다.
- 취소는 기록을 지우지 않고 반대 기록을 남긴다(이력 보존).
"""
import json
import re
import secrets
import time

from . import db, shop

MAX_PER_AWARD = 10000
MAX_STARS = 100
KEY_RE = re.compile(r"^[A-Za-z0-9_\-]{6,64}$")


def clean(text, limit):
    s = "".join(ch for ch in str(text or "").replace("\n", " ") if ch >= " ").strip()
    return s[:limit]


ID_RE = re.compile(r"^[a-z0-9_]{2,40}$")


def get_activities():
    acts = db.get_setting("offline_activities", None)
    acts = acts if isinstance(acts, list) else []
    changed = False
    for a in acts:   # 예전 버전에서 저장된 활동에 고유 ID 부여(태그 연결용)
        if not ID_RE.match(str(a.get("id") or "")):
            a["id"] = "r_" + secrets.token_hex(3)
            changed = True
        a.setdefault("ready_sec", 0)
        a.setdefault("play_sec", 0)
    if changed:
        db.set_setting("offline_activities", acts)
    return acts


def activity_by_id(aid):
    for a in get_activities():
        if a["id"] == aid:
            return a
    return None


def save_activities(items):
    out = []
    for it in items or []:
        name = clean(it.get("name"), 30)
        if not name:
            continue
        try:
            coins = max(-MAX_PER_AWARD, min(MAX_PER_AWARD, int(it.get("coins") or 0)))
            stars = max(-MAX_STARS, min(MAX_STARS, int(it.get("stars") or 0)))
        except (TypeError, ValueError):
            raise ValueError("코인·별은 숫자로 입력해 주세요.")
        try:
            ready = max(0, min(60, int(it.get("ready_sec") or 0)))
            play = max(0, min(3600, int(it.get("play_sec") or 0)))
        except (TypeError, ValueError):
            raise ValueError("시간은 숫자(초)로 입력해 주세요.")
        aid = str(it.get("id") or "")
        if not ID_RE.match(aid) or aid in {o["id"] for o in out}:
            aid = "r_" + secrets.token_hex(3)
        out.append({"id": aid, "name": name, "coins": coins, "stars": stars, "ready_sec": ready, "play_sec": play})
    db.set_setting("offline_activities", out[:100])
    return out


def _balance(c, sid):
    st = c.execute("SELECT coins_earned, coins_spent, stars FROM students WHERE id=?", (sid,)).fetchone()
    return st, st["coins_earned"] - st["coins_spent"] - shop.reserved_coins(c, sid)


def award(student_ids, coins, stars, activity, memo, request_key):
    """여러 학생에게 한 번에 지급. (성공 목록, 오류 목록) 반환. 한 명이라도 회수 한도를 넘으면 그 학생만 건너뛴다."""
    coins, stars = int(coins), int(stars)
    if coins == 0 and stars == 0:
        raise ValueError("코인이나 별 중 하나는 0이 아니어야 합니다.")
    if abs(coins) > MAX_PER_AWARD or abs(stars) > MAX_STARS:
        raise ValueError(f"한 번에 코인 {MAX_PER_AWARD}, 별 {MAX_STARS}까지 지급할 수 있습니다.")
    activity = clean(activity, 30) or "선생님 지급"
    memo = clean(memo, 100)
    if not request_key or not KEY_RE.match(request_key):
        raise ValueError("잘못된 요청입니다.")
    ids = []
    for i in student_ids or []:
        if str(i).isdigit() and int(i) not in ids:
            ids.append(int(i))
    if not ids:
        raise ValueError("학생을 선택해 주세요.")
    done, errors = [], []
    now = time.time()
    with db.tx() as c:
        for sid in ids:
            ref = f"award:{request_key}:{sid}"
            if c.execute("SELECT 1 FROM coin_ledger WHERE ref=?", (ref,)).fetchone():
                done.append(sid)   # 같은 요청 재전송 → 이미 처리됨
                continue
            row = c.execute("SELECT name FROM students WHERE id=?", (sid,)).fetchone()
            if not row:
                errors.append(f"학생 #{sid} 없음")
                continue
            st, available = _balance(c, sid)
            if coins < 0 and available + coins < 0:
                errors.append(f"{row['name']}: 회수할 코인이 부족합니다(사용 가능 {available})")
                continue
            if stars < 0 and st["stars"] + stars < 0:
                errors.append(f"{row['name']}: 회수할 별이 부족합니다(보유 {st['stars']})")
                continue
            c.execute("INSERT INTO coin_ledger(student_id,delta,stars,kind,ref,activity,memo,student_seen,created_at)"
                      " VALUES(?,?,?,'teacher',?,?,?,0,?)", (sid, coins, stars, ref, activity, memo, now))
            c.execute("UPDATE students SET coins_earned=coins_earned+?, stars=stars+? WHERE id=?", (coins, stars, sid))
            done.append(sid)
        db.log_admin("teacher_award", json.dumps({"ids": ids, "coins": coins, "stars": stars, "activity": activity},
                                                 ensure_ascii=False), c)
    return done, errors


def cancel(ledger_id):
    """지급 취소: 반대 기록을 남긴다."""
    with db.tx() as c:
        r = c.execute("SELECT * FROM coin_ledger WHERE id=? AND kind='teacher'", (ledger_id,)).fetchone()
        if not r:
            return False, "지급 기록을 찾을 수 없습니다."
        if r["cancelled"]:
            return False, "이미 취소된 지급입니다."
        if (r["ref"] or "").startswith("cancel:"):
            return False, "취소 기록은 다시 취소할 수 없습니다."
        st, available = _balance(c, r["student_id"])
        if r["delta"] > 0 and available < r["delta"]:
            return False, f"학생이 이미 코인을 사용·예약해서 취소할 수 없습니다(사용 가능 {available})."
        if r["stars"] > 0 and st["stars"] < r["stars"]:
            return False, "학생의 별이 부족해 취소할 수 없습니다."
        c.execute("INSERT INTO coin_ledger(student_id,delta,stars,kind,ref,activity,memo,student_seen,created_at)"
                  " VALUES(?,?,?,'teacher',?,?,?,1,?)",
                  (r["student_id"], -r["delta"], -r["stars"], f"cancel:{ledger_id}", r["activity"], "지급 취소", time.time()))
        c.execute("UPDATE students SET coins_earned=coins_earned-?, stars=stars-? WHERE id=?", (r["delta"], r["stars"], r["student_id"]))
        c.execute("UPDATE coin_ledger SET cancelled=1 WHERE id=?", (ledger_id,))
        db.log_admin("teacher_award_cancel", str(ledger_id), c)
    return True, "지급을 취소했습니다."


def history(student_id=None, limit=300):
    sql = ("SELECT l.*, s.name FROM coin_ledger l JOIN students s ON s.id=l.student_id WHERE l.kind='teacher'"
           + (" AND l.student_id=?" if student_id else "") + " ORDER BY l.id DESC LIMIT ?")
    args = ([student_id] if student_id else []) + [limit]
    return [{"id": r["id"], "student_id": r["student_id"], "name": r["name"], "coins": r["delta"], "stars": r["stars"],
             "activity": r["activity"] or "", "memo": r["memo"] or "", "at": r["created_at"],
             "cancelled": bool(r["cancelled"]), "is_cancel": (r["ref"] or "").startswith("cancel:")}
            for r in db.q(sql, args)]


def student_ledger(student_id, limit=200):
    """학생별 전체 코인 내역(게임·보너스·선생님 지급·상품 교환)."""
    games = {g["id"]: g["name"] for g in db.q("SELECT id, name FROM games")}
    from . import coinadj
    lim, t = coinadj.undo_sec(), coinadj.now()
    out = []
    for r in db.q("SELECT * FROM coin_ledger WHERE student_id=? ORDER BY id DESC LIMIT ?", (student_id, limit)):
        kind = r["kind"]
        if kind == "game":
            what = "게임: " + games.get((r["ref"] or "").split(":")[0], "(삭제된 게임)")
        elif kind == "bonus":
            what = "전체 미션 완료 보너스"
        elif kind == "spend":
            what = "상품 교환"
        elif kind in ("deduct", "recover", "deduct_undo", "recover_undo"):   # v4.3.1 관리자 차감·되돌리기
            from . import coinadj
            what = coinadj.student_label(kind, r)
        elif kind in ("market", "market_refund", "market_give", "market_give_undo"):   # v4.6.3 주기·빼기 포함
            what = (r["memo"] or ("산타 마켓" if kind == "market" else "산타 마켓 환불"))
        elif kind == "station":
            what = "현장 게임: " + (r["activity"] or "")
        elif kind == "treasure":
            what = "보물: " + (r["activity"] or r["memo"] or "")
        elif kind == "santa":   # v4.5.0 산타 출동 보너스(기본 보상과 따로 한 줄)
            what = "🎅 산타 출동 보너스" + (f" · {r['activity']}" if r["activity"] else "")
        elif kind == "duel":
            what = (r["activity"] or "코인 대결") + (f" ({r['memo']})" if r["memo"] else "")
        else:
            what = "선생님: " + (r["activity"] or "") + (f" ({r['memo']})" if r["memo"] else "")
        out.append({"id": r["id"], "kind": kind, "what": what, "coins": r["delta"], "stars": r["stars"],
                    "at": r["created_at"], "cancelled": bool(r["cancelled"]), "reason": r["activity"] or "",
                    "deduct_kind": kind if kind in ("deduct", "recover") else None,
                    "can_undo": kind in ("deduct", "recover") and not r["cancelled"] and t - (r["created_at"] or 0) <= lim})
    return out
