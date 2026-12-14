/// v3.7 숨은 보물 태그 (Python app/treasure.py 중 스키마·랭킹 점수·발견 처리·관리 목록).
/// 관리 라우트(/api/admin/treasures …)와 /treasure/<code> 화면은 아직 옮기지 않았다(PORTING.md 참고).
library;

import 'package:cg_core/cg_core.dart';
import 'package:shelf/shelf.dart' as shelf;

import 'clock.dart';
import 'db.dart' as db;
import 'event_state.dart' as event_state;
import 'web.dart';

const kind = 'TREASURE';
const settingRank = 'treasure_in_ranking';
const msgAlready = '이미 찾은 보물이에요';
const msgExhausted = '아쉽게도 보물이 모두 발견됐어요';
const msgInactive = '현재 운영하지 않는 미션입니다';
const msgEnded = '행사가 끝나서 보물 코인은 받을 수 없어요';

const schema = '''
CREATE TABLE IF NOT EXISTS treasures (
  tag_code TEXT PRIMARY KEY,
  emoji TEXT NOT NULL DEFAULT '🎁',
  found_msg TEXT NOT NULL DEFAULT '',
  bonus_coins INTEGER NOT NULL DEFAULT 0,
  first_come INTEGER NOT NULL DEFAULT 0,      -- 0 = 제한 없음
  hint TEXT NOT NULL DEFAULT '',
  show_hint INTEGER NOT NULL DEFAULT 0,       -- 지도에 힌트 표시
  print_qr INTEGER NOT NULL DEFAULT 0,        -- 안내 카드에 QR 포함(기본 NFC 전용)
  created_at REAL NOT NULL,
  updated_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS treasure_finds (
  student_id INTEGER NOT NULL,
  tag_code TEXT NOT NULL,
  coins INTEGER NOT NULL DEFAULT 0,
  found_at REAL NOT NULL,
  ledger_id INTEGER,
  PRIMARY KEY (student_id, tag_code)
);
CREATE INDEX IF NOT EXISTS ix_tf_tag ON treasure_finds(tag_code);
''';

void ensureSchema() {
  final conn = db.connect();
  conn.script(schema);
  final cols = [for (final r in conn.select('PRAGMA table_info(students)')) r['name']];
  if (!cols.contains('treasure_coins')) {
    conn.exec('ALTER TABLE students ADD COLUMN treasure_coins INTEGER NOT NULL DEFAULT 0');
  }
  if (!db.hasSetting(settingRank)) db.setSetting(settingRank, true);
}

bool inRanking() => truthy(db.getSetting(settingRank, true));

/// 랭킹 점수 SQL 식 (students 표 기준).
String scoreSql() => inRanking() ? 'coins_earned' : '(coins_earned-treasure_coins)';

/// 학생 행 → 랭킹 점수.
int scoreOf(db.Row st) {
  final earned = st.i('coins_earned');
  if (inRanking()) return earned;
  if (st.has('treasure_coins')) return earned - st.i('treasure_coins');
  final r = db.q1('SELECT treasure_coins FROM students WHERE id=?', [st['id']]);
  return earned - (r == null ? 0 : r.i('treasure_coins'));
}

Map<String, Object?> configOf(String code, [db.Conn? conn]) {
  final c = conn ?? db.connect();
  final r = c.select1('SELECT * FROM treasures WHERE tag_code=?', [code]);
  if (r != null) return r.toMap();
  return {'tag_code': code, 'emoji': '🎁', 'found_msg': '', 'bonus_coins': 0, 'first_come': 0, 'hint': '', 'show_hint': 0, 'print_qr': 0};
}

/// ('found'|'already'|'exhausted'|'inactive'|'ended', info)
(String, Map<String, Object?>?) claim(int studentId, String code) => db.tx((c) {
      final tag = c.select1('SELECT * FROM tags WHERE code=? AND kind=?', [code, kind]);
      if (tag == null || !tag.t('active')) return ('inactive', null);
      final cfg = configOf(code, c);
      final info = <String, Object?>{
        'code': code,
        'name': tag['name'],
        'emoji': pyOr(cfg['emoji'], '🎁'),
        'found_msg': pyOr(cfg['found_msg'], ''),
        'coins': 0,
      };
      final prev = c.select1('SELECT * FROM treasure_finds WHERE student_id=? AND tag_code=?', [studentId, code]);
      if (prev != null) {
        info['coins'] = prev['coins'];
        info['found_at'] = prev['found_at'];
        return ('already', info);
      }
      if (event_state.isEnded()) return ('ended', info);
      final limit = pyInt(pyOr(cfg['first_come'], 0));
      if (limit > 0) {
        final n = c.scalarInt('SELECT COUNT(*) FROM treasure_finds WHERE tag_code=?', [code]);
        if (n >= limit) return ('exhausted', info);
      }
      var coins = pyInt(pyOr(cfg['bonus_coins'], 0));
      coins = coins >= 1 ? coins : 0;
      final t = now();
      c.exec('INSERT INTO treasure_finds(student_id,tag_code,coins,found_at) VALUES(?,?,?,?)', [studentId, code, coins, t]);
      if (coins != 0) {
        final cur = c.exec(
            "INSERT INTO coin_ledger(student_id,delta,kind,ref,memo,activity,created_at) VALUES(?,?,'treasure',?,?,?,?)",
            [studentId, coins, 'treasure:$code', '숨은 보물', tag['name'], t]);
        c.exec('UPDATE treasure_finds SET ledger_id=? WHERE student_id=? AND tag_code=?', [cur.lastRowId, studentId, code]);
        c.exec('UPDATE students SET coins_earned=coins_earned+?, treasure_coins=treasure_coins+? WHERE id=?', [coins, coins, studentId]);
      }
      info['coins'] = coins;
      info['found_at'] = t;
      return ('found', info);
    });

