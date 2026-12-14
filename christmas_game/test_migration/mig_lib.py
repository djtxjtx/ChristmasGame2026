"""데이터 폴더 호환 시험(test_migration) 공통 도우미.

- 서버 실행: Python(legacy_python, `python -m app.main --headless`) / Dart(packages/server 를 `dart build cli` 한 실행 파일)
- HTTP 클라이언트(쿠키 유지, 관리자 변경 요청은 X-CG 헤더)
- 예전 스키마(v3.1 무렵) DB 만들기
- SQLite 스키마·행 수 스냅샷, JSON 정규화·비교
"""
import base64
import hashlib
import io
import json
import os
import secrets
import shutil
import signal
import socket
import sqlite3
import subprocess
import sys
import time

import requests

HERE = os.path.dirname(os.path.abspath(__file__))
WS = os.path.dirname(HERE)                                  # christmas_game
REPO = os.path.dirname(WS)
LEGACY = os.path.join(REPO, "legacy_python")
SERVER_PKG = os.path.join(WS, "packages", "server")
CORE_PKG = os.path.join(WS, "packages", "core")
PROGRAM_DIR = os.path.join(SERVER_PKG, "assets")
DART = os.environ.get("CG_DART") or shutil.which("dart") or "/opt/flutter-sdk/flutter/bin/cache/dart-sdk/bin/dart"


# ---------------------------------------------------------------- 출력
class Report:
    def __init__(self):
        self.items = []   # (stage, name, ok, detail)

    def check(self, stage, name, ok, detail=""):
        self.items.append((stage, name, bool(ok), detail))
        mark = "PASS" if ok else "FAIL"
        print(f"  [{mark}] {stage} · {name}" + (f" — {detail}" if detail and not ok else (f" ({detail})" if detail else "")), flush=True)
        return ok

    @property
    def failed(self):
        return [x for x in self.items if not x[2]]


def log(msg):
    print(msg, flush=True)


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


# ---------------------------------------------------------------- Dart 서버 빌드
def _latest_mtime():
    latest = 0.0
    for root in (os.path.join(SERVER_PKG, "lib"), os.path.join(SERVER_PKG, "bin"), os.path.join(CORE_PKG, "lib")):
        for dp, _, files in os.walk(root):
            for f in files:
                if f.endswith(".dart"):
                    latest = max(latest, os.path.getmtime(os.path.join(dp, f)))
    for f in (os.path.join(SERVER_PKG, "pubspec.yaml"), os.path.join(WS, "pubspec.lock")):
        if os.path.exists(f):
            latest = max(latest, os.path.getmtime(f))
    return latest


