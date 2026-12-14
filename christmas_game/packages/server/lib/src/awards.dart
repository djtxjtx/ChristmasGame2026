/// 선생님 직접 지급 (Python app/awards.py 전체): 현실 게임·활동 결과로 코인·별 지급·회수·취소.
library;

import 'package:cg_core/cg_core.dart';

import 'clock.dart';
import 'db.dart' as db;
import 'security.dart' as security;
import 'shop.dart' as shop;

const int maxPerAward = 10000;
const int maxStars = 100;
final RegExp keyRe = RegExp(r'^[A-Za-z0-9_\-]{6,64}$');
final RegExp idRe = RegExp(r'^[a-z0-9_]{2,40}$');

String clean(Object? text, int limit) => pyLeft(dropControl(pyStr(pyOr(text, '')).replaceAll('\n', ' ')).trim(), limit);

int _clampI(int v, int lo, int hi) => v < lo ? lo : (v > hi ? hi : v);

List<Map<String, Object?>> getActivities() {
  final saved = db.getSetting('offline_activities');
  final acts = saved is List ? [for (final a in saved) if (a is Map) Map<String, Object?>.from(a)] : <Map<String, Object?>>[];
  var changed = false;
  for (final a in acts) {
    if (!idRe.hasMatch(pyStr(pyOr(a['id'], '')))) {
      a['id'] = 'r_${security.tokenHex(3)}';
      changed = true;
    }
    a.putIfAbsent('ready_sec', () => 0);
    a.putIfAbsent('play_sec', () => 0);
  }
  if (changed) db.setSetting('offline_activities', acts);
  return acts;
}

Map<String, Object?>? activityById(Object? aid) {
  for (final a in getActivities()) {
    if (a['id'] == aid) return a;
  }
  return null;
}

/// 오류는 PyValueError(한국어 메시지).
List<Map<String, Object?>> saveActivities(Object? items) {
  final out = <Map<String, Object?>>[];
  for (final it0 in (truthy(items) ? items as List : const [])) {
    final it = it0 as Map;
    final name = clean(it['name'], 30);
    if (name.isEmpty) continue;
    int coins, stars, ready, play;
    try {
      coins = _clampI(pyInt(pyOr(it['coins'], 0)), -maxPerAward, maxPerAward);
      stars = _clampI(pyInt(pyOr(it['stars'], 0)), -maxStars, maxStars);
    } on Exception {
      throw PyValueError('코인·별은 숫자로 입력해 주세요.');
    }
    try {
      ready = _clampI(pyInt(pyOr(it['ready_sec'], 0)), 0, 60);
      play = _clampI(pyInt(pyOr(it['play_sec'], 0)), 0, 3600);
    } on Exception {
      throw PyValueError('시간은 숫자(초)로 입력해 주세요.');
    }
    var aid = pyStr(pyOr(it['id'], ''));
    if (!idRe.hasMatch(aid) || out.any((o) => o['id'] == aid)) aid = 'r_${security.tokenHex(3)}';
    out.add({'id': aid, 'name': name, 'coins': coins, 'stars': stars, 'ready_sec': ready, 'play_sec': play});
  }
  db.setSetting('offline_activities', out.take(100).toList());
  return out;
}

(db.Row, int) _balance(db.Conn c, Object? sid) {
  final st = c.select1('SELECT coins_earned, coins_spent, stars FROM students WHERE id=?', [sid])!;
  return (st, st.i('coins_earned') - st.i('coins_spent') - shop.reservedCoins(c, sid));
}

/// 여러 학생에게 한 번에 지급 → (성공 목록, 오류 목록). 오류는 PyValueError.
(List<int>, List<String>) award(Object? studentIds, Object? coins0, Object? stars0, Object? activity0, Object? memo0, Object? requestKey) {
  final coins = pyInt(coins0), stars = pyInt(stars0);
  if (coins == 0 && stars == 0) throw PyValueError('코인이나 별 중 하나는 0이 아니어야 합니다.');
  if (coins.abs() > maxPerAward || stars.abs() > maxStars) {
    throw PyValueError('한 번에 코인 $maxPerAward, 별 $maxStars까지 지급할 수 있습니다.');
  }
  final c1 = clean(activity0, 30);
  final activity = c1.isNotEmpty ? c1 : '선생님 지급';
  final memo = clean(memo0, 100);
  if (requestKey is! String || requestKey.isEmpty || !keyRe.hasMatch(requestKey)) throw PyValueError('잘못된 요청입니다.');
  final ids = <int>[];
  for (final i in (truthy(studentIds) ? studentIds as List : const [])) {
    final s = pyStr(i);
    if (pyIsDigit(s) && !ids.contains(int.parse(s))) ids.add(int.parse(s));
  }
  if (ids.isEmpty) throw PyValueError('학생을 선택해 주세요.');
  final done = <int>[];
  final errors = <String>[];
  final t = now();
  db.tx((c) {
    for (final sid in ids) {
      final ref = 'award:$requestKey:$sid';
      if (c.select1('SELECT 1 FROM coin_ledger WHERE ref=?', [ref]) != null) {
        done.add(sid);
        continue;
      }
      final row = c.select1('SELECT name FROM students WHERE id=?', [sid]);
      if (row == null) {
        errors.add('학생 #$sid 없음');
        continue;
      }
      final (st, available) = _balance(c, sid);
      if (coins < 0 && available + coins < 0) {
        errors.add('${row['name']}: 회수할 코인이 부족합니다(사용 가능 $available)');
        continue;
      }
      if (stars < 0 && st.i('stars') + stars < 0) {
        errors.add('${row['name']}: 회수할 별이 부족합니다(보유 ${st['stars']})');
        continue;
      }
      c.exec(
          "INSERT INTO coin_ledger(student_id,delta,stars,kind,ref,activity,memo,student_seen,created_at) VALUES(?,?,?,'teacher',?,?,?,0,?)",
          [sid, coins, stars, ref, activity, memo, t]);
      c.exec('UPDATE students SET coins_earned=coins_earned+?, stars=stars+? WHERE id=?', [coins, stars, sid]);
      done.add(sid);
    }
    db.logAdmin('teacher_award', pyDumps({'ids': ids, 'coins': coins, 'stars': stars, 'activity': activity}), c);
  });
  return (done, errors);
}

