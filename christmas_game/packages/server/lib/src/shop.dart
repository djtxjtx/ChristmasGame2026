/// 선물 상점 (Python app/shop.py): 신청 = 예약만, 승인 시에만 코인·재고 차감.
library;

import 'clock.dart';
import 'db.dart' as db;
import 'event_state.dart' as event_state;
import 'pickup.dart' as pickup;

int reservedStock(db.Conn c, Object? productId) =>
    c.scalarInt("SELECT COALESCE(SUM(qty),0) FROM orders WHERE product_id=? AND status='pending'", [productId]);

int studentQty(db.Conn c, Object? studentId, Object? productId) => c.scalarInt(
    "SELECT COALESCE(SUM(qty),0) FROM orders WHERE student_id=? AND product_id=? AND status IN ('pending','approved','delivered')",
    [studentId, productId]);

/// 예약 코인 = 승인 대기 신청 + 진행 중 코인 대결에 건 코인.
int reservedCoins(db.Conn c, Object? studentId) {
  final orders = c.scalarInt("SELECT COALESCE(SUM(qty*price_each),0) FROM orders WHERE student_id=? AND status='pending'", [studentId]);
  final duels = c.scalarInt("SELECT COALESCE(SUM(bet),0) FROM duels WHERE status='open' AND (a_id=? OR b_id=?)", [studentId, studentId]);
  return orders + duels;
}

int availableCoins(db.Conn c, Object? studentId) {
  final st = c.select1('SELECT coins_earned, coins_spent FROM students WHERE id=?', [studentId])!;
  return st.i('coins_earned') - st.i('coins_spent') - reservedCoins(c, studentId);
}

(bool, String) requestOrder(int studentId, int productId, [int qty = 1]) {
  if (!event_state.shopOpen()) return (false, event_state.shopClosedMsg);
  if (qty < 1 || qty > 20) return (false, '수량이 올바르지 않아요.');
  return db.tx((c) {
    final p = c.select1('SELECT * FROM products WHERE id=?', [productId]);
    if (p == null || !p.t('active')) return (false, '지금은 교환할 수 없는 상품이에요.');
    final free = p.i('stock') - reservedStock(c, productId);
    if (free < qty) return (false, '남은 재고가 부족해요.');
    final limit = p.i('per_student_limit');
    if (limit > 0 && studentQty(c, studentId, productId) + qty > limit) {
      return (false, '이 상품은 한 사람당 $limit개까지 교환할 수 있어요.');
    }
    if (availableCoins(c, studentId) < p.i('price') * qty) return (false, '코인이 부족해요. 미션을 더 해 볼까요?');
    c.exec("INSERT INTO orders(student_id,product_id,qty,price_each,status,created_at) VALUES(?,?,?,?, 'pending', ?)",
        [studentId, productId, qty, p['price'], now()]);
    return (true, '교환 신청 완료! 선생님 승인을 기다려 주세요. (코인은 승인 후 차감돼요)');
  });
}

bool cancelOrder(int studentId, int orderId) => db.tx((c) {
      final o = c.select1('SELECT * FROM orders WHERE id=? AND student_id=?', [orderId, studentId]);
      if (o == null || o['status'] != 'pending') return false;
      c.exec("UPDATE orders SET status='cancelled', decided_at=?, student_seen=1 WHERE id=?", [now(), orderId]);
      return true;
    });

(bool, String) approve(int orderId) => db.tx((c) {
      final o = c.select1('SELECT * FROM orders WHERE id=?', [orderId]);
      if (o == null || o['status'] != 'pending') return (false, '이미 처리된 신청입니다.');
      final p = c.select1('SELECT * FROM products WHERE id=?', [o['product_id']])!;
      final st = c.select1('SELECT * FROM students WHERE id=?', [o['student_id']])!;
      final total = o.i('qty') * o.i('price_each');
      if (p.i('stock') < o.i('qty')) return (false, '실제 재고가 부족합니다.');
      if (st.i('coins_earned') - st.i('coins_spent') < total) return (false, '학생 보유 코인이 부족합니다.');
      final t = now();
      c.exec('UPDATE products SET stock=stock-? WHERE id=?', [o['qty'], p['id']]);
      c.exec('UPDATE students SET coins_spent=coins_spent+? WHERE id=?', [total, st['id']]);
      c.exec("INSERT INTO coin_ledger(student_id,delta,kind,ref,created_at) VALUES(?,?,'spend',?,?)",
          [st['id'], -total, 'order:$orderId', t]);
      c.exec("UPDATE orders SET status='approved', decided_at=?, student_seen=0 WHERE id=?", [t, orderId]);
      pickup.assignCode(c, orderId);
      db.logAdmin('order_approve', '$orderId', c);
      return (true, '승인했습니다.');
    });

(bool, String) reject(int orderId, [String reason = '']) => db.tx((c) {
      final o = c.select1('SELECT * FROM orders WHERE id=?', [orderId]);
      if (o == null || o['status'] != 'pending') return (false, '이미 처리된 신청입니다.');
      final r = reason.runes.length > 100 ? String.fromCharCodes(reason.runes.take(100)) : reason;
      c.exec("UPDATE orders SET status='rejected', decided_at=?, reject_reason=?, student_seen=0 WHERE id=?", [now(), r, orderId]);
      db.logAdmin('order_reject', '$orderId', c);
      return (true, '거절했습니다. 코인은 차감되지 않았습니다.');
    });

(bool, String) deliver(int orderId) => db.tx((c) {
      final o = c.select1('SELECT * FROM orders WHERE id=?', [orderId]);
      if (o == null || o['status'] != 'approved') return (false, '승인된 신청만 수령 처리할 수 있습니다.');
      c.exec("UPDATE orders SET status='delivered', delivered_at=? WHERE id=?", [now(), orderId]);
      return (true, '수령 완료로 표시했습니다(추가 차감 없음).');
    });
