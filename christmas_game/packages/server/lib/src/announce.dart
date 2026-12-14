/// v3.7 전체 공지 (Python app/announce.py 전체).
///
/// - 공지: 글 60자 이내(일반 텍스트), 대상(전체 / 학년대 1개 — settings.rank_groups), 게시 시간(내릴 때까지 / 1분 / 5분), 중요도.
/// - 빠른 공지 문구는 데이터(settings.announce_quick, 기본값 seed/announce_quick.json).
/// - 학생에게는 새 요청을 만들지 않는다. 이미 있는 주기 조회 응답에 "xnotice" 를 덧붙인다(notice_feed.dart).
/// - 게시 기록은 지우지 않는다([공지 내리기]는 cleared_at 만 기록).
library;

import 'dart:convert';
import 'dart:io';

import 'package:cg_core/cg_core.dart';
import 'package:path/path.dart' as p;

import 'clock.dart' as clock;
import 'config.dart';
import 'db.dart' as db;
import 'helpers.dart';
import 'rank_groups.dart' as rank_groups;
import 'web.dart';

const int textMax = 60;
const int quickMax = 8;
const List<int> durations = [0, 60, 300]; // 0 = 내릴 때까지
const settingQuick = 'announce_quick';

const schema = '''
CREATE TABLE IF NOT EXISTS announcements (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  text TEXT NOT NULL,
  target TEXT NOT NULL DEFAULT 'all',          -- all | 학년대 key (settings.rank_groups)
  target_name TEXT NOT NULL DEFAULT '전체',     -- 보낼 때의 학년대 이름(기록용)
  important INTEGER NOT NULL DEFAULT 0,
  duration_sec INTEGER NOT NULL DEFAULT 0,      -- 0 = 내릴 때까지
  created_at REAL NOT NULL,
  expires_at REAL,
  cleared_at REAL
);
CREATE INDEX IF NOT EXISTS idx_announcements_live ON announcements(cleared_at, expires_at);
''';

double now() => clock.now();

void ensureSchema() => db.connect().script(schema);

final _ws = RegExp(r'\s+');

/// 제어 문자 제거·한 줄 정리. (정리된 글, 너무 긴지). HTML 은 그대로 '글자'로 저장(화면은 textContent).
(String, bool) cleanText(Object? s, [int limit = textMax]) {
  final raw = pyStr(pyOr(s, ''));
  final sb = StringBuffer();
  for (final r in raw.runes) {
    sb.writeCharCode(r < 0x20 ? 0x20 : r);
  }
  final t = sb.toString().replaceAll(_ws, ' ').trim();
  return (pyLeft(t, limit), pyLen(t) > limit);
}

// ---------------------------------------------------------------- 빠른 공지 문구 (데이터)

List<String> defaultQuick() {
  List items;
  try {
    final d = jsonDecode(File(p.join(Config.instance.seedDir, 'announce_quick.json')).readAsStringSync());
    items = (d is Map && d['items'] is List) ? d['items'] as List : const [];
  } catch (_) {
    items = const [];
  }
  final out = [for (final x in items) cleanText(x).$1]..removeWhere((t) => t.isEmpty);
  return out.length > quickMax ? out.sublist(0, quickMax) : out;
}

List<String> quickTexts() {
  final v = db.getSetting(settingQuick);
  if (v is! List) return defaultQuick();
  final out = [for (final x in v) cleanText(x).$1]..removeWhere((t) => t.isEmpty);
  return out.length > quickMax ? out.sublist(0, quickMax) : out;
}

List<String> saveQuick(Object? texts) {
  if (texts is! List) throw PyValueError('형식이 올바르지 않습니다.');
  final out = <String>[];
  for (final x in texts) {
    final (t, cut) = cleanText(x);
    if (cut) throw PyValueError('빠른 공지 문구는 $textMax자 이내로 써 주세요: ${pyLeft(t, 20)}…');
    if (t.isNotEmpty && !out.contains(t)) out.add(t);
  }
  if (out.length > quickMax) throw PyValueError('빠른 공지 문구는 $quickMax개까지 저장할 수 있습니다.');
  db.setSetting(settingQuick, out);
  return out;
}

// ---------------------------------------------------------------- 공지

List<Map<String, Object?>> _bands() => rank_groups.getGroups();

Map<String, Object?> _row(db.Row r, [double? at]) {
  at ??= now();
  final exp = r['expires_at'] as num?;
  final live = r['cleared_at'] == null && (exp == null || exp > at);
  int? remaining;
  if (live && exp != null && exp != 0) {
    final v = (exp - at).truncate();
    remaining = v < 0 ? 0 : v;
  }
  return {
    'id': r['id'], 'text': r['text'], 'target': r['target'], 'target_name': r['target_name'],
    'important': r.t('important'), 'duration_sec': r['duration_sec'], 'created_at': r['created_at'],
    'expires_at': r['expires_at'], 'cleared_at': r['cleared_at'], 'live': live, 'remaining_sec': remaining,
  };
}

