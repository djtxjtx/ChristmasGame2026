"""v3.6 선물 교환 일괄 승인·수령 확인.

정책(CLAUDE.md 규칙 8 유지)
- 교환 신청 = 예약만. 승인할 때만 코인·재고 차감(shop.approve 재사용). 거절·수령은 추가 차감 없음.
- 일괄 승인은 주문마다 '자기 트랜잭션'으로 shop.approve 를 호출한다. 재고가 모자라면 먼저 신청한 순서(created_at, id).
  실패한 신청은 'pending' 그대로 두고 실패 사유를 orders.approve_fail 에 적는다.
- 같은 신청을 두 번 승인해도(더블 클릭·관리자 두 명·일괄+단건) shop.approve 가 트랜잭션 안에서 상태를 다시 확인하므로 한 번만 차감.
- 자동 승인 기능은 없다.

수령 번호
- 승인 순간(같은 트랜잭션) 5자리 숫자(10000~99999)를 orders.pickup_code 에 넣는다.
  '아직 받지 않은(approved) 선물' 사이에서 겹치지 않게 하며(부분 고유 인덱스), 가능하면 예전에 쓴 번호도 피한다.
- 학생 [내 선물]: 번호 + 서버가 만든 QR(PNG, 본인만). 선생님은 [수령 처리] 화면에 번호를 입력(USB 스캐너는 키보드처럼 입력 후 Enter).
- 조회는 '#주문번호' 형식도 받는다(승인 전·거절 신청 확인용).
"""
import html
import io
import secrets
import time

from flask import Response, jsonify, redirect, request, send_file

from . import db, event_state, shop

REASON_MAX = 60
REJECT_PRESETS = ["품절", "다른 선물로 다시 신청해 주세요", "수량이 부족해요", "신청 정보를 확인해 주세요"]
FAIL_LABELS = {"stock": "재고 부족", "coins": "코인 부족", "done": "이미 처리됨", "other": "기타"}
CODE_MIN, CODE_MAX = 10000, 99999

MSG_NOT_FOUND = "수령 번호를 찾을 수 없습니다"
MSG_NOT_APPROVED = "아직 승인되지 않았습니다"
MSG_REJECTED = "거절된 신청입니다(선물 없음)"
MSG_CANCELLED = "학생이 취소한 신청입니다(선물 없음)"


# ---------------------------------------------------------------- 스키마(추가만)
def ensure_schema():
    """열은 db.ADDED_COLUMNS 가 추가한다. 여기서는 인덱스(CREATE IF NOT EXISTS)와 예전 승인 건 번호 채우기만."""
    conn = db.connect()
    cols = [r["name"] for r in conn.execute("PRAGMA table_info(orders)")]
    for col, ddl in (("pickup_code", "pickup_code TEXT"), ("approve_fail", "approve_fail TEXT")):
        if col not in cols:   # db.py 가 먼저 추가하지만, 순서가 바뀌어도 안전하게
            conn.execute(f"ALTER TABLE orders ADD COLUMN {ddl}")
    conn.execute("CREATE UNIQUE INDEX IF NOT EXISTS ux_orders_pickup_open ON orders(pickup_code) "
                 "WHERE status='approved' AND pickup_code IS NOT NULL")
    conn.execute("CREATE INDEX IF NOT EXISTS ix_orders_pickup ON orders(pickup_code)")
    missing = [r["id"] for r in conn.execute("SELECT id FROM orders WHERE status='approved' AND pickup_code IS NULL")]
    if missing:
        with db.tx() as c:
            for oid in missing:
                assign_code(c, oid)


def _new_code(c):
    used_open = lambda code: c.execute("SELECT 1 FROM orders WHERE pickup_code=? AND status='approved'", (code,)).fetchone()
    used_ever = lambda code: c.execute("SELECT 1 FROM orders WHERE pickup_code=?", (code,)).fetchone()
    for i in range(200):
        code = str(secrets.randbelow(CODE_MAX - CODE_MIN + 1) + CODE_MIN)
        # 처음 150번은 예전에 쓴 번호도 피한다(옛 화면 캡처 혼동 방지), 그 뒤에는 미수령 사이에서만 고유
        if (used_ever(code) if i < 150 else used_open(code)) is None:
            return code
    raise RuntimeError("수령 번호를 만들 수 없습니다.")


