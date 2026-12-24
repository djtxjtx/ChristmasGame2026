"""v4.2.0 ~ v4.2.2 🎅 산타 마켓(간식마켓) — 키오스크 주문과 직원 결제(산타 마켓 관리 화면)를 한 장부로 처리한다.

장부(별도 결제 장부 없음)
- market_orders(+ market_order_lines) 1건 = 키오스크 주문(A012) 또는 직원 결제(S015). 결제하는 순간 '완료'(done), 환불하면 '환불'(refunded).
  예전 '전달 대기'(waiting) 상태로 남은 주문은 시작할 때 '완료'로 바꾼다(코인 변화 없음, 바꾸기 전 자동 백업).
- 코인: students.coins_spent 증가 + coin_ledger(kind='market', delta<0) 한 줄. 환불은 coins_spent 감소 + coin_ledger(kind='market_refund').
  랭킹은 coins_earned 기준이라 마켓에서 써도 순위가 내려가지 않는다.
- 결제는 db.tx()(프로세스 잠금 + BEGIN IMMEDIATE) 한 트랜잭션에서 잔액·재고·1인 제한·마켓 열림을 다시 확인한다.
  같은 요청 ID(request_id)는 한 번만 처리한다(다시 오면 처음 결과를 그대로 돌려줌).
- 코인 부족(관리 화면): 차감 없이 market_shortages 에 기록(통계), 학생 알림 + 추천 게임.

권한
- 키오스크: 관리자 PC 에서 만든 6자리 연결 코드(5분)로 기기 등록 → HttpOnly 쿠키(xmas_kiosk). 키오스크 API 만 쓸 수 있다.
  기기를 끊으면(revoked) 바로 401. 학생 확인 토큰은 주문 1번에만 쓰인다(결제·[처음으로] 뒤 폐기).
- 산타 마켓 관리 화면: 직원 PIN(4자리, PBKDF2) → HttpOnly 쿠키(xmas_market, 2시간). PIN 을 바꾸면 모든 세션 종료. 5번 틀리면 5분 잠금.
- 학생 PIN(키오스크·관리 화면 '학생 PIN 확인'): 5번 틀리면 60초 잠금(학생별).
- 마켓 이름·금액 버튼·문장 틀·학년대 버튼은 설정값(app/seed/market.json 기본값 → settings).
"""
import csv
import io
import json
import os
import re
import secrets
import threading
import time
import unicodedata

from . import config, db, hangul, market_voice, security

SEED_FILE = os.path.join(os.path.dirname(__file__), "seed", "market.json")
MODES = ("staff", "kiosk", "both")
STAFF_SESSION_SEC = 7200
STAFF_SESSION_ADMIN_SEC = 12 * 3600   # v4.9.0 관리자가 [선생님용 키오스크 열기]로 연 기기: 행사 하루 동안
PAIR_CODE_SEC = 300
STAFF_FAIL_MAX, STAFF_LOCK_SEC = 5, 300
STUDENT_FAIL_MAX, STUDENT_LOCK_SEC = 5, 60
PAIR_FAIL_MAX, PAIR_LOCK_SEC = 10, 300
AMOUNT_MAX = 100000
QTY_MAX = 50
LOW_STOCK = 5
STATUS_LABEL = {"done": "완료", "refunded": "환불"}
LEGACY_WAITING = ("waiting", "pending", "전달 대기", "ready")
SOURCE_LABEL = {"kiosk": "키오스크", "staff": "직원"}

SCHEMA = """
CREATE TABLE IF NOT EXISTS market_categories (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  name_ru TEXT NOT NULL DEFAULT '',
  name_zh TEXT NOT NULL DEFAULT '',
  sort_order INTEGER NOT NULL DEFAULT 0,
  archived INTEGER NOT NULL DEFAULT 0,
  created_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS market_items (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  category_id INTEGER,
  name TEXT NOT NULL,
  name_ru TEXT NOT NULL DEFAULT '',
  name_zh TEXT NOT NULL DEFAULT '',
  read_name TEXT NOT NULL DEFAULT '',
  price INTEGER NOT NULL,
  stock INTEGER,                         -- NULL = 무제한
  per_limit INTEGER NOT NULL DEFAULT 0,  -- 0 = 제한 없음
  allergy TEXT NOT NULL DEFAULT '',
  image_file TEXT,
  on_sale INTEGER NOT NULL DEFAULT 1,    -- 관리자: 판매 중(꺼지면 화면에 안 보임)
  sold_out INTEGER NOT NULL DEFAULT 0,   -- 품절 / 다시 판매 (관리 화면·관리자 PC)
  archived INTEGER NOT NULL DEFAULT 0,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at REAL NOT NULL,
  updated_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS market_orders (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  order_no TEXT NOT NULL UNIQUE,
  source TEXT NOT NULL,                  -- kiosk | staff
  student_id INTEGER NOT NULL,
  total INTEGER NOT NULL,
  memo TEXT NOT NULL DEFAULT '',
  items_text TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT 'done',   -- done(완료) | refunded(환불) | (예전) waiting(전달 대기)
  request_id TEXT UNIQUE,
  device_id INTEGER,
  device_name TEXT NOT NULL DEFAULT '',
  balance_after INTEGER,
  announce TEXT NOT NULL DEFAULT '',
  created_at REAL NOT NULL,
  refunded_at REAL,
  refund_by TEXT
);
CREATE INDEX IF NOT EXISTS ix_mo_student ON market_orders(student_id, id);
CREATE INDEX IF NOT EXISTS ix_mo_created ON market_orders(created_at);
CREATE TABLE IF NOT EXISTS market_order_lines (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  order_id INTEGER NOT NULL,
  item_id INTEGER,
  name TEXT NOT NULL,
  read_name TEXT NOT NULL DEFAULT '',
  qty INTEGER NOT NULL,
  price_each INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS ix_mol_order ON market_order_lines(order_id);
CREATE TABLE IF NOT EXISTS market_shortages (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  student_id INTEGER NOT NULL,
  amount INTEGER NOT NULL,
  balance INTEGER NOT NULL,
  short INTEGER NOT NULL,
  memo TEXT NOT NULL DEFAULT '',
  source TEXT NOT NULL DEFAULT 'staff',
  recommend TEXT NOT NULL DEFAULT '',
  request_id TEXT UNIQUE,
  created_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS market_devices (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  token_hash TEXT UNIQUE,
  created_at REAL NOT NULL,
  last_seen REAL,
  revoked INTEGER NOT NULL DEFAULT 0,
  revoked_at REAL
);
CREATE TABLE IF NOT EXISTS market_pair_codes (
  code TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  created_at REAL NOT NULL,
  expires_at REAL NOT NULL,
  used_at REAL,
  device_id INTEGER
);
CREATE TABLE IF NOT EXISTS market_staff_sessions (
  token_hash TEXT PRIMARY KEY,
  created_at REAL NOT NULL,
  expires_at REAL NOT NULL,
  last_seen REAL,
  client TEXT NOT NULL DEFAULT '',
  revoked INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS market_pin_state (
  scope TEXT PRIMARY KEY,
  fails INTEGER NOT NULL DEFAULT 0,
  locked_until REAL NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS market_auth (
  token_hash TEXT PRIMARY KEY,
  student_id INTEGER NOT NULL,
  device TEXT NOT NULL,                  -- kiosk:<id> | staff
  created_at REAL NOT NULL,
  expires_at REAL NOT NULL,
  used_at REAL
);
"""
# v4.6.0~v4.6.3 산타 마켓 포인트 주기·빼기 기록(담당 선생님). 잔액을 덮어쓰지 않고 coin_ledger 에 줄을 더한다.
SCHEMA_POINTS = """
CREATE TABLE IF NOT EXISTS market_points (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  request_id TEXT UNIQUE,
  student_id INTEGER NOT NULL,
  kind TEXT NOT NULL,                    -- give(주기) | take(빼기)
  amount INTEGER NOT NULL,
  reason TEXT NOT NULL DEFAULT '',
  staff_id INTEGER,
  staff_name TEXT NOT NULL DEFAULT '',
  balance_before INTEGER,
  balance_after INTEGER,
  ledger_id INTEGER,
  created_at REAL NOT NULL,
  undone_at REAL,
  undone_by TEXT,
  undo_ledger_id INTEGER
);
CREATE INDEX IF NOT EXISTS ix_mp_student ON market_points(student_id, id);
CREATE INDEX IF NOT EXISTS ix_mp_created ON market_points(created_at);
"""
TABLES = ("market_categories", "market_items", "market_orders", "market_order_lines", "market_shortages",
          "market_devices", "market_pair_codes", "market_staff_sessions", "market_pin_state", "market_auth")


class MarketError(Exception):
    def __init__(self, msg, status=400, **extra):
        super().__init__(msg)
        self.status = status
        self.extra = extra


def now():
    # play 모듈의 시계를 함께 쓴다(테스트에서 시간을 앞당길 수 있게).
    from . import play
    return play.time.time()


def _h(v):
    import hashlib
    return hashlib.sha256(str(v).encode()).hexdigest()   # 무작위 토큰(추측 불가) 조회용 — 비밀번호에는 쓰지 않는다


# ---------------------------------------------------------------- 설정·스키마
_seed = {"mtime": None, "data": {}}
_seed_lock = threading.Lock()


def seed_settings():
    with _seed_lock:
        try:
            mt = os.path.getmtime(SEED_FILE)
            if mt != _seed["mtime"]:
                with open(SEED_FILE, encoding="utf-8") as f:
                    _seed["data"] = json.load(f).get("settings") or {}
                _seed["mtime"] = mt
        except (OSError, ValueError):
            pass
        return json.loads(json.dumps(_seed["data"]))


def setting(key):
    seed = seed_settings()
    v = db.get_setting(key, None)
    if v is None:
        return seed.get(key)
    if isinstance(seed.get(key), dict) and isinstance(v, dict):
        d = dict(seed[key])
        d.update(v)
        return d
    return v


