/// v3.7 숨은 보물 태그 (Python app/treasure.py 전체).
/// 1회 지급·선착순·코인 0·비활성·행사 종료·랭킹 포함 설정. 미션 수·완료율에는 들어가지 않는다.
library;

import 'package:cg_core/cg_core.dart';
import 'package:shelf/shelf.dart' as shelf;

import 'clock.dart';
import 'db.dart' as db;
import 'event_state.dart' as event_state;
import 'helpers.dart';
import 'security.dart' as security;
import 'student_web.dart' as student_web;
import 'web.dart';

const kind = 'TREASURE';
const Map<String, int> limits = {'name': 30, 'emoji': 8, 'found_msg': 40, 'hint': 60};
const int maxBonus = 500;
const int maxFirstCome = 10000;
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

// ---------------------------------------------------------------- 입력 정리

String _clean(Object? v, String key) {
  if (v == null) return '';
  final s = dropControl(pyStr(v).replaceAll('\r', '').replaceAll('\n', ' ')).trim();
  return pyLeft(s, limits[key]!);
}

int _int(Object? v, int lo, int hi, [int dflt = 0]) {
  final x = tryInt(v);
  if (x == null) return dflt;
  return x < lo ? lo : (x > hi ? hi : x);
}

/// 받침 있으면 pair[0](을/은), 없으면 pair[1](를/는). 한글이 아니면 pair[0].
String _josa(Object? word, String pair) {
  final w = pyStr(word ?? '').trim();
  final runes = w.runes.toList();
  final ch = runes.isEmpty ? 0x20 : runes.last;
  if (ch >= 0xAC00 && ch <= 0xD7A3) return (ch - 0xAC00) % 28 != 0 ? pair[0] : pair[1];
  return pair[0];
}

/// 축하 문구. 코인 0 이면 '+0코인'을 붙이지 않는다.
String headline(Object? name, Object? coins) {
  final s = "🎉 숨은 보물 '${pyStr(name)}'${_josa(name, '을를')} 찾았어요!";
  return s + ((coins is num && coins > 0) ? ' +$coins코인' : '');
}

/// 지도용: 찾은 보물 수 / 운영 중(활성) 보물 수 + 힌트(표시 켠 보물만).
Map<String, Object?> studentSummary(Object? studentId) {
  final rows = db.q(
      'SELECT t.code, t.name, r.emoji, r.hint, r.show_hint, f.found_at FROM tags t '
      'LEFT JOIN treasures r ON r.tag_code=t.code '
      'LEFT JOIN treasure_finds f ON f.tag_code=t.code AND f.student_id=? '
      'WHERE t.kind=? AND t.active=1 ORDER BY t.code',
      [studentId, kind]);
  final hints = <Map<String, Object?>>[];
  for (final r in rows) {
    if (r.t('show_hint') && pyStr(pyOr(r['hint'], '')).trim().isNotEmpty) {
      final found = r['found_at'] != null;
      hints.add({'emoji': pyOr(r['emoji'], '🎁'), 'hint': r['hint'], 'found': found, 'name': found ? r['name'] : ''});
    }
  }
  return {'total': rows.length, 'found': rows.where((r) => r['found_at'] != null).length, 'hints': hints};
}

Map<String, Object?> _fields(Map<String, Object?> b) {
  final out = <String, Object?>{};
  if (b.containsKey('emoji')) out['emoji'] = pyOr(_clean(b['emoji'], 'emoji'), '🎁');
  if (b.containsKey('found_msg')) out['found_msg'] = _clean(b['found_msg'], 'found_msg');
  if (b.containsKey('bonus_coins')) out['bonus_coins'] = _int(b['bonus_coins'], 0, maxBonus);
  if (b.containsKey('first_come')) out['first_come'] = _int(b['first_come'], 0, maxFirstCome);
  if (b.containsKey('hint')) out['hint'] = _clean(b['hint'], 'hint');
  for (final k in const ['show_hint', 'print_qr']) {
    if (b.containsKey(k)) out[k] = truthy(b[k]) ? 1 : 0;
  }
  return out;
}

