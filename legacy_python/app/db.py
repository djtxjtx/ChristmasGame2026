"""SQLite 데이터베이스: 스키마, 비파괴 마이그레이션, 자동 백업, 초기 데이터.

원칙
- 테이블·열은 추가만 한다(DROP/DELETE 로 기존 학생·기록·코인·상품을 지우지 않는다).
- 게임 기록·별·코인은 게임 표시 이름이 아니라 게임 고유 ID(games.id)로 저장한다.
- 초기 게임·태그 구성은 코드가 아니라 seed/initial_setup.json 에 있고, DB 가 비어 있을 때만 한 번 넣는다.
"""
import json
import os
import shutil
import tempfile
import sqlite3
import threading
import time

from . import config

SCHEMA = """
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
CREATE TABLE IF NOT EXISTS tag_aliases (   -- v4.10.1 한 게임의 태그를 하나로 합쳤을 때 예전 코드(목록에는 없고 찍으면 to_code 로 열림)
  code TEXT PRIMARY KEY,
  to_code TEXT NOT NULL,
  token TEXT,
  require_token INTEGER NOT NULL DEFAULT 0,
  saved_json TEXT NOT NULL,       -- 합치기 전 태그 줄 그대로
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
"""

# 추가 열(향후 버전에서 늘어나는 열)은 여기에 적으면 기존 DB 에 ALTER TABLE ADD COLUMN 으로만 반영한다.
ADDED_COLUMNS = [
    # (table, column, ddl)
    ("coin_ledger", "stars", "stars INTEGER NOT NULL DEFAULT 0"),            # 선생님 지급 별
    ("coin_ledger", "activity", "activity TEXT"),                           # 현실 활동 이름
    ("coin_ledger", "student_seen", "student_seen INTEGER NOT NULL DEFAULT 1"),  # 학생 알림 확인 여부
    ("coin_ledger", "cancelled", "cancelled INTEGER NOT NULL DEFAULT 0"),    # 취소된 지급
    ("tags", "verified_at", "verified_at REAL"),                            # 관리자 휴대폰으로 찍어 확인한 시각
    ("games", "howto_cards_json", "howto_cards_json TEXT"),                 # 그림 설명 카드 관리자 수정값(NULL = 모듈 기본값)
    ("students", "grade_check", "grade_check INTEGER NOT NULL DEFAULT 0"),  # v3.2: 학년 확인 필요(예전 '고등학생'·'성인')
    ("play_sessions", "mode", "mode TEXT NOT NULL DEFAULT 'normal'"),     # normal | assist(보조) | challenge(도전)
    ("play_sessions", "coin_pct", "coin_pct INTEGER NOT NULL DEFAULT 100"), # 한 단계 쉽게/어렵게 코인 보정
    ("play_sessions", "base_level", "base_level TEXT"),                   # 학생 원래 단계
    ("students", "help_lang", "help_lang TEXT"),                          # v3.4: 도움말 언어(ko|ru|zh, NULL = 기기 설정)
    ("students", "login_token", "login_token TEXT"),                      # v3.5: 로그인 카드 바로 로그인 QR 토큰(/l/<token>)
    ("orders", "pickup_code", "pickup_code TEXT"),                        # v3.6: 수령 번호(5자리, 승인 시 부여, app/pickup.py)
    ("orders", "approve_fail", "approve_fail TEXT"),                      # v3.6: 일괄 승인 실패 사유(대기 유지)
    ("games", "stop_at_limit", "stop_at_limit INTEGER NOT NULL DEFAULT 0"),   # v4.10.0: 보상 횟수(reward_limit)를 다 쓰면 더 할 수 없음
    ("coin_ledger", "notice_text", "notice_text TEXT"),                   # v4.3.1: 관리자 차감 학생 알림 문장(NULL = 알림 없음)
]

SCHEMA_VERSION = 3

_local = threading.local()
_db_path = None
_write_lock = threading.RLock()


def db_path():
    global _db_path
    if _db_path is None:
        _db_path = os.path.join(config.data_dir(), "christmas.db")
    return _db_path


def set_db_path(path):
    """테스트용."""
    global _db_path
    _db_path = path
    old = getattr(_local, "conn", None)
    if old is not None:   # v4.8.1 경로를 바꿀 때 예전 연결을 닫는다(닫지 않은 연결 경고)
        try:
            old.close()
        except Exception:
            pass
    _local.__dict__.clear()


