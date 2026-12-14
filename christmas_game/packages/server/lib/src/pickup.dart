/// v3.6 선물 수령 번호 (Python app/pickup.py 중 스키마·번호 부여 부분).
/// 일괄 승인·수령 확인 화면·라우트는 아직 옮기지 않았다(PORTING.md 참고).
library;

import 'db.dart' as db;
import 'security.dart' as security;

const int codeMin = 10000, codeMax = 99999;

void ensureSchema() {
  final conn = db.connect();
  final cols = [for (final r in conn.select('PRAGMA table_info(orders)')) r['name']];
  for (final (col, ddl) in [('pickup_code', 'pickup_code TEXT'), ('approve_fail', 'approve_fail TEXT')]) {
    if (!cols.contains(col)) conn.exec('ALTER TABLE orders ADD COLUMN $ddl');
  }
  conn.exec("CREATE UNIQUE INDEX IF NOT EXISTS ux_orders_pickup_open ON orders(pickup_code) "
      "WHERE status='approved' AND pickup_code IS NOT NULL");
  conn.exec('CREATE INDEX IF NOT EXISTS ix_orders_pickup ON orders(pickup_code)');
  final missing = [for (final r in conn.select("SELECT id FROM orders WHERE status='approved' AND pickup_code IS NULL")) r['id']];
  if (missing.isNotEmpty) {
    db.tx((c) {
      for (final oid in missing) {
        assignCode(c, oid as int);
      }
    });
  }
}

String _newCode(db.Conn c) {
  bool usedOpen(String code) => c.select1("SELECT 1 FROM orders WHERE pickup_code=? AND status='approved'", [code]) != null;
  bool usedEver(String code) => c.select1('SELECT 1 FROM orders WHERE pickup_code=?', [code]) != null;
  for (var i = 0; i < 200; i++) {
    final code = '${security.randBelow(codeMax - codeMin + 1) + codeMin}';
    if (!(i < 150 ? usedEver(code) : usedOpen(code))) return code;
  }
  throw StateError('수령 번호를 만들 수 없습니다.');
}

/// shop.approve 트랜잭션 안에서 호출. 이미 번호가 있으면 그대로.
String assignCode(db.Conn c, int orderId) {
  final row = c.select1('SELECT pickup_code FROM orders WHERE id=?', [orderId]);
  final existing = row?['pickup_code'] as String?;
  if (existing != null && existing.isNotEmpty) return existing;
  final code = _newCode(c);
  c.exec('UPDATE orders SET pickup_code=?, approve_fail=NULL WHERE id=?', [code, orderId]);
  return code;
}
