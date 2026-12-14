/// v3.8 휴대폰 한 대로 NFC 태그 등록 (Python app/tag_setup.py 전체).
///
/// - 관리자 컴퓨터 → 등록 도우미 QR(/setup/<토큰>). 토큰은 무작위 값, 만든 때부터 30분만 유효(사용해도 연장 없음).
///   [새로 만들기] 를 누르면 예전 토큰·쿠키는 즉시 무효.
/// - QR 을 처음 연 휴대폰 1대에만 도우미 쿠키(xmas_helper, HttpOnly, path=/)를 준다(서버에는 SHA-256 해시만).
///   도우미 쿠키는 학생·관리자 세션과 별개 — 관리자 API·학생 API 에 닿지 않는다.
/// - 도우미 휴대폰이 /t/<코드> 를 찍으면 '기록 확인' 화면으로. 찍지 않은 태그는 절대 '확인됨'이 되지 않는다.
/// - 확인할 때 접속한 서버 주소(Host)를 tags.verified_host 에 남기고, 지금 주소와 다르면 '주소 변경으로 재기록 필요'.
library;

import 'dart:convert';

import 'package:cg_core/cg_core.dart';
import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart' as shelf;

import 'awards.dart' as awards;
import 'clock.dart' as clock;
import 'db.dart' as db;
import 'helpers.dart';
import 'netinfo.dart' as netinfo;
import 'promo.dart' as promo;
import 'qr_image.dart';
import 'security.dart' as security;
import 'web.dart';

const cookieName = 'xmas_helper';
const int tokenTtl = 30 * 60;
const int tokenMax = tokenTtl;
const int scanTtl = 10 * 60; // 다른 태그를 찍은 뒤 [확인] 을 누를 수 있는 시간
const int locMax = 60;
const List<String> defaultPresets = ['1층 입구', '2층 라운지', '3층 강의실', '상담실 앞', '복도 게시판'];
const settingPresets = 'tag_location_presets';
const Map<String, String> kindLabel = {
  'JOIN': '회원가입 태그', 'GAME': '미션 태그', 'REAL': '현실 게임 태그', 'SHOP': '상점 태그',
  'TREASURE': '숨은 보물 태그', 'NEW': '미지정 카드',
};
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

double now() => clock.now();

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

String rewriteWarning() {
  final n = rewriteCount();
  return n != 0 ? '태그 $n개 재기록 필요 (서버 주소가 바뀌었습니다)' : '';
}

String linkedLabel(db.Row t, [Map<Object?, db.Row>? games]) {
  final k = t['kind'];
  if (k == 'GAME') {
    final db.Row? g = games != null
        ? games[t['game_id']]
        : (truthy(t['game_id']) ? db.q1('SELECT * FROM games WHERE id=?', [t['game_id']]) : null);
    return g != null ? g['name'] as String : '연결된 게임 없음';
  }
  if (k == 'REAL') {
    final a = truthy(t['game_id']) ? awards.activityById(t['game_id']) : null;
    return a != null ? '현실 게임: ${a['name']}' : '현실 게임(연결 안 됨)';
  }
  return const {'JOIN': '학생 회원가입', 'SHOP': '선물 상점', 'TREASURE': '숨은 보물', 'NEW': '아직 연결 안 됨'}[k] ?? '';
}

/// '미션 태그 3 · 눈꽃 미로 탈출' — 태그 이름 + 연결된 게임 이름(DB 값, 같으면 한 번만).
String describe(db.Row t, [Map<Object?, db.Row>? games]) {
  final link = linkedLabel(t, games);
  final name = pyStr(pyOr(t['name'], t['code']));
  return (link.isEmpty || link == name) ? name : '$name · $link';
}

Map<String, Object?> tagItem(db.Row t, Map<Object?, db.Row> games, String cur, String base) {
  final s = statusOf(t, cur);
  return {
    'code': t['code'], 'name': t['name'], 'kind': t['kind'], 'kind_label': kindLabel[t['kind']] ?? t['kind'],
    'linked': linkedLabel(t, games), 'location': t['location'], 'url': netinfo.tagUrl(t, base),
    'status': s, 'status_label': statusLabel[s], 'verified_at': t['verified_at'], 'verified_host': t['verified_host'],
  };
}

// ---------------------------------------------------------------- 토큰·쿠키