def assign_code(c, order_id):
    """shop.approve 의 트랜잭션 안에서 호출된다. 이미 번호가 있으면 그대로."""
    row = c.execute("SELECT pickup_code FROM orders WHERE id=?", (order_id,)).fetchone()
    if row and row["pickup_code"]:
        return row["pickup_code"]
    code = _new_code(c)
    c.execute("UPDATE orders SET pickup_code=?, approve_fail=NULL WHERE id=?", (code, order_id))
    return code


# ---------------------------------------------------------------- 도우미
def clean_reason(v):
    s = "".join(ch for ch in str(v or "") if ch >= " " and ch not in "  ").strip()
    s = " ".join(s.split())
    return s[:REASON_MAX]


def fail_kind(msg):
    if "재고" in msg:
        return "stock"
    if "코인" in msg:
        return "coins"
    if "이미 처리" in msg:
        return "done"
    return "other"


def summary_text(ok_n, fails):
    """'승인 18건 / 실패 2건(재고 부족 1, 코인 부족 1)'"""
    counts = {}
    for f in fails:
        counts[f["kind"]] = counts.get(f["kind"], 0) + 1
    s = f"승인 {ok_n}건"
    if fails:
        s += f" / 실패 {len(fails)}건(" + ", ".join(f"{FAIL_LABELS[k]} {counts[k]}" for k in FAIL_LABELS if k in counts) + ")"
    return s


def _ids(v, limit=1000):
    out = []
    for x in (v or [])[:limit]:
        try:
            out.append(int(x))
        except (TypeError, ValueError):
            pass
    return list(dict.fromkeys(out))


def _first_come(ids):
    if not ids:
        return []
    rows = db.q(f"SELECT id FROM orders WHERE id IN ({','.join('?' * len(ids))}) ORDER BY created_at, id", ids)
    return [r["id"] for r in rows]


def _band_grades(key):
    """학년대 키 → 학년 목록. '_none' = 어느 학년대에도 없는 학년. rank_groups 가 없으면 None(필터 안 함)."""
    try:
        from . import rank_groups
    except ImportError:   # pragma: no cover
        return None
    groups = rank_groups.get_groups()
    if key == "_none":
        used = {g for x in groups for g in x["grades"]}
        return ("not", sorted(used))
    for x in groups:
        if x["key"] == key:
            return ("in", list(x["grades"]))
    return None


def bands():
    try:
        from . import rank_groups
        return [{"key": x["key"], "name": x["name"], "grades": x["grades"]} for x in rank_groups.get_groups()]
    except ImportError:   # pragma: no cover
        return []


def list_orders(status="", product_id=None, band="", q=""):
    sql = ("SELECT o.*, s.name AS student, s.grade, s.coins_earned, s.coins_spent, p.name AS product, p.stock "
           "FROM orders o JOIN students s ON s.id=o.student_id JOIN products p ON p.id=o.product_id WHERE 1=1")
    args = []
    if status:
        sql += " AND o.status=?"
        args.append(status)
    if product_id:
        sql += " AND o.product_id=?"
        args.append(int(product_id))
    if band:
        bg = _band_grades(band)
        if bg:
            op, grades = bg
            if op == "in":
                sql += f" AND s.grade IN ({','.join('?' * len(grades))})" if grades else " AND 0"
                args += grades
            elif grades:
                sql += f" AND s.grade NOT IN ({','.join('?' * len(grades))})"
                args += grades
    q = (q or "").strip()[:20]
    if q:
        sql += " AND instr(lower(s.name), lower(?))>0"
        args.append(q)
    sql += " ORDER BY o.status<>'pending', CASE WHEN o.status='pending' THEN o.created_at END, o.id DESC LIMIT 1000"
    out = []
    for r in db.q(sql, args):
        d = dict(r)
        d["fail_label"] = FAIL_LABELS.get(fail_kind(d["approve_fail"])) if d.get("approve_fail") else ""
        out.append(d)
    return out