(bool, String) cancel(int ledgerId) => db.tx((c) {
      final r = c.select1("SELECT * FROM coin_ledger WHERE id=? AND kind='teacher'", [ledgerId]);
      if (r == null) return (false, '지급 기록을 찾을 수 없습니다.');
      if (r.t('cancelled')) return (false, '이미 취소된 지급입니다.');
      if (((r['ref'] as String?) ?? '').startsWith('cancel:')) return (false, '취소 기록은 다시 취소할 수 없습니다.');
      final (st, available) = _balance(c, r['student_id']);
      if (r.i('delta') > 0 && available < r.i('delta')) {
        return (false, '학생이 이미 코인을 사용·예약해서 취소할 수 없습니다(사용 가능 $available).');
      }
      if (r.i('stars') > 0 && st.i('stars') < r.i('stars')) return (false, '학생의 별이 부족해 취소할 수 없습니다.');
      c.exec(
          "INSERT INTO coin_ledger(student_id,delta,stars,kind,ref,activity,memo,student_seen,created_at) VALUES(?,?,?,'teacher',?,?,?,1,?)",
          [r['student_id'], -r.i('delta'), -r.i('stars'), 'cancel:$ledgerId', r['activity'], '지급 취소', now()]);
      c.exec('UPDATE students SET coins_earned=coins_earned-?, stars=stars-? WHERE id=?', [r['delta'], r['stars'], r['student_id']]);
      c.exec('UPDATE coin_ledger SET cancelled=1 WHERE id=?', [ledgerId]);
      db.logAdmin('teacher_award_cancel', '$ledgerId', c);
      return (true, '지급을 취소했습니다.');
    });

List<Map<String, Object?>> history({Object? studentId, int limit = 300}) {
  final has = truthy(studentId);
  final sql = "SELECT l.*, s.name FROM coin_ledger l JOIN students s ON s.id=l.student_id WHERE l.kind='teacher'"
      "${has ? ' AND l.student_id=?' : ''} ORDER BY l.id DESC LIMIT ?";
  return [
    for (final r in db.q(sql, [if (has) studentId, limit]))
      {
        'id': r['id'], 'student_id': r['student_id'], 'name': r['name'], 'coins': r['delta'], 'stars': r['stars'],
        'activity': pyOr(r['activity'], ''), 'memo': pyOr(r['memo'], ''), 'at': r['created_at'],
        'cancelled': r.t('cancelled'), 'is_cancel': ((r['ref'] as String?) ?? '').startsWith('cancel:'),
      }
  ];
}

List<Map<String, Object?>> studentLedger(Object? studentId, {int limit = 200}) {
  final games = {for (final g in db.q('SELECT id, name FROM games')) g['id']: g['name']};
  final out = <Map<String, Object?>>[];
  for (final r in db.q('SELECT * FROM coin_ledger WHERE student_id=? ORDER BY id DESC LIMIT ?', [studentId, limit])) {
    final kind = r['kind'];
    final memo = r['memo'] as String?;
    final memoTail = truthy(memo) ? ' ($memo)' : '';
    String what;
    if (kind == 'game') {
      final gid = ((r['ref'] as String?) ?? '').split(':').first;
      what = '게임: ${games.containsKey(gid) ? games[gid] : '(삭제된 게임)'}';
    } else if (kind == 'bonus') {
      what = '전체 미션 완료 보너스';
    } else if (kind == 'spend') {
      what = '상품 교환';
    } else if (kind == 'duel') {
      what = '${pyOr(r['activity'], '코인 대결')}$memoTail';
    } else {
      what = '선생님: ${pyOr(r['activity'], '')}$memoTail';
    }
    out.add({'id': r['id'], 'kind': kind, 'what': what, 'coins': r['delta'], 'stars': r['stars'], 'at': r['created_at'], 'cancelled': r.t('cancelled')});
  }
  return out;
}
