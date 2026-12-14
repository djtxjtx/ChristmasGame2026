/// v3.6 선물 교환 일괄 승인·수령 확인 (Python app/pickup.py 전체).
///
/// 정책(CLAUDE.md 규칙 8 유지)
/// - 교환 신청 = 예약만. 승인할 때만 코인·재고 차감(shop.approve 재사용). 거절·수령은 추가 차감 없음.
/// - 일괄 승인은 주문마다 '자기 트랜잭션'으로 shop.approve 를 호출한다. 재고가 모자라면 먼저 신청한 순서(created_at, id).
///   실패한 신청은 'pending' 그대로 두고 실패 사유를 orders.approve_fail 에 적는다.
/// - 같은 신청을 두 번 승인해도 shop.approve 가 트랜잭션 안에서 상태를 다시 확인하므로 한 번만 차감. 자동 승인 기능은 없다.
///
/// 수령 번호: 승인 순간(같은 트랜잭션) 5자리 숫자(10000~99999)를 orders.pickup_code 에 넣는다.
/// '아직 받지 않은(approved) 선물' 사이에서 겹치지 않게 하며(부분 고유 인덱스), 가능하면 예전에 쓴 번호도 피한다.
library;

import 'package:cg_core/cg_core.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart' as shelf;

import 'clock.dart';
import 'config.dart';
import 'db.dart' as db;
import 'event_state.dart' as event_state;
import 'helpers.dart';
import 'qr_image.dart' as qr_image;
import 'rank_groups.dart' as rank_groups;
import 'security.dart' as security;
import 'shop.dart' as shop;
import 'web.dart';

const int reasonMax = 60;
const List<String> rejectPresets = ['품절', '다른 선물로 다시 신청해 주세요', '수량이 부족해요', '신청 정보를 확인해 주세요'];
const Map<String, String> failLabels = {'stock': '재고 부족', 'coins': '코인 부족', 'done': '이미 처리됨', 'other': '기타'};
const int codeMin = 10000, codeMax = 99999;

const msgNotFound = '수령 번호를 찾을 수 없습니다';
const msgNotApproved = '아직 승인되지 않았습니다';
const msgRejected = '거절된 신청입니다(선물 없음)';
const msgCancelled = '학생이 취소한 신청입니다(선물 없음)';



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

// ---------------------------------------------------------------- 도우미

String cleanReason(Object? v) {
  final s = String.fromCharCodes(pyStr(v ?? '').runes.where((r) => r >= 0x20 && r != 0x2028 && r != 0x2029)).trim();
  return pyLeft(pySplitWs(s).join(' '), reasonMax);
}

String failKind(String msg) {
  if (msg.contains('재고')) return 'stock';
  if (msg.contains('코인')) return 'coins';
  if (msg.contains('이미 처리')) return 'done';
  return 'other';
}

/// '승인 18건 / 실패 2건(재고 부족 1, 코인 부족 1)'
String summaryText(int okN, List<Map<String, Object?>> fails) {
  final counts = <String, int>{};
  for (final f in fails) {
    counts[f['kind'] as String] = (counts[f['kind']] ?? 0) + 1;
  }
  var s = '승인 $okN건';
  if (fails.isNotEmpty) {
    s += ' / 실패 ${fails.length}건(${[for (final k in failLabels.keys) if (counts.containsKey(k)) '${failLabels[k]} ${counts[k]}'].join(', ')})';
  }
  return s;
}

List<int> _ids(Object? v, [int limit = 1000]) {
  final out = <int>[];
  final list = v is List ? v : const [];
  for (final x in list.take(limit)) {
    try {
      final n = pyInt(x);
      if (!out.contains(n)) out.add(n);
    } on PyValueError {
      // 건너뜀
    } on PyTypeError {
      // 건너뜀
    }
  }
  return out;
}

String _marks(int n) => List.filled(n, '?').join(',');

List<int> _firstCome(List<int> ids) {
  if (ids.isEmpty) return [];
  return [for (final r in db.q('SELECT id FROM orders WHERE id IN (${_marks(ids.length)}) ORDER BY created_at, id', ids)) r.i('id')];
}