String? _tooLong(Map<String, Object?> b) {
  for (final k in const ['found_msg', 'hint', 'name', 'emoji']) {
    if (b.containsKey(k) && b[k] != null && pyLen(pyStr(b[k]).trim()) > limits[k]!) {
      return {
        'found_msg': '발견 문구는 ${limits['found_msg']}자 이하로 입력해 주세요.',
        'hint': '힌트는 ${limits['hint']}자 이하로 입력해 주세요.',
        'name': '보물 이름은 ${limits['name']}자 이하로 입력해 주세요.',
        'emoji': '이모지는 짧게 입력해 주세요.',
      }[k];
    }
  }
  return null;
}

final _codeRe = RegExp(r'^[A-Z0-9_\-]{1,24}$');

/// Python repr 비슷하게 (admin_log 기록용).
String _logRepr(Map<String, Object?> m) => '{${[for (final e in m.entries) "'${e.key}': ${pyRepr(e.value)}"].join(', ')}}';

/// 보물 태그 만들기/수정. (ok, 메시지)
(bool, String) save(Object? code0, Map<String, Object?> b, {bool create = false}) {
  final msg = _tooLong(b);
  if (msg != null) return (false, msg);
  final code = pyStr(pyOr(code0, '')).trim().toUpperCase();
  if (!_codeRe.hasMatch(code)) return (false, '태그 관리 코드는 영문 대문자·숫자·_·- 1~24자입니다 (예: GIFT01).');
  final t0 = now();
  return db.tx((c) {
    final t = c.select1('SELECT * FROM tags WHERE code=?', [code]);
    if (create) {
      final name = pyOr(_clean(b['name'], 'name'), code);
      if (t != null && t['kind'] != 'NEW') return (false, '이미 있는 태그 코드입니다.');
      if (t != null) {
        // 관리자 휴대폰으로 만든 미지정(NEW) 카드 → 보물로 지정 (카드 재기록 불필요)
        c.exec('UPDATE tags SET kind=?, name=?, game_id=NULL WHERE code=?', [kind, name, code]);
      } else {
        c.exec('INSERT INTO tags(code,name,kind,location,active,token,created_at) VALUES(?,?,?,?,1,?,?)',
            [code, name, kind, _clean(b['location'], 'name'), security.tokenUrlsafe(6), t0]);
      }
    } else if (t == null || t['kind'] != kind) {
      return (false, '보물 태그를 찾을 수 없습니다.');
    }
    final f = _fields(b);
    if (c.select1('SELECT 1 FROM treasures WHERE tag_code=?', [code]) == null) {
      c.exec('INSERT INTO treasures(tag_code,created_at,updated_at) VALUES(?,?,?)', [code, t0, t0]);
    }
    if (f.isNotEmpty) {
      c.exec('UPDATE treasures SET ${f.keys.map((k) => '$k=?').join(',')}, updated_at=? WHERE tag_code=?', [...f.values, t0, code]);
    }
    final tsets = <String, Object?>{};
    if (!create && b.containsKey('name')) tsets['name'] = pyOr(_clean(b['name'], 'name'), code);
    if (!create && b.containsKey('location')) tsets['location'] = _clean(b['location'], 'name');
    if (b.containsKey('active')) tsets['active'] = truthy(b['active']) ? 1 : 0;
    if (tsets.isNotEmpty) {
      c.exec('UPDATE tags SET ${tsets.keys.map((k) => '$k=?').join(',')} WHERE code=?', [...tsets.values, code]);
    }
    db.logAdmin(create ? 'treasure_create' : 'treasure_update', '$code: ${_logRepr({...f, ...tsets})}', c);
    return (true, create ? '보물 태그를 만들었습니다.' : '저장했습니다.');
  });
}

void setInRanking(bool on) {
  db.tx((c) {
    db.setSetting(settingRank, on, c);
    db.logAdmin('treasure_in_ranking', on ? 'on' : 'off', c);
  });
}