def connect():
    conn = getattr(_local, "conn", None)
    path = db_path()
    if conn is not None and getattr(_local, "path", None) == path:
        return conn
    conn = sqlite3.connect(path, timeout=15, isolation_level=None, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute("PRAGMA synchronous=NORMAL")
    conn.execute("PRAGMA busy_timeout=15000")
    conn.execute("PRAGMA foreign_keys=OFF")
    _local.conn = conn
    _local.path = path
    return conn


class tx:
    """쓰기 트랜잭션. 프로세스 내 RLock + BEGIN IMMEDIATE 로 동시 제출 시 중복 지급을 막는다."""

    def __enter__(self):
        _write_lock.acquire()
        self.conn = connect()
        self.conn.execute("BEGIN IMMEDIATE")
        return self.conn

    def __exit__(self, exc_type, exc, tb):
        try:
            if exc_type is None:
                self.conn.execute("COMMIT")
            else:
                self.conn.execute("ROLLBACK")
        finally:
            _write_lock.release()
        return False


def q(sql, args=()):
    return connect().execute(sql, args).fetchall()


def q1(sql, args=()):
    return connect().execute(sql, args).fetchone()


def backup_db(reason="startup", keep=15):
    path = db_path()
    if not os.path.exists(path):
        return None
    bdir = os.path.join(config.data_dir(), "backups")
    os.makedirs(bdir, exist_ok=True)
    name = time.strftime("christmas_%Y%m%d_%H%M%S") + "_" + reason + ".db"
    dest = os.path.join(bdir, name)
    # v4.7.0 인터넷 사이트: backups/ 는 Cloud Storage 폴더(GCS 마운트)라 SQLite 를 바로 쓰지 않고 임시 파일에 만든 뒤 복사
    from . import cloud
    work = os.path.join(tempfile.gettempdir(), name) if cloud.is_cloud() else dest
    try:
        src = sqlite3.connect(path)
        dst = sqlite3.connect(work)
        with dst:
            src.backup(dst)
        src.close()
        dst.close()
        if work != dest:
            shutil.copyfile(work, dest)
            os.remove(work)
    except Exception:  # 백업 실패가 실행을 막지 않도록
        try:
            shutil.copy2(path, dest)
        except Exception:
            return None
    # v4.5.0: 연습 기록 지우기 직전 백업은 [백업으로 되돌리기]용으로 오래된 백업 정리에서 빼고 남겨 둔다
    files = sorted(f for f in os.listdir(bdir) if f.endswith(".db") and "before_practice_reset" not in f)
    for old in files[:-keep]:
        try:
            os.remove(os.path.join(bdir, old))
        except OSError:
            pass
    return dest


def init_db():
    conn = connect()
    conn.executescript(SCHEMA)
    ensure_columns(ADDED_COLUMNS, "columns")
    _schema_version()


def ensure_columns(items, reason):
    """(table, column, ddl) 목록 중 없는 열만 ADD COLUMN. 하나라도 추가하기 전에 DB 를 자동 백업한다(v4.3.1~)."""
    conn = connect()
    missing = []
    for table, col, ddl in items:
        cols = [r["name"] for r in conn.execute(f"PRAGMA table_info({table})")]
        if cols and col not in cols:
            missing.append((table, ddl))
    if not missing:
        return 0
    backup_db("before_" + reason)
    for table, ddl in missing:
        conn.execute(f"ALTER TABLE {table} ADD COLUMN {ddl}")
    return len(missing)


def _schema_version():
    conn = connect()
    row = conn.execute("SELECT version FROM schema_info").fetchone()
    if row is None:
        conn.execute("INSERT INTO schema_info(version) VALUES (?)", (SCHEMA_VERSION,))
    elif row["version"] < SCHEMA_VERSION:
        conn.execute("UPDATE schema_info SET version=?", (SCHEMA_VERSION,))


def get_setting(key, default=None):
    row = q1("SELECT value FROM settings WHERE key=?", (key,))
    if row is None:
        return default
    try:
        return json.loads(row["value"])
    except (TypeError, ValueError):
        return row["value"]


def set_setting(key, value, conn=None):
    c = conn or connect()
    c.execute(
        "INSERT INTO settings(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
        (key, json.dumps(value, ensure_ascii=False)),
    )


def all_settings():
    out = {}
    for r in q("SELECT key,value FROM settings"):
        try:
            out[r["key"]] = json.loads(r["value"])
        except (TypeError, ValueError):
            out[r["key"]] = r["value"]
    return out


def log_admin(action, detail="", conn=None):
    (conn or connect()).execute(
        "INSERT INTO admin_log(at,action,detail) VALUES(?,?,?)", (time.time(), action, detail)
    )
