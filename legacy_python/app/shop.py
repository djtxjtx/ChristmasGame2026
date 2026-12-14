"""선물 상점: 교환 신청 시에는 예약만, 교사 승인 시에만 실제 코인·재고 차감.

- 사용 가능 코인 = 보유(획득-사용) - 예약(승인 대기 합계)
- 예약 재고 = 승인 대기 수량 합계, 신청 가능 재고 = 실제 재고 - 예약 재고
- 거절/취소: 아무것도 차감하지 않음. 수령 완료: 추가 차감 없음.
- 랭킹은 coins_earned(누적 획득) 기준이므로 교환으로 랭킹 점수가 줄지 않는다.
"""
import time

from . import db


def reserved_stock(c, product_id):
    return c.execute("SELECT COALESCE(SUM(qty),0) FROM orders WHERE product_id=? AND status='pending'", (product_id,)).fetchone()[0]


def student_qty(c, student_id, product_id):
    return c.execute(
        "SELECT COALESCE(SUM(qty),0) FROM orders WHERE student_id=? AND product_id=? AND status IN ('pending','approved','delivered')",
        (student_id, product_id),
    ).fetchone()[0]


def reserved_coins(c, student_id):
    """예약 코인 = 승인 대기 교환 신청 + 진행 중인 코인 대결에 건 코인."""
    orders = c.execute("SELECT COALESCE(SUM(qty*price_each),0) FROM orders WHERE student_id=? AND status='pending'", (student_id,)).fetchone()[0]
    duels = c.execute("SELECT COALESCE(SUM(bet),0) FROM duels WHERE status='open' AND (a_id=? OR b_id=?)", (student_id, student_id)).fetchone()[0]
    return orders + duels


def available_coins(c, student_id):
    st = c.execute("SELECT coins_earned, coins_spent FROM students WHERE id=?", (student_id,)).fetchone()
    return st["coins_earned"] - st["coins_spent"] - reserved_coins(c, student_id)


def request_order(student_id, product_id, qty=1):
    from . import event_state   # v3.6: [교환 신청 마감] 후 새 신청 거부(승인·수령은 계속)
    if not event_state.shop_open():
        return False, event_state.SHOP_CLOSED_MSG
    qty = int(qty)
    if qty < 1 or qty > 20:
        return False, "수량이 올바르지 않아요."
    with db.tx() as c:
        p = c.execute("SELECT * FROM products WHERE id=?", (product_id,)).fetchone()
        if not p or not p["active"]:
            return False, "지금은 교환할 수 없는 상품이에요."
        free = p["stock"] - reserved_stock(c, product_id)
        if free < qty:
            return False, "남은 재고가 부족해요."
        if p["per_student_limit"] > 0 and student_qty(c, student_id, product_id) + qty > p["per_student_limit"]:
            return False, f"이 상품은 한 사람당 {p['per_student_limit']}개까지 교환할 수 있어요."
        if available_coins(c, student_id) < p["price"] * qty:
            return False, "코인이 부족해요. 미션을 더 해 볼까요?"
        c.execute(
            "INSERT INTO orders(student_id,product_id,qty,price_each,status,created_at) VALUES(?,?,?,?, 'pending', ?)",
            (student_id, product_id, qty, p["price"], time.time()),
        )
    return True, "교환 신청 완료! 선생님 승인을 기다려 주세요. (코인은 승인 후 차감돼요)"


def cancel_order(student_id, order_id):
    with db.tx() as c:
        o = c.execute("SELECT * FROM orders WHERE id=? AND student_id=?", (order_id, student_id)).fetchone()
        if not o or o["status"] != "pending":
            return False
        c.execute("UPDATE orders SET status='cancelled', decided_at=?, student_seen=1 WHERE id=?", (time.time(), order_id))
    return True


def approve(order_id):
    with db.tx() as c:
        o = c.execute("SELECT * FROM orders WHERE id=?", (order_id,)).fetchone()
        if not o or o["status"] != "pending":
            return False, "이미 처리된 신청입니다."
        p = c.execute("SELECT * FROM products WHERE id=?", (o["product_id"],)).fetchone()
        st = c.execute("SELECT * FROM students WHERE id=?", (o["student_id"],)).fetchone()
        total = o["qty"] * o["price_each"]
        if p["stock"] < o["qty"]:
            return False, "실제 재고가 부족합니다."
        if st["coins_earned"] - st["coins_spent"] < total:
            return False, "학생 보유 코인이 부족합니다."
        now = time.time()
        c.execute("UPDATE products SET stock=stock-? WHERE id=?", (o["qty"], p["id"]))
        c.execute("UPDATE students SET coins_spent=coins_spent+? WHERE id=?", (total, st["id"]))
        c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,created_at) VALUES(?,?,'spend',?,?)",
                  (st["id"], -total, f"order:{order_id}", now))
        c.execute("UPDATE orders SET status='approved', decided_at=?, student_seen=0 WHERE id=?", (now, order_id))
        from . import pickup   # v3.6: 같은 트랜잭션에서 5자리 수령 번호 부여
        pickup.assign_code(c, order_id)
        db.log_admin("order_approve", f"{order_id}", c)
    return True, "승인했습니다."


def reject(order_id, reason=""):
    with db.tx() as c:
        o = c.execute("SELECT * FROM orders WHERE id=?", (order_id,)).fetchone()
        if not o or o["status"] != "pending":
            return False, "이미 처리된 신청입니다."
        c.execute("UPDATE orders SET status='rejected', decided_at=?, reject_reason=?, student_seen=0 WHERE id=?",
                  (time.time(), (reason or "")[:100], order_id))
        db.log_admin("order_reject", f"{order_id}", c)
    return True, "거절했습니다. 코인은 차감되지 않았습니다."


def deliver(order_id):
    with db.tx() as c:
        o = c.execute("SELECT * FROM orders WHERE id=?", (order_id,)).fetchone()
        if not o or o["status"] != "approved":
            return False, "승인된 신청만 수령 처리할 수 있습니다."
        c.execute("UPDATE orders SET status='delivered', delivered_at=? WHERE id=?", (time.time(), order_id))
    return True, "수령 완료로 표시했습니다(추가 차감 없음)."