def ensure():
    """표 추가(CREATE IF NOT EXISTS) + 기본 설정(없는 키만) + 예전 '전달 대기' 주문 → '완료'. 바꾸기 전 자동 백업."""
    c = db.connect()
    have = {r["name"] for r in c.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    if not set(TABLES) <= have:
        db.backup_db("market_v420")
    c.executescript(SCHEMA)
    c.executescript(SCHEMA_POINTS)   # v4.6.0 포인트 주기·빼기(바꾸기 전 백업은 staff.prepare 의 before_v460)
    cols = {r["name"] for r in c.execute("PRAGMA table_info(market_items)")}
    if "sold_out" not in cols:   # 예전 표에 열 추가만
        c.execute("ALTER TABLE market_items ADD COLUMN sold_out INTEGER NOT NULL DEFAULT 0")
    for k, v in seed_settings().items():
        if db.get_setting(k) is None:
            db.set_setting(k, v)
    migrate_waiting()


def migrate_waiting():
    """v4.2.2: '전달 대기' 단계 없앰 — 남은 주문을 '완료'로(코인·재고 변화 없음). 반환: 바꾼 건수."""
    q = ",".join("?" * len(LEGACY_WAITING))
    n = db.q1(f"SELECT COUNT(*) AS n FROM market_orders WHERE status IN ({q})", LEGACY_WAITING)["n"]
    if not n:
        return 0
    db.backup_db("market_v422_done")
    with db.tx() as c:
        c.execute(f"UPDATE market_orders SET status='done' WHERE status IN ({q})", LEGACY_WAITING)
        db.log_admin("market_waiting_done", f"v4.2.2 전달 대기 주문 {n}건 → 완료(코인 변화 없음)", c)
    return n


def enabled():
    return bool(setting("market_enabled"))


def mode():
    m = setting("market_mode")
    return m if m in MODES else "staff"


def staff_screen_on():
    return enabled() and mode() in ("staff", "both")


def kiosk_screen_on():
    return enabled() and mode() in ("kiosk", "both")


def market_name():
    return str(setting("market_name") or "").strip() or "마켓"


def plain_name():
    """코인 내역용 이름: 앞쪽 이모지·기호를 뺀 마켓 이름(예: '🎅 산타 마켓' → '산타 마켓')."""
    n = market_name()
    i = 0
    while i < len(n) and not (n[i].isalnum() or 0xAC00 <= ord(n[i]) <= 0xD7A3):
        i += 1
    return n[i:].strip() or n


def tag_active():
    """SHOP 태그 → 마켓 안내(선물 상점이 꺼져 있을 때)."""
    return enabled() and bool(setting("market_tag_enabled"))


def is_open():
    if not enabled() or not setting("market_open"):
        return False
    from . import event_state
    if event_state.is_ended() and not setting("market_after_event"):
        return False
    return True


def closed_reason():
    if not enabled():
        return "off"
    if not setting("market_open"):
        return "closed"
    if not is_open():
        return "event_ended"
    return None


def timing():
    return setting("market_timing") or {}


def bands():
    out = []
    for b in setting("market_bands") or []:
        if isinstance(b, dict) and b.get("label"):
            out.append({"label": str(b["label"])[:20], "grades": [str(g) for g in b.get("grades") or []]})
    return out


def amounts(key):
    out = []
    for v in setting(key) or []:
        try:
            v = int(v)
        except (TypeError, ValueError):
            continue
        if 0 < v <= AMOUNT_MAX and v not in out:
            out.append(v)
    return out[:10]


def clean_text(v, limit=60):
    s = "".join(ch if ch >= " " else " " for ch in str(v or "")).strip()
    return " ".join(s.split())[:limit]


# ---------------------------------------------------------------- 잠금(비밀번호 틀림)
def _lock_check(c, scope, ok, t, max_fail, lock_sec, label):
    r = c.execute("SELECT * FROM market_pin_state WHERE scope=?", (scope,)).fetchone()
    if r and r["locked_until"] > t:
        left = int(r["locked_until"] - t) + 1
        raise MarketError(f"비밀번호를 여러 번 틀려 {left}초 뒤에 다시 할 수 있어요.", 429, locked=True, wait_sec=left)
    if ok:
        c.execute("INSERT INTO market_pin_state(scope,fails,locked_until) VALUES(?,0,0) ON CONFLICT(scope) DO UPDATE SET fails=0", (scope,))
        return None
    fails = (r["fails"] if r else 0) + 1
    if fails >= max_fail:
        c.execute("INSERT INTO market_pin_state(scope,fails,locked_until) VALUES(?,0,?) ON CONFLICT(scope) DO UPDATE SET fails=0, locked_until=excluded.locked_until",
                  (scope, t + lock_sec))
        db.log_admin("market_pin_lock", f"{label} 비밀번호 {max_fail}회 오류 → {lock_sec}초 잠금", c)
        return MarketError(f"비밀번호를 {max_fail}번 틀려 {lock_sec}초 동안 잠겼어요.", 429, locked=True, wait_sec=lock_sec)
    c.execute("INSERT INTO market_pin_state(scope,fails,locked_until) VALUES(?,?,0) ON CONFLICT(scope) DO UPDATE SET fails=excluded.fails", (scope, fails))
    return MarketError("비밀번호가 맞지 않아요.", 403, wrong_pin=True, left=max_fail - fails)


# ---------------------------------------------------------------- 직원 PIN · 세션
def valid_staff_pin(pin):
    return isinstance(pin, str) and len(pin) == 4 and pin.isdigit()


def staff_pin_set():
    from . import staff
    if staff.staff_mode():   # v4.6.0 담당 선생님이 1명이라도 등록되면 담당자 비밀번호만 쓴다
        return staff.has_market_staff()
    return bool(db.get_setting("market_staff_pin_hash"))


def _check_staff_pin(c, pin):
    from . import staff
    if staff.staff_mode(c):
        return staff.match_pin(c, str(pin or ""), "market") is not None
    stored = db.get_setting("market_staff_pin_hash")
    if not stored or not valid_staff_pin(pin):
        return False
    ok, upgrade = security.check_pin_hash(pin, stored)
    if ok and upgrade:
        db.set_setting("market_staff_pin_hash", security.hash_secret(pin), c)
    return ok


def set_staff_pin(pin, by="관리자"):
    pin = str(pin or "")
    if not valid_staff_pin(pin):
        raise MarketError("직원 PIN 은 숫자 4자리로 정해 주세요.")
    with db.tx() as c:
        db.set_setting("market_staff_pin_hash", security.hash_secret(pin), c)
        n = c.execute("UPDATE market_staff_sessions SET revoked=1 WHERE revoked=0").rowcount
        db.log_admin("market_staff_pin", f"직원 PIN 변경 — 관리 화면 로그인 {n}개 종료 ({by})", c)
    return n


def staff_pin_ok(pin, scope_key):
    """키오스크 직원 메뉴·관리 화면 로그인 확인용. 틀리면 잠금 횟수에 포함."""
    t = now()
    pin = str(pin or "")
    with db.tx() as c:
        if not staff_pin_set():
            raise MarketError("직원 PIN 이 아직 정해지지 않았어요. 관리자 화면에서 정해 주세요.", 409, no_pin=True)
        err = _lock_check(c, "staff:" + scope_key, _check_staff_pin(c, pin), t, STAFF_FAIL_MAX, STAFF_LOCK_SEC, "직원(" + scope_key + ")")
    if err:
        raise err
    return True


def staff_login(pin, client="?"):
    staff_pin_ok(pin, "login:" + str(client)[:60])
    return _new_staff_session(client, STAFF_SESSION_SEC)


def _new_staff_session(client, sec):
    t = now()
    tok = secrets.token_urlsafe(32)
    with db.tx() as c:
        c.execute("INSERT INTO market_staff_sessions(token_hash,created_at,expires_at,last_seen,client) VALUES(?,?,?,?,?)",
                  (_h(tok), t, t + sec, t, str(client)[:60]))
    return tok


# ---------------------------------------------------------------- v4.9.0 관리자가 지금 이 기기를 키오스크로 열기
def _turn_on(screen):
    """꺼져 있으면 마켓을 켜고, 그 화면이 열리는 운영 방식으로 바꾼다(다른 화면은 그대로 둔다)."""
    if not enabled():
        db.set_setting("market_enabled", True)
        db.log_admin("market_settings", "키오스크 열기 → 마켓 사용 켬")
    if mode() not in (screen, "both"):
        db.set_setting("market_mode", "both")
        db.log_admin("market_settings", "키오스크 열기 → 운영 방식 '둘 다'")


def open_kiosk_here(old_token=None, name=""):
    """관리자로 들어온 기기를 연결 코드 없이 학생용 키오스크로 등록. 이미 연결된 기기면 그 연결을 그대로 쓴다. → (토큰, 이름)."""
    _turn_on("kiosk")
    dev = device_for(old_token)
    if dev:
        return old_token, dev["name"]
    t = now()
    name = clean_text(name, 30)
    tok = secrets.token_urlsafe(32)
    with db.tx() as c:
        name = name or f"키오스크 {c.execute('SELECT COUNT(*) FROM market_devices').fetchone()[0] + 1}"
        cur = c.execute("INSERT INTO market_devices(name,token_hash,created_at,last_seen) VALUES(?,?,?,?)", (name, _h(tok), t, t))
        db.log_admin("market_device_pair", f"키오스크 연결(관리자가 이 기기에서 열기): {name} (#{cur.lastrowid})", c)
    return tok, name


def open_staff_here(client="?"):
    """관리자로 들어온 기기에서 선생님용 키오스크(관리 화면)를 직원 PIN 없이 연다. → 토큰."""
    _turn_on("staff")
    db.log_admin("market_staff_open", "선생님용 키오스크 열기(관리자 로그인 기기)")
    return _new_staff_session("admin:" + str(client), STAFF_SESSION_ADMIN_SEC)


def staff_session(tok):
    if not tok:
        return None
    r = db.q1("SELECT * FROM market_staff_sessions WHERE token_hash=?", (_h(tok),))
    if not r or r["revoked"] or r["expires_at"] <= now():
        return None
    return {"hash": r["token_hash"], "expires_at": r["expires_at"]}


def staff_logout(tok):
    with db.tx() as c:
        c.execute("UPDATE market_staff_sessions SET revoked=1 WHERE token_hash=?", (_h(tok or ""),))


# ---------------------------------------------------------------- 키오스크 기기
def new_pair_code(name=""):
    t = now()
    name = clean_text(name, 30)
    with db.tx() as c:
        if not name:
            n = c.execute("SELECT COUNT(*) FROM market_devices").fetchone()[0] + 1
            name = f"키오스크 {n}"
        for _ in range(50):
            code = f"{secrets.randbelow(1000000):06d}"
            r = c.execute("SELECT * FROM market_pair_codes WHERE code=?", (code,)).fetchone()
            if r and r["expires_at"] > t and not r["used_at"]:
                continue
            c.execute("INSERT INTO market_pair_codes(code,name,created_at,expires_at) VALUES(?,?,?,?) "
                      "ON CONFLICT(code) DO UPDATE SET name=excluded.name, created_at=excluded.created_at, expires_at=excluded.expires_at, used_at=NULL, device_id=NULL",
                      (code, name, t, t + PAIR_CODE_SEC))
            db.log_admin("market_pair_code", f"키오스크 연결 코드 발급: {name}", c)
            return {"code": code, "name": name, "expires_at": t + PAIR_CODE_SEC, "expires_in": PAIR_CODE_SEC}
    raise MarketError("연결 코드를 만들지 못했어요. 다시 눌러 주세요.", 503)


def pair(code, client="?"):
    """키오스크 태블릿이 연결 코드를 넣음 → (토큰, 기기 이름)."""
    t = now()
    code = str(code or "").strip()
    tok = secrets.token_urlsafe(32)
    with db.tx() as c:
        r = c.execute("SELECT * FROM market_pair_codes WHERE code=?", (code,)).fetchone() if re.match(r"^\d{6}$", code) else None
        ok = bool(r and not r["used_at"] and r["expires_at"] > t)
        err = _lock_check(c, "pair:" + str(client)[:60], ok, t, PAIR_FAIL_MAX, PAIR_LOCK_SEC, "키오스크 연결")
        if not err:
            cur = c.execute("INSERT INTO market_devices(name,token_hash,created_at,last_seen) VALUES(?,?,?,?)", (r["name"], _h(tok), t, t))
            c.execute("UPDATE market_pair_codes SET used_at=?, device_id=? WHERE code=?", (t, cur.lastrowid, code))
            db.log_admin("market_device_pair", f"키오스크 연결: {r['name']} (#{cur.lastrowid})", c)
            name = r["name"]
    if err:
        if err.extra.get("wrong_pin"):
            err = MarketError("연결 코드가 맞지 않거나 5분이 지났어요. 관리자 화면에서 새 코드를 받아 주세요.", 403, bad_code=True)
        raise err
    return tok, name


def device_for(tok):
    if not tok:
        return None
    r = db.q1("SELECT * FROM market_devices WHERE token_hash=?", (_h(tok),))
    if not r or r["revoked"]:
        return None
    if not r["last_seen"] or now() - r["last_seen"] > 30:
        with db.tx() as c:
            c.execute("UPDATE market_devices SET last_seen=? WHERE id=?", (now(), r["id"]))
    return r


def revoke_device(did):
    with db.tx() as c:
        r = c.execute("SELECT * FROM market_devices WHERE id=?", (did,)).fetchone()
        if not r:
            raise MarketError("기기를 찾을 수 없어요.", 404)
        c.execute("UPDATE market_devices SET revoked=1, revoked_at=? WHERE id=?", (now(), did))
        c.execute("UPDATE market_auth SET used_at=? WHERE device=? AND used_at IS NULL", (now(), f"kiosk:{did}"))
        db.log_admin("market_device_revoke", f"키오스크 연결 끊기: {r['name']} (#{did})", c)


def devices():
    t = now()
    return [{"id": r["id"], "name": r["name"], "created_at": r["created_at"], "last_seen": r["last_seen"], "revoked": bool(r["revoked"]),
             "online": bool(r["last_seen"] and t - r["last_seen"] < 120 and not r["revoked"])}
            for r in db.q("SELECT * FROM market_devices ORDER BY revoked, id")]


# ---------------------------------------------------------------- 학생 찾기
def _pr(alias=""):
    """v4.5.0 통계·목록·내보내기: 평소에는 실제 결제만, 리허설 중에는 연습 결제만."""
    from . import practice
    return practice.and_real(alias)


def _practice_cond():
    from . import practice
    return practice.real_students()


def _active_students(c=None):
    from . import practice   # v4.5.0: 연습 학생은 리허설 중에만 이름 찾기에 나옴
    return (c or db.connect()).execute(f"SELECT id, name, grade, coins_earned, coins_spent FROM students WHERE disabled=0{practice.real_students()}").fetchall()


def labels(rows):
    """동명이인이면 이름 뒤에 학년: '김하늘 (초3)'. rows: [{name, grade}...] → 같은 순서의 표시 이름."""
    cnt = {}
    for r in rows:
        cnt[r["name"]] = cnt.get(r["name"], 0) + 1
    return [r["name"] + (f" ({r['grade']})" if cnt[r["name"]] > 1 else "") for r in rows]


def band_grades(band):
    bs = bands()
    try:
        i = int(band)
    except (TypeError, ValueError):
        return None
    return set(bs[i]["grades"]) if 0 <= i < len(bs) else None


def balance(c, sid):
    from . import shop
    st = c.execute("SELECT coins_earned, coins_spent FROM students WHERE id=?", (sid,)).fetchone()
    if not st:
        return 0
    return st["coins_earned"] - st["coins_spent"] - shop.reserved_coins(c, sid)


def kiosk_students(band):
    """키오스크 이름 버튼: 이름(동명이인은 학년)만 — 코인 잔액은 보내지 않는다."""
    gs = band_grades(band)
    if gs is None:
        raise MarketError("학년대를 골라 주세요.")
    rows = sorted([r for r in _active_students() if r["grade"] in gs], key=lambda r: (r["name"], r["grade"]))
    return [{"id": r["id"], "label": lb, "name": r["name"], "cho": hangul.choseong(r["name"])[:1]} for r, lb in zip(rows, labels(rows))]


def kiosk_find(login_id):
    """키오스크 아이디 입력: 아이디(= 가입한 이름)가 정확히 같은 학생만. 코인은 보내지 않는다(비밀번호 확인 뒤에만)."""
    q = "".join(unicodedata.normalize("NFC", str(login_id or "")).split())[:20]   # 아이패드 키보드의 풀어쓴 한글·끝 빈칸도 맞게
    for r in _active_students() if q else []:
        if "".join(unicodedata.normalize("NFC", r["name"]).split()) == q:
            return {"id": r["id"], "name": r["name"], "label": r["name"]}
    raise MarketError("없는 아이디예요. 아이디를 다시 확인해 주세요.", 404, no_student=True)


def staff_search(q="", band=None, limit=30):
    """관리 화면 이름 조회: 부분·초성·조합 중 검색 + 학년대 필터. 결과: 이름·학년·현재 코인."""
    c = db.connect()
    gs = band_grades(band) if band not in (None, "") else None
    q = clean_text(q, 20)
    rows = [r for r in _active_students(c) if (gs is None or r["grade"] in gs) and hangul.matches(r["name"], q)]
    if not q and gs is None:
        return []
    rows.sort(key=lambda r: (not r["name"].startswith(q) if q else False, r["name"], r["grade"]))
    rows = rows[:limit]
    return [{"id": r["id"], "name": r["name"], "grade": r["grade"], "label": lb, "coins": balance(c, r["id"])}
            for r, lb in zip(rows, labels(rows))]


def verify_student(sid, pin, device):
    """학생 본인 PIN 확인(5번 틀리면 60초 잠금) → 주문 1번용 확인 토큰."""
    t = now()
    pin = str(pin or "")
    with db.tx() as c:
        st = c.execute(f"SELECT * FROM students WHERE id=? AND disabled=0{_practice_cond()}", (sid,)).fetchone()
        if not st:
            raise MarketError("학생을 찾을 수 없어요.", 404)
        ok = security.valid_pin(pin) and security.check_secret(pin, st["pin_hash"])
        err = _lock_check(c, f"stu:{sid}", ok, t, STUDENT_FAIL_MAX, STUDENT_LOCK_SEC, f"학생 {st['name']}")
        if not err:
            c.execute("UPDATE market_auth SET used_at=? WHERE device=? AND used_at IS NULL", (t, device))   # 이 기기의 이전 확인은 폐기
            tok = secrets.token_urlsafe(24)
            ttl = int(timing().get("auth_sec") or 300)
            c.execute("INSERT INTO market_auth(token_hash,student_id,device,created_at,expires_at) VALUES(?,?,?,?,?)",
                      (_h(tok), sid, device, t, t + ttl))
            bal = balance(c, sid)
    if err:
        raise err
    return {"auth": tok, "name": st["name"], "grade": st["grade"], "coins": bal}


def _auth_row(c, tok, device):
    r = c.execute("SELECT * FROM market_auth WHERE token_hash=?", (_h(tok or ""),)).fetchone()
    if not r or r["device"] != device or r["used_at"] or r["expires_at"] <= now():
        return None
    return r


def drop_auth(tok, device):
    with db.tx() as c:
        c.execute("UPDATE market_auth SET used_at=? WHERE token_hash=? AND device=? AND used_at IS NULL", (now(), _h(tok or ""), device))


# ---------------------------------------------------------------- 메뉴
def _cat_json(r):
    return {"id": r["id"], "name": r["name"], "name_ru": r["name_ru"], "name_zh": r["name_zh"], "sort_order": r["sort_order"], "archived": bool(r["archived"])}


def image_url(key):
    return f"/media/market/{key}_s.webp" if key else None


def item_json(r, sold=None, admin=False):
    d = {"id": r["id"], "category_id": r["category_id"], "name": r["name"], "name_ru": r["name_ru"], "name_zh": r["name_zh"],
         "price": r["price"], "stock": r["stock"], "per_limit": r["per_limit"], "allergy": r["allergy"], "image": image_url(r["image_file"]),
         "sold_out": bool(r["sold_out"]) or (r["stock"] is not None and r["stock"] <= 0), "read_name": r["read_name"]}
    if admin:
        d.update({"on_sale": bool(r["on_sale"]), "archived": bool(r["archived"]), "manual_sold_out": bool(r["sold_out"]),
                  "sort_order": r["sort_order"], "sold": sold or 0, "low_stock": r["stock"] is not None and r["stock"] <= LOW_STOCK})
    return d


def menu(student_id=None):
    """키오스크·관리 화면·학생 안내용 메뉴(판매 중 + 보관 안 됨). student_id 가 있으면 1인 제한 남은 수."""
    c = db.connect()
    cats = [_cat_json(r) for r in c.execute("SELECT * FROM market_categories WHERE archived=0 ORDER BY sort_order, id")]
    items = []
    bought = _bought(c, student_id) if student_id else {}
    for r in c.execute("SELECT * FROM market_items WHERE archived=0 AND on_sale=1 ORDER BY sort_order, id"):
        d = item_json(r)
        if student_id is not None and r["per_limit"]:
            d["limit_left"] = max(0, r["per_limit"] - bought.get(r["id"], 0))
        items.append(d)
    used = {i["category_id"] for i in items}
    cats = [x for x in cats if x["id"] in used]
    if any(i["category_id"] not in {x["id"] for x in cats} for i in items):
        cats.append({"id": None, "name": "", "name_ru": "", "name_zh": "", "sort_order": 9999, "archived": False})
    return {"categories": cats, "items": items}


def _bought(c, sid):
    out = {}
    for r in c.execute("SELECT l.item_id, SUM(l.qty) AS q FROM market_order_lines l JOIN market_orders o ON o.id=l.order_id "
                       "WHERE o.student_id=? AND o.status<>'refunded' AND l.item_id IS NOT NULL GROUP BY l.item_id", (sid,)):
        out[r["item_id"]] = r["q"]
    return out


ITEM_FIELDS = ("category_id", "name", "name_ru", "name_zh", "read_name", "price", "stock", "per_limit", "allergy", "on_sale", "sold_out", "archived")


def clean_item(b, partial=False):
    out = {}
    for k in ITEM_FIELDS:
        if k not in b:
            continue
        v = b[k]
        if k in ("name", "name_ru", "name_zh", "read_name"):
            out[k] = clean_text(v, 30)
        elif k == "allergy":
            out[k] = clean_text(v, 60)
        elif k == "price":
            try:
                v = int(v)
            except (TypeError, ValueError):
                raise MarketError("가격은 숫자로 넣어 주세요.")
            if not 1 <= v <= AMOUNT_MAX:
                raise MarketError("가격은 1코인 이상으로 넣어 주세요.")
            out[k] = v
        elif k == "stock":
            if v in (None, "", "unlimited", "무제한"):
                out[k] = None
            else:
                try:
                    v = int(v)
                except (TypeError, ValueError):
                    raise MarketError("재고는 숫자로 넣어 주세요(비우면 무제한).")
                if v < 0 or v > 100000:
                    raise MarketError("재고는 0 이상으로 넣어 주세요.")
                out[k] = v
        elif k == "per_limit":
            try:
                v = int(v or 0)
            except (TypeError, ValueError):
                raise MarketError("1인 구매 제한은 숫자로 넣어 주세요(0 = 제한 없음).")
            out[k] = max(0, min(999, v))
        elif k == "category_id":
            try:
                out[k] = int(v) if v not in (None, "", "0") else None
            except (TypeError, ValueError):
                out[k] = None
        else:
            out[k] = 1 if v in (True, 1, "1", "true", "on") else 0
    if not partial and not out.get("name"):
        raise MarketError("메뉴 이름을 넣어 주세요.")
    if "name" in out and not out["name"]:
        raise MarketError("메뉴 이름을 넣어 주세요.")
    if not partial and "price" not in out:
        raise MarketError("가격을 넣어 주세요.")
    return out


def save_item(iid, b, image_key=None):
    t = now()
    vals = clean_item(b, partial=iid is not None)
    if image_key:
        vals["image_file"] = image_key
    with db.tx() as c:
        if iid is None:
            vals.setdefault("sort_order", (c.execute("SELECT COALESCE(MAX(sort_order),0) FROM market_items").fetchone()[0] or 0) + 10)
            vals["created_at"] = vals["updated_at"] = t
            cols = list(vals)
            cur = c.execute(f"INSERT INTO market_items({','.join(cols)}) VALUES({','.join('?' * len(cols))})", [vals[k] for k in cols])
            iid = cur.lastrowid
            db.log_admin("market_item_add", f"{vals['name']} {vals['price']}코인", c)
        else:
            if not c.execute("SELECT 1 FROM market_items WHERE id=?", (iid,)).fetchone():
                raise MarketError("메뉴를 찾을 수 없어요.", 404)
            if vals:
                vals["updated_at"] = t
                c.execute(f"UPDATE market_items SET {','.join(k + '=?' for k in vals)} WHERE id=?", list(vals.values()) + [iid])
                db.log_admin("market_item_edit", f"#{iid} " + ",".join(sorted(vals)), c)
    return iid


def set_sold_out(iid, sold_out, by):
    with db.tx() as c:
        r = c.execute("SELECT * FROM market_items WHERE id=?", (iid,)).fetchone()
        if not r:
            raise MarketError("메뉴를 찾을 수 없어요.", 404)
        c.execute("UPDATE market_items SET sold_out=?, updated_at=? WHERE id=?", (1 if sold_out else 0, now(), iid))
        db.log_admin("market_sold_out" if sold_out else "market_resale", f"{r['name']} ({by})", c)


def move_item(iid, direction):
    with db.tx() as c:
        rows = c.execute("SELECT id FROM market_items WHERE archived=0 ORDER BY sort_order, id").fetchall()
        ids = [r["id"] for r in rows]
        if iid not in ids:
            raise MarketError("메뉴를 찾을 수 없어요.", 404)
        i = ids.index(iid)
        j = i - 1 if direction == "up" else i + 1
        if 0 <= j < len(ids):
            ids[i], ids[j] = ids[j], ids[i]
        for n, x in enumerate(ids):
            c.execute("UPDATE market_items SET sort_order=? WHERE id=?", ((n + 1) * 10, x))


def save_category(cid, b):
    name = clean_text(b.get("name"), 20)
    t = now()
    with db.tx() as c:
        if cid is None:
            if not name:
                raise MarketError("카테고리 이름을 넣어 주세요.")
            so = (c.execute("SELECT COALESCE(MAX(sort_order),0) FROM market_categories").fetchone()[0] or 0) + 10
            cur = c.execute("INSERT INTO market_categories(name,name_ru,name_zh,sort_order,created_at) VALUES(?,?,?,?,?)",
                            (name, clean_text(b.get("name_ru"), 20), clean_text(b.get("name_zh"), 20), so, t))
            db.log_admin("market_cat_add", name, c)
            return cur.lastrowid
        r = c.execute("SELECT * FROM market_categories WHERE id=?", (cid,)).fetchone()
        if not r:
            raise MarketError("카테고리를 찾을 수 없어요.", 404)
        sets = {}
        for k in ("name", "name_ru", "name_zh"):
            if k in b:
                sets[k] = clean_text(b[k], 20)
        if "archived" in b:
            sets["archived"] = 1 if b["archived"] else 0
        if "move" in b:
            rows = [x["id"] for x in c.execute("SELECT id FROM market_categories ORDER BY sort_order, id")]
            i = rows.index(cid)
            j = i - 1 if b["move"] == "up" else i + 1
            if 0 <= j < len(rows):
                rows[i], rows[j] = rows[j], rows[i]
            for n, x in enumerate(rows):
                c.execute("UPDATE market_categories SET sort_order=? WHERE id=?", ((n + 1) * 10, x))
        if sets.get("name") == "":
            raise MarketError("카테고리 이름을 넣어 주세요.")
        if sets:
            c.execute(f"UPDATE market_categories SET {','.join(k + '=?' for k in sets)} WHERE id=?", list(sets.values()) + [cid])
        return cid


def admin_menu():
    c = db.connect()
    sold = {r["item_id"]: r["q"] for r in c.execute(
        "SELECT l.item_id, SUM(l.qty) AS q FROM market_order_lines l JOIN market_orders o ON o.id=l.order_id WHERE o.status<>'refunded' GROUP BY l.item_id")}
    return {"categories": [_cat_json(r) for r in c.execute("SELECT * FROM market_categories ORDER BY sort_order, id")],
            "items": [item_json(r, sold.get(r["id"]), admin=True) for r in c.execute("SELECT * FROM market_items ORDER BY archived, sort_order, id")],
            "presets": presets()}


# ---------------------------------------------------------------- 결제
def _fmt_lines(lines):
    return ", ".join(f"{x['name']} {x['qty']}" for x in lines)


def _voice_cfg():
    return setting("market_voice") or {}


def _words():
    v = _voice_cfg()
    return {"unit": v.get("unit") or "개", "and_more": v.get("and_more") or "외 {n}가지"}


def _ledger_text(kind, **vals):
    tpl = (setting("market_ledger") or {}).get(kind) or ""
    vals.setdefault("마켓", plain_name())
    return market_voice.fill(tpl, vals)[:200]


def _notice_text(kind, **vals):
    tpl = (setting("market_notice") or {}).get(kind) or ""
    vals.setdefault("마켓", market_name())
    return market_voice.fill(tpl, vals)[:200]


def _push_notice(c, sid, ref, icon, text):
    c.execute("INSERT OR IGNORE INTO student_notices(student_id,kind,ref,icon,text,link,created_at) VALUES(?,?,?,?,?,?,?)",
              (sid, "market", ref, icon, text[:200], "/me", now()))


def _next_no(c, source):
    pre = (setting("market_order_prefix") or {}).get(source) or ("A" if source == "kiosk" else "S")
    pre = re.sub(r"[^A-Za-z]", "", str(pre))[:2] or ("A" if source == "kiosk" else "S")
    n = c.execute("SELECT COUNT(*) FROM market_orders WHERE source=?", (source,)).fetchone()[0] + 1
    while True:
        no = f"{pre}{n:03d}"
        if not c.execute("SELECT 1 FROM market_orders WHERE order_no=?", (no,)).fetchone():
            return no
        n += 1


def _order_result(c, o, duplicate=False):
    st = c.execute("SELECT name, grade FROM students WHERE id=?", (o["student_id"],)).fetchone()
    return {"order_id": o["id"], "order_no": o["order_no"], "total": o["total"], "balance_after": o["balance_after"],
            "coins": balance(c, o["student_id"]), "announce": o["announce"], "items_text": o["items_text"], "memo": o["memo"],
            "name": st["name"] if st else "", "grade": st["grade"] if st else "", "duplicate": duplicate, "source": o["source"],
            "screen_text": o["announce"]}


def _clean_rid(rid):
    rid = str(rid or "")
    if not re.match(r"^[A-Za-z0-9_\-]{8,64}$", rid):
        raise MarketError("잘못된 요청이에요. 다시 눌러 주세요.", 400)
    return rid


def _check_lines(c, sid, raw):
    """[{id, qty}] → 확인된 줄. 품절·재고·1인 제한 문제면 MarketError."""
    want = {}
    for x in raw or []:
        try:
            iid, qty = int(x.get("id")), int(x.get("qty"))
        except (TypeError, ValueError, AttributeError):
            raise MarketError("잘못된 주문이에요.")
        if qty <= 0 or qty > QTY_MAX:
            raise MarketError("수량이 올바르지 않아요.")
        want[iid] = want.get(iid, 0) + qty
    bought = _bought(c, sid)
    lines = []
    for iid, qty in want.items():
        r = c.execute("SELECT * FROM market_items WHERE id=?", (iid,)).fetchone()
        if not r or r["archived"] or not r["on_sale"]:
            raise MarketError("지금은 팔지 않는 메뉴가 있어요.", 409, problem="gone", item_id=iid)
        if r["sold_out"] or (r["stock"] is not None and r["stock"] <= 0):
            raise MarketError(f"{r['name']}이(가) 품절됐어요.", 409, problem="sold_out", item_id=iid, item=r["name"])
        if r["stock"] is not None and r["stock"] < qty:
            raise MarketError(f"{r['name']}은(는) {r['stock']}개만 남았어요.", 409, problem="stock", item_id=iid, item=r["name"], left=r["stock"])
        if r["per_limit"] and bought.get(iid, 0) + qty > r["per_limit"]:
            raise MarketError(f"이 간식은 {r['per_limit']}개까지 살 수 있어요.", 409, problem="limit", item_id=iid, item=r["name"],
                              limit=r["per_limit"], left=max(0, r["per_limit"] - bought.get(iid, 0)))
        lines.append({"item_id": iid, "name": r["name"], "read_name": r["read_name"], "qty": qty, "price_each": r["price"], "stock": r["stock"]})
    return lines


def _commit_order(c, *, source, sid, lines, total, memo, rid, device_id=None, device_name="", t):
    no = _next_no(c, source)
    c.execute("UPDATE students SET coins_spent=coins_spent+? WHERE id=?", (total, sid))
    for ln in lines:
        if ln["stock"] is not None:
            c.execute("UPDATE market_items SET stock=stock-? WHERE id=? AND stock>=?", (ln["qty"], ln["item_id"], ln["qty"]))
    st = c.execute("SELECT name FROM students WHERE id=?", (sid,)).fetchone()
    after = balance(c, sid)
    items_text = _fmt_lines(lines)
    v = _voice_cfg()
    if source == "kiosk":
        announce = market_voice.kiosk_sentence(v.get("kiosk_template"), st["name"], lines, bool(v.get("omit_one", True)), _words(), spoken=False)
    else:
        announce = market_voice.staff_sentence(v.get("staff_amount"), v.get("staff_memo"), st["name"], total, memo)
    cur = c.execute("INSERT INTO market_orders(order_no,source,student_id,total,memo,items_text,status,request_id,device_id,device_name,"
                    "balance_after,announce,created_at) VALUES(?,?,?,?,?,?,'done',?,?,?,?,?,?)",
                    (no, source, sid, total, memo, items_text, rid, device_id, device_name, after, announce, t))
    oid = cur.lastrowid
    for ln in lines:
        c.execute("INSERT INTO market_order_lines(order_id,item_id,name,read_name,qty,price_each) VALUES(?,?,?,?,?,?)",
                  (oid, ln["item_id"], ln["name"], ln["read_name"], ln["qty"], ln["price_each"]))
    if source == "kiosk":
        ledger = _ledger_text("kiosk", 번호=no, 품목=items_text)
        note = _notice_text("kiosk", 품목=market_voice.items_phrase(lines, False, _words(), spoken=False), 잔액=after, 금액=total, 번호=no)
    else:
        memo_txt = memo or items_text
        ledger = _ledger_text("staff_memo" if memo_txt else "staff", 번호=no, 메모=memo_txt)
        note = _notice_text("staff", 금액=total, 잔액=after, 번호=no)
    c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,memo,created_at,student_seen) VALUES(?,?,?,?,?,?,1)",
              (sid, -total, "market", f"market:{oid}", ledger, t))
    _push_notice(c, sid, f"market:{oid}:paid", "🎅" if source == "staff" else "🍪", note)
    o = c.execute("SELECT * FROM market_orders WHERE id=?", (oid,)).fetchone()
    return o


