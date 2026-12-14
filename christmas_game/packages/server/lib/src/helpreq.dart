/// v3.7 🙋 선생님 도와주세요 (Python app/helpreq.py 전체).
///
/// - 학생(로그인 세션 필수)이 이유를 골라 보낸다. 마지막으로 찍은 태그의 위치·시각, 요청 화면, 요청 시각을 저장.
/// - 학생 1명당 열린 요청(open·going)은 1건. 해결 후 1분 동안은 새 요청 불가.
/// - 선생님 [가는 중] → 학생 화면 "선생님이 오고 있어요" (주기 조회 응답의 xnotice.help, notice_feed.dart).
/// - 해결된 요청은 기록으로 남긴다(자동 삭제 없음).
library;

import 'package:cg_core/cg_core.dart';

import 'clock.dart' as clock;
import 'db.dart' as db;
import 'helpers.dart';
import 'web.dart';

const List<(String, String)> reasons = [
  ('tag', '태그가 안 돼요'),
  ('game', '게임이 안 돼요'),
  ('login', '로그인·비밀번호'),
  ('gift', '선물 교환'),
  ('other', '기타'),
];
final Map<String, String> reasonLabel = {for (final (k, v) in reasons) k: v};
const Map<String, String> screens = {
  'map': '미션 지도', 'intro': '게임 소개', 'result': '게임 결과', 'pause': '게임 일시정지', 'shop': '선물 상점',
  'me': '내 정보', 'ranking': '랭킹', 'other': '기타 화면',
};
const int cooldownSec = 60;
const int resolvedShowSec = 600; // 해결 뒤 이 시간 동안은 학생 화면에 '해결됨' 상태를 알려 준다

const schema = '''
CREATE TABLE IF NOT EXISTS help_requests (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  student_id INTEGER NOT NULL,
  name TEXT NOT NULL,
  grade TEXT NOT NULL DEFAULT '',
  reason TEXT NOT NULL,
  screen TEXT NOT NULL DEFAULT '',
  tag_code TEXT,
  tag_name TEXT NOT NULL DEFAULT '',
  tag_location TEXT NOT NULL DEFAULT '',
  tag_at REAL,
  status TEXT NOT NULL DEFAULT 'open',      -- open | going | resolved
  created_at REAL NOT NULL,
  going_at REAL,
  resolved_at REAL
);
CREATE INDEX IF NOT EXISTS idx_help_requests_student ON help_requests(student_id, id);
CREATE INDEX IF NOT EXISTS idx_help_requests_status ON help_requests(status, id);
''';

double now() => clock.now();

void ensureSchema() => db.connect().script(schema);

class HelpError implements Exception {
  final String message;
  final int status;
  final Map<String, Object?> extra;
  HelpError(this.message, [this.status = 400, this.extra = const {}]);
  @override
  String toString() => message;
}

Map<String, Object?>? lastTag(Object? studentId, [db.Conn? conn]) {
  final r = (conn ?? db.connect()).select1(
      'SELECT v.tag_code, v.last_at, t.name, t.location FROM tag_visits v LEFT JOIN tags t ON t.code=v.tag_code '
      'WHERE v.student_id=? ORDER BY v.last_at DESC LIMIT 1',
      [studentId]);
  if (r == null) return null;
  return {'code': r['tag_code'], 'at': r['last_at'], 'name': pyOr(r['name'], ''), 'location': pyOr(r['location'], '')};
}

Map<String, Object?> _row(db.Row r) {
  final screen = r['screen'];
  return {
    'id': r['id'], 'student_id': r['student_id'], 'name': r['name'], 'grade': r['grade'], 'reason': r['reason'],
    'reason_label': reasonLabel[r['reason']] ?? r['reason'], 'screen': screen,
    'screen_label': screens[screen] ?? pyOr(screen, '-'),
    'tag_code': r['tag_code'], 'tag_name': r['tag_name'], 'tag_location': r['tag_location'], 'tag_at': r['tag_at'],
    'status': r['status'], 'created_at': r['created_at'], 'going_at': r['going_at'], 'resolved_at': r['resolved_at'],
  };
}

Map<String, Object?> create(db.Row st, Object? reason, Object? screen) {
  final rs = pyStr(pyOr(reason, ''));
  if (!reasonLabel.containsKey(rs)) throw HelpError('도움이 필요한 이유를 골라 주세요.');
  var sc = pyStr(pyOr(screen, ''));
  if (!screens.containsKey(sc)) sc = 'other';
  final at = now();
  final row = db.tx((c) {
    final open = c.select1("SELECT * FROM help_requests WHERE student_id=? AND status IN ('open','going') ORDER BY id DESC LIMIT 1",
        [st['id']]);
    if (open != null) {
      throw HelpError('이미 선생님께 알렸어요. 지금 있는 곳에서 기다려 주세요.', 409, {'help': studentView(_row(open), at)});
    }
    final last = c.select1(
        "SELECT resolved_at FROM help_requests WHERE student_id=? AND status='resolved' ORDER BY resolved_at DESC LIMIT 1", [st['id']]);
    final ra = last?['resolved_at'] as num?;
    if (ra != null && ra != 0 && at - ra < cooldownSec) {
      final wait = (cooldownSec - (at - ra)).truncate() + 1;
      throw HelpError('조금 전에 선생님이 도와주셨어요. $wait초 뒤에 다시 부를 수 있어요.', 429, {'retry_after': wait});
    }
    final tag = lastTag(st['id'], c);
    final cur = c.exec(
        'INSERT INTO help_requests(student_id,name,grade,reason,screen,tag_code,tag_name,tag_location,tag_at,status,created_at) '
        "VALUES(?,?,?,?,?,?,?,?,?, 'open', ?)",
        [
          st['id'], st['name'], pyOr(st['grade'], ''), rs, sc, tag?['code'], tag?['name'] ?? '', tag?['location'] ?? '',
          tag?['at'], at,
        ]);
    return c.select1('SELECT * FROM help_requests WHERE id=?', [cur.lastRowId])!;
  });
  return _row(row);
}