List<Map<String, Object?>> adminRows() {
  final out = <Map<String, Object?>>[];
  final counts = {
    for (final r in db.q('SELECT tag_code, COUNT(*) AS n, COALESCE(SUM(coins),0) AS coins FROM treasure_finds GROUP BY tag_code'))
      r['tag_code']: r
  };
  for (final t in db.q('SELECT * FROM tags WHERE kind=? ORDER BY code', [kind])) {
    final cfg = configOf(t['code'] as String);
    final cnt = counts[t['code']];
    final found = cnt == null ? 0 : cnt.i('n');
    final limit = pyInt(pyOr(cfg['first_come'], 0));
    out.add({
      'code': t['code'], 'name': t['name'], 'active': t.t('active'), 'location': t['location'],
      'emoji': cfg['emoji'], 'found_msg': cfg['found_msg'], 'bonus_coins': cfg['bonus_coins'],
      'first_come': limit, 'hint': cfg['hint'], 'show_hint': truthy(cfg['show_hint']),
      'print_qr': truthy(cfg['print_qr']), 'found': found, 'coins_paid': cnt == null ? 0 : cnt['coins'],
      'remaining': limit > 0 ? (limit - found < 0 ? 0 : limit - found) : null,
      'access_count': t['access_count'], 'require_token': t.t('require_token'),
    });
  }
  return out;
}

List<Map<String, Object?>> dashboardRows() => [
      for (final r in adminRows())
        {
          'code': r['code'], 'name': r['name'], 'emoji': r['emoji'], 'active': r['active'], 'found': r['found'],
          'first_come': r['first_come'], 'remaining': r['remaining'], 'bonus_coins': r['bonus_coins'],
        }
    ];

/// 인쇄 카드용 (제목, 안내 문구, QR 포함 여부, 표시 띠).
(String, String, bool, String) printParts(db.Row t, bool qrGlobal) {
  final cfg = configOf(t['code'] as String);
  final title = '${pyOr(cfg['emoji'], '🎁')} ${t['name']}';
  return (title, '숨은 보물! 여기에 스마트폰을 대 보세요', qrGlobal && truthy(cfg['print_qr']), '🎁 보물 태그');
}

/// 태그 접속 처리 (server.tag_entry 에서 호출).
shelf.Response handleScan(db.Row tag, db.Row? st, bool admin, String nxt,
    shelf.Response Function(String title, String body, {String link, String linkText}) messagePage) {
  if (admin && st == null) {
    final cfg = configOf(tag['code'] as String);
    return messagePage('✅ 카드 확인: ${tag['code']}',
        '연결: 숨은 보물 ${pyOr(cfg['emoji'], '🎁')} ${tag['name']}. 학생 휴대폰으로 찍으면 보물 발견 화면이 열려요. 설정은 관리자 컴퓨터 > NFC 태그 관리 > 숨은 보물에서 해요.',
        link: '/teacher?tab=cards', linkText: '카드 등록 화면으로');
  }
  if (st == null) return redirect('/login?next=$nxt');
  final (status, _) = claim(st.i('id'), tag['code'] as String);
  switch (status) {
    case 'found':
      return redirect('/treasure/${tag['code']}?new=1');
    case 'already':
      return redirect('/treasure/${tag['code']}');
    case 'exhausted':
      return messagePage(msgExhausted, '다른 숨은 보물도 찾아보세요!');
    case 'ended':
      return messagePage(msgEnded, '선물 상점에서 모은 코인으로 선물을 교환하세요.', link: '/shop', linkText: '선물 상점 가기');
  }
  return messagePage(msgInactive, '다른 미션 태그를 찾아보세요!');
}
