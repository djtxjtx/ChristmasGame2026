/// SQLite 데이터베이스 (Python app/db.py): 스키마, 비파괴 마이그레이션, 자동 백업, 설정 값.
///
/// 원칙 (CLAUDE.md 규칙 7)
/// - 테이블·열은 추가만 한다(DROP/DELETE 로 학생·기록·코인·상품을 지우지 않는다).
/// - 스키마는 Python 판과 완전히 같다 → 같은 christmas.db 를 두 서버가 번갈아 써도 된다.
/// - 설정(settings.value)은 JSON 텍스트. Python json.dumps 와 같은 모양으로 저장한다([pyDumps]).
/// - 설정을 요청 사이에 메모리에 캐시하지 않는다(다른 프로세스·테스트가 DB 를 직접 바꿀 수 있음).
///
/// 동시성: 서버는 isolate 하나에서 동기식 sqlite3 를 쓴다. [tx] 의 본문은 동기 함수라서 await 로 끊기지 않으며,
/// BEGIN IMMEDIATE 로 다른 프로세스(예: Python 테스트 도우미)와도 쓰기가 직렬화된다.
library;

import 'dart:io';

import 'package:cg_core/cg_core.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'clock.dart';
import 'config.dart';

const String schemaSql = '''
CREATE TABLE IF NOT EXISTS settings (
  key TEXT PRIMARY KEY,
  value TEXT
);
CREATE TABLE IF NOT EXISTS students (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL UNIQUE,
  grade TEXT NOT NULL,
  pin_hash TEXT NOT NULL,
  pin_enc TEXT,
  coins_earned INTEGER NOT NULL DEFAULT 0,
  coins_spent INTEGER NOT NULL DEFAULT 0,
  stars INTEGER NOT NULL DEFAULT 0,
  disabled INTEGER NOT NULL DEFAULT 0,
  fail_count INTEGER NOT NULL DEFAULT 0,
  locked_until REAL NOT NULL DEFAULT 0,
  session_ver INTEGER NOT NULL DEFAULT 1,
  last_seen REAL,
  created_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS games (
  id TEXT PRIMARY KEY,
  module TEXT NOT NULL,
  name TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  howto TEXT NOT NULL DEFAULT '',
  icon_emoji TEXT NOT NULL DEFAULT '',
  icon_file TEXT,
  map_image_file TEXT,
  hint TEXT NOT NULL DEFAULT '',
  orientation TEXT NOT NULL DEFAULT 'portrait',
  settings_json TEXT NOT NULL DEFAULT '{}',
  coins_by_stars_json TEXT NOT NULL DEFAULT '[0,10,20,30]',
  reward_limit INTEGER NOT NULL DEFAULT 1,
  min_stars_complete INTEGER NOT NULL DEFAULT 1,
  active INTEGER NOT NULL DEFAULT 0,
  archived INTEGER NOT NULL DEFAULT 0,
  paused INTEGER NOT NULL DEFAULT 0,
  max_concurrent INTEGER NOT NULL DEFAULT 0,
  sort_order INTEGER NOT NULL DEFAULT 0,
  map_x REAL,
  map_y REAL,
  created_at REAL NOT NULL,
  updated_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS tags (
  code TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  kind TEXT NOT NULL,             -- JOIN | GAME | SHOP
  game_id TEXT,
  location TEXT NOT NULL DEFAULT '',
  hint TEXT NOT NULL DEFAULT '',
  active INTEGER NOT NULL DEFAULT 1,
  token TEXT,
  require_token INTEGER NOT NULL DEFAULT 0,
  access_count INTEGER NOT NULL DEFAULT 0,
  last_access_at REAL,
  created_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS tag_visits (
  student_id INTEGER NOT NULL,
  tag_code TEXT NOT NULL,
  game_id TEXT,
  first_at REAL NOT NULL,
  last_at REAL NOT NULL,
  count INTEGER NOT NULL DEFAULT 1,
  PRIMARY KEY (student_id, tag_code)
);
CREATE TABLE IF NOT EXISTS play_sessions (
  id TEXT PRIMARY KEY,
  student_id INTEGER,
  game_id TEXT NOT NULL,
  module TEXT NOT NULL,
  difficulty TEXT NOT NULL,
  preview INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL,           -- active | paused | completed | abandoned | rejected | expired
  started_at REAL NOT NULL,
  paused_at REAL,
  paused_total REAL NOT NULL DEFAULT 0,
  pause_count INTEGER NOT NULL DEFAULT 0,
  last_seen REAL,
  ended_at REAL,
  settings_json TEXT NOT NULL,
  submit_key TEXT NOT NULL,
  result_json TEXT,
  response_json TEXT,
  score INTEGER,
  stars INTEGER,
  coins INTEGER,
  active_sec REAL,
  reject_reason TEXT
);
CREATE INDEX IF NOT EXISTS ix_ps_student ON play_sessions(student_id, status);
CREATE INDEX IF NOT EXISTS ix_ps_game ON play_sessions(game_id, status);
CREATE TABLE IF NOT EXISTS completions (
  student_id INTEGER NOT NULL,
  game_id TEXT NOT NULL,
  best_score INTEGER NOT NULL DEFAULT 0,
  best_stars INTEGER NOT NULL DEFAULT 0,
  plays INTEGER NOT NULL DEFAULT 0,
  rewarded_plays INTEGER NOT NULL DEFAULT 0,
  coins_total INTEGER NOT NULL DEFAULT 0,
  completed INTEGER NOT NULL DEFAULT 0,
  first_completed_at REAL,
  last_at REAL,
  PRIMARY KEY (student_id, game_id)
);
CREATE TABLE IF NOT EXISTS coin_ledger (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  student_id INTEGER NOT NULL,
  delta INTEGER NOT NULL,
  kind TEXT NOT NULL,             -- game | bonus | spend | admin
  ref TEXT,
  memo TEXT,
  created_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS products (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  price INTEGER NOT NULL,
  stock INTEGER NOT NULL DEFAULT 0,
  per_student_limit INTEGER NOT NULL DEFAULT 1,
  image_file TEXT,
  active INTEGER NOT NULL DEFAULT 1,
  sponsor_id INTEGER,
  show_sponsor INTEGER NOT NULL DEFAULT 0,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS orders (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  student_id INTEGER NOT NULL,
  product_id INTEGER NOT NULL,
  qty INTEGER NOT NULL DEFAULT 1,
  price_each INTEGER NOT NULL,
  status TEXT NOT NULL,           -- pending | approved | rejected | cancelled | delivered
  created_at REAL NOT NULL,
  decided_at REAL,
  delivered_at REAL,
  reject_reason TEXT,
  student_seen INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS ix_orders_status ON orders(status);
CREATE TABLE IF NOT EXISTS sponsor_tiers (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  archived INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS sponsors (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  memo TEXT NOT NULL DEFAULT '',
  logo_key TEXT,
  logo_w INTEGER,
  logo_h INTEGER,
  alt_text TEXT NOT NULL DEFAULT '',
  short_text TEXT NOT NULL DEFAULT '',
  long_text TEXT NOT NULL DEFAULT '',
  show_name INTEGER NOT NULL DEFAULT 1,
  tier_id INTEGER,
  slots_json TEXT NOT NULL DEFAULT '[]',
  sort_order INTEGER NOT NULL DEFAULT 0,
  active INTEGER NOT NULL DEFAULT 0,
  archived INTEGER NOT NULL DEFAULT 0,
  start_at REAL,
  end_at REAL,
  website TEXT NOT NULL DEFAULT '',
  is_sample INTEGER NOT NULL DEFAULT 0,
  created_at REAL NOT NULL,
  updated_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS promo_slots (
  key TEXT PRIMARY KEY,
  label TEXT NOT NULL,
  enabled INTEGER NOT NULL DEFAULT 1,
  max_items INTEGER NOT NULL DEFAULT 3,
  per_page INTEGER NOT NULL DEFAULT 1,
  rotate_sec INTEGER NOT NULL DEFAULT 5,
  sort_order INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS promo_history (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  at REAL NOT NULL,
  summary TEXT NOT NULL,
  snapshot_json TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS promo_stats (
  day TEXT NOT NULL,
  slot TEXT NOT NULL,
  sponsor_id INTEGER NOT NULL,    -- 0 = 기본 표시(학원/모집/축하)
  count INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (day, slot, sponsor_id)
);
CREATE TABLE IF NOT EXISTS admin_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  at REAL NOT NULL,
  action TEXT NOT NULL,
  detail TEXT
);
CREATE TABLE IF NOT EXISTS duels (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  a_id INTEGER NOT NULL,
  b_id INTEGER NOT NULL,
  bet INTEGER NOT NULL,
  mode TEXT NOT NULL,             -- tap (폰 연타 대결) | real (현실 대결, 선생님 판정)
  status TEXT NOT NULL,           -- open | settled | cancelled
  winner_id INTEGER,              -- NULL = 무승부
  a_score INTEGER,
  b_score INTEGER,
  request_key TEXT UNIQUE,
  created_at REAL NOT NULL,
  settled_at REAL
);
CREATE TABLE IF NOT EXISTS schema_info (
  version INTEGER NOT NULL
);
''';

