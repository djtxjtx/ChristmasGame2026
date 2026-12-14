/// v3.8 휴대폰 한 대로 NFC 태그 등록 (Python app/tag_setup.py) 중 스키마·상태·확인 기록·도우미 휴대폰 판정 부분.
/// 등록 도우미 화면(/setup)·토큰 발급·순서표 인쇄·업체 주문 CSV 라우트는 아직 옮기지 않았다(PORTING.md 참고).
library;

import 'dart:convert';

import 'package:cg_core/cg_core.dart';
import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart' as shelf;

import 'clock.dart';
import 'db.dart' as db;
import 'netinfo.dart' as netinfo;
import 'web.dart';

const cookieName = 'xmas_helper';
const int tokenTtl = 30 * 60;
const int tokenMax = tokenTtl;
const List<String> defaultPresets = ['1층 입구', '2층 라운지', '3층 강의실', '상담실 앞', '복도 게시판'];
const settingPresets = 'tag_location_presets';
const Map<String, int> kindOrder = {'JOIN': 0, 'GAME': 1, 'REAL': 2, 'SHOP': 3, 'TREASURE': 4, 'NEW': 5};
const Map<String, String> statusLabel = {'unverified': '미확인', 'verified': '확인됨', 'rewrite': '주소 변경으로 재기록 필요'};

const schema = '''
CREATE TABLE IF NOT EXISTS tag_setup_tokens (
  token TEXT PRIMARY KEY,
  created_at REAL NOT NULL,
  expires_at REAL NOT NULL,
  revoked INTEGER NOT NULL DEFAULT 0,
  cookie_hash TEXT,
  bound_at REAL,
  last_used_at REAL,
  expected_code TEXT,
  scan_code TEXT,
  scan_at REAL,
  scan_host TEXT,
  scan_verified INTEGER NOT NULL DEFAULT 0
);
''';

void ensureSchema() {
  final conn = db.connect();
  conn.script(schema);
  final cols = [for (final r in conn.select('PRAGMA table_info(tags)')) r['name']];
  if (!cols.contains('verified_host')) conn.exec('ALTER TABLE tags ADD COLUMN verified_host TEXT');
  if (!cols.contains('verified_by')) conn.exec('ALTER TABLE tags ADD COLUMN verified_by TEXT');
  if (db.getSetting(settingPresets) == null) db.setSetting(settingPresets, defaultPresets);
}

bool _isLocal(String? host) {
  final h = (host ?? '').split(':').first.toLowerCase();
  return h == 'localhost' || h.isEmpty || h.startsWith('127.');
}

String currentHost() {
  final b = netinfo.baseUrl();
  final i = b.indexOf('://');
  var s = i >= 0 ? b.substring(i + 3) : b;
  while (s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return s.toLowerCase();
}

String statusOf(db.Row t, [String? cur]) {
  if (!t.t('verified_at')) return 'unverified';
  final vh = ((t.has('verified_host') ? t['verified_host'] : null) as String? ?? '').toLowerCase();
  cur = (cur == null || cur.isEmpty) ? currentHost() : cur;
  if (vh.isNotEmpty && !_isLocal(vh) && vh != cur) return 'rewrite';
  return 'verified';
}

List<db.Row> orderedTags({bool activeOnly = true}) {
  final rows = db.q('SELECT * FROM tags${activeOnly ? ' WHERE active=1' : ''}');
  rows.sort((a, b) {
    final ka = kindOrder[a['kind']] ?? 9, kb = kindOrder[b['kind']] ?? 9;
    if (ka != kb) return ka - kb;
    return (a['code'] as String).compareTo(b['code'] as String);
  });
  return rows;
}

Map<String, int> progress([String? cur]) {
  cur ??= currentHost();
  final st = [for (final t in orderedTags()) statusOf(t, cur)];
  int count(String s) => st.where((x) => x == s).length;
  return {'total': st.length, 'verified': count('verified'), 'rewrite': count('rewrite'), 'unverified': count('unverified')};
}

int rewriteCount() {
  try {
    return progress()['rewrite']!;
  } catch (_) {
    return 0;
  }
}

/// 실제로 /t/<코드> 접속이 들어왔을 때만 부른다(찍은 것이 증거).
void markVerified(String code, String? host, String by, [db.Conn? conn]) {
  final t = now();
  const sql = 'UPDATE tags SET verified_at=?, verified_host=?, verified_by=? WHERE code=?';
  final args = [t, (host ?? '').toLowerCase(), by, code];
  if (conn != null) {
    conn.exec(sql, args);
    return;
  }
  db.tx((c) => c.exec(sql, args));
}

String _hash(String v) => sha256.convert(utf8.encode(v)).toString();

/// 요청의 도우미 쿠키가 유효하면 토큰 행, 아니면 null.
db.Row? helperRow(Req req, {bool touch = true}) {
  final secret = req.cookie(cookieName);
  if (secret == null || secret.isEmpty || secret.length > 100) return null;
  final r = db.q1('SELECT * FROM tag_setup_tokens WHERE cookie_hash=? AND revoked=0', [_hash(secret)]);
  final t = now();
  if (r == null || (r['expires_at'] as num) <= t) return null;
  final last = r['last_used_at'] as num?;
  if (touch && (last == null || last == 0 || t - last > 20)) {
    final a = t + tokenTtl, b = (r['created_at'] as num) + tokenMax;
    final exp = a < b ? a : b;
    db.tx((c) => c.exec('UPDATE tag_setup_tokens SET last_used_at=?, expires_at=? WHERE token=?', [t, exp, r['token']]));
  }
  return r;
}

/// 도우미 쿠키가 있으면 확인 화면으로, 없으면 null.
shelf.Response? helperScan(Req req, db.Row tag, String host, String? k,
    shelf.Response Function(String title, String body, {String link, String linkText}) messagePage) {
  final r = helperRow(req);
  if (r == null) return null;
  if (tag.t('require_token') && k != tag['token']) {
    return messagePage('⚠️ 태그 주소가 올바르지 않아요',
        '${tag['code']} 태그에 토큰(?k=)이 빠졌거나 틀렸어요. 등록 도우미 화면에서 주소를 다시 복사해 태그를 다시 기록하세요.',
        link: '/setup', linkText: '등록 도우미로 돌아가기');
  }
  final t = now();
  final expected = r['expected_code'] as String?;
  final ok = expected == null || expected.isEmpty || expected == tag['code'];
  db.tx((c) {
    if (ok) markVerified(tag['code'] as String, host, 'helper', c);
    c.exec('UPDATE tag_setup_tokens SET scan_code=?, scan_at=?, scan_host=?, scan_verified=?, expected_code=? WHERE token=?',
        [tag['code'], t, host.toLowerCase(), ok ? 1 : 0, ok ? null : expected, r['token']]);
  });
  return redirect('/setup?scan=${tag['code']}');
}

String csvSafe(Object? v) {
  final s = v == null ? '' : pyStr(v);
  return (s.isNotEmpty && const ['=', '+', '-', '@', '\t', '\r'].contains(s[0])) ? "'$s" : s;
}