# ---------------------------------------------------------------- 일괄 승인·거절
def preview(ids):
    """승인을 실제로 하지 않고, 먼저 신청한 순서대로 차감을 흉내 낸 결과."""
    order = _first_come(_ids(ids))
    stock, bal, prods = {}, {}, {}
    ok_n, coins_total, fails = 0, 0, []
    for oid in order:
        o = db.q1("SELECT o.*, p.name AS product, p.stock, s.coins_earned, s.coins_spent, s.name AS student FROM orders o "
                  "JOIN products p ON p.id=o.product_id JOIN students s ON s.id=o.student_id WHERE o.id=?", (oid,))
        if not o:
            continue
        if o["status"] != "pending":
            fails.append({"id": oid, "kind": "done", "student": o["student"], "product": o["product"]})
            continue
        stock.setdefault(o["product_id"], o["stock"])
        bal.setdefault(o["student_id"], o["coins_earned"] - o["coins_spent"])
        pr = prods.setdefault(o["product_id"], {"product_id": o["product_id"], "name": o["product"], "stock_before": o["stock"], "deduct": 0})
        total = o["qty"] * o["price_each"]
        if stock[o["product_id"]] < o["qty"]:
            fails.append({"id": oid, "kind": "stock", "student": o["student"], "product": o["product"]})
            continue
        if bal[o["student_id"]] < total:
            fails.append({"id": oid, "kind": "coins", "student": o["student"], "product": o["product"]})
            continue
        stock[o["product_id"]] -= o["qty"]
        bal[o["student_id"]] -= total
        pr["deduct"] += o["qty"]
        ok_n += 1
        coins_total += total
    products = []
    for pid, pr in prods.items():
        pr["stock_after"] = stock[pid]
        products.append(pr)
    for f in fails:
        f["label"] = FAIL_LABELS[f["kind"]]
    return {"count": ok_n, "coins": coins_total, "products": products, "fails": fails,
            "summary": summary_text(ok_n, fails), "order": order}


def approve_many(ids):
    ok_ids, fails = [], []
    for oid in _first_come(_ids(ids)):
        res, msg = shop.approve(oid)          # 주문마다 자기 트랜잭션
        if res:
            ok_ids.append(oid)
            continue
        kind = fail_kind(msg)
        fails.append({"id": oid, "kind": kind, "label": FAIL_LABELS[kind], "message": msg})
        if kind != "done":
            with db.tx() as c:
                c.execute("UPDATE orders SET approve_fail=? WHERE id=? AND status='pending'", (msg, oid))
    summary = summary_text(len(ok_ids), fails)
    if ok_ids or fails:
        db.log_admin("order_batch_approve", summary)
    return {"approved": ok_ids, "fails": fails, "summary": summary}


def reject_many(ids, reason):
    reason = clean_reason(reason)
    done, fails = [], []
    for oid in _first_come(_ids(ids)):
        res, msg = shop.reject(oid, reason)
        (done if res else fails).append(oid)
    summary = f"거절 {len(done)}건" + (f" / 이미 처리됨 {len(fails)}건" if fails else "")
    if done:
        db.log_admin("order_batch_reject", f"{summary} · {reason}")
    return {"rejected": done, "skipped": fails, "summary": summary, "reason": reason}


# ---------------------------------------------------------------- 수령
def _hhmm(t):
    return time.strftime("%H:%M", time.localtime(t)) if t else "--:--"


def _find(code):
    code = str(code or "").strip()
    if code.startswith("#") and code[1:].isdigit():
        return db.q1(_ORDER_SQL + " WHERE o.id=?", (int(code[1:]),))
    digits = "".join(ch for ch in code if ch.isdigit())
    if len(digits) != 5:
        return None
    r = db.q1(_ORDER_SQL + " WHERE o.pickup_code=? AND o.status='approved'", (digits,))
    return r or db.q1(_ORDER_SQL + " WHERE o.pickup_code=? ORDER BY o.delivered_at DESC, o.id DESC LIMIT 1", (digits,))


_ORDER_SQL = ("SELECT o.id, o.status, o.qty, o.pickup_code, o.delivered_at, o.reject_reason, o.created_at, "
              "s.name AS student, s.grade, p.name AS product FROM orders o "
              "JOIN students s ON s.id=o.student_id JOIN products p ON p.id=o.product_id")


def _info(r):
    return {"order_id": r["id"], "code": r["pickup_code"], "student": r["student"], "grade": r["grade"],
            "product": r["product"], "qty": r["qty"], "status": r["status"]}


def lookup(code):
    r = _find(code)
    if not r:
        return False, MSG_NOT_FOUND, None
    info = _info(r)
    if r["status"] == "approved":
        return True, "수령 대기 중", info
    if r["status"] == "delivered":
        return False, f"이미 받은 선물입니다(받은 시각 {_hhmm(r['delivered_at'])})", info
    if r["status"] == "pending":
        return False, MSG_NOT_APPROVED, info
    if r["status"] == "rejected":
        return False, MSG_REJECTED + (f" · 사유: {r['reject_reason']}" if r["reject_reason"] else ""), info
    if r["status"] == "cancelled":
        return False, MSG_CANCELLED, info
    return False, MSG_NOT_FOUND, None