/// 학년대 키 → ('in'|'not', 학년 목록). '_none' = 어느 학년대에도 없는 학년. 모르는 키면 null(필터 안 함).
(String, List<String>)? _bandGrades(String key) {
  final groups = rank_groups.getGroups();
  if (key == '_none') {
    final used = {for (final x in groups) ...(x['grades'] as List).cast<String>()}.toList()..sort();
    return ('not', used);
  }
  for (final x in groups) {
    if (x['key'] == key) return ('in', List<String>.from(x['grades'] as List));
  }
  return null;
}

List<Map<String, Object?>> bands() =>
    [for (final x in rank_groups.getGroups()) {'key': x['key'], 'name': x['name'], 'grades': x['grades']}];

List<Map<String, Object?>> listOrders({String status = '', int? productId, String band = '', String q = ''}) {
  var sql = 'SELECT o.*, s.name AS student, s.grade, s.coins_earned, s.coins_spent, p.name AS product, p.stock '
      'FROM orders o JOIN students s ON s.id=o.student_id JOIN products p ON p.id=o.product_id WHERE 1=1';
  final args = <Object?>[];
  if (status.isNotEmpty) {
    sql += ' AND o.status=?';
    args.add(status);
  }
  if (productId != null && productId != 0) {
    sql += ' AND o.product_id=?';
    args.add(productId);
  }
  if (band.isNotEmpty) {
    final bg = _bandGrades(band);
    if (bg != null) {
      final (op, grades) = bg;
      if (op == 'in') {
        sql += grades.isNotEmpty ? ' AND s.grade IN (${_marks(grades.length)})' : ' AND 0';
        args.addAll(grades);
      } else if (grades.isNotEmpty) {
        sql += ' AND s.grade NOT IN (${_marks(grades.length)})';
        args.addAll(grades);
      }
    }
  }
  final qq = pyLeft(q.trim(), 20);
  if (qq.isNotEmpty) {
    sql += ' AND instr(lower(s.name), lower(?))>0';
    args.add(qq);
  }
  sql += " ORDER BY o.status<>'pending', CASE WHEN o.status='pending' THEN o.created_at END, o.id DESC LIMIT 1000";
  return [
    for (final r in db.q(sql, args))
      {...r.toMap(), 'fail_label': truthy(r['approve_fail']) ? failLabels[failKind(r['approve_fail'] as String)] : ''}
  ];
}

// ---------------------------------------------------------------- 일괄 승인·거절

/// 승인을 실제로 하지 않고, 먼저 신청한 순서대로 차감을 흉내 낸 결과.
Map<String, Object?> preview(Object? ids) {
  final order = _firstCome(_ids(ids));
  final stock = <Object?, int>{}, bal = <Object?, int>{};
  final prods = <Object?, Map<String, Object?>>{};
  var okN = 0, coinsTotal = 0;
  final fails = <Map<String, Object?>>[];
  for (final oid in order) {
    final o = db.q1(
        'SELECT o.*, p.name AS product, p.stock, s.coins_earned, s.coins_spent, s.name AS student FROM orders o '
        'JOIN products p ON p.id=o.product_id JOIN students s ON s.id=o.student_id WHERE o.id=?',
        [oid]);
    if (o == null) continue;
    if (o['status'] != 'pending') {
      fails.add({'id': oid, 'kind': 'done', 'student': o['student'], 'product': o['product']});
      continue;
    }
    final pid = o['product_id'];
    stock.putIfAbsent(pid, () => o.i('stock'));
    bal.putIfAbsent(o['student_id'], () => o.i('coins_earned') - o.i('coins_spent'));
    final pr = prods.putIfAbsent(pid, () => {'product_id': pid, 'name': o['product'], 'stock_before': o['stock'], 'deduct': 0});
    final total = o.i('qty') * o.i('price_each');
    if (stock[pid]! < o.i('qty')) {
      fails.add({'id': oid, 'kind': 'stock', 'student': o['student'], 'product': o['product']});
      continue;
    }
    if (bal[o['student_id']]! < total) {
      fails.add({'id': oid, 'kind': 'coins', 'student': o['student'], 'product': o['product']});
      continue;
    }
    stock[pid] = stock[pid]! - o.i('qty');
    bal[o['student_id']] = bal[o['student_id']]! - total;
    pr['deduct'] = (pr['deduct'] as int) + o.i('qty');
    okN++;
    coinsTotal += total;
  }
  final products = <Map<String, Object?>>[];
  prods.forEach((pid, pr) {
    pr['stock_after'] = stock[pid];
    products.add(pr);
  });
  for (final f in fails) {
    f['label'] = failLabels[f['kind']];
  }
  return {'count': okN, 'coins': coinsTotal, 'products': products, 'fails': fails, 'summary': summaryText(okN, fails), 'order': order};
}