Map<String, Object?>? send(Object? text, {Object? target = 'all', Object? duration = 0, bool important = false}) {
  final (t, cut) = cleanText(text);
  if (t.isEmpty) throw PyValueError('공지 내용을 입력하세요.');
  if (cut) throw PyValueError('공지는 $textMax자 이내로 써 주세요.');
  int dur;
  try {
    dur = pyInt(pyOr(duration, 0));
  } on PyValueError {
    dur = -1;
  } on PyTypeError {
    dur = -1;
  }
  if (!durations.contains(dur)) throw PyValueError('게시 시간은 내릴 때까지 / 1분 / 5분 중에서 고르세요.');
  final tgt = pyStr(pyOr(target, 'all'));
  String name;
  if (tgt == 'all') {
    name = '전체';
  } else {
    final g = _bands().where((x) => x['key'] == tgt).firstOrNull;
    if (g == null) throw PyValueError('대상 학년대를 찾을 수 없습니다.');
    name = g['name'] as String;
  }
  final at = now();
  final aid = db.tx((c) {
    final cur = c.exec(
        'INSERT INTO announcements(text,target,target_name,important,duration_sec,created_at,expires_at) VALUES(?,?,?,?,?,?,?)',
        [t, tgt, name, important ? 1 : 0, dur, at, dur != 0 ? at + dur : null]);
    db.logAdmin('announce', '#${cur.lastRowId} [$name] $t', c);
    return cur.lastRowId;
  });
  return get(aid);
}

Map<String, Object?>? get(Object? aid) {
  final r = db.q1('SELECT * FROM announcements WHERE id=?', [aid]);
  return r == null ? null : _row(r);
}

/// [공지 내리기]. aid 가 없으면 게시 중인 공지 모두. 기록은 남긴다. 내린 개수.
int clear([int? aid]) {
  final at = now();
  return db.tx((c) {
    int n;
    if (aid != null && aid != 0) {
      n = c.exec('UPDATE announcements SET cleared_at=? WHERE id=? AND cleared_at IS NULL', [at, aid]).changes;
    } else {
      n = c.exec('UPDATE announcements SET cleared_at=? WHERE cleared_at IS NULL AND (expires_at IS NULL OR expires_at>?)', [at, at])
          .changes;
    }
    db.logAdmin('announce_clear', (aid != null && aid != 0) ? '$aid' : 'all', c);
    return n;
  });
}

List<Map<String, Object?>> live() {
  final at = now();
  return [
    for (final r in db.q(
        'SELECT * FROM announcements WHERE cleared_at IS NULL AND (expires_at IS NULL OR expires_at>?) ORDER BY id DESC LIMIT 20', [at]))
      _row(r, at)
  ];
}

List<Map<String, Object?>> history([int limit = 50]) {
  final at = now();
  return [for (final r in db.q('SELECT * FROM announcements ORDER BY id DESC LIMIT ?', [limit])) _row(r, at)];
}

Map<String, Object?> public(Map<String, Object?> a) => {
      'id': a['id'], 'text': a['text'], 'important': a['important'], 'target_name': a['target_name'],
      'target': a['target'], 'created_at': a['created_at'],
    };

/// 학생에게 보일 공지 1개(가장 최근). 대상: 전체 또는 학생의 현재 학년이 속한 학년대.
Map<String, Object?>? forStudent(db.Row st, [List<Map<String, Object?>>? rows]) {
  rows ??= live();
  if (rows.isEmpty) return null;
  Object? band;
  if (rows.any((a) => a['target'] != 'all')) {
    band = rank_groups.groupForGrade(st['grade'])?['key'];
  }
  for (final a in rows) {
    if (a['target'] == 'all' || (truthy(band) && a['target'] == band)) return public(a);
  }
  return null;
}

/// 교실 대형 화면: 게시 중인 공지(최근 3개).
List<Map<String, Object?>> forBoard() => [for (final a in live().take(3)) public(a)];

// ---------------------------------------------------------------- 라우트

void register(App app) {
  app.get('/api/admin/announce', adminRequired((req) => jsonResponse({
        'ok': true, 'live': live(), 'history': history(), 'quick': quickTexts(), 'max': textMax,
        'bands': [for (final g in _bands()) {'key': g['key'], 'name': g['name'], 'grades': g['grades']}],
        'durations': [
          {'sec': 0, 'label': '내릴 때까지'},
          {'sec': 60, 'label': '1분'},
          {'sec': 300, 'label': '5분'},
        ],
      })));

  app.post('/api/admin/announce', adminRequired((req) {
    final b = req.body();
    final Map<String, Object?>? a;
    try {
      a = send(b['text'], target: pyOr(b['target'], 'all'), duration: pyOr(b['duration'], 0), important: truthy(b['important']));
    } on PyValueError catch (e) {
      return err(e.message);
    }
    return jsonResponse({'ok': true, 'message': '공지를 보냈습니다.', 'announcement': a});
  }));

  app.post('/api/admin/announce/clear', adminRequired((req) {
    final v = tryInt(pyOr(req.body()['id'], 0));
    final aid = (v == null || v == 0) ? null : v;
    final n = clear(aid);
    return jsonResponse({'ok': true, 'cleared': n, 'message': n != 0 ? '공지를 내렸습니다.' : '게시 중인 공지가 없습니다.'});
  }));

  app.post('/api/admin/announce/quick', adminRequired((req) {
    final List<String> q;
    try {
      q = saveQuick(req.body()['texts']);
    } on PyValueError catch (e) {
      return err(e.message);
    }
    db.tx((c) => db.logAdmin('announce_quick', '${q.length}', c));
    return jsonResponse({'ok': true, 'quick': q, 'message': '빠른 공지 문구를 저장했습니다.'});
  }));
}