def complete(code, order_id=None):
    ok, msg, info = lookup(code)
    if not ok:
        return False, msg, info
    if order_id and int(order_id) != info["order_id"]:
        return False, "번호가 바뀌었습니다. 다시 조회하세요.", info
    res, m = shop.deliver(info["order_id"])    # 상태 확인은 트랜잭션 안에서(중복 수령 방지), 추가 차감 없음
    if not res:
        ok2, msg2, info2 = lookup(code)
        return False, msg2 if not ok2 else m, info2 or info
    db.log_admin("order_pickup", f"{info['order_id']}")
    info["status"] = "delivered"
    return True, f"수령 완료: {info['student']}({info['grade']}) {info['product']} × {info['qty']}", info


def unpicked():
    rows = [dict(r) for r in db.q(_ORDER_SQL + " WHERE o.status='approved'")]
    rows.sort(key=lambda r: (r["student"], r["created_at"], r["id"]))
    return [{"order_id": r["id"], "code": r["pickup_code"], "student": r["student"], "grade": r["grade"],
             "product": r["product"], "qty": r["qty"]} for r in rows]


def unpicked_count(conn=None):
    return (conn or db.connect()).execute("SELECT COUNT(*) FROM orders WHERE status='approved'").fetchone()[0]


def student_gifts(student_id):
    rows = db.q("SELECT o.id, o.status, o.qty, o.pickup_code, o.delivered_at, o.reject_reason, o.created_at, o.decided_at, "
                "p.name, p.image_file FROM orders o JOIN products p ON p.id=o.product_id "
                "WHERE o.student_id=? AND o.status IN ('pending','approved','delivered','rejected') ORDER BY o.id DESC LIMIT 50",
                (student_id,))
    rank = {"approved": 0, "pending": 1, "delivered": 2, "rejected": 3}
    out = []
    for r in rows:
        out.append({"id": r["id"], "status": r["status"], "qty": r["qty"], "name": r["name"],
                    "code": r["pickup_code"] if r["status"] == "approved" else None,
                    "image": f"/media/products/{r['image_file']}_s.webp" if r["image_file"] else None,
                    "delivered_hhmm": _hhmm(r["delivered_at"]) if r["status"] == "delivered" else None,
                    "reason": (r["reject_reason"] or "") if r["status"] == "rejected" else ""})
    out.sort(key=lambda x: (rank[x["status"]], -x["id"]))
    return out


def qr_png(code):
    import qrcode
    img = qrcode.make(code, error_correction=qrcode.constants.ERROR_CORRECT_M, box_size=10, border=3)
    buf = io.BytesIO()
    img.save(buf, "PNG")
    buf.seek(0)
    return buf


def print_page():
    rows = unpicked()
    t = time.strftime("%Y-%m-%d %H:%M")
    trs = "".join(
        f"<tr><td>{i}</td><td>{html.escape(r['student'])}</td><td>{html.escape(r['grade'])}</td>"
        f"<td>{html.escape(r['product'])}</td><td class=n>{int(r['qty'])}</td><td class=c>{html.escape(r['code'] or '-')}</td><td class=chk></td></tr>"
        for i, r in enumerate(rows, 1))
    if not rows:
        trs = "<tr><td colspan=7 class=empty>미수령 선물이 없습니다.</td></tr>"
    return f"""<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>미수령 선물 목록</title>
<style>@page {{ size: A4; margin: 12mm; }}
body {{ font-family: sans-serif; color:#111; }} h1 {{ font-size:16pt; margin:0 0 2mm; }} .meta {{ font-size:10pt; color:#555; margin-bottom:4mm; }}
table {{ width:100%; border-collapse:collapse; font-size:11pt; }} th, td {{ border:1px solid #888; padding:2mm 2.5mm; }}
th {{ background:#eee; }} tr {{ page-break-inside:avoid; break-inside:avoid; }} .n {{ text-align:right; }} .c {{ font-family:monospace; font-size:12pt; letter-spacing:1px; }}
.chk {{ width:16mm; }} .empty {{ text-align:center; color:#666; padding:8mm; }}
@media screen {{ body {{ max-width:190mm; margin:10mm auto; }} .noprint {{ margin-bottom:4mm; }} }} @media print {{ .noprint {{ display:none; }} }}</style></head>
<body><div class="noprint"><button onclick="window.print()">인쇄</button></div>
<h1>미수령 선물 목록 ({len(rows)}건)</h1><div class="meta">학생 이름순 · 출력 시각 {html.escape(t)} · 수령 처리 시 추가 코인 차감 없음</div>
<table><thead><tr><th>#</th><th>학생</th><th>학년</th><th>선물</th><th>수량</th><th>수령 번호</th><th>확인</th></tr></thead><tbody>{trs}</tbody></table></body></html>"""