def kiosk_pay(device, auth, rid, items):
    """키오스크 결제(한 트랜잭션): 확인 토큰·잔액·재고·1인 제한·마켓 열림 → 차감·기록·재고·완료."""
    rid = _clean_rid(rid)
    t = now()
    dev_key = f"kiosk:{device['id']}"
    with db.tx() as c:
        o = c.execute("SELECT * FROM market_orders WHERE request_id=?", (rid,)).fetchone()
        if o:
            return _order_result(c, o, duplicate=True)
        if not is_open():
            raise MarketError("지금은 마켓이 닫혀 있어요.", 409, closed=True)
        a = _auth_row(c, auth, dev_key)
        if not a:
            raise MarketError("처음부터 다시 이름과 비밀번호를 확인해 주세요.", 401, need_auth=True)
        sid = a["student_id"]
        st = c.execute(f"SELECT * FROM students WHERE id=? AND disabled=0{_practice_cond()}", (sid,)).fetchone()
        if not st:
            raise MarketError("학생을 찾을 수 없어요.", 404, need_auth=True)
        if not items:
            raise MarketError("장바구니가 비어 있어요.")
        lines = _check_lines(c, sid, items)
        total = sum(x["qty"] * x["price_each"] for x in lines)
        bal = balance(c, sid)
        if bal < total:
            raise MarketError(f"코인이 {total - bal}개 부족해요.", 409, problem="coins", short=total - bal, coins=bal)
        o = _commit_order(c, source="kiosk", sid=sid, lines=lines, total=total, memo="", rid=rid, device_id=device["id"],
                          device_name=device["name"], t=t)
        c.execute("UPDATE market_auth SET used_at=? WHERE token_hash=?", (t, a["token_hash"]))   # 학생 확인은 주문 1번만
        return _order_result(c, o)