Map<String, Object?> approveMany(Object? ids) {
  final okIds = <int>[];
  final fails = <Map<String, Object?>>[];
  for (final oid in _firstCome(_ids(ids))) {
    final (res, msg) = shop.approve(oid); // 주문마다 자기 트랜잭션
    if (res) {
      okIds.add(oid);
      continue;
    }
    final kind = failKind(msg);
    fails.add({'id': oid, 'kind': kind, 'label': failLabels[kind], 'message': msg});
    if (kind != 'done') {
      db.tx((c) => c.exec("UPDATE orders SET approve_fail=? WHERE id=? AND status='pending'", [msg, oid]));
    }
  }
  final summary = summaryText(okIds.length, fails);
  if (okIds.isNotEmpty || fails.isNotEmpty) db.logAdmin('order_batch_approve', summary);
  return {'approved': okIds, 'fails': fails, 'summary': summary};
}

Map<String, Object?> rejectMany(Object? ids, Object? reason) {
  final r = cleanReason(reason);
  final done = <int>[], fails = <int>[];
  for (final oid in _firstCome(_ids(ids))) {
    final (res, _) = shop.reject(oid, r);
    (res ? done : fails).add(oid);
  }
  final summary = '거절 ${done.length}건${fails.isNotEmpty ? ' / 이미 처리됨 ${fails.length}건' : ''}';
  if (done.isNotEmpty) db.logAdmin('order_batch_reject', '$summary · $r');
  return {'rejected': done, 'skipped': fails, 'summary': summary, 'reason': r};
}

// ---------------------------------------------------------------- 수령

String _hhmm(Object? t) => truthy(t) ? strftime('%H:%M', (t as num).toDouble()) : '--:--';

const _orderSql = 'SELECT o.id, o.status, o.qty, o.pickup_code, o.delivered_at, o.reject_reason, o.created_at, '
    's.name AS student, s.grade, p.name AS product FROM orders o '
    'JOIN students s ON s.id=o.student_id JOIN products p ON p.id=o.product_id';

db.Row? _find(Object? code) {
  final c = pyStr(code ?? '').trim();
  if (c.startsWith('#') && pyIsDigit(c.substring(1))) return db.q1('$_orderSql WHERE o.id=?', [int.parse(c.substring(1))]);
  final digits = String.fromCharCodes(c.runes.where((r) => r >= 0x30 && r <= 0x39));
  if (digits.length != 5) return null;
  return db.q1("$_orderSql WHERE o.pickup_code=? AND o.status='approved'", [digits]) ??
      db.q1('$_orderSql WHERE o.pickup_code=? ORDER BY o.delivered_at DESC, o.id DESC LIMIT 1', [digits]);
}

Map<String, Object?> _info(db.Row r) => {
      'order_id': r['id'], 'code': r['pickup_code'], 'student': r['student'], 'grade': r['grade'],
      'product': r['product'], 'qty': r['qty'], 'status': r['status'],
    };

(bool, String, Map<String, Object?>?) lookup(Object? code) {
  final r = _find(code);
  if (r == null) return (false, msgNotFound, null);
  final info = _info(r);
  switch (r['status']) {
    case 'approved':
      return (true, '수령 대기 중', info);
    case 'delivered':
      return (false, '이미 받은 선물입니다(받은 시각 ${_hhmm(r['delivered_at'])})', info);
    case 'pending':
      return (false, msgNotApproved, info);
    case 'rejected':
      return (false, msgRejected + (truthy(r['reject_reason']) ? ' · 사유: ${r['reject_reason']}' : ''), info);
    case 'cancelled':
      return (false, msgCancelled, info);
  }
  return (false, msgNotFound, null);
}