/// 추가 열(향후 버전에서 늘어나는 열) — 기존 DB 에 ALTER TABLE ADD COLUMN 으로만 반영. (table, column, ddl)
const List<(String, String, String)> addedColumns = [
  ('coin_ledger', 'stars', 'stars INTEGER NOT NULL DEFAULT 0'),
  ('coin_ledger', 'activity', 'activity TEXT'),
  ('coin_ledger', 'student_seen', 'student_seen INTEGER NOT NULL DEFAULT 1'),
  ('coin_ledger', 'cancelled', 'cancelled INTEGER NOT NULL DEFAULT 0'),
  ('tags', 'verified_at', 'verified_at REAL'),
  ('games', 'howto_cards_json', 'howto_cards_json TEXT'),
  ('students', 'grade_check', 'grade_check INTEGER NOT NULL DEFAULT 0'),
  ('play_sessions', 'mode', "mode TEXT NOT NULL DEFAULT 'normal'"),
  ('play_sessions', 'coin_pct', 'coin_pct INTEGER NOT NULL DEFAULT 100'),
  ('play_sessions', 'base_level', 'base_level TEXT'),
  ('students', 'help_lang', 'help_lang TEXT'),
  ('students', 'login_token', 'login_token TEXT'),
  ('orders', 'pickup_code', 'pickup_code TEXT'),
  ('orders', 'approve_fail', 'approve_fail TEXT'),
];

