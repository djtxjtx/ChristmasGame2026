"""v4.3.1~v4.3.2 관리자 코인 차감 · 되돌리기 · 코인 조정 기록.

기존 코인 조정(app/awards.py 의 선생님 지급·회수, coin_ledger) 위에 얹는다 — 코인을 따로 저장하지 않는다.
- 잔액을 직접 덮어쓰지 않는다. 항상 coin_ledger 에 한 줄을 추가하고, 같은 트랜잭션에서 students 의
  누적 열(coins_spent 또는 coins_earned)을 그 줄만큼 움직인다.
- 차감 종류(ledger kind)
    deduct   잔액만 차감       : coins_spent += n  → 쓸 수 있는 코인만 줄고 랭킹 점수(coins_earned)는 그대로
    recover  잘못 지급 회수     : coins_earned -= n → 잔액과 랭킹 점수가 함께 줄어든다
  되돌리기는 같은 금액을 더하는 반대 기록(deduct_undo / recover_undo, 표시 "관리자 차감 취소")을 남긴다.
- 차감할 코인은 1 이상의 정수만(문자·소수·음수·불리언 거부). 쓸 수 있는 코인(누적 − 사용 − 예약)보다 많으면 거부.
  회수일 때도 잔액 ≤ 누적이므로 랭킹 점수는 0 아래로 내려가지 않는다.
- 같은 요청 ID(request_id)가 두 번 와도 학생마다 한 번만 처리한다(ref = deduct:<요청ID>:<학생ID>).
- 여러 명: 잔액이 부족한 학생은 shortage='partial'(가능한 만큼만) 또는 'skip'(건너뛰기). 결과 "성공 N명 / 건너뜀 M명".
- 학생 알림(v4.1.9 알림 상자): notify=True 면 coin_ledger.student_seen=0 + notice_text 를 남기고 student_notices 가 읽는다.
- 감사 로그(admin_log): coin_deduct / coin_deduct_undo — 누가(by)·언제·누구에게·얼마·종류·사유.
- 빠른 사유 목록은 설정(settings.deduct_reasons), 되돌리기 가능 시간은 settings.deduct_undo_sec(기본 1800초).
"""
import csv
import io
import json
import re
import time as _time

from . import db, shop

KINDS = {"deduct": "잔액만 차감", "recover": "잘못 지급 회수"}
UNDO_KIND = {"deduct": "deduct_undo", "recover": "recover_undo"}
UNDO_LABEL = "관리자 차감 취소"
DEFAULT_REASONS = ["잘못 지급", "규칙 위반", "직접 상품 지급", "기타"]
DEFAULT_UNDO_SEC = 1800
MAX_AMOUNT = 100000
REASON_MAX = 60
KEY_RE = re.compile(r"^[A-Za-z0-9_\-]{6,64}$")

# coin_ledger kind → 누적 열에 주는 효과. ('earned' = coins_earned 에 delta 그대로, 'spent' = coins_spent 에 -delta)
# v4.5.0 연습 기록 지우기의 재계산과 검증이 이 표를 쓴다(코인 종류가 늘면 여기에만 추가).
SPENT_KINDS = ("spend", "market", "market_refund", "deduct", "deduct_undo")


def ledger_effect(kind, delta):
    """(earned 변화, spent 변화)."""
    if kind in SPENT_KINDS:
        return 0, -int(delta or 0)
    return int(delta or 0), 0


def now():
    from . import play   # 테스트에서 시간을 앞당길 수 있게(play.time)
    return play.time.time()


def ensure():
    if db.get_setting("deduct_reasons") is None:
        db.set_setting("deduct_reasons", list(DEFAULT_REASONS))
    if db.get_setting("deduct_undo_sec") is None:
        db.set_setting("deduct_undo_sec", DEFAULT_UNDO_SEC)


def reasons():
    v = db.get_setting("deduct_reasons", None)
    if not isinstance(v, list):
        return list(DEFAULT_REASONS)
    out = []
    for x in v:
        t = clean(x, 20)
        if t and t not in out:
            out.append(t)
    return out[:12] or list(DEFAULT_REASONS)