# ---------------------------------------------------------------- 라우트
def register(app, helpers):
    err, body, admin_required, is_admin = helpers["err"], helpers["body"], helpers["admin_required"], helpers["is_admin"]
    current_student, page = helpers["current_student"], helpers["page"]
    ADMIN_DIR = helpers["ADMIN_DIR"]
    ensure_schema()

    def ok(**kw):
        d = {"ok": True}
        d.update(kw)
        return jsonify(d)

    # ---------- 관리자: 교환 승인 목록·일괄 처리
    @app.route("/api/admin/order_batch/list")
    @admin_required
    def ob_list():
        a = request.args
        try:
            pid = int(a.get("product_id") or 0) or None
        except ValueError:
            pid = None
        status = a.get("status", "pending")
        if status not in ("", "pending", "approved", "delivered", "rejected", "cancelled"):
            status = "pending"
        prods = [{"id": p["id"], "name": p["name"], "stock": p["stock"]} for p in db.q("SELECT id,name,stock FROM products ORDER BY sort_order, id")]
        return ok(orders=list_orders(status, pid, a.get("band") or "", a.get("q") or ""), products=prods, bands=bands(),
                  presets=REJECT_PRESETS, reason_max=REASON_MAX, shop_open=event_state.shop_open(),
                  unpicked=unpicked_count())

    @app.route("/api/admin/order_batch/preview", methods=["POST"])
    @admin_required
    def ob_preview():
        return ok(**preview(body().get("ids")))

    @app.route("/api/admin/order_batch/approve", methods=["POST"])
    @admin_required
    def ob_approve():
        r = approve_many(body().get("ids"))
        return ok(message=r["summary"], **r)

    @app.route("/api/admin/order_batch/reject", methods=["POST"])
    @admin_required
    def ob_reject():
        b = body()
        if len(str(b.get("reason") or "")) > 200:
            return err("거절 사유가 너무 깁니다.")
        r = reject_many(b.get("ids"), b.get("reason"))
        return ok(message=r["summary"], **r)

    # ---------- 관리자: 수령 처리
    @app.route("/api/admin/pickup/lookup")
    @admin_required
    def pk_lookup():
        res, msg, info = lookup(request.args.get("code"))
        return jsonify({"ok": res, "message": msg, "error": None if res else msg, "info": info})

    @app.route("/api/admin/pickup/complete", methods=["POST"])
    @admin_required
    def pk_complete():
        b = body()
        res, msg, info = complete(b.get("code"), b.get("order_id"))
        return jsonify({"ok": res, "message": msg, "error": None if res else msg, "info": info,
                        "unpicked": unpicked_count()})

    @app.route("/api/admin/pickup/unpicked")
    @admin_required
    def pk_unpicked():
        return ok(rows=unpicked())

    @app.route("/admin/print/unpicked")
    def pk_print():
        if not is_admin():
            return redirect("/admin")
        r = Response(print_page(), mimetype="text/html")
        r.headers["Cache-Control"] = "no-store"
        return r

    @app.route("/admin/pickup")
    def pk_page():
        if not is_admin():
            return redirect("/admin")
        return page("pickup.html", folder=ADMIN_DIR)

    # ---------- 학생: 내 선물
    @app.route("/api/shop/mygifts")
    def my_gifts():
        st = current_student()
        if not st:
            return err("로그인이 필요해요.", 401, login_required=True)
        return ok(gifts=student_gifts(st["id"]), shop_open=event_state.shop_open(),
                  shop_closed_msg="" if event_state.shop_open() else event_state.SHOP_CLOSED_MSG)

    @app.route("/api/shop/pickup_qr/<int:oid>.png")
    def my_gift_qr(oid):
        st = current_student()
        if not st:
            return err("로그인이 필요해요.", 401, login_required=True)
        o = db.q1("SELECT pickup_code FROM orders WHERE id=? AND student_id=? AND status='approved'", (oid, st["id"]))
        if not o or not o["pickup_code"]:
            return err("수령 번호가 없어요.", 404)
        resp = send_file(qr_png(o["pickup_code"]), mimetype="image/png")
        resp.headers["Cache-Control"] = "no-store"
        return resp