const int schemaVersion = 3;

/// 결과 행. Python sqlite3.Row 처럼 `row['col']` 로 읽고, [toMap] 은 dict(row).
class Row {
  final Map<String, Object?> _m;
  Row(this._m);

  Object? operator [](String k) {
    if (!_m.containsKey(k)) throw ArgumentError('No such column: $k');
    return _m[k];
  }

  bool has(String k) => _m.containsKey(k);
  Iterable<String> get keys => _m.keys;

  /// 정수 열 (NULL → 0).
  int i(String k) => (this[k] as num?)?.toInt() ?? 0;

  /// 정수 열 (NULL 그대로).
  int? iN(String k) => (this[k] as num?)?.toInt();

  /// 실수 열 (NULL 그대로).
  double? d(String k) => (this[k] as num?)?.toDouble();

  /// 문자열 열.
  String? s(String k) => this[k] as String?;

  /// Python 참/거짓 (`if row['active']:`).
  bool t(String k) => truthy(this[k]);

  Map<String, Object?> toMap() => Map<String, Object?>.of(_m);
}

/// execute 결과.
class ExecResult {
  final int lastRowId;
  final int changes;
  ExecResult(this.lastRowId, this.changes);
}

List<Object?> _params(List<Object?> args) => [
      for (final a in args)
        a is bool
            ? (a ? 1 : 0)
            : a,
    ];

/// 연결 (Python sqlite3.Connection 에 해당). [tx] 안에서는 같은 연결이 트랜잭션 상태.
class Conn {
  final Database raw;
  Conn(this.raw);

  ExecResult exec(String sql, [List<Object?> args = const []]) {
    if (args.isEmpty) {
      raw.execute(sql);
    } else {
      raw.execute(sql, _params(args));
    }
    return ExecResult(raw.lastInsertRowId, raw.updatedRows);
  }

  /// 여러 문장 실행 (executescript).
  void script(String sql) => raw.execute(sql);

  List<Row> select(String sql, [List<Object?> args = const []]) {
    final rs = raw.select(sql, _params(args));
    final cols = rs.columnNames;
    return [
      for (final r in rs.rows) Row({for (var i = 0; i < cols.length; i++) cols[i]: r[i]}),
    ];
  }

  Row? select1(String sql, [List<Object?> args = const []]) {
    final rows = select(sql, args);
    return rows.isEmpty ? null : rows.first;
  }

  /// 첫 행 첫 열 (fetchone()[0]).
  Object? scalar(String sql, [List<Object?> args = const []]) {
    final rs = raw.select(sql, _params(args));
    return rs.rows.isEmpty ? null : rs.rows.first[0];
  }

  int scalarInt(String sql, [List<Object?> args = const []]) => (scalar(sql, args) as num?)?.toInt() ?? 0;
}

String? _dbPath;
Conn? _conn;
String? _connPath;
bool _inTx = false;

String dbPath() => _dbPath ??= p.join(dataDir(), 'christmas.db');

/// 테스트·도구용.
void setDbPath(String path) {
  _dbPath = path;
  _conn?.raw.close();
  _conn = null;
}

Conn connect() {
  final path = dbPath();
  if (_conn != null && _connPath == path) return _conn!;
  final db = sqlite3.open(path);
  db.execute('PRAGMA busy_timeout=15000');
  db.execute('PRAGMA journal_mode=WAL');
  db.execute('PRAGMA synchronous=NORMAL');
  db.execute('PRAGMA foreign_keys=OFF');
  _conn = Conn(db);
  _connPath = path;
  return _conn!;
}