def save_reasons(items):
    if not isinstance(items, list):
        raise ValueError("형식이 올바르지 않습니다.")
    out = []
    for x in items:
        t = clean(x, 20)
        if t and t not in out:
            out.append(t)
    if not out:
        raise ValueError("빠른 사유를 1개 이상 넣어 주세요.")
    db.set_setting("deduct_reasons", out[:12])
    return out[:12]


def undo_sec():
    try:
        return max(60, min(24 * 3600, int(db.get_setting("deduct_undo_sec", DEFAULT_UNDO_SEC))))
    except (TypeError, ValueError):
        return DEFAULT_UNDO_SEC


def clean(text, limit):
    s = "".join(ch if ch >= " " else " " for ch in str(text or ""))
    s = re.sub(r"\s+", " ", s).strip()
    return s[:limit]


def parse_amount(v):
    """1 이상의 정수만. 숫자 문자열("17")은 허용, 문자·소수·음수·공백·불리언은 거부(ValueError)."""
    if isinstance(v, bool) or v is None:
        raise ValueError("차감할 코인을 1 이상의 정수로 입력해 주세요.")
    if isinstance(v, float):
        if not v.is_integer():
            raise ValueError("차감할 코인은 정수만 입력할 수 있어요.")
        v = int(v)
    if isinstance(v, str):
        if not re.fullmatch(r"[0-9]{1,9}", v):
            raise ValueError("차감할 코인을 1 이상의 정수로 입력해 주세요.")
        v = int(v)
    if not isinstance(v, int):
        raise ValueError("차감할 코인을 1 이상의 정수로 입력해 주세요.")
    if v < 1:
        raise ValueError("차감할 코인은 1 이상이어야 해요.")
    if v > MAX_AMOUNT:
        raise ValueError(f"한 번에 {MAX_AMOUNT}코인까지 차감할 수 있어요.")
    return v


def available(c, sid):
    st = c.execute("SELECT coins_earned, coins_spent FROM students WHERE id=?", (sid,)).fetchone()
    if not st:
        return None
    return st["coins_earned"] - st["coins_spent"] - shop.reserved_coins(c, sid)


def preview(items, kind="deduct"):
    """여러 명 차감 미리보기: 학생별 현재 → 차감 후, 부족 여부. (쓰기 없음)"""
    c = db.connect()
    out = []
    for it in items or []:
        try:
            sid = int(it.get("student_id"))
        except (TypeError, ValueError, AttributeError):
            continue
        st = c.execute("SELECT id, name, grade, coins_earned FROM students WHERE id=?", (sid,)).fetchone()
        if not st:
            continue
        try:
            amt = parse_amount(it.get("amount"))
            bad = ""
        except ValueError as e:
            amt, bad = 0, str(e)
        av = available(c, sid)
        out.append({"student_id": sid, "name": st["name"], "grade": st["grade"], "balance": av, "amount": amt,
                    "after": av - min(amt, av), "short": amt > av, "can": av, "error": bad,
                    "earned": st["coins_earned"], "earned_after": st["coins_earned"] - (min(amt, av) if kind == "recover" else 0)})
    return out


def _notice_text(amount, reason, show_reason, left):
    return f"🪙 코인 {amount}개가 차감됐어요" + (f" (사유: {reason})" if show_reason and reason else "") + f" · 남은 코인 {left}"