def build_dart_server(out_dir):
    """packages/server → out_dir/bundle/bin/server (소스가 바뀐 경우만 다시 빌드). 다른 작업과 겹치지 않게 별도 출력 폴더."""
    exe = os.path.join(out_dir, "bundle", "bin", "server.exe" if os.name == "nt" else "server")
    stamp = os.path.join(out_dir, "stamp")
    src = _latest_mtime()
    if os.path.exists(exe) and os.path.exists(stamp) and float(open(stamp).read() or 0) >= src:
        return exe
    tmp = out_dir + ".tmp"
    shutil.rmtree(tmp, ignore_errors=True)
    log(f"Dart 서버 빌드: dart build cli → {out_dir}")
    r = subprocess.run([DART, "build", "cli", "-t", "bin/server.dart", "-o", tmp], cwd=SERVER_PKG, capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError("Dart 서버 빌드 실패:\n" + r.stdout + r.stderr)
    shutil.rmtree(out_dir, ignore_errors=True)
    os.replace(tmp, out_dir)
    with open(stamp, "w") as f:
        f.write(repr(src))
    return exe


# ---------------------------------------------------------------- 서버 실행
class Server:
    kind = "?"

    def __init__(self, data_dir, log_path, port=None):
        self.data_dir = data_dir
        self.log_path = log_path
        self.port = port or free_port()
        self.proc = None

    @property
    def base(self):
        return f"http://127.0.0.1:{self.port}"

    def _wait_ping(self, timeout=90):
        end = time.time() + timeout
        while time.time() < end:
            if self.proc.poll() is not None:
                raise RuntimeError(f"{self.kind} 서버가 시작하지 못했습니다:\n" + open(self.log_path, encoding="utf-8", errors="replace").read()[-4000:])
            try:
                if requests.get(self.base + "/api/ping", timeout=2).status_code == 200:
                    return self
            except requests.RequestException:
                pass
            time.sleep(0.2)
        self.stop()
        raise RuntimeError(f"{self.kind} 서버 시작 시간 초과")

    def stop(self):
        if not self.proc or self.proc.poll() is not None:
            return
        self.proc.send_signal(signal.SIGINT)
        try:
            self.proc.wait(20)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait(10)
        self._log.close()

    def __enter__(self):
        return self.start()

    def __exit__(self, *a):
        self.stop()


class PyServer(Server):
    kind = "Python"

    def start(self):
        env = dict(os.environ, CG_DATA_DIR=self.data_dir, PYTHONUNBUFFERED="1")
        env.pop("CG_TEST_HOOKS", None)
        self._log = open(self.log_path, "a", encoding="utf-8")
        # --port 를 주지 않는다: legacy main.py 는 --port 가 있으면 시작 백업 없이 init_all 을 먼저 돌리고 설정 port 를 덮어쓴다.
        # 운영(창 실행)과 같게 DB 설정의 port 로 뜨게 하고, 그 값은 데이터 폴더를 만들 때 정해 둔다.
        self.proc = subprocess.Popen([sys.executable, "-m", "app.main", "--headless"],
                                     cwd=LEGACY, env=env, stdout=self._log, stderr=subprocess.STDOUT)
        return self._wait_ping()


class DartServer(Server):
    kind = "Dart"

    def __init__(self, exe, data_dir, log_path, port=None):
        super().__init__(data_dir, log_path, port)
        self.exe = exe

    def start(self):
        env = dict(os.environ)
        env.pop("CG_TEST_HOOKS", None)   # 운영과 같게 (테스트 훅 끔)
        env.pop("CG_DATA_DIR", None)
        self._log = open(self.log_path, "a", encoding="utf-8")
        self.proc = subprocess.Popen([self.exe, "--port", str(self.port), "--host", "127.0.0.1", "--data-dir", self.data_dir,
                                      "--program-dir", PROGRAM_DIR], env=env, stdout=self._log, stderr=subprocess.STDOUT)
        return self._wait_ping()


# ---------------------------------------------------------------- HTTP 클라이언트
class ApiError(AssertionError):
    pass


class Client:
    """requests.Session + 관리자 X-CG 헤더. 쿠키 유지(학생·관리자 휴대폰 1대 = Client 1개)."""

    def __init__(self, base, admin=False):
        self.base = base
        self.s = requests.Session()
        self.admin = admin

    def _h(self, method):
        return {"X-CG": "1"} if method != "GET" else {}

    def get(self, path, **kw):
        kw.setdefault("allow_redirects", False)
        return self.s.get(self.base + path, timeout=60, **kw)

    def post(self, path, json_body=None, **kw):
        kw.setdefault("allow_redirects", False)
        headers = dict(kw.pop("headers", {}) or {})
        headers.setdefault("X-CG", "1")
        return self.s.post(self.base + path, json=json_body, headers=headers, timeout=60, **kw)

    def jget(self, path, expect_ok=True, **kw):
        r = self.get(path, **kw)
        try:
            d = r.json()
        except ValueError:
            raise ApiError(f"GET {path}: JSON 아님 ({r.status_code}) {r.text[:300]}")
        if expect_ok and not (isinstance(d, dict) and d.get("ok", True)):
            raise ApiError(f"GET {path}: {r.status_code} {d}")
        return d

    def jpost(self, path, body=None, expect_ok=True, **kw):
        r = self.post(path, body, **kw)
        try:
            d = r.json()
        except ValueError:
            raise ApiError(f"POST {path}: JSON 아님 ({r.status_code}) {r.text[:300]}")
        if expect_ok and not (isinstance(d, dict) and d.get("ok")):
            raise ApiError(f"POST {path} {json.dumps(body, ensure_ascii=False)[:300]}: {r.status_code} {d}")
        return d

    def upload(self, path, filename, data, mime, fields=None, expect_ok=True):
        r = self.s.post(self.base + path, files={"file": (filename, data, mime)}, data=fields or {},
                        headers={"X-CG": "1"}, timeout=60, allow_redirects=False)
        d = r.json()
        if expect_ok and not d.get("ok"):
            raise ApiError(f"UPLOAD {path}: {r.status_code} {d}")
        return d


def admin_login(base, password):
    c = Client(base, admin=True)
    c.jpost("/api/admin/login", {"password": password})
    return c


def student_login(base, name, pin):
    c = Client(base)
    r = c.post("/api/login", {"name": name, "pin": pin})
    return c, r


# ---------------------------------------------------------------- 이미지
def img_bytes(fmt, w, h, color, alpha=None):
    from PIL import Image, ImageDraw
    mode = "RGBA" if alpha is not None else "RGB"
    im = Image.new(mode, (w, h), color + ((alpha,) if alpha is not None else ()))
    d = ImageDraw.Draw(im)
    # 알아볼 수 있는 무늬(디코드 비교가 '단색'에만 맞지 않게)
    d.rectangle([w // 8, h // 4, w // 2, h * 3 // 4], fill=(20, 120, 40) + ((255,) if alpha is not None else ()))
    d.ellipse([w // 2, h // 6, w - w // 10, h - h // 6], fill=(250, 220, 30) + ((160,) if alpha is not None else ()))
    buf = io.BytesIO()
    if fmt == "JPEG":
        im.convert("RGB").save(buf, "JPEG", quality=90)
    else:
        im.save(buf, fmt)
    return buf.getvalue()


def decode_image(data):
    from PIL import Image
    im = Image.open(io.BytesIO(data))
    im.load()
    return im


# ---------------------------------------------------------------- 예전 스키마 DB (v3.1 무렵)
# legacy_python/app/db.py 의 SCHEMA 에서 ADDED_COLUMNS(별 지급·활동·학년 확인·보조 모드·도움말 언어·로그인 토큰·수령 번호 등)와
# v3.4 이후 모듈 표(final_snapshots, announcements, help_requests, treasures, tag_setup_tokens)가 생기기 전의 모양을 고정해 둔 것.
OLD_SCHEMA = """
CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT);
CREATE TABLE students (
  id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE, grade TEXT NOT NULL, pin_hash TEXT NOT NULL, pin_enc TEXT,
  coins_earned INTEGER NOT NULL DEFAULT 0, coins_spent INTEGER NOT NULL DEFAULT 0, stars INTEGER NOT NULL DEFAULT 0,
  disabled INTEGER NOT NULL DEFAULT 0, fail_count INTEGER NOT NULL DEFAULT 0, locked_until REAL NOT NULL DEFAULT 0,
  session_ver INTEGER NOT NULL DEFAULT 1, last_seen REAL, created_at REAL NOT NULL);
CREATE TABLE games (
  id TEXT PRIMARY KEY, module TEXT NOT NULL, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', howto TEXT NOT NULL DEFAULT '',
  icon_emoji TEXT NOT NULL DEFAULT '', icon_file TEXT, map_image_file TEXT, hint TEXT NOT NULL DEFAULT '',
  orientation TEXT NOT NULL DEFAULT 'portrait', settings_json TEXT NOT NULL DEFAULT '{}',
  coins_by_stars_json TEXT NOT NULL DEFAULT '[0,10,20,30]', reward_limit INTEGER NOT NULL DEFAULT 1,
  min_stars_complete INTEGER NOT NULL DEFAULT 1, active INTEGER NOT NULL DEFAULT 0, archived INTEGER NOT NULL DEFAULT 0,
  paused INTEGER NOT NULL DEFAULT 0, max_concurrent INTEGER NOT NULL DEFAULT 0, sort_order INTEGER NOT NULL DEFAULT 0,
  map_x REAL, map_y REAL, created_at REAL NOT NULL, updated_at REAL NOT NULL);
CREATE TABLE tags (
  code TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL, game_id TEXT, location TEXT NOT NULL DEFAULT '',
  hint TEXT NOT NULL DEFAULT '', active INTEGER NOT NULL DEFAULT 1, token TEXT, require_token INTEGER NOT NULL DEFAULT 0,
  access_count INTEGER NOT NULL DEFAULT 0, last_access_at REAL, created_at REAL NOT NULL);
CREATE TABLE tag_visits (
  student_id INTEGER NOT NULL, tag_code TEXT NOT NULL, game_id TEXT, first_at REAL NOT NULL, last_at REAL NOT NULL,
  count INTEGER NOT NULL DEFAULT 1, PRIMARY KEY (student_id, tag_code));
CREATE TABLE play_sessions (
  id TEXT PRIMARY KEY, student_id INTEGER, game_id TEXT NOT NULL, module TEXT NOT NULL, difficulty TEXT NOT NULL,
  preview INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL, started_at REAL NOT NULL, paused_at REAL,
  paused_total REAL NOT NULL DEFAULT 0, pause_count INTEGER NOT NULL DEFAULT 0, last_seen REAL, ended_at REAL,
  settings_json TEXT NOT NULL, submit_key TEXT NOT NULL, result_json TEXT, response_json TEXT, score INTEGER, stars INTEGER,
  coins INTEGER, active_sec REAL, reject_reason TEXT);
CREATE INDEX ix_ps_student ON play_sessions(student_id, status);
CREATE INDEX ix_ps_game ON play_sessions(game_id, status);
CREATE TABLE completions (
  student_id INTEGER NOT NULL, game_id TEXT NOT NULL, best_score INTEGER NOT NULL DEFAULT 0, best_stars INTEGER NOT NULL DEFAULT 0,
  plays INTEGER NOT NULL DEFAULT 0, rewarded_plays INTEGER NOT NULL DEFAULT 0, coins_total INTEGER NOT NULL DEFAULT 0,
  completed INTEGER NOT NULL DEFAULT 0, first_completed_at REAL, last_at REAL, PRIMARY KEY (student_id, game_id));
CREATE TABLE coin_ledger (
  id INTEGER PRIMARY KEY AUTOINCREMENT, student_id INTEGER NOT NULL, delta INTEGER NOT NULL, kind TEXT NOT NULL, ref TEXT,
  memo TEXT, created_at REAL NOT NULL);
CREATE TABLE products (
  id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', price INTEGER NOT NULL,
  stock INTEGER NOT NULL DEFAULT 0, per_student_limit INTEGER NOT NULL DEFAULT 1, image_file TEXT, active INTEGER NOT NULL DEFAULT 1,
  sponsor_id INTEGER, show_sponsor INTEGER NOT NULL DEFAULT 0, sort_order INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL);
CREATE TABLE orders (
  id INTEGER PRIMARY KEY AUTOINCREMENT, student_id INTEGER NOT NULL, product_id INTEGER NOT NULL, qty INTEGER NOT NULL DEFAULT 1,
  price_each INTEGER NOT NULL, status TEXT NOT NULL, created_at REAL NOT NULL, decided_at REAL, delivered_at REAL,
  reject_reason TEXT, student_seen INTEGER NOT NULL DEFAULT 0);
CREATE INDEX ix_orders_status ON orders(status);
CREATE TABLE sponsor_tiers (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, sort_order INTEGER NOT NULL DEFAULT 0,
  archived INTEGER NOT NULL DEFAULT 0);
CREATE TABLE sponsors (
  id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, memo TEXT NOT NULL DEFAULT '', logo_key TEXT, logo_w INTEGER,
  logo_h INTEGER, alt_text TEXT NOT NULL DEFAULT '', short_text TEXT NOT NULL DEFAULT '', long_text TEXT NOT NULL DEFAULT '',
  show_name INTEGER NOT NULL DEFAULT 1, tier_id INTEGER, slots_json TEXT NOT NULL DEFAULT '[]', sort_order INTEGER NOT NULL DEFAULT 0,
  active INTEGER NOT NULL DEFAULT 0, archived INTEGER NOT NULL DEFAULT 0, start_at REAL, end_at REAL,
  website TEXT NOT NULL DEFAULT '', is_sample INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL, updated_at REAL NOT NULL);
CREATE TABLE promo_slots (key TEXT PRIMARY KEY, label TEXT NOT NULL, enabled INTEGER NOT NULL DEFAULT 1,
  max_items INTEGER NOT NULL DEFAULT 3, per_page INTEGER NOT NULL DEFAULT 1, rotate_sec INTEGER NOT NULL DEFAULT 5,
  sort_order INTEGER NOT NULL DEFAULT 0);
CREATE TABLE promo_history (id INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL, summary TEXT NOT NULL, snapshot_json TEXT NOT NULL);
CREATE TABLE promo_stats (day TEXT NOT NULL, slot TEXT NOT NULL, sponsor_id INTEGER NOT NULL, count INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (day, slot, sponsor_id));
CREATE TABLE admin_log (id INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL, action TEXT NOT NULL, detail TEXT);
CREATE TABLE duels (
  id INTEGER PRIMARY KEY AUTOINCREMENT, a_id INTEGER NOT NULL, b_id INTEGER NOT NULL, bet INTEGER NOT NULL, mode TEXT NOT NULL,
  status TEXT NOT NULL, winner_id INTEGER, a_score INTEGER, b_score INTEGER, request_key TEXT UNIQUE, created_at REAL NOT NULL,
  settled_at REAL);
CREATE TABLE schema_info (version INTEGER NOT NULL);
"""

# 예전 학생: (이름, 예전 학년 값, PIN, 비밀 방 점수, 별, 코인). '고등학생'·'성인' 은 v3.2 에서 '학년 확인 필요'(grade_check)가 된다.
OLD_STUDENTS = [
    ("한옛고딩", "고등학생", "7301", 980, 3, 30),
    ("문성인", "성인", "556677", 760, 2, 20),
    ("서중삼", "중3", "4402", 0, 0, 0),
    ("윤초이", "초2", "1212", 400, 1, 10),
]


def _pbkdf2(secret):
    salt = secrets.token_hex(16)
    dk = hashlib.pbkdf2_hmac("sha256", secret.encode(), salt.encode(), 120_000)
    return f"pbkdf2$120000${salt}${dk.hex()}"


def make_old_data_dir(path, port=8080):
    """v3.1 무렵 Python 판이 남겼을 데이터 폴더를 만든다(예전 스키마·예전 학년·예전 난이도 키·GAME10 = 산타의 비밀 방).

    시작 시 legacy 가 하는 일: 시작 백업 → 열 추가(ADD COLUMN)·새 표 → 기본값 → 단계 v6 옮기기(백업) →
    데이터 교체 v3.3(백업, GAME10 을 '루돌프의 종소리'로, 비밀 방은 보관·기록 유지)."""
    from cryptography.fernet import Fernet
    os.makedirs(path, exist_ok=True)
    for sub in ("uploads/promo", "uploads/products", "uploads/games", "backups", "logs", "export"):
        os.makedirs(os.path.join(path, sub), exist_ok=True)
    key = Fernet.generate_key()
    with open(os.path.join(path, "pin.key"), "wb") as f:
        f.write(key)
    fer = Fernet(key)
    seed = json.load(open(os.path.join(LEGACY, "app", "seed", "initial_setup.json"), encoding="utf-8"))
    db = sqlite3.connect(os.path.join(path, "christmas.db"))
    db.executescript(OLD_SCHEMA)
    t0 = time.time() - 3 * 86400   # 사흘 전 행사(예행 연습) 기록
    db.execute("INSERT INTO schema_info(version) VALUES(2)")
    sets = {"secret_key": secrets.token_hex(32), "port": port, "mode": "tour", "event_name": "크리스마스 마법 대모험 2025 예행",
            "qr_enabled": True, "all_complete_bonus": 0, "max_pause_sec": 300, "session_idle_expire_sec": 900,
            "show_ranking_to_students": True, "ranking_size": 20, "promo_default_mode": "hidden", "promo_global_off": False}
    for k, v in sets.items():
        db.execute("INSERT INTO settings(key,value) VALUES(?,?)", (k, json.dumps(v, ensure_ascii=False)))
    for i, s in enumerate(seed["promo_slots"]):
        db.execute("INSERT INTO promo_slots(key,label,enabled,max_items,per_page,rotate_sec,sort_order) VALUES(?,?,?,?,?,?,?)",
                   (s["key"], s["label"], s["enabled"], s["max_items"], s["per_page"], s["rotate_sec"], i))
    for i, n in enumerate(seed["sponsor_tiers"]):
        db.execute("INSERT INTO sponsor_tiers(name,sort_order) VALUES(?,?)", (n, i))
    # 게임: 초기 구성안의 9개 + GAME10 = 산타의 비밀 방(예전), 샘플. g_catch_gifts 는 예전 난이도 키(elem_low/elem_high/middle) 저장값.
    order = 10
    for g in seed["games"]:
        gid, mod, name, tag = g["id"], g["module"], g["name"], g.get("tag")
        if gid == "g10-bell-memory":
            gid, mod, name = "g_secret_room", "secret_room", "산타의 비밀 방"
        man = json.load(open(os.path.join(LEGACY, "games", mod, "manifest.json"), encoding="utf-8"))
        rw = man.get("default_rewards", {})
        settings = {}
        if gid == "g_catch_gifts":
            settings = {"elem_low": {"time_limit": 50, "star1": 120}, "elem_high": {"star1": 170}, "middle": {"time_limit": 45, "star3": 480}}
        db.execute("INSERT INTO games(id,module,name,description,howto,icon_emoji,orientation,settings_json,coins_by_stars_json,reward_limit,"
                   "min_stars_complete,active,sort_order,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                   (gid, mod, name, man.get("description", ""), man.get("howto", ""), man.get("icon_emoji", "🎄"),
                    man.get("orientation", "portrait"), json.dumps(settings), json.dumps(rw.get("coins_by_stars", [0, 10, 20, 30])),
                    int(rw.get("reward_limit", 1)), int(rw.get("min_stars_complete", 1)), 1 if g.get("active") else 0, order, t0, t0))
        order += 10
        if tag:
            db.execute("INSERT INTO tags(code,name,kind,game_id,location,active,token,access_count,last_access_at,created_at) VALUES(?,?,?,?,?,1,?,?,?,?)",
                       (tag, name, "GAME", gid, "2층 복도" if tag == "GAME10" else "", secrets.token_urlsafe(6), 5, t0 + 600, t0))
    for t in seed["special_tags"]:
        db.execute("INSERT INTO tags(code,name,kind,active,token,created_at) VALUES(?,?,?,1,?,?)",
                   (t["code"], t["name"], t["kind"], secrets.token_urlsafe(6), t0))
    # 학생·기록
    for i, (name, grade, pin, score, stars, coins) in enumerate(OLD_STUDENTS):
        cur = db.execute("INSERT INTO students(name,grade,pin_hash,pin_enc,coins_earned,stars,last_seen,created_at) VALUES(?,?,?,?,?,?,?,?)",
                         (name, grade, _pbkdf2(pin), fer.encrypt(pin.encode()).decode(), coins, stars, t0 + 900, t0 + i))
        sid = cur.lastrowid
        if not score:
            continue
        db.execute("INSERT INTO tag_visits(student_id,tag_code,game_id,first_at,last_at,count) VALUES(?,?,?,?,?,1)",
                   (sid, "GAME10", "g_secret_room", t0 + 100 + i, t0 + 100 + i))
        ps = secrets.token_urlsafe(18)
        st_json = json.dumps({"puzzle": 1, "time_limit": 240, "hint_cost": 0, "guide": 1, "star1": 300, "star2": 750, "star3": 950})
        db.execute("INSERT INTO play_sessions(id,student_id,game_id,module,difficulty,status,started_at,last_seen,ended_at,settings_json,submit_key,"
                   "result_json,response_json,score,stars,coins,active_sec) VALUES(?,?,?,?,?,'completed',?,?,?,?,?,?,?,?,?,?,?)",
                   (ps, sid, "g_secret_room", "secret_room", "middle" if grade != "초2" else "elem_low", t0 + 110 + i, t0 + 200 + i,
                    t0 + 200 + i, st_json, secrets.token_urlsafe(12), json.dumps({"score": score}),
                    json.dumps({"ok": True, "result": {"score": score, "stars": stars, "coins": coins}}), score, stars, coins, 90.0))
        db.execute("INSERT INTO completions(student_id,game_id,best_score,best_stars,plays,rewarded_plays,coins_total,completed,first_completed_at,last_at)"
                   " VALUES(?,?,?,?,1,1,?,1,?,?)", (sid, "g_secret_room", score, stars, coins, t0 + 200 + i, t0 + 200 + i))
        db.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,created_at) VALUES(?,?,?,?,?)",
                   (sid, coins, "game", f"g_secret_room:{ps}", t0 + 200 + i))
    db.execute("INSERT INTO admin_log(at,action,detail) VALUES(?,?,?)", (t0, "settings", "mode"))
    db.commit()
    db.close()
    return {n: p for n, _g, p, *_ in OLD_STUDENTS}


# ---------------------------------------------------------------- SQLite 스냅샷
def db_snapshot(path):
    """{'tables': {name: [(cid,name,type,notnull,dflt,pk)...]}, 'indexes': {name: sql}, 'counts': {table: n}}  (읽기 전용으로 연다)"""
    uri = "file:" + path + "?mode=ro"
    c = sqlite3.connect(uri, uri=True)
    try:
        tables, idx, counts = {}, {}, {}
        for name, typ, sql in c.execute("SELECT name, type, sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY name"):
            if typ == "table":
                tables[name] = [tuple(r) for r in c.execute(f"PRAGMA table_info('{name}')")]
                counts[name] = c.execute(f"SELECT COUNT(*) FROM '{name}'").fetchone()[0]
            elif typ == "index":
                idx[name] = sql
        return {"tables": tables, "indexes": idx, "counts": counts}
    finally:
        c.close()


def db_rows(path, sql, args=()):
    c = sqlite3.connect("file:" + path + "?mode=ro", uri=True)
    c.row_factory = sqlite3.Row
    try:
        return [dict(r) for r in c.execute(sql, args)]
    finally:
        c.close()


def schema_only_grew(before, after):
    """(ok, 문제 목록): 표·열·색인이 추가만 되었는지(삭제·변경 없음)."""
    probs = []
    for t, cols in before["tables"].items():
        if t not in after["tables"]:
            probs.append(f"표 삭제됨: {t}")
            continue
        acols = after["tables"][t]
        if acols[:len(cols)] != cols:
            probs.append(f"{t}: 기존 열이 바뀜 {cols} → {acols[:len(cols)]}")
    for i, sql in before["indexes"].items():
        if i not in after["indexes"]:
            probs.append(f"색인 삭제됨: {i}")
        elif (sql or "") != (after["indexes"][i] or ""):
            probs.append(f"색인 정의 바뀜: {i}")
    return not probs, probs


def schema_added(before, after):
    tabs = sorted(set(after["tables"]) - set(before["tables"]))
    cols = []
    for t, c in after["tables"].items():
        if t in before["tables"]:
            for col in c[len(before["tables"][t]):]:
                cols.append(f"{t}.{col[1]}")
    idx = sorted(set(after["indexes"]) - set(before["indexes"]))
    return tabs, cols, idx


# ---------------------------------------------------------------- JSON 정규화·비교
def normalize(obj, volatile_keys=(), drop_paths=()):
    """시각처럼 '지금'에 따라 바뀌는 값만 지운다. volatile_keys: 어느 깊이에서든 이 키의 값 → '<volatile>'."""
    def rec(o, path):
        if path in drop_paths:
            return "<dropped>"
        if isinstance(o, dict):
            return {k: ("<volatile>" if k in volatile_keys and v is not None else rec(v, path + "." + k)) for k, v in o.items()}
        if isinstance(o, list):
            return [rec(v, path + "[]") for v in o]
        if isinstance(o, float) and o.is_integer():
            return int(o)   # JSON 숫자 표기 차이(1.0 / 1) 는 같은 값
        return o
    return rec(obj, "")


def diff(a, b, path="", out=None, limit=40):
    out = [] if out is None else out
    if len(out) >= limit:
        return out
    if isinstance(a, dict) and isinstance(b, dict):
        for k in sorted(set(a) | set(b)):
            if k not in a:
                out.append(f"{path}.{k}: Dart 에만 있음 = {json.dumps(b[k], ensure_ascii=False)[:120]}")
            elif k not in b:
                out.append(f"{path}.{k}: Python 에만 있음 = {json.dumps(a[k], ensure_ascii=False)[:120]}")
            else:
                diff(a[k], b[k], f"{path}.{k}", out, limit)
    elif isinstance(a, list) and isinstance(b, list):
        if len(a) != len(b):
            out.append(f"{path}: 길이 {len(a)} ≠ {len(b)}")
        for i, (x, y) in enumerate(zip(a, b)):
            diff(x, y, f"{path}[{i}]", out, limit)
    elif a != b:
        out.append(f"{path}: {json.dumps(a, ensure_ascii=False)[:120]} ≠ {json.dumps(b, ensure_ascii=False)[:120]}")
    return out


def copy_data_dir(src, dst):
    shutil.rmtree(dst, ignore_errors=True)
    shutil.copytree(src, dst)


def b64(data):
    return base64.b64encode(data).decode()


def table_diffs(path_a, path_b):
    """두 DB 의 모든 표 내용을 비교 → {(표, 열 또는 '행'): [예시...]}. 키는 rowid 대신 기본 키(없으면 rowid)."""
    out = {}
    ca = sqlite3.connect("file:" + path_a + "?mode=ro", uri=True)
    cb = sqlite3.connect("file:" + path_b + "?mode=ro", uri=True)
    try:
        tables = [r[0] for r in ca.execute("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")]
        for t in tables:
            info = list(ca.execute(f"PRAGMA table_info('{t}')"))
            cols = [r[1] for r in info]
            pk = [r[1] for r in sorted(info, key=lambda r: r[5]) if r[5]] or ["rowid"]
            sel = ", ".join(f'"{c}"' if c != "rowid" else "rowid" for c in pk + cols)

            def rows(c):
                return {tuple(r[:len(pk)]): dict(zip(cols, r[len(pk):])) for r in c.execute(f"SELECT {sel} FROM '{t}'")}
            ra, rb = rows(ca), rows(cb)
            for k in sorted(set(ra) | set(rb), key=repr):
                if k not in ra or k not in rb:
                    out.setdefault((t, "행"), []).append(f"{k}: {'Python' if k in ra else 'Dart'} 에만")
                    continue
                for c in cols:
                    if ra[k][c] != rb[k][c]:
                        out.setdefault((t, c), []).append(f"{k}: {str(ra[k][c])[:80]} ≠ {str(rb[k][c])[:80]}")
    finally:
        ca.close()
        cb.close()
    return out