def recommend_games(sid, n=2):
    """코인 부족 안내용: 지금 덜 붐비는 미니게임(v3.5) + 비어 있는 현장 보드게임(v4.1). 이름만."""
    out = []
    try:
        from . import crowd
        r = crowd.recommend(sid)
        if r:
            out.append(r["name"])
    except Exception:   # 추천 실패가 결제 안내를 막지 않게
        pass
    try:
        from . import stations
        for s in stations.free_stations():
            if len(out) >= n:
                break
            out.append(s)
    except Exception:
        pass
    return out[:n]


def staff_pay(sid, amount, memo, items, rid, auth=None):
    """관리 화면 결제. 잔액 부족이면 차감 없이 부족 기록·알림 후 {"short": n, ...} (ok=False)."""
    rid = _clean_rid(rid)
    try:
        amount = int(amount)
    except (TypeError, ValueError):
        raise MarketError("금액을 숫자로 넣어 주세요.")
    if amount <= 0:
        raise MarketError("금액은 1코인 이상이어야 해요.", 400, bad_amount=True)
    if amount > AMOUNT_MAX:
        raise MarketError("금액이 너무 커요.", 400, bad_amount=True)
    memo = clean_text(memo, 60)
    t = now()
    with db.tx() as c:
        o = c.execute("SELECT * FROM market_orders WHERE request_id=?", (rid,)).fetchone()
        if o:
            if o["student_id"] != int(sid):
                raise MarketError("잘못된 요청이에요.", 409)
            return {"ok": True, **_order_result(c, o, duplicate=True)}
        sh = c.execute("SELECT * FROM market_shortages WHERE request_id=?", (rid,)).fetchone()
        if sh:
            return {"ok": False, "short": sh["short"], "coins": sh["balance"], "amount": sh["amount"],
                    "recommend": [x for x in sh["recommend"].split("\n") if x], "duplicate": True}
        if not is_open():
            raise MarketError("마켓이 닫혀 있어요.", 409, closed=True)
        st = c.execute(f"SELECT * FROM students WHERE id=? AND disabled=0{_practice_cond()}", (sid,)).fetchone()
        if not st:
            raise MarketError("학생을 찾을 수 없어요.", 404)
        if setting("market_student_pin"):
            a = _auth_row(c, auth, "staff")
            if not a or a["student_id"] != st["id"]:
                raise MarketError("학생 PIN 확인이 필요해요.", 403, need_student_pin=True)
        lines = _check_lines(c, st["id"], items) if items else []
        bal = balance(c, st["id"])
        if bal < amount:
            short = amount - bal
            rec = recommend_games(st["id"])
            c.execute("INSERT INTO market_shortages(student_id,amount,balance,short,memo,source,recommend,request_id,created_at) VALUES(?,?,?,?,?,?,?,?,?)",
                      (st["id"], amount, bal, short, memo, "staff", "\n".join(rec), rid, t))
            sh_id = c.execute("SELECT last_insert_rowid()").fetchone()[0]
            _push_notice(c, st["id"], f"market_short:{sh_id}", "🎮",
                         _notice_text("short", 부족=short, 금액=amount, 잔액=bal, 추천=", ".join(rec) or "-"))
            return {"ok": False, "short": short, "coins": bal, "amount": amount, "recommend": rec, "name": st["name"], "grade": st["grade"]}
        o = _commit_order(c, source="staff", sid=st["id"], lines=lines, total=amount, memo=memo, rid=rid, t=t)
        if setting("market_student_pin") and auth:   # 학생 PIN 확인도 결제 1번에만
            c.execute("UPDATE market_auth SET used_at=? WHERE token_hash=?", (t, _h(auth)))
        return {"ok": True, **_order_result(c, o)}