String newToken() {
  final t = now();
  final tok = security.tokenUrlsafe(16);
  db.tx((c) {
    c.exec('UPDATE tag_setup_tokens SET revoked=1 WHERE revoked=0');
    c.exec('INSERT INTO tag_setup_tokens(token,created_at,expires_at) VALUES(?,?,?)', [tok, t, t + tokenTtl]);
    db.logAdmin('tag_setup_new', '등록 도우미 QR 새로 만들기(예전 QR·휴대폰 연결 무효)', c);
  });
  return tok;
}

void stopAll([String reason = 'tag_setup_stop']) {
  db.tx((c) {
    c.exec('UPDATE tag_setup_tokens SET revoked=1 WHERE revoked=0');
    db.logAdmin(reason, '등록 도우미 끝내기', c);
  });
}

db.Row? currentTokenRow() {
  final r = db.q1('SELECT * FROM tag_setup_tokens WHERE revoked=0 ORDER BY created_at DESC LIMIT 1');
  if (r != null && (r['expires_at'] as num) > now()) return r;
  return null;
}

/// (결과, 쿠키 비밀값) — 결과: ok | same | taken | invalid
(String, String?) bind(Req req, String token) {
  final r = db.q1('SELECT * FROM tag_setup_tokens WHERE token=?', [token]);
  final t = now();
  if (r == null || r.t('revoked') || (r['expires_at'] as num) <= t) return ('invalid', null);
  if (truthy(r['cookie_hash'])) {
    final secret = req.cookie(cookieName) ?? '';
    return (secret.isNotEmpty && _hash(secret) == r['cookie_hash']) ? ('same', null) : ('taken', null);
  }
  final secret = security.tokenUrlsafe(24);
  final a = t + tokenTtl, b = (r['created_at'] as num) + tokenMax;
  return db.tx((c) {
    final cur = c.exec(
        'UPDATE tag_setup_tokens SET cookie_hash=?, bound_at=?, last_used_at=?, expires_at=? '
        'WHERE token=? AND cookie_hash IS NULL AND revoked=0',
        [_hash(secret), t, t, a < b ? a : b, token]);
    if (cur.changes != 1) return ('taken', null);
    db.logAdmin('tag_setup_bind', '등록 도우미 휴대폰 연결', c);
    return ('ok', secret);
  });
}

// ---------------------------------------------------------------- 인쇄·내보내기 도우미

List<String> presets() {
  final v = db.getSetting(settingPresets, defaultPresets);
  if (v is! List) return List.of(defaultPresets);
  return [for (final x in v) if (x is String && x.isNotEmpty) x].take(20).toList();
}

List<String> locationChoices() {
  final out = List.of(presets());
  for (final r in db.q("SELECT DISTINCT location FROM tags WHERE location<>'' ORDER BY location")) {
    if (!out.contains(r['location'])) out.add(r['location'] as String);
  }
  return out.take(30).toList();
}