def deduct(items, kind, reason, request_id, notify=True, show_reason=True, shortage=None, by="관리자"):
    """차감 처리(한 트랜잭션). items = [{student_id, amount}].
    shortage: None(부족하면 거부 — 1명 차감) | 'partial'(가능한 만큼만) | 'skip'(건너뛰기).
    반환 {"done": [...], "skipped": [...], "duplicate": bool}. 1명 차감에서 잔액 초과면 ValueError."""
    if kind not in KINDS:
        raise ValueError("차감 종류를 골라 주세요.")
    reason = clean(reason, REASON_MAX)
    if not reason:
        raise ValueError("사유를 입력해 주세요.")
    request_id = str(request_id or "")
    if not KEY_RE.match(request_id):
        raise ValueError("잘못된 요청입니다.")
    if shortage not in (None, "partial", "skip"):
        raise ValueError("잔액이 부족한 학생 처리 방법을 골라 주세요.")
    parsed, seen = [], set()
    for it in items or []:
        try:
            sid = int(it.get("student_id"))
        except (TypeError, ValueError, AttributeError):
            raise ValueError("학생을 다시 골라 주세요.")
        if sid in seen:
            continue
        seen.add(sid)
        parsed.append((sid, parse_amount(it.get("amount"))))
    if not parsed:
        raise ValueError("학생을 골라 주세요.")
    t = now()
    done, skipped, dup = [], [], False
    with db.tx() as c:
        for sid, amt in parsed:
            ref = f"deduct:{request_id}:{sid}"
            old = c.execute("SELECT * FROM coin_ledger WHERE ref=?", (ref,)).fetchone()
            st = c.execute("SELECT id, name, grade, coins_earned, coins_spent FROM students WHERE id=?", (sid,)).fetchone()
            if old:
                dup = True
                done.append({"student_id": sid, "name": st["name"] if st else "", "amount": -old["delta"], "ledger_id": old["id"],
                             "duplicate": True})
                continue
            if not st:
                skipped.append({"student_id": sid, "name": f"#{sid}", "why": "학생을 찾을 수 없어요"})
                continue
            av = available(c, sid)
            take = amt
            if amt > av:
                if shortage is None:
                    raise ValueError(f"현재 {max(0, av)}코인까지 차감할 수 있어요.")
                if shortage == "skip" or av <= 0:
                    skipped.append({"student_id": sid, "name": st["name"], "why": f"잔액 부족(현재 {max(0, av)})"})
                    continue
                take = av
            left = av - take
            memo = f"관리자 차감(-{take}) · {reason}"
            cur = c.execute(
                "INSERT INTO coin_ledger(student_id,delta,kind,ref,activity,memo,student_seen,notice_text,created_at) VALUES(?,?,?,?,?,?,?,?,?)",
                (sid, -take, kind, ref, reason, memo, 0 if notify else 1,
                 _notice_text(take, reason, show_reason, left) if notify else None, t))
            if kind == "deduct":
                c.execute("UPDATE students SET coins_spent=coins_spent+? WHERE id=?", (take, sid))
            else:
                c.execute("UPDATE students SET coins_earned=coins_earned-? WHERE id=?", (take, sid))
            lid = cur.lastrowid
            db.log_admin("coin_deduct", json.dumps({"by": by, "at": t, "student_id": sid, "name": st["name"], "amount": take,
                                                    "requested": amt, "kind": kind, "kind_label": KINDS[kind], "reason": reason,
                                                    "ledger_id": lid, "notify": bool(notify)}, ensure_ascii=False), c)
            done.append({"student_id": sid, "name": st["name"], "amount": take, "ledger_id": lid, "before": av, "after": left,
                         "partial": take < amt})
    return {"done": done, "skipped": skipped, "duplicate": dup}


def undo(ledger_id, by="관리자"):
    """30분(설정) 안의 차감 1건을 되돌린다. 같은 차감은 한 번만. 반환 (성공, 메시지)."""
    t = now()
    with db.tx() as c:
        r = c.execute("SELECT * FROM coin_ledger WHERE id=?", (ledger_id,)).fetchone()
        if not r or r["kind"] not in KINDS:
            return False, "되돌릴 차감 기록을 찾을 수 없어요."
        if r["cancelled"]:
            return False, "이미 되돌린 차감이에요."
        if t - (r["created_at"] or 0) > undo_sec():
            return False, f"차감 후 {undo_sec() // 60}분이 지나 되돌릴 수 없어요."
        amt = -int(r["delta"])
        c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,activity,memo,student_seen,created_at) VALUES(?,?,?,?,?,?,1,?)",
                  (r["student_id"], amt, UNDO_KIND[r["kind"]], f"undo:{ledger_id}", r["activity"], f"{UNDO_LABEL}(+{amt})", t))
        if r["kind"] == "deduct":
            c.execute("UPDATE students SET coins_spent=coins_spent-? WHERE id=?", (amt, r["student_id"]))
        else:
            c.execute("UPDATE students SET coins_earned=coins_earned+? WHERE id=?", (amt, r["student_id"]))
        c.execute("UPDATE coin_ledger SET cancelled=1 WHERE id=?", (ledger_id,))
        name = (c.execute("SELECT name FROM students WHERE id=?", (r["student_id"],)).fetchone() or {"name": ""})["name"]
        db.log_admin("coin_deduct_undo", json.dumps({"by": by, "at": t, "ledger_id": ledger_id, "student_id": r["student_id"],
                                                     "name": name, "amount": amt, "kind": r["kind"]}, ensure_ascii=False), c)
    return True, f"{name} 학생 차감 {amt}코인을 되돌렸어요."


