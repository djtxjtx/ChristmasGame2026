"""두 학생 코인 대결 (선생님 휴대폰에서 진행).

- 선생님이 두 학생과 건 코인(같은 금액)을 정해 대결을 연다 → 두 학생의 해당 코인이 '예약'되어 다른 곳에 쓸 수 없다.
- 방식: tap = 선생님 폰 화면을 위아래로 나눠 연타 대결 / real = 현실 대결 후 선생님이 승자 판정.
- 결과: 이긴 학생 +건 코인, 진 학생 −건 코인(누적 획득 코인에서 이동 → 랭킹에도 반영). 무승부·취소는 변화 없음.
- 같은 요청 재전송은 request_key 로 한 번만 처리한다.
"""
import re
import time

from . import db, shop

KEY_RE = re.compile(r"^[A-Za-z0-9_\-]{6,64}$")


def settings():
    return {"enabled": bool(db.get_setting("duel_enabled", True)),
            "max_bet": int(db.get_setting("duel_max_bet", 50) or 50),
            "tap_seconds": int(db.get_setting("duel_tap_seconds", 10) or 10)}


def _name(c, sid):
    r = c.execute("SELECT name FROM students WHERE id=?", (sid,)).fetchone()
    return r["name"] if r else None


def open_duel(a_id, b_id, bet, mode, request_key):
    cfg = settings()
    if not cfg["enabled"]:
        raise ValueError("코인 대결이 꺼져 있습니다(관리자 설정).")
    a_id, b_id, bet = int(a_id), int(b_id), int(bet)
    if a_id == b_id:
        raise ValueError("서로 다른 두 학생을 골라 주세요.")
    if bet < 1 or bet > cfg["max_bet"]:
        raise ValueError(f"걸 수 있는 코인은 1~{cfg['max_bet']} 입니다.")
    if mode not in ("tap", "real"):
        raise ValueError("대결 방식을 골라 주세요.")
    if not request_key or not KEY_RE.match(request_key):
        raise ValueError("잘못된 요청입니다.")
    with db.tx() as c:
        old = c.execute("SELECT id FROM duels WHERE request_key=?", (request_key,)).fetchone()
        if old:
            return old["id"]
        for sid in (a_id, b_id):
            st = c.execute("SELECT name, disabled FROM students WHERE id=?", (sid,)).fetchone()
            if not st or st["disabled"]:
                raise ValueError("학생을 찾을 수 없습니다.")
            if shop.available_coins(c, sid) < bet:
                raise ValueError(f"{st['name']} 학생의 사용 가능 코인이 {bet}보다 적습니다.")
        cur = c.execute("INSERT INTO duels(a_id,b_id,bet,mode,status,request_key,created_at) VALUES(?,?,?,?, 'open', ?, ?)",
                        (a_id, b_id, bet, mode, request_key, time.time()))
        return cur.lastrowid


def get(duel_id):
    d = db.q1("SELECT * FROM duels WHERE id=?", (duel_id,))
    if not d:
        return None
    c = db.connect()
    out = dict(d)
    out["a_name"] = _name(c, d["a_id"])
    out["b_name"] = _name(c, d["b_id"])
    return out


def settle(duel_id, winner, a_score=None, b_score=None):
    """winner: 'a' | 'b' | 'draw'"""
    if winner not in ("a", "b", "draw"):
        raise ValueError("결과를 골라 주세요.")
    now = time.time()
    with db.tx() as c:
        d = c.execute("SELECT * FROM duels WHERE id=?", (duel_id,)).fetchone()
        if not d:
            raise ValueError("대결을 찾을 수 없습니다.")
        if d["status"] != "open":
            return dict(d)   # 이미 처리됨(재전송) → 그대로 반환
        win_id = None if winner == "draw" else (d["a_id"] if winner == "a" else d["b_id"])
        if win_id:
            lose_id = d["b_id"] if win_id == d["a_id"] else d["a_id"]
            wn, ln = _name(c, win_id), _name(c, lose_id)
            c.execute("INSERT INTO coin_ledger(student_id,delta,stars,kind,ref,activity,memo,student_seen,created_at)"
                      " VALUES(?,?,0,'duel',?,?,?,0,?)", (win_id, d["bet"], f"duel:{duel_id}:win", "코인 대결 승리", f"상대: {ln}", now))
            c.execute("INSERT INTO coin_ledger(student_id,delta,stars,kind,ref,activity,memo,student_seen,created_at)"
                      " VALUES(?,?,0,'duel',?,?,?,0,?)", (lose_id, -d["bet"], f"duel:{duel_id}:lose", "코인 대결 패배", f"상대: {wn}", now))
            c.execute("UPDATE students SET coins_earned=coins_earned+? WHERE id=?", (d["bet"], win_id))
            c.execute("UPDATE students SET coins_earned=coins_earned-? WHERE id=?", (d["bet"], lose_id))
        c.execute("UPDATE duels SET status='settled', winner_id=?, a_score=?, b_score=?, settled_at=? WHERE id=?",
                  (win_id, a_score, b_score, now, duel_id))
        db.log_admin("duel_settle", f"{duel_id}:{winner}", c)
        return dict(c.execute("SELECT * FROM duels WHERE id=?", (duel_id,)).fetchone())


def cancel(duel_id):
    with db.tx() as c:
        d = c.execute("SELECT * FROM duels WHERE id=?", (duel_id,)).fetchone()
        if not d or d["status"] != "open":
            return False
        c.execute("UPDATE duels SET status='cancelled', settled_at=? WHERE id=?", (time.time(), duel_id))
    return True


def recent(limit=30):
    c = db.connect()
    out = []
    for d in db.q("SELECT * FROM duels ORDER BY id DESC LIMIT ?", (limit,)):
        x = dict(d)
        x["a_name"], x["b_name"] = _name(c, d["a_id"]), _name(c, d["b_id"])
        x["winner_name"] = _name(c, d["winner_id"]) if d["winner_id"] else None
        out.append(x)
    return out