String orderSheetHtml(List<db.Row> rows, Map<Object?, db.Row> games) {
  String e(Object? v) => htmlEscape(pyStr(v));
  final base = netinfo.baseUrl();
  final trs = <String>[];
  for (var i = 0; i < rows.length; i++) {
    final t = rows[i];
    final st = statusOf(t);
    final done = st == 'verified' ? '(이미 확인됨)' : (st == 'rewrite' ? '(재기록 필요)' : '');
    trs.add('''<tr><td class="n">${i + 1}</td><td class="ck">☐<div class="st">${e(done)}</div></td>
<td><b class="code">${e(t['code'])}</b><div class="nm">${e(describe(t, games))}</div></td>
<td class="q"><img src="/api/admin/tags/${e(t['code'])}/qr.png" alt="QR"></td>
<td class="url">${e(netinfo.tagUrl(t, base))}</td><td class="loc">${e(pyOr(t['location'], ''))}</td></tr>''');
  }
  final stickers = rows.map((t) => '<div class="sk"><b>${e(t['code'])}</b></div>').join();
  return '''<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>태그 기록 순서표</title>
<style>
@page { size: A4; margin: 10mm; }
body { font-family: 'Malgun Gothic','Apple SD Gothic Neo',sans-serif; margin:0; color:#222; }
.bar { padding:10px; background:#eee; } @media print { .bar { display:none; } }
h1 { font-size:16pt; margin:4mm 0 2mm; } .sub { font-size:9pt; color:#555; margin:0 0 3mm; }
table { width:100%; border-collapse:collapse; font-size:9pt; }
th, td { border:1px solid #999; padding:1.5mm; vertical-align:middle; }
tr { break-inside:avoid; page-break-inside:avoid; }
.n { width:8mm; text-align:center; } .ck { width:12mm; text-align:center; font-size:16pt; } .st { font-size:6.5pt; color:#777; }
.code { font-size:13pt; } .nm { font-size:8pt; color:#555; }
.q img { width:18mm; height:18mm; image-rendering:pixelated; display:block; }
.url { font-size:7pt; word-break:break-all; width:52mm; } .loc { width:38mm; height:12mm; }
.stickers { page-break-before:always; break-before:page; }
.sgrid { display:grid; grid-template-columns:repeat(5, 1fr); gap:3mm; }
.sk { border:1px dashed #888; border-radius:2mm; height:14mm; display:flex; align-items:center; justify-content:center; }
.sk b { font-size:14pt; letter-spacing:.5pt; }
</style></head><body>
<div class="bar"><button onclick="print()">인쇄하기</button> · 작업용 표입니다(학생에게 나눠 주지 마세요). 서버 주소: ${e(base)}</div>
<section class="sheet"><h1>태그 기록 순서표</h1>
<p class="sub">순서대로 [복사 → NFC Tools 에서 쓰기 → 태그를 다시 찍어 확인] 후 ☐ 에 표시하고 설치 장소를 적으세요. 휴대폰 등록 도우미에서 '확인됨'이 되어야 끝입니다.</p>
<table><thead><tr><th>순번</th><th>확인</th><th>코드 · 이름</th><th>QR</th><th>기록할 URL</th><th>설치 장소</th></tr></thead>
<tbody>${trs.isEmpty ? '<tr><td colspan="6">기록할 활성 태그가 없습니다.</td></tr>' : trs.join()}</tbody></table></section>
<section class="stickers"><h1>번호 스티커</h1><p class="sub">잘라서 태그 뒷면이나 봉투에 붙이세요(태그 구분용).</p>
<div class="sgrid">$stickers</div></section>
</body></html>''';
}

String orderCsv(List<db.Row> rows, Map<Object?, db.Row> games) {
  final base = netinfo.baseUrl();
  final sb = StringBuffer('﻿');
  sb.write(promo.csvRow(['순번', '태그 코드', '기록할 URL', '태그 종류', '라벨 문구']));
  for (var i = 0; i < rows.length; i++) {
    final t = rows[i];
    // 숨은 보물은 라벨에 이름을 넣지 않는다(보물 위치·이름이 드러나지 않게)
    final label = t['kind'] == 'TREASURE' ? pyStr(t['code']) : '${t['code']} ${describe(t, games)}'.trim();
    sb.write(promo.csvRow([i + 1, csvSafe(t['code']), csvSafe(netinfo.tagUrl(t, base)), 'NTAG215 권장', csvSafe(label)]));
  }
  return sb.toString();
}

// ---------------------------------------------------------------- 라우트

typedef HelperHandler = shelf.Response Function(Req req, db.Row r);

Handler _helperRequired(HelperHandler fn) => (req) {
      final r = helperRow(req);
      if (r == null) {
        return err('등록 도우미 연결이 없거나 만료되었어요. 관리자 컴퓨터에서 등록 도우미 QR 을 새로 만들어 찍어 주세요.', 401,
            {'helper_expired': true});
      }
      if (req.method == 'POST' && req.header('X-CG') != '1') return err('잘못된 요청입니다.', 403);
      return fn(req, r);
    };

Map<Object?, db.Row> _gamesMap() => {for (final g in db.q('SELECT * FROM games')) g['id']: g};

