/// 두 학생 코인 대결 (Python app/duels.py 전체). 건 코인은 대결 중 '예약', 결과에 따라 이동.
library;

import 'package:cg_core/cg_core.dart';

import 'clock.dart';
import 'db.dart' as db;
import 'shop.dart' as shop;

final RegExp keyRe = RegExp(r'^[A-Za-z0-9_\-]{6,64}$');

Map<String, Object?> settings() => {
      'enabled': truthy(db.getSetting('duel_enabled', true)),
      'max_bet': pyInt(pyOr(db.getSetting('duel_max_bet', 50), 50)),
      'tap_seconds': pyInt(pyOr(db.getSetting('duel_tap_seconds', 10), 10)),
    };

Object? _name(db.Conn c, Object? sid) => c.select1('SELECT name FROM students WHERE id=?', [sid])?['name'];

/// 오류는 PyValueError / PyTypeError.
int openDuel(Object? aId0, Object? bId0, Object? bet0, Object? mode, Object? requestKey) {
  final cfg = settings();
  if (cfg['enabled'] != true) throw PyValueError('코인 대결이 꺼져 있습니다(관리자 설정).');
  final aId = pyInt(aId0), bId = pyInt(bId0), bet = pyInt(bet0);
  if (aId == bId) throw PyValueError('서로 다른 두 학생을 골라 주세요.');
  final maxBet = cfg['max_bet'] as int;
  if (bet < 1 || bet > maxBet) throw PyValueError('걸 수 있는 코인은 1~$maxBet 입니다.');
  if (mode != 'tap' && mode != 'real') throw PyValueError('대결 방식을 골라 주세요.');
  if (requestKey is! String || requestKey.isEmpty || !keyRe.hasMatch(requestKey)) throw PyValueError('잘못된 요청입니다.');
  return db.tx((c) {
    final old = c.select1('SELECT id FROM duels WHERE request_key=?', [requestKey]);
    if (old != null) return old.i('id');
    for (final sid in [aId, bId]) {
      final st = c.select1('SELECT name, disabled FROM students WHERE id=?', [sid]);
      if (st == null || st.t('disabled')) throw PyValueError('학생을 찾을 수 없습니다.');
      if (shop.availableCoins(c, sid) < bet) throw PyValueError('${st['name']} 학생의 사용 가능 코인이 $bet보다 적습니다.');
    }
    return c.exec("INSERT INTO duels(a_id,b_id,bet,mode,status,request_key,created_at) VALUES(?,?,?,?, 'open', ?, ?)",
        [aId, bId, bet, mode, requestKey, now()]).lastRowId;
  });
}

Map<String, Object?>? get(int duelId) {
  final d = db.q1('SELECT * FROM duels WHERE id=?', [duelId]);
  if (d == null) return null;
  final c = db.connect();
  return d.toMap()
    ..['a_name'] = _name(c, d['a_id'])
    ..['b_name'] = _name(c, d['b_id']);
}

/// winner: 'a' | 'b' | 'draw'
Map<String, Object?> settle(int duelId, Object? winner, [Object? aScore, Object? bScore]) {
  if (winner != 'a' && winner != 'b' && winner != 'draw') throw PyValueError('결과를 골라 주세요.');
  final t = now();
  return db.tx((c) {
    final d = c.select1('SELECT * FROM duels WHERE id=?', [duelId]);
    if (d == null) throw PyValueError('대결을 찾을 수 없습니다.');
    if (d['status'] != 'open') return d.toMap();
    final winId = winner == 'draw' ? null : (winner == 'a' ? d['a_id'] : d['b_id']);
    if (truthy(winId)) {
      final loseId = winId == d['a_id'] ? d['b_id'] : d['a_id'];
      final wn = _name(c, winId), ln = _name(c, loseId);
      c.exec(
          "INSERT INTO coin_ledger(student_id,delta,stars,kind,ref,activity,memo,student_seen,created_at) VALUES(?,?,0,'duel',?,?,?,0,?)",
          [winId, d['bet'], 'duel:$duelId:win', '코인 대결 승리', '상대: ${pyStr(ln)}', t]);
      c.exec(
          "INSERT INTO coin_ledger(student_id,delta,stars,kind,ref,activity,memo,student_seen,created_at) VALUES(?,?,0,'duel',?,?,?,0,?)",
          [loseId, -d.i('bet'), 'duel:$duelId:lose', '코인 대결 패배', '상대: ${pyStr(wn)}', t]);
      c.exec('UPDATE students SET coins_earned=coins_earned+? WHERE id=?', [d['bet'], winId]);
      c.exec('UPDATE students SET coins_earned=coins_earned-? WHERE id=?', [d['bet'], loseId]);
    }
    c.exec("UPDATE duels SET status='settled', winner_id=?, a_score=?, b_score=?, settled_at=? WHERE id=?", [winId, aScore, bScore, t, duelId]);
    db.logAdmin('duel_settle', '$duelId:$winner', c);
    return c.select1('SELECT * FROM duels WHERE id=?', [duelId])!.toMap();
  });
}

bool cancel(int duelId) => db.tx((c) {
      final d = c.select1('SELECT * FROM duels WHERE id=?', [duelId]);
      if (d == null || d['status'] != 'open') return false;
      c.exec("UPDATE duels SET status='cancelled', settled_at=? WHERE id=?", [now(), duelId]);
      return true;
    });

List<Map<String, Object?>> recent([int limit = 30]) {
  final c = db.connect();
  return [
    for (final d in db.q('SELECT * FROM duels ORDER BY id DESC LIMIT ?', [limit]))
      d.toMap()
        ..['a_name'] = _name(c, d['a_id'])
        ..['b_name'] = _name(c, d['b_id'])
        ..['winner_name'] = truthy(d['winner_id']) ? _name(c, d['winner_id']) : null
  ];
}