# ---------------------------------------------------------------- 기록
def _label(kind):
    if kind in KINDS:
        return "관리자 차감 · " + KINDS[kind]
    if kind in ("deduct_undo", "recover_undo"):
        return UNDO_LABEL
    return kind


def adjustments(date_from=None, date_to=None, q="", kind="", limit=1000):
    """[코인 조정 기록]: 관리자 차감·되돌리기 + 선생님 직접 지급·회수(기존 awards)."""
    kinds = ("deduct", "recover", "deduct_undo", "recover_undo", "teacher")
    if kind:
        kinds = tuple(k for k in kinds if k == kind or (kind == "undo" and k.endswith("_undo")))
    if not kinds:
        return []
    sql = ("SELECT l.*, s.name, s.grade FROM coin_ledger l JOIN students s ON s.id=l.student_id WHERE l.kind IN (%s)"
           % ",".join("?" * len(kinds)))
    args = list(kinds)
    if date_from:
        sql += " AND l.created_at>=?"
        args.append(float(date_from))
    if date_to:
        sql += " AND l.created_at<?"
        args.append(float(date_to))
    if q:
        sql += " AND s.name LIKE ?"
        args.append("%" + q.replace("%", "").replace("_", "") + "%")
    from . import practice
    sql += practice.and_real("l")
    sql += " ORDER BY l.id DESC LIMIT ?"
    args.append(limit)
    lim = undo_sec()
    t = now()
    out = []
    for r in db.q(sql, args):
        k = r["kind"]
        label = _label(k) if k != "teacher" else ("선생님 지급" if r["delta"] >= 0 else "선생님 회수")
        out.append({"id": r["id"], "at": r["created_at"], "student_id": r["student_id"], "name": r["name"], "grade": r["grade"],
                    "kind": k, "kind_label": label, "coins": r["delta"], "reason": r["activity"] or "", "memo": r["memo"] or "",
                    "cancelled": bool(r["cancelled"]),
                    "can_undo": k in KINDS and not r["cancelled"] and t - (r["created_at"] or 0) <= lim,
                    "undo_left_sec": max(0, int(lim - (t - (r["created_at"] or 0)))) if k in KINDS and not r["cancelled"] else 0})
    return out


def adjustments_csv(rows):
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(["시각", "학생", "학년", "종류", "코인", "사유", "메모", "되돌림"])
    for r in rows:
        w.writerow([_time.strftime("%Y-%m-%d %H:%M:%S", _time.localtime(r["at"])), r["name"], r["grade"], r["kind_label"],
                    r["coins"], r["reason"], r["memo"], "예" if r["cancelled"] else ""])
    return "﻿" + buf.getvalue()


def today_stats():
    lt = _time.localtime(now())
    start = _time.mktime((lt.tm_year, lt.tm_mon, lt.tm_mday, 0, 0, 0, 0, 0, -1))
    from . import practice
    r = db.q1("SELECT COUNT(*) AS n, COALESCE(SUM(-delta),0) AS s FROM coin_ledger WHERE kind IN ('deduct','recover') "
              "AND cancelled=0 AND created_at>=?" + practice.and_real(), (start,))
    return {"count": r["n"], "sum": r["s"]}