String _hostOf(String base) {
  final i = base.indexOf('://');
  var s = i >= 0 ? base.substring(i + 3) : base;
  while (s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return s.toLowerCase();
}

final _tokenRe = RegExp(r'^[\p{L}\p{N}_\-]{8,64}$', unicode: true);

Map<String, Object?> _adminStatus() {
  final r = currentTokenRow();
  Map<String, Object?>? tok;
  if (r != null) {
    tok = {
      'url': '${netinfo.baseUrl()}/setup/${r['token']}', 'created_at': r['created_at'], 'expires_at': r['expires_at'],
      'bound': truthy(r['cookie_hash']), 'bound_at': r['bound_at'], 'last_used_at': r['last_used_at'],
      'expected': r['expected_code'],
    };
  }
  return {'ok': true, 'token': tok, 'progress': progress(), 'base_url': netinfo.baseUrl(), 'presets': presets(), 'now': now()};
}

void _clearScan(db.Conn c, Object? token) =>
    c.exec('UPDATE tag_setup_tokens SET scan_code=NULL, scan_at=NULL, scan_host=NULL, scan_verified=0 WHERE token=?', [token]);

void register(App app) {
  // ------------------------------------------------ 휴대폰(도우미)
  app.get('/setup/<token>', (req) {
    final token = req.params['token']!;
    if (!_tokenRe.hasMatch(token)) {
      return messagePage('등록 도우미 QR 이 올바르지 않아요', '관리자 컴퓨터 > NFC 태그 관리에서 등록 도우미 QR 을 새로 만들어 찍어 주세요.',
          link: '/setup', linkText: '확인', status: 404);
    }
    final (res, secret) = bind(req, token);
    if (res == 'invalid') {
      return messagePage('등록 도우미 QR 이 만료되었어요', '관리자 컴퓨터 > NFC 태그 관리에서 [새로 만들기]를 누른 뒤 새 QR 을 찍어 주세요.',
          link: '/setup', linkText: '확인', status: 410);
    }
    if (res == 'taken') {
      return messagePage('이미 다른 휴대폰에서 사용 중인 QR 이에요',
          '등록 도우미는 처음 연 휴대폰 1대만 쓸 수 있어요(같은 휴대폰이라도 다른 브라우저 앱이면 안 돼요). 이 휴대폰으로 하려면 관리자 컴퓨터에서 [새로 만들기]를 누르세요.',
          link: '/setup', linkText: '확인', status: 403);
    }
    final resp = redirect('/setup');
    if (secret == null) return resp;
    return resp.change(headers: {
      'set-cookie': [setCookieHeader(cookieName, secret, maxAge: tokenMax)],
    });
  });

  app.get('/setup', (req) => page('setup.html'));

  app.get('/api/setup/state', _helperRequired((req, r) {
    final base = netinfo.baseUrl();
    final cur = _hostOf(base);
    final games = _gamesMap();
    final items = [for (final t in orderedTags()) tagItem(t, games, cur, base)];
    Map<String, Object?>? scan;
    final scanAt = r['scan_at'] as num?;
    if (truthy(r['scan_code']) && scanAt != null && scanAt != 0 && now() - scanAt < scanTtl) {
      final t = db.q1('SELECT * FROM tags WHERE code=?', [r['scan_code']]);
      if (t != null) {
        final sh = pyStr(pyOr(r['scan_host'], ''));
        scan = {
          'code': t['code'], 'desc': describe(t, games), 'verified': r.t('scan_verified'), 'at': r['scan_at'], 'host': sh,
          'location': t['location'], 'address_changed': sh.isNotEmpty && !_isLocal(sh) && sh != cur,
          'expected': r['expected_code'],
        };
      }
    }
    final st = [for (final i in items) i['status']];
    int count(String s) => st.where((x) => x == s).length;
    return jsonResponse({
      'ok': true, 'tags': items, 'base': base, 'now': now(), 'expires_at': r['expires_at'],
      'progress': {'total': items.length, 'verified': count('verified'), 'rewrite': count('rewrite'), 'unverified': count('unverified')},
      'expected': r['expected_code'], 'scan': scan, 'locations': locationChoices(),
    });
  }));

  app.post('/api/setup/expect', _helperRequired((req, r) {
    final code = pyStr(pyOr(req.body()['code'], '')).toUpperCase();
    if (code.isNotEmpty && db.q1('SELECT 1 FROM tags WHERE code=?', [code]) == null) return err('태그를 찾을 수 없어요.', 404);
    db.tx((c) {
      // 새로 기다리기 시작하면 예전에 찍은(아직 처리 안 한) 기록은 지운다
      c.exec(
          'UPDATE tag_setup_tokens SET expected_code=?, scan_code=NULL, scan_at=NULL, scan_host=NULL, scan_verified=0 WHERE token=?',
          [code.isEmpty ? null : code, r['token']]);
    });
    return jsonResponse({'ok': true, 'expected': code.isEmpty ? null : code});
  }));

  app.post('/api/setup/confirm_scan', _helperRequired((req, r) {
    final code = pyStr(pyOr(req.body()['code'], '')).toUpperCase();
    final scanAt = r['scan_at'] as num?;
    // 방금(10분 안) 이 휴대폰으로 실제로 찍은 그 태그만 확인할 수 있다
    if (code.isEmpty || r['scan_code'] != code || scanAt == null || scanAt == 0 || now() - scanAt >= scanTtl) {
      return err('이 태그를 휴대폰으로 다시 찍어 주세요. (찍은 태그만 확인할 수 있어요)', 409);
    }
    db.tx((c) {
      if (!r.t('scan_verified')) markVerified(code, r['scan_host'] as String?, 'helper', c);
      c.exec('UPDATE tag_setup_tokens SET scan_verified=1, expected_code=NULL WHERE token=?', [r['token']]);
    });
    return jsonResponse({'ok': true});
  }));

  app.post('/api/setup/cancel_scan', _helperRequired((req, r) {
    db.tx((c) => _clearScan(c, r['token']));
    return jsonResponse({'ok': true});
  }));

  app.post('/api/setup/save', _helperRequired((req, r) {
    final b = req.body();
    final code = pyStr(pyOr(b['code'], '')).toUpperCase();
    final t = db.q1('SELECT * FROM tags WHERE code=?', [code]);
    if (t == null) return err('태그를 찾을 수 없어요.', 404);
    final loc = pyLeft(promo.cleanText(b['location'], 'academy_text'), locMax);
    db.tx((c) {
      c.exec('UPDATE tags SET location=? WHERE code=?', [loc, code]);
      if (r['scan_code'] == code) _clearScan(c, r['token']);
      db.logAdmin('tag_setup_location', '$code: $loc', c);
    });
    return jsonResponse({'ok': true, 'location': loc});
  }));

  app.post('/api/setup/end', _helperRequired((req, r) {
    db.tx((c) {
      c.exec('UPDATE tag_setup_tokens SET revoked=1 WHERE token=?', [r['token']]);
      db.logAdmin('tag_setup_end', '휴대폰에서 등록 도우미 끝내기', c);
    });
    return jsonResponse({'ok': true}, headers: {
      'set-cookie': setCookieHeader(cookieName, '', maxAge: 0, httpOnly: false, sameSite: ''),
    });
  }));

  // ------------------------------------------------ 관리자 컴퓨터
  app.get('/api/admin/tag_setup/status', adminRequired((req) => jsonResponse(_adminStatus())));

  app.post('/api/admin/tag_setup/new', adminRequired((req) {
    newToken();
    return jsonResponse(_adminStatus());
  }));

  app.post('/api/admin/tag_setup/stop', adminRequired((req) {
    stopAll();
    return jsonResponse(_adminStatus());
  }));

  app.get('/api/admin/tag_setup/qr.png', adminRequired((req) {
    final r = currentTokenRow();
    if (r == null) return err('등록 도우미 QR 이 없습니다. [휴대폰으로 태그 등록하기]를 누르세요.', 404);
    return sendBytes(qrPng('${netinfo.baseUrl()}/setup/${r['token']}', boxSize: 10, border: 3), 'image/png', maxAge: 0);
  }));

  app.post('/api/admin/tag_setup/presets', adminRequired((req) {
    var raw = req.body()['presets'];
    if (raw is String) raw = raw.replaceAll('\n', ',').split(',');
    if (raw is! List) return err('자주 쓰는 설치 장소 목록이 올바르지 않습니다.');
    final vals = <String>[];
    for (final x in raw) {
      final s = pyLeft(promo.cleanText(x, 'academy_text'), locMax);
      if (s.isNotEmpty && !vals.contains(s)) vals.add(s);
    }
    final keep = vals.take(20).toList();
    db.tx((c) {
      db.setSetting(settingPresets, keep, c);
      db.logAdmin('tag_setup_presets', keep.join(', '), c);
    });
    return jsonResponse({'ok': true, 'presets': keep});
  }));

  app.get('/admin/print/tag_order', (req) {
    if (!isAdmin(req)) return redirect('/admin');
    return htmlResponse(orderSheetHtml(orderedTags(), _gamesMap()), headers: {'cache-control': 'no-store'});
  });

  app.get('/api/admin/tags/order.csv', adminRequired((req) => textResponse(orderCsv(orderedTags(), _gamesMap()), 'text/csv; charset=utf-8',
      headers: {'content-disposition': 'attachment; filename=nfc_tag_order.csv'})));
}