Map<String, Object?> studentView(Map<String, Object?> r, [double? at]) => {
      'id': r['id'], 'status': r['status'], 'reason': r['reason'], 'reason_label': r['reason_label'],
      'created_at': r['created_at'], 'going_at': r['going_at'], 'resolved_at': r['resolved_at'],
    };

/// 학생 화면용 현재 상태: 열린 요청(open/going) 또는 최근 해결(resolved), 없으면 null.
Map<String, Object?>? forStudent(db.Row st) {
  final r = db.q1('SELECT * FROM help_requests WHERE student_id=? ORDER BY id DESC LIMIT 1', [st['id']]);
  if (r == null) return null;
  final at = now();
  final ra = r['resolved_at'] as num?;
  if (r['status'] == 'resolved' && (ra == null || ra == 0 || at - ra > resolvedShowSec)) return null;
  final v = studentView(_row(r), at);
  if (r['status'] == 'resolved') {
    final left = (cooldownSec - (at - (ra ?? at))).truncate();
    v['cooldown_left'] = left < 0 ? 0 : left;
  }
  return v;
}

Map<String, Object?> setStatus(int rid, String action) {
  final at = now();
  final row = db.tx((c) {
    final r = c.select1('SELECT * FROM help_requests WHERE id=?', [rid]);
    if (r == null) throw HelpError('도움 요청을 찾을 수 없습니다.', 404);
    if (action == 'going') {
      if (r['status'] == 'resolved') throw HelpError('이미 해결된 요청입니다.');
      if (r['status'] == 'open') c.exec("UPDATE help_requests SET status='going', going_at=? WHERE id=?", [at, rid]);
    } else if (action == 'resolve') {
      if (r['status'] != 'resolved') c.exec("UPDATE help_requests SET status='resolved', resolved_at=? WHERE id=?", [at, rid]);
    } else {
      throw HelpError('알 수 없는 동작입니다.');
    }
    db.logAdmin('helpreq_$action', '#$rid ${r['name']}', c);
    return c.select1('SELECT * FROM help_requests WHERE id=?', [rid])!;
  });
  return _row(row);
}

Map<String, Object?> adminList([int historyLimit = 50]) {
  final open = [for (final r in db.q("SELECT * FROM help_requests WHERE status IN ('open','going') ORDER BY id ASC")) _row(r)];
  final hist = [
    for (final r in db.q("SELECT * FROM help_requests WHERE status='resolved' ORDER BY resolved_at DESC LIMIT ?", [historyLimit]))
      _row(r)
  ];
  final mx = pyOr(db.q1('SELECT MAX(id) AS m FROM help_requests')!['m'], 0);
  return {'open': open, 'history': hist, 'open_count': open.length, 'latest_id': mx, 'now': now()};
}

// ---------------------------------------------------------------- 라우트

void register(App app) {
  app.post('/api/help_request', studentRequired((req, st) {
    final b = req.body();
    final Map<String, Object?> r;
    try {
      r = create(st, b['reason'], b['screen']);
    } on HelpError catch (e) {
      return err(e.message, e.status, e.extra);
    }
    return jsonResponse({'ok': true, 'message': '선생님께 알렸어요. 지금 있는 곳에서 기다려 주세요', 'help': studentView(r)});
  }));

  app.get('/api/admin/helpreq', adminRequired((req) {
    final brief = req.arg('brief') == '1';
    final d = adminList(brief ? 10 : 50);
    if (brief) d['history'] = <Object?>[];
    return jsonResponse({
      ...d,
      'ok': true,
      'reasons': [for (final (k, v) in reasons) {'key': k, 'label': v}],
    });
  }));

  app.post('/api/admin/helpreq/<int:rid>', adminRequired((req) {
    final Map<String, Object?> r;
    try {
      r = setStatus(int.parse(req.params['rid']!), pyStr(pyOr(req.body()['action'], '')));
    } on HelpError catch (e) {
      return err(e.message, e.status);
    }
    return jsonResponse({
      'ok': true, 'request': r,
      'message': r['status'] == 'going' ? "학생 화면에 '선생님이 오고 있어요'가 표시됩니다." : '해결로 표시했습니다.',
    });
  }));
}