// ---------------------------------------------------------------- 라우트

final _alnumRe = RegExp(r'^[\p{L}\p{N}]+$', unicode: true);

void register(App app) {
  app.get('/treasure/<code>', (req) {
    final st = currentStudent(req);
    final code = req.params['code']!.toUpperCase();
    if (st == null) {
      final plain = code.replaceAll('_', '').replaceAll('-', '');
      return redirect(_alnumRe.hasMatch(plain) ? '/login?next=/t/$code' : '/login');
    }
    final tag = db.q1('SELECT * FROM tags WHERE code=? AND kind=?', [code, kind]);
    final f = tag != null ? db.q1('SELECT * FROM treasure_finds WHERE student_id=? AND tag_code=?', [st['id'], code]) : null;
    if (tag == null || f == null) return messagePage('아직 찾지 못한 보물이에요', '숨은 보물 태그를 찾아 스마트폰을 대 보세요!');
    final cfg = configOf(code);
    final fresh = req.arg('new') == '1';
    final summ = studentSummary(st['id']);
    final foundMsg = pyStr(pyOr(cfg['found_msg'], ''));
    final vars = <String, Object?>{
      'emoji': pyOr(cfg['emoji'], '🎁'),
      'title': fresh ? headline(tag['name'], f['coins']) : msgAlready,
      'sub': fresh ? foundMsg : "숨은 보물 '${tag['name']}'${_josa(tag['name'], '은는')} 이미 찾았어요. 다른 보물도 찾아보세요!",
      'note': (!fresh && foundMsg.isNotEmpty) ? foundMsg : '',
      'progress': truthy(summ['total']) ? '찾은 보물 ${summ['found']}/${summ['total']}' : '',
      'state': fresh ? 'new' : 'already',
    };
    // v4 학생 웹: 같은 글(일반 텍스트)을 해시 화면 주소로 넘긴다 (ROUTES.md)
    if (student_web.enabled) {
      return redirect(student_web.routeRedirect('/treasure', {
        for (final k in const ['state', 'emoji', 'title', 'sub', 'note', 'progress']) k: pyStr(vars[k]),
      })).change(headers: {'cache-control': 'no-store'});
    }
    return page('treasure.html', vars: vars);
  });

  app.get('/api/treasures/summary', studentRequired((req, st) => jsonResponse({...studentSummary(st['id']), 'ok': true})));

  app.get('/api/admin/treasures', adminRequired((req) => jsonResponse({
        'ok': true, 'treasures': adminRows(), 'in_ranking': inRanking(),
        'limits': {'found_msg': limits['found_msg'], 'hint': limits['hint'], 'name': limits['name'], 'max_bonus': maxBonus},
        'token_in_url': truthy(db.getSetting('tag_token_in_url', false)),
        'qr_enabled': truthy(db.getSetting('qr_enabled', true)),
        'new_cards': [for (final r in db.q("SELECT code FROM tags WHERE kind='NEW' ORDER BY code")) r['code']],
      })));

  app.post('/api/admin/treasures', adminRequired((req) {
    final b = req.body();
    final (good, msg) = save(b['code'], b, create: true);
    return good ? jsonResponse({'ok': true, 'message': msg}) : err(msg);
  }));

  app.post('/api/admin/treasures/settings', adminRequired((req) {
    final b = req.body();
    if (b.containsKey('in_ranking')) setInRanking(truthy(b['in_ranking']));
    return jsonResponse({
      'ok': true, 'in_ranking': inRanking(),
      'message': '저장했습니다. 랭킹 점수가 바로 다시 계산됩니다(이미 받은 보물 코인 포함). 확정된 최종 순위는 [최종 순위 다시 계산] 때만 바뀝니다.',
    });
  }));

  app.post('/api/admin/treasures/<code>', adminRequired((req) {
    final (good, msg) = save(req.params['code'], req.body());
    return good ? jsonResponse({'ok': true, 'message': msg}) : err(msg);
  }));
}