def refund(oid, by, admin=False, t=None):
    t = now() if t is None else t
    with db.tx() as c:
        o = c.execute("SELECT * FROM market_orders WHERE id=?", (oid,)).fetchone()
        if not o:
            raise MarketError("결제를 찾을 수 없어요.", 404)
        if o["status"] == "refunded":
            raise MarketError("이미 환불했어요.", 409, already=True)
        win = int(setting("market_refund_min") or 0)
        if not admin and t - o["created_at"] > win * 60:
            raise MarketError(f"결제 후 {win}분이 지나 관리자 PC 에서만 환불할 수 있어요.", 403, admin_only=True)
        c.execute("UPDATE market_orders SET status='refunded', refunded_at=?, refund_by=? WHERE id=?", (t, by, oid))
        c.execute("UPDATE students SET coins_spent=coins_spent-? WHERE id=?", (o["total"], o["student_id"]))
        for ln in c.execute("SELECT * FROM market_order_lines WHERE order_id=?", (oid,)).fetchall():
            if ln["item_id"]:
                c.execute("UPDATE market_items SET stock=stock+? WHERE id=? AND stock IS NOT NULL", (ln["qty"], ln["item_id"]))
        c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,memo,created_at,student_seen) VALUES(?,?,?,?,?,?,1)",
                  (o["student_id"], o["total"], "market_refund", f"market_refund:{oid}", _ledger_text("refund", 번호=o["order_no"]), t))
        after = balance(c, o["student_id"])
        st = c.execute("SELECT name FROM students WHERE id=?", (o["student_id"],)).fetchone()
        db.log_admin("market_refund", f"#{o['order_no']} {st['name'] if st else o['student_id']} {o['total']}코인 환불 ({by})", c)
        _push_notice(c, o["student_id"], f"market:{oid}:refund", "↩️", _notice_text("refund", 번호=o["order_no"], 금액=o["total"], 잔액=after))
    return {"order_no": o["order_no"], "total": o["total"], "coins": after}