def student_label(kind, r, games=None):
    """학생 화면·관리자 학생 상세의 한 줄 설명(코인 내역)."""
    if kind in KINDS:
        return f"관리자 차감 ({r['activity'] or ''})"
    if kind in ("deduct_undo", "recover_undo"):
        return UNDO_LABEL
    return None


# ---------------------------------------------------------------- 라우트
def register(app, helpers):
    from flask import Response, jsonify, request
    err, body, admin_required = helpers["err"], helpers["body"], helpers["admin_required"]

    def admin_screen_only(fn):
        """관리자 화면에서만: 산타 마켓 관리 화면·키오스크·선생님 호출판에서 온 요청은 관리자 로그인이 있어도 403."""
        from functools import wraps

        @wraps(fn)
        def w(*a, **k):
            ref = request.headers.get("Referer") or ""
            path = re.sub(r"^[a-z]+://[^/]+", "", ref)
            if re.match(r"^/(kiosk|santa-market|teacher|market|calls)(/|$|\?)", path):
                return err("이 화면에서는 코인을 차감할 수 없어요. 관리자 화면에서 해 주세요.", 403)
            return fn(*a, **k)
        return admin_required(w)

    def who():
        return "관리자 " + (request.remote_addr or "")

    @app.route("/api/admin/coins/deduct/config")
    @admin_screen_only
    def deduct_config():
        return jsonify({"ok": True, "reasons": reasons(), "undo_sec": undo_sec(), "kinds": KINDS, "today": today_stats()})

    @app.route("/api/admin/coins/deduct/reasons", methods=["POST"])
    @admin_screen_only
    def deduct_reasons_save():
        try:
            r = save_reasons(body().get("reasons"))
        except ValueError as e:
            return err(str(e))
        db.log_admin("deduct_reasons", json.dumps(r, ensure_ascii=False))
        return jsonify({"ok": True, "reasons": r, "message": "빠른 사유 목록을 저장했습니다."})

    @app.route("/api/admin/coins/deduct/preview", methods=["POST"])
    @admin_screen_only
    def deduct_preview():
        b = body()
        return jsonify({"ok": True, "rows": preview(b.get("items"), b.get("kind") or "deduct")})

    @app.route("/api/admin/coins/deduct", methods=["POST"])
    @admin_screen_only
    def deduct_api():
        b = body()
        items = b.get("items")
        if items is None and b.get("student_id") is not None:
            items = [{"student_id": b.get("student_id"), "amount": b.get("amount")}]
        try:
            res = deduct(items, b.get("kind") or "", b.get("reason"), b.get("request_id"), notify=b.get("notify", True) is not False,
                         show_reason=b.get("show_reason", True) is not False, shortage=b.get("shortage"), by=who())
        except ValueError as e:
            return err(str(e))
        msg = f"성공 {len(res['done'])}명 / 건너뜀 {len(res['skipped'])}명"
        return jsonify({"ok": True, "message": msg, **res})

    @app.route("/api/admin/coins/deduct/<int:lid>/undo", methods=["POST"])
    @admin_screen_only
    def deduct_undo(lid):
        ok, msg = undo(lid, by=who())
        return jsonify({"ok": True, "message": msg}) if ok else err(msg)

    def _filters():
        a = request.args
        def num(k):
            try:
                return float(a.get(k)) if a.get(k) else None
            except ValueError:
                return None
        return dict(date_from=num("from"), date_to=num("to"), q=clean(a.get("q"), 30), kind=clean(a.get("kind"), 20))

    @app.route("/api/admin/coins/adjustments")
    @admin_screen_only
    def adjustments_api():
        return jsonify({"ok": True, "rows": adjustments(**_filters()), "today": today_stats(), "undo_sec": undo_sec()})

    @app.route("/api/admin/coins/adjustments.csv")
    @admin_screen_only
    def adjustments_csv_api():
        data = adjustments_csv(adjustments(**_filters()))
        return Response(data, mimetype="text/csv; charset=utf-8",
                        headers={"Content-Disposition": "attachment; filename=coin_adjustments.csv"})