/// 쓰기 트랜잭션 (Python `with db.tx() as c:`). BEGIN IMMEDIATE, 예외 시 ROLLBACK.
/// 본문은 동기 함수여야 한다(await 금지) — 트랜잭션이 다른 요청과 섞이지 않게.
T tx<T>(T Function(Conn c) body) {
  final c = connect();
  if (_inTx) return body(c); // 중첩 호출은 바깥 트랜잭션에 합친다
  c.raw.execute('BEGIN IMMEDIATE');
  _inTx = true;
  try {
    final r = body(c);
    if (r is Future) {
      throw StateError('db.tx 본문에서 Future 를 돌려주면 안 됩니다(동기 함수만).');
    }
    c.raw.execute('COMMIT');
    return r;
  } catch (_) {
    try {
      c.raw.execute('ROLLBACK');
    } catch (_) {}
    rethrow;
  } finally {
    _inTx = false;
  }
}

List<Row> q(String sql, [List<Object?> args = const []]) => connect().select(sql, args);
Row? q1(String sql, [List<Object?> args = const []]) => connect().select1(sql, args);

/// 자동 백업. 성공하면 백업 파일 경로, 실패하면 null. 최근 [keep] 개만 유지.
String? backupDb([String reason = 'startup', int keep = 15]) {
  final path = dbPath();
  if (!File(path).existsSync()) return null;
  final bdir = p.join(dataDir(), 'backups');
  Directory(bdir).createSync(recursive: true);
  final name = '${strftime('christmas_%Y%m%d_%H%M%S')}_$reason.db';
  final dest = p.join(bdir, name);
  try {
    final f = File(dest);
    if (f.existsSync()) f.deleteSync();
    connect().raw.execute('VACUUM INTO ?', [dest]);
  } catch (_) {
    try {
      File(path).copySync(dest);
    } catch (_) {
      return null;
    }
  }
  final files = Directory(bdir)
      .listSync()
      .whereType<File>()
      .map((f) => p.basename(f.path))
      .where((n) => n.endsWith('.db'))
      .toList()
    ..sort();
  if (files.length > keep) {
    for (final old in files.sublist(0, files.length - keep)) {
      try {
        File(p.join(bdir, old)).deleteSync();
      } catch (_) {}
    }
  }
  return dest;
}

/// 열이 없으면 ALTER TABLE ADD COLUMN (추가만).
void ensureColumn(Conn conn, String table, String col, String ddl) {
  final cols = conn.select('PRAGMA table_info($table)').map((r) => r['name']).toList();
  if (!cols.contains(col)) conn.exec('ALTER TABLE $table ADD COLUMN $ddl');
}

void initDb() {
  final conn = connect();
  conn.script(schemaSql);
  for (final (table, col, ddl) in addedColumns) {
    ensureColumn(conn, table, col, ddl);
  }
  final row = conn.select1('SELECT version FROM schema_info');
  if (row == null) {
    conn.exec('INSERT INTO schema_info(version) VALUES (?)', [schemaVersion]);
  } else if (row.i('version') < schemaVersion) {
    conn.exec('UPDATE schema_info SET version=?', [schemaVersion]);
  }
}

/// 설정 값 읽기 (JSON). 행이 없으면 [dflt]. 저장된 값이 JSON 이 아니면 문자열 그대로.
Object? getSetting(String key, [Object? dflt]) {
  final row = q1('SELECT value FROM settings WHERE key=?', [key]);
  if (row == null) return dflt;
  final v = row['value'];
  if (v is! String) return v;
  try {
    return pyLoads(v);
  } on FormatException {
    return v;
  }
}

/// 행이 있는지 (get_setting(key, "__missing__") == "__missing__" 판정용).
bool hasSetting(String key) => q1('SELECT 1 FROM settings WHERE key=?', [key]) != null;

void setSetting(String key, Object? value, [Conn? conn]) {
  (conn ?? connect()).exec(
    'INSERT INTO settings(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
    [key, pyDumps(value)],
  );
}

Map<String, Object?> allSettings() {
  final out = <String, Object?>{};
  for (final r in q('SELECT key,value FROM settings')) {
    final v = r['value'];
    try {
      out[r['key'] as String] = v is String ? pyLoads(v) : v;
    } on FormatException {
      out[r['key'] as String] = v;
    }
  }
  return out;
}

void logAdmin(String action, [String detail = '', Conn? conn]) {
  (conn ?? connect()).exec('INSERT INTO admin_log(at,action,detail) VALUES(?,?,?)', [now(), action, detail]);
}