# ---------------------------------------------------------------- 목록·통계
def _order_json(r, t=None):
    t = now() if t is None else t
    win = int(setting("market_refund_min") or 0)
    return {"id": r["id"], "order_no": r["order_no"], "source": r["source"], "source_label": SOURCE_LABEL.get(r["source"], r["source"]),
            "name": r["name"], "grade": r["grade"], "total": r["total"], "memo": r["memo"], "items_text": r["items_text"],
            "status": r["status"], "status_label": STATUS_LABEL.get(r["status"], r["status"]), "created_at": r["created_at"],
            "refunded_at": r["refunded_at"], "refund_by": r["refund_by"] or "", "device_name": r["device_name"],
            "refundable_here": r["status"] == "done" and t - r["created_at"] <= win * 60}


def recent(limit=10):
    t = now()
    return [_order_json(r, t) for r in db.q("SELECT o.*, s.name, s.grade FROM market_orders o JOIN students s ON s.id=o.student_id "
                                           f"WHERE 1=1{_pr('o')} ORDER BY o.id DESC LIMIT ?", (limit,))]


def _day_bounds(day):
    try:
        st = time.mktime(time.strptime(day, "%Y-%m-%d"))
    except (TypeError, ValueError):
        return None
    return st, st + 86400


def orders(q="", day="", source="", status="", limit=500):
    sql = f"SELECT o.*, s.name, s.grade FROM market_orders o JOIN students s ON s.id=o.student_id WHERE 1=1{_pr('o')}"
    args = []
    if source in ("kiosk", "staff"):
        sql += " AND o.source=?"
        args.append(source)
    if status in ("done", "refunded"):
        sql += " AND o.status=?"
        args.append(status)
    b = _day_bounds(day) if day else None
    if b:
        sql += " AND o.created_at>=? AND o.created_at<?"
        args += list(b)
    rows = db.q(sql + " ORDER BY o.id DESC", args)
    q = clean_text(q, 20)
    if q:
        rows = [r for r in rows if hangul.matches(r["name"], q) or q.upper() in r["order_no"].upper()]
    t = now()
    return [_order_json(r, t) for r in rows[:limit]]


def orders_csv():
    out = io.StringIO()
    w = csv.writer(out)
    w.writerow(["번호", "종류", "시각", "이름", "학년", "품목", "메모", "코인", "상태", "환불 시각", "환불한 곳", "기기"])

    def ts(v):
        return time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(v)) if v else ""
    for r in db.q(f"SELECT o.*, s.name, s.grade FROM market_orders o JOIN students s ON s.id=o.student_id WHERE 1=1{_pr('o')} ORDER BY o.id"):
        w.writerow([r["order_no"], SOURCE_LABEL.get(r["source"], r["source"]), ts(r["created_at"]), r["name"], r["grade"], r["items_text"],
                    r["memo"], r["total"], STATUS_LABEL.get(r["status"], r["status"]), ts(r["refunded_at"]), r["refund_by"] or "", r["device_name"]])
    return "﻿" + out.getvalue()


def stats():
    c = db.connect()
    P = _pr()
    done = c.execute(f"SELECT COUNT(*) AS n, COALESCE(SUM(total),0) AS s FROM market_orders WHERE status='done'{P}").fetchone()
    W = "o.status='done'" + _pr("o")
    per_menu = [dict(r) for r in c.execute(
        f"SELECT i.id, i.name, i.stock, COALESCE(SUM(CASE WHEN {W} THEN l.qty END),0) AS sold, "
        f"COALESCE(SUM(CASE WHEN {W} THEN l.qty*l.price_each END),0) AS coins "
        "FROM market_items i LEFT JOIN market_order_lines l ON l.item_id=i.id LEFT JOIN market_orders o ON o.id=l.order_id "
        "WHERE i.archived=0 GROUP BY i.id ORDER BY sold DESC, i.sort_order")]
    per_student = [dict(r) for r in c.execute(
        "SELECT s.id, s.name, s.grade, COUNT(o.id) AS payments, COALESCE(SUM(o.total),0) AS coins FROM market_orders o "
        f"JOIN students s ON s.id=o.student_id WHERE {W} GROUP BY s.id ORDER BY coins DESC, s.name LIMIT 300")]
    short = c.execute(f"SELECT COUNT(*) AS n, COALESCE(SUM(short),0) AS s FROM market_shortages WHERE 1=1{P}").fetchone()
    by_source = {r["source"]: {"payments": r["n"], "coins": r["s"]} for r in c.execute(
        f"SELECT source, COUNT(*) AS n, COALESCE(SUM(total),0) AS s FROM market_orders WHERE status='done'{P} GROUP BY source")}
    refunded = c.execute(f"SELECT COUNT(*) AS n, COALESCE(SUM(total),0) AS s FROM market_orders WHERE status='refunded'{P}").fetchone()
    return {"payments": done["n"], "coins_used": done["s"], "shortages": short["n"], "short_coins": short["s"],
            "refunds": refunded["n"], "refund_coins": refunded["s"], "by_source": by_source,
            "per_menu": per_menu, "per_student": per_student}


def dashboard(t=None):
    t = now() if t is None else t
    lt = time.localtime(t)
    start = time.mktime((lt.tm_year, lt.tm_mon, lt.tm_mday, 0, 0, 0, 0, 0, -1))
    c = db.connect()
    d = c.execute(f"SELECT COUNT(*) AS n, COALESCE(SUM(total),0) AS s FROM market_orders WHERE status='done' AND created_at>=?{_pr()}", (start,)).fetchone()
    sh = c.execute(f"SELECT COUNT(*) FROM market_shortages WHERE created_at>=?{_pr()}", (start,)).fetchone()[0]
    low = [{"id": r["id"], "name": r["name"], "stock": r["stock"]} for r in c.execute(
        "SELECT * FROM market_items WHERE archived=0 AND on_sale=1 AND stock IS NOT NULL AND stock<=? ORDER BY stock, sort_order", (LOW_STOCK,))]
    return {"enabled": enabled(), "name": market_name(), "open": is_open(), "closed_reason": closed_reason(), "mode": mode(),
            "today_points": today_points(t),
            "today_payments": d["n"], "today_coins": d["s"], "today_shortages": sh, "low_stock": low,
            "staff_pin_set": staff_pin_set(), "staff_mode": _staff_mode(), "devices_online": sum(1 for x in devices() if x["online"])}