(bool, String, Map<String, Object?>?) complete(Object? code, [Object? orderId]) {
  final (ok, msg, info) = lookup(code);
  if (!ok) return (false, msg, info);
  if (truthy(orderId) && pyInt(orderId) != info!['order_id']) return (false, '번호가 바뀌었습니다. 다시 조회하세요.', info);
  final (res, m) = shop.deliver(info!['order_id'] as int); // 상태 확인은 트랜잭션 안에서(중복 수령 방지), 추가 차감 없음
  if (!res) {
    final (ok2, msg2, info2) = lookup(code);
    return (false, !ok2 ? msg2 : m, info2 ?? info);
  }
  db.logAdmin('order_pickup', '${info['order_id']}');
  info['status'] = 'delivered';
  return (true, '수령 완료: ${info['student']}(${info['grade']}) ${info['product']} × ${info['qty']}', info);
}

List<Map<String, Object?>> unpicked() {
  final rows = db.q("$_orderSql WHERE o.status='approved'").toList()
    ..sort((a, b) {
      final c1 = (a['student'] as String).compareTo(b['student'] as String);
      if (c1 != 0) return c1;
      final c2 = (a['created_at'] as num).compareTo(b['created_at'] as num);
      if (c2 != 0) return c2;
      return (a['id'] as int).compareTo(b['id'] as int);
    });
  return [
    for (final r in rows)
      {'order_id': r['id'], 'code': r['pickup_code'], 'student': r['student'], 'grade': r['grade'], 'product': r['product'], 'qty': r['qty']}
  ];
}

int unpickedCount([db.Conn? conn]) => (conn ?? db.connect()).scalarInt("SELECT COUNT(*) FROM orders WHERE status='approved'");

List<Map<String, Object?>> studentGifts(Object? studentId) {
  final rows = db.q(
      'SELECT o.id, o.status, o.qty, o.pickup_code, o.delivered_at, o.reject_reason, o.created_at, o.decided_at, '
      'p.name, p.image_file FROM orders o JOIN products p ON p.id=o.product_id '
      "WHERE o.student_id=? AND o.status IN ('pending','approved','delivered','rejected') ORDER BY o.id DESC LIMIT 50",
      [studentId]);
  const rank = {'approved': 0, 'pending': 1, 'delivered': 2, 'rejected': 3};
  final out = [
    for (final r in rows)
      {
        'id': r['id'], 'status': r['status'], 'qty': r['qty'], 'name': r['name'],
        'code': r['status'] == 'approved' ? r['pickup_code'] : null,
        'image': truthy(r['image_file']) ? '/media/products/${r['image_file']}_s.webp' : null,
        'delivered_hhmm': r['status'] == 'delivered' ? _hhmm(r['delivered_at']) : null,
        'reason': r['status'] == 'rejected' ? pyStr(pyOr(r['reject_reason'], '')) : '',
      }
  ];
  out.sort((a, b) {
    final c = rank[a['status']]!.compareTo(rank[b['status']]!);
    return c != 0 ? c : (b['id'] as int).compareTo(a['id'] as int);
  });
  return out;
}

String printPage() {
  final rows = unpicked();
  final t = strftime('%Y-%m-%d %H:%M', wallNow());
  final e = htmlEscape;
  var i = 0;
  var trs = rows.map((r) {
    i++;
    return '<tr><td>$i</td><td>${e(pyStr(r['student']))}</td><td>${e(pyStr(r['grade']))}</td>'
        '<td>${e(pyStr(r['product']))}</td><td class=n>${pyInt(r['qty'])}</td><td class=c>${e(pyStr(pyOr(r['code'], '-')))}</td><td class=chk></td></tr>';
  }).join();
  if (rows.isEmpty) trs = '<tr><td colspan=7 class=empty>미수령 선물이 없습니다.</td></tr>';
  return """<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>미수령 선물 목록</title>
<style>@page { size: A4; margin: 12mm; }
body { font-family: sans-serif; color:#111; } h1 { font-size:16pt; margin:0 0 2mm; } .meta { font-size:10pt; color:#555; margin-bottom:4mm; }
table { width:100%; border-collapse:collapse; font-size:11pt; } th, td { border:1px solid #888; padding:2mm 2.5mm; }
th { background:#eee; } tr { page-break-inside:avoid; break-inside:avoid; } .n { text-align:right; } .c { font-family:monospace; font-size:12pt; letter-spacing:1px; }
.chk { width:16mm; } .empty { text-align:center; color:#666; padding:8mm; }
@media screen { body { max-width:190mm; margin:10mm auto; } .noprint { margin-bottom:4mm; } } @media print { .noprint { display:none; } }</style></head>
<body><div class="noprint"><button onclick="window.print()">인쇄</button></div>
<h1>미수령 선물 목록 (${rows.length}건)</h1><div class="meta">학생 이름순 · 출력 시각 ${e(t)} · 수령 처리 시 추가 코인 차감 없음</div>
<table><thead><tr><th>#</th><th>학생</th><th>학년</th><th>선물</th><th>수량</th><th>수령 번호</th><th>확인</th></tr></thead><tbody>$trs</tbody></table></body></html>""";
}