def _staff_mode():
    from . import staff as _staff
    return _staff.staff_mode()


def student_orders(sid, limit=50):
    out = []
    for r in db.q("SELECT * FROM market_orders WHERE student_id=? ORDER BY id DESC LIMIT ?", (sid, limit)):
        out.append({"order_no": r["order_no"], "source": r["source"], "items_text": r["items_text"] or r["memo"], "memo": r["memo"],
                    "total": r["total"], "status": r["status"] if r["status"] in STATUS_LABEL else "done",
                    "status_label": STATUS_LABEL.get(r["status"], "완료"), "created_at": r["created_at"]})
    return out


# ---------------------------------------------------------------- 관리자 설정
def admin_settings():
    keys = [k for k in seed_settings()]
    d = {k: setting(k) for k in keys}
    d["staff_pin_set"] = staff_pin_set()
    from . import staff as _staff
    d["staff_mode"] = _staff.staff_mode()   # v4.8.1 담당자 비밀번호로 운영 중이면 직원 PIN 칸은 숨김(값은 그대로)
    return d


def save_settings(b):
    seed = seed_settings()
    out = {}
    for k, v in (b or {}).items():
        if k not in seed:
            continue
        if k == "market_mode":
            if v not in MODES:
                raise MarketError("운영 방식이 올바르지 않아요.")
        elif k == "market_name":
            v = clean_text(v, 20)
            if not v:
                raise MarketError("마켓 이름을 넣어 주세요.")
        elif k in ("market_quick_amounts", "market_plus_amounts"):
            if isinstance(v, str):
                v = [x for x in re.split(r"[,\s]+", v) if x]
            vals = []
            for x in v or []:
                try:
                    x = int(x)
                except (TypeError, ValueError):
                    raise MarketError("금액 버튼은 숫자로 넣어 주세요.")
                if not 0 < x <= AMOUNT_MAX:
                    raise MarketError("금액 버튼은 1 이상이어야 해요.")
                if x not in vals:
                    vals.append(x)
            v = vals[:10]
        elif k == "market_refund_min":
            try:
                v = max(0, min(24 * 60, int(v)))
            except (TypeError, ValueError):
                raise MarketError("환불 가능 시간은 분 단위 숫자로 넣어 주세요.")
        elif k in ("market_enabled", "market_open", "market_after_event", "market_student_pin", "market_tag_enabled"):
            v = bool(v)
        elif isinstance(seed[k], dict):
            if not isinstance(v, dict):
                raise MarketError("설정 형식이 올바르지 않아요.")
            cur = setting(k)
            for kk, vv in v.items():
                if kk not in seed[k]:
                    continue
                if isinstance(seed[k][kk], bool):
                    cur[kk] = bool(vv)
                elif isinstance(seed[k][kk], int):
                    try:
                        cur[kk] = max(0, min(3600, int(vv)))
                    except (TypeError, ValueError):
                        raise MarketError("숫자를 넣어 주세요.")
                else:
                    cur[kk] = clean_text(vv, 120)
            v = cur
        elif k == "market_bands":
            if not isinstance(v, list) or not v:
                raise MarketError("학년대 버튼 형식이 올바르지 않아요.")
            v = [{"label": clean_text(x.get("label"), 20), "grades": [clean_text(g, 5) for g in x.get("grades") or []]} for x in v if isinstance(x, dict)]
        out[k] = v
    with db.tx() as c:
        for k, v in out.items():
            db.set_setting(k, v, c)
        if out:
            db.log_admin("market_settings", ",".join(sorted(out)), c)
    return admin_settings()


def public_config(lang="ko"):
    v = _voice_cfg()
    return {"name": market_name(), "enabled": enabled(), "mode": mode(), "open": is_open(), "closed_reason": closed_reason(),
            "bands": [b["label"] for b in bands()], "timing": timing(),
            "voice": {"kiosk_template": v.get("kiosk_template"), "staff_amount": v.get("staff_amount"), "staff_memo": v.get("staff_memo"),
                      "omit_one": bool(v.get("omit_one", True)), "words": _words(), "test_name": v.get("test_name"),
                      "test_item": v.get("test_item"), "lang": v.get("lang") or "ko"}}


def save_image(data, filename):
    from . import promo
    folder = os.path.join(config.data_dir(), "uploads", "market")
    os.makedirs(folder, exist_ok=True)
    key, _w, _h2 = promo.process_image(data, filename, folder,
                                       variants={"s": (512, 512), "p": (960, 960)})   # 512 픽셀 그림은 줄이지 않고 또렷하게
    return key


# v4.9.0 준비된 상품 그림(app/seed/market_presets.json): 관리자가 가격을 넣어 추가할 때만 상품이 된다
PRESET_FILE = os.path.join(os.path.dirname(__file__), "seed", "market_presets.json")
PRESET_DIR = os.path.join(os.path.dirname(__file__), "seed", "market_items")


def preset_data(key):
    """준비된 그림의 PNG 내용. 목록에 있는 것만(경로 조작 방지)."""
    with open(PRESET_FILE, encoding="utf-8") as f:
        if not any(x["key"] == key for x in json.load(f)["items"]):
            raise MarketError("준비된 상품을 찾을 수 없어요.", 404)
    with open(os.path.join(PRESET_DIR, key + ".png"), "rb") as f:
        return f.read()


def presets():
    """아직 추가하지 않은 준비된 상품(같은 그림을 쓰는 상품이 보관이 아니면 추가한 것으로 본다)."""
    import hashlib
    used = {r["image_file"] for r in db.q("SELECT image_file FROM market_items WHERE archived=0")}
    with open(PRESET_FILE, encoding="utf-8") as f:
        items = json.load(f)["items"]
    return [{"key": x["key"], "name": x["name"], "image": f"/api/admin/market/presets/{x['key']}.png"} for x in items
            if hashlib.sha256(preset_data(x["key"])).hexdigest()[:20] not in used]


# ---------------------------------------------------------------- v4.6.0~v4.6.3 포인트 주기·빼기 (산타 마켓 담당 선생님)
POINT_KIND_LABEL = {"give": "주기", "take": "빼기"}


def point_word():
    from . import staff
    return staff.point_name()


def parse_points(v):
    """0 이하·소수점·문자는 받지 않는다(화면과 서버 양쪽). 정수(또는 숫자만 있는 글자)만."""
    if isinstance(v, bool):
        raise MarketError("포인트는 1 이상의 정수로 넣어 주세요.", 400, bad_amount=True)
    if isinstance(v, int):
        n = v
    elif isinstance(v, str) and re.fullmatch(r"\d{1,7}", v.strip()):
        n = int(v.strip())
    else:
        raise MarketError("포인트는 1 이상의 정수로 넣어 주세요.", 400, bad_amount=True)
    if n <= 0 or n > AMOUNT_MAX:
        raise MarketError("포인트는 1 이상의 정수로 넣어 주세요.", 400, bad_amount=True)
    return n


def give_max():
    try:
        return max(1, int(db.get_setting("market_give_max", 50)))
    except (TypeError, ValueError):
        return 50


def reasons():
    return {"give": [str(x) for x in (db.get_setting("market_reasons_give", None) or [])],
            "take": [str(x) for x in (db.get_setting("market_reasons_take", None) or [])]}


def undo_min():
    try:
        return max(1, int(db.get_setting("staff_undo_min", 5)))
    except (TypeError, ValueError):
        return 5


def _point_ledger_text(kind, amount, reason, staff_name, undo=False):
    sign = "+" if kind == "give" else "-"
    head = f"{plain_name()} {POINT_KIND_LABEL[kind]}({sign}{amount})"
    if undo:
        head = f"{plain_name()} {POINT_KIND_LABEL[kind]} 되돌리기({'-' if kind == 'give' else '+'}{amount})"
    return " · ".join(x for x in (head, reason, staff_name) if x)[:200]


def _point_json(c, r, t=None, staff_window=True):
    t = now() if t is None else t
    st = c.execute("SELECT name, grade FROM students WHERE id=?", (r["student_id"],)).fetchone()
    win = undo_min() * 60
    return {"id": r["id"], "kind": r["kind"], "kind_label": POINT_KIND_LABEL.get(r["kind"], r["kind"]), "amount": r["amount"],
            "reason": r["reason"], "staff_name": r["staff_name"], "name": st["name"] if st else "", "grade": st["grade"] if st else "",
            "student_id": r["student_id"], "before": r["balance_before"], "after": r["balance_after"], "created_at": r["created_at"],
            "undone": bool(r["undone_at"]), "undone_at": r["undone_at"], "undone_by": r["undone_by"] or "",
            "undo_until": r["created_at"] + win, "can_undo_here": (not r["undone_at"]) and t - r["created_at"] <= win}


def today_points(t=None):
    t = now() if t is None else t
    lt = time.localtime(t)
    start = time.mktime((lt.tm_year, lt.tm_mon, lt.tm_mday, 0, 0, 0, 0, 0, -1))
    out = {}
    for k in ("give", "take"):
        r = db.q1(f"SELECT COUNT(*) AS n, COALESCE(SUM(amount),0) AS s FROM market_points WHERE kind=? AND undone_at IS NULL "
                  f"AND created_at>=?{_pr()}", (k, start))
        out[k] = {"count": r["n"], "sum": r["s"]}
    pw = point_word()
    out["text"] = (f"오늘 산타 마켓: 주기 {out['give']['count']}건 +{out['give']['sum']} / "
                   f"빼기 {out['take']['count']}건 -{out['take']['sum']}")
    out["point_name"] = pw
    return out


def points_adjust(kind, student_id, amount, reason, rid, staff_id=None, staff_name="", by=""):
    """포인트 주기(give: coins_earned +, 랭킹에도 더함) / 빼기(take: coins_spent +, 랭킹 그대로).
    잔액은 덮어쓰지 않고 coin_ledger 한 줄 + market_points 한 줄을 더한다. 같은 요청 ID 는 한 번만 처리."""
    if kind not in POINT_KIND_LABEL:
        raise MarketError("잘못된 요청이에요.", 400)
    rid = _clean_rid(rid)
    n = parse_points(amount)
    reason = clean_text(reason, 20)
    staff_name = clean_text(staff_name, 20)
    t = now()
    pw = point_word()
    try:
        sid = int(student_id)
    except (TypeError, ValueError):
        raise MarketError("학생을 골라 주세요.")
    with db.tx() as c:
        r = c.execute("SELECT * FROM market_points WHERE request_id=?", (rid,)).fetchone()
        if r:
            if r["student_id"] != sid or r["kind"] != kind:
                raise MarketError("잘못된 요청이에요.", 409)
            d = _point_json(c, r, t)
            d.update({"duplicate": True, "coins": balance(c, sid)})
            return d
        st = c.execute(f"SELECT * FROM students WHERE id=? AND disabled=0{_practice_cond()}", (sid,)).fetchone()
        if not st:
            raise MarketError("학생을 찾을 수 없어요.", 404)
        bal = balance(c, sid)
        if kind == "give":
            mx = give_max()
            if n > mx:
                raise MarketError(f"한 번에 {mx}까지 줄 수 있어요", 400, over_max=True, max=mx)
            after = bal + n
            c.execute("UPDATE students SET coins_earned=coins_earned+? WHERE id=?", (n, sid))
            cur = c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,memo,activity,created_at,student_seen) VALUES(?,?,?,?,?,?,?,1)",
                            (sid, n, "market_give", f"market_points:{rid}", _point_ledger_text("give", n, reason, staff_name),
                             plain_name()[:30], t))
            note = market_voice.fill("🎅 {포인트} {금액}을 받았어요 · 지금 {잔액}", {"포인트": pw, "금액": n, "잔액": after})
        else:
            if bal < n:
                short = n - bal
                raise MarketError(market_voice.fill("{포인트}가 {부족} 부족해요", {"포인트": pw, "부족": short}), 409,
                                  insufficient=True, short=short, coins=bal, recommend=recommend_games(sid))
            after = bal - n
            c.execute("UPDATE students SET coins_spent=coins_spent+? WHERE id=?", (n, sid))
            cur = c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,memo,activity,created_at,student_seen) VALUES(?,?,?,?,?,?,?,1)",
                            (sid, -n, "market", f"market_points:{rid}", _point_ledger_text("take", n, reason, staff_name),
                             plain_name()[:30], t))
            note = market_voice.fill("🎅 {포인트} {금액}을 썼어요 · 지금 {잔액}", {"포인트": pw, "금액": n, "잔액": after})
        lid = cur.lastrowid
        cur = c.execute("INSERT INTO market_points(request_id,student_id,kind,amount,reason,staff_id,staff_name,balance_before,balance_after,"
                        "ledger_id,created_at) VALUES(?,?,?,?,?,?,?,?,?,?,?)", (rid, sid, kind, n, reason, staff_id, staff_name, bal, after, lid, t))
        pid = cur.lastrowid
        _push_notice(c, sid, f"market_points:{pid}", "🎅", note)
        db.log_admin("market_points_" + kind, f"#{pid} {st['name']} {'+' if kind == 'give' else '-'}{n} {reason} ({staff_name or by})"[:500], c)
        d = _point_json(c, c.execute("SELECT * FROM market_points WHERE id=?", (pid,)).fetchone(), t)
        d.update({"duplicate": False, "coins": after})
        return d


def points_undo(pid, by, admin=False):
    """되돌리기: 반대 기록을 한 줄 더한다(원래 줄은 그대로). 담당 화면은 정해진 시간(기본 5분) 안에만, 그 뒤에는 관리자 PC."""
    t = now()
    with db.tx() as c:
        r = c.execute("SELECT * FROM market_points WHERE id=?", (pid,)).fetchone()
        if not r:
            raise MarketError("기록을 찾을 수 없어요.", 404)
        if r["undone_at"]:
            raise MarketError("이미 되돌렸어요.", 409, already=True)
        if not admin and t - r["created_at"] > undo_min() * 60:
            raise MarketError(f"{undo_min()}분이 지나 여기서는 되돌릴 수 없어요. 관리자 PC 에서 해 주세요.", 403, admin_only=True)
        sid, n = r["student_id"], r["amount"]
        bal = balance(c, sid)
        if r["kind"] == "give":
            if bal < n:
                raise MarketError(f"이미 {point_word()}를 써서 되돌릴 수 없어요(남은 {bal}).", 409, short=n - bal)
            c.execute("UPDATE students SET coins_earned=coins_earned-? WHERE id=?", (n, sid))
            cur = c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,memo,activity,created_at,student_seen) VALUES(?,?,?,?,?,?,?,1)",
                            (sid, -n, "market_give_undo", f"market_points_undo:{pid}",
                             _point_ledger_text("give", n, r["reason"], by, undo=True), plain_name()[:30], t))
        else:
            c.execute("UPDATE students SET coins_spent=coins_spent-? WHERE id=?", (n, sid))
            cur = c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,memo,activity,created_at,student_seen) VALUES(?,?,?,?,?,?,?,1)",
                            (sid, n, "market_refund", f"market_points_undo:{pid}",
                             _point_ledger_text("take", n, r["reason"], by, undo=True), plain_name()[:30], t))
        c.execute("UPDATE market_points SET undone_at=?, undone_by=?, undo_ledger_id=? WHERE id=?", (t, by, cur.lastrowid, pid))
        after = balance(c, sid)
        _push_notice(c, sid, f"market_points:{pid}:undo", "↩️",
                     market_voice.fill("🎅 {포인트} {금액} 기록을 되돌렸어요 · 지금 {잔액}", {"포인트": point_word(), "금액": n, "잔액": after}))
        db.log_admin("market_points_undo", f"#{pid} {r['kind']} {n} 되돌리기 ({by})", c)
        return {"undone": True, "id": pid, "coins": after, "kind": r["kind"], "amount": n}


def points_recent(limit=10):
    c = db.connect()
    t = now()
    return [_point_json(c, r, t) for r in c.execute(f"SELECT * FROM market_points WHERE 1=1{_pr()} ORDER BY id DESC LIMIT ?", (limit,))]


def points_records(q="", day_from="", day_to="", staff="", kind="", limit=2000):
    c = db.connect()
    sql = f"SELECT p.* FROM market_points p JOIN students s ON s.id=p.student_id WHERE 1=1{_pr('p')}"
    args = []
    if kind in POINT_KIND_LABEL:
        sql += " AND p.kind=?"
        args.append(kind)
    a = _day_bounds(day_from) if day_from else None
    b = _day_bounds(day_to) if day_to else None
    if a:
        sql += " AND p.created_at>=?"
        args.append(a[0])
    if b:
        sql += " AND p.created_at<?"
        args.append(b[1])
    staff = clean_text(staff, 20)
    if staff:
        sql += " AND p.staff_name LIKE ?"
        args.append("%" + staff + "%")
    rows = c.execute(sql + " ORDER BY p.id DESC", args).fetchall()
    q = clean_text(q, 20)
    t = now()
    out = []
    for r in rows:
        d = _point_json(c, r, t)
        if q and not hangul.matches(d["name"], q):
            continue
        out.append(d)
        if len(out) >= limit:
            break
    return out


POINT_COLUMNS = ["번호", "시각", "이름", "학년", "종류", "포인트", "이유", "담당자", "전", "후", "되돌림", "되돌린 시각", "되돌린 사람"]


def _xsafe(v):
    if isinstance(v, str) and v[:1] in ("=", "+", "-", "@"):
        return "'" + v
    return v


def points_xlsx(rows):
    from openpyxl import Workbook
    from openpyxl.styles import Font
    wb = Workbook()
    ws = wb.active
    ws.title = "산타 마켓 기록"
    ws.append(POINT_COLUMNS)
    for cell in ws[1]:
        cell.font = Font(bold=True)

    def ts(v):
        return time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(v)) if v else ""
    for d in rows:
        ws.append([d["id"], ts(d["created_at"]), _xsafe(d["name"]), d["grade"], d["kind_label"],
                   d["amount"] if d["kind"] == "give" else -d["amount"], _xsafe(d["reason"]), _xsafe(d["staff_name"]),
                   d["before"], d["after"], "예" if d["undone"] else "", ts(d["undone_at"]), _xsafe(d["undone_by"])])
    ws.freeze_panes = "A2"
    buf = io.BytesIO()
    wb.save(buf)
    return buf.getvalue()


def nudge(student_id, staff_name=""):
    """[학생에게 '게임 하고 오세요' 알림 보내기] — 코인 변화 없음, 알림만(같은 학생에게 1분에 한 번)."""
    t = now()
    with db.tx() as c:
        st = c.execute(f"SELECT * FROM students WHERE id=? AND disabled=0{_practice_cond()}", (int(student_id),)).fetchone()
        if not st:
            raise MarketError("학생을 찾을 수 없어요.", 404)
        rec = recommend_games(st["id"])
        ref = f"market_nudge:{st['id']}:{int(t // 60)}"
        txt = market_voice.fill("🎮 게임을 하고 와서 {포인트}를 더 모아요!", {"포인트": point_word()}) + (" 추천 게임: " + ", ".join(rec) if rec else "")
        _push_notice(c, st["id"], ref, "🎮", txt)
        return {"sent": True, "recommend": rec}