// ---------------------------------------------------------------- 라우트

void register(App app) {
  ensureSchema();

  app.get('/api/admin/order_batch/list', adminRequired((req) {
    int? pid;
    try {
      final v = pyInt(pyOr(req.arg('product_id'), 0));
      pid = v == 0 ? null : v;
    } on PyValueError {
      pid = null;
    }
    var status = req.args.containsKey('status') ? (req.args['status']!.isEmpty ? '' : req.args['status']!.first) : 'pending';
    if (!const ['', 'pending', 'approved', 'delivered', 'rejected', 'cancelled'].contains(status)) status = 'pending';
    final prods = [
      for (final r in db.q('SELECT id,name,stock FROM products ORDER BY sort_order, id')) {'id': r['id'], 'name': r['name'], 'stock': r['stock']}
    ];
    return ok({
      'orders': listOrders(status: status, productId: pid, band: req.arg('band') ?? '', q: req.arg('q') ?? ''),
      'products': prods, 'bands': bands(), 'presets': rejectPresets, 'reason_max': reasonMax,
      'shop_open': event_state.shopOpen(), 'unpicked': unpickedCount(),
    });
  }));

  app.post('/api/admin/order_batch/preview', adminRequired((req) => ok(preview(req.body()['ids']))));

  app.post('/api/admin/order_batch/approve', adminRequired((req) {
    final r = approveMany(req.body()['ids']);
    return ok({'message': r['summary'], ...r});
  }));

  app.post('/api/admin/order_batch/reject', adminRequired((req) {
    final b = req.body();
    if (pyLen(pyStr(pyOr(b['reason'], ''))) > 200) return err('거절 사유가 너무 깁니다.');
    final r = rejectMany(b['ids'], b['reason']);
    return ok({'message': r['summary'], ...r});
  }));

  app.get('/api/admin/pickup/lookup', adminRequired((req) {
    final (res, msg, info) = lookup(req.arg('code'));
    return jsonResponse({'ok': res, 'message': msg, 'error': res ? null : msg, 'info': info});
  }));

  app.post('/api/admin/pickup/complete', adminRequired((req) {
    final b = req.body();
    final (res, msg, info) = complete(b['code'], b['order_id']);
    return jsonResponse({'ok': res, 'message': msg, 'error': res ? null : msg, 'info': info, 'unpicked': unpickedCount()});
  }));

  app.get('/api/admin/pickup/unpicked', adminRequired((req) => ok({'rows': unpicked()})));

  app.get('/admin/print/unpicked', (req) {
    if (!isAdmin(req)) return redirect('/admin');
    return htmlResponse(printPage(), headers: {'cache-control': 'no-store'});
  });

  app.get('/admin/pickup', (req) {
    if (!isAdmin(req)) return redirect('/admin');
    return page('pickup.html', folder: p.join(Config.instance.staticDir, 'admin'));
  });

  // ---------- 학생: 내 선물
  app.get('/api/shop/mygifts', (req) {
    final st = currentStudent(req);
    if (st == null) return err('로그인이 필요해요.', 401, {'login_required': true});
    final open = event_state.shopOpen();
    return ok({'gifts': studentGifts(st['id']), 'shop_open': open, 'shop_closed_msg': open ? '' : event_state.shopClosedMsg});
  });

  app.get('/api/shop/pickup_qr/<int:oid>.png', (req) {
    final st = currentStudent(req);
    if (st == null) return err('로그인이 필요해요.', 401, {'login_required': true});
    final o = db.q1("SELECT pickup_code FROM orders WHERE id=? AND student_id=? AND status='approved'",
        [int.parse(req.params['oid']!), st['id']]);
    if (o == null || !truthy(o['pickup_code'])) return err('수령 번호가 없어요.', 404);
    return shelf.Response.ok(qr_image.qrPng(o['pickup_code'] as String, boxSize: 10, border: 3),
        headers: {'content-type': 'image/png', 'cache-control': 'no-store'});
  });
}
