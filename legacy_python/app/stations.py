"""v4.1~v4.1.8 현장 보드게임(station) — 데이터·줄 서기·경기·결과·보상·선생님 호출·경기 타이머 (공통 코드).

원칙
- 게임 이름·개수·규칙·보상은 코드에 없다. 모두 stations 표(+ 처음 한 번 app/seed/stations.json)에서 온다.
  게임마다 다른 점(결과 입력 방식, 개수 입력, 팀전, 정리 시간, 타이머, 인원 상한 …)은 전부 데이터 항목이고
  이 파일에는 특정 게임용 분기가 없다.
- 현장 게임 하나 = 게임 테이블(세트 수만큼) = NFC 태그(tags.kind='STATION', tags.game_id = stations.id).
- 줄 서기·부르기·도착 확인·경기 시작·타이머·호출·결과 저장은 모두 한 쓰기 트랜잭션(db.tx: 프로세스 RLock +
  BEGIN IMMEDIATE) 안에서 처리한다 → 같은 학생 두 번 호출, 한 세트에서 두 경기 동시 시작, 보상 중복 지급이 없다.
- 시간에 따른 변화(도착 확인 시간 초과, 정리 시간 끝, 타이머 끝)는 저장된 시각으로 계산한다(tick). 상태는 모두 DB 에
  있으므로 서버를 다시 켜도 줄·경기·타이머가 그대로 이어진다.
- 학생 응답에는 비밀번호·해시·선생님 세션 토큰을 넣지 않는다.
- 스키마는 CREATE TABLE IF NOT EXISTS / ADD COLUMN 만(시작 시 자동 백업 뒤). 학생 기록·코인은 지우지 않는다.
"""
import hashlib
import json
import math
from decimal import ROUND_CEILING, Decimal
import os
import re
import secrets
import threading

from . import db, play, security

SEED_FILE = os.path.join(os.path.dirname(__file__), "seed", "stations.json")

PIN_RE_LEN = 4
PIN_FAIL_MAX = 5
PIN_LOCK_SEC = 300
RESULT_TOKEN_SEC = 120
TEACHER_SESSION_SEC = 7200
CALL_REPEAT_SEC = 30
CALL_RECALL_SEC = 120
CALL_WARN_SEC = 300
RESULT_CANCEL_SEC = 1800
RESULT_SHOW_SEC = 900
REDO_WINDOW_SEC = 10
REDO_MAX = 2
AVG_MIN_RECORDS = 5
RESULT_WAIT_EST_MIN = 1.0
QUEUE_WARN = 10

OPEN_MATCH = ("gather", "playing", "result_wait")
ABANDON_SEC = 600   # v4.10.6 '태그를 찍으면 바로 참가' 게임: 이만큼 지난 경기는 자리를 내주고(결과는 나중에도 입력 가능), 짝을 못 만난 대기는 취소
STATE_INFO = {
    "free": ("🟢", "비어 있음"),
    "gather": ("🟡", "모집 중"),
    "playing": ("🔴", "경기 중"),
    "result_wait": ("🟠", "결과 입력 대기"),
    "cleanup": ("🧹", "정리 중"),
    "paused": ("⏸", "잠시 멈춤"),
}
OUTCOMES = ("win", "draw", "lose", "excluded")
OUTCOME_LABEL = {"win": "승리", "draw": "무승부", "lose": "패배", "excluded": "제외"}
CALL_KIND_LABEL = {"finish": "끝났어요", "help": "도움이 필요해요", "timer": "타이머 종료", "student_help": "학생 도움 요청"}
RESULT_MODES = ("pick_loser", "pick_winner", "count", "manual")
END_REASON_LABEL = {"time": "시간 종료", "finish_first": "먼저 끝", "teacher": "선생님 종료", "finish_call": "끝났어요 호출"}

_lock = threading.RLock()   # 프로세스 안 현장 게임 잠금(db.tx 의 쓰기 잠금과 함께 사용)


def now():
    # play 모듈의 시계를 함께 쓴다(테스트에서 시간을 앞당길 수 있게, crowd.py 와 같은 방식).
    return play.time.time()


# ---------------------------------------------------------------- 항목 정의(데이터 구조)
# field: (column, kind, arg, ddl)   kind: text(max) | int(min,max) | float(min,max) | bool | enum(values) | cards | list
FIELDS = {
    "tag": ("tag", "text", 24, "tag TEXT NOT NULL DEFAULT ''"),
    "emoji": ("emoji", "text", 8, "emoji TEXT NOT NULL DEFAULT '🎲'"),
    "name": ("name", "text", 30, "name TEXT NOT NULL DEFAULT ''"),
    "description": ("description", "text", 300, "description TEXT NOT NULL DEFAULT ''"),
    "desc_ru": ("desc_ru", "text", 400, "desc_ru TEXT NOT NULL DEFAULT ''"),
    "desc_zh": ("desc_zh", "text", 300, "desc_zh TEXT NOT NULL DEFAULT ''"),
    "howto_cards": ("howto_cards_json", "cards", None, "howto_cards_json TEXT NOT NULL DEFAULT '[]'"),
    "min_players": ("min_players", "int", (1, 20), "min_players INTEGER NOT NULL DEFAULT 2"),
    "max_players": ("max_players", "int", (1, 20), "max_players INTEGER NOT NULL DEFAULT 4"),
    "coins_win": ("coins_win", "int", (0, 1000), "coins_win INTEGER NOT NULL DEFAULT 30"),
    "coins_draw": ("coins_draw", "int", (0, 1000), "coins_draw INTEGER NOT NULL DEFAULT 20"),
    "coins_lose": ("coins_lose", "int", (0, 1000), "coins_lose INTEGER NOT NULL DEFAULT 10"),
    "stars_win": ("stars_win", "int", (0, 3), "stars_win INTEGER NOT NULL DEFAULT 3"),
    "stars_draw": ("stars_draw", "int", (0, 3), "stars_draw INTEGER NOT NULL DEFAULT 2"),
    "stars_lose": ("stars_lose", "int", (0, 3), "stars_lose INTEGER NOT NULL DEFAULT 1"),
    "reward_limit": ("reward_limit", "int", (0, 99), "reward_limit INTEGER NOT NULL DEFAULT 2"),
    "cooldown_sec": ("cooldown_sec", "int", (0, 3600), "cooldown_sec INTEGER NOT NULL DEFAULT 0"),
    "count_mission": ("count_mission", "bool", None, "count_mission INTEGER NOT NULL DEFAULT 0"),
    "allow_draw": ("allow_draw", "bool", None, "allow_draw INTEGER NOT NULL DEFAULT 0"),
    # v4.1.1
    "sets": ("sets", "int", (1, 10), "sets INTEGER NOT NULL DEFAULT 1"),
    "avg_min": ("avg_min", "float", (0.5, 120), "avg_min REAL NOT NULL DEFAULT 5"),
    "max_min": ("max_min", "float", (0, 240), "max_min REAL NOT NULL DEFAULT 0"),
    "arrival_sec": ("arrival_sec", "int", (30, 900), "arrival_sec INTEGER NOT NULL DEFAULT 120"),
    "noshow_rule": ("noshow_rule", "enum", ("back_once", "remove"), "noshow_rule TEXT NOT NULL DEFAULT 'back_once'"),
    "priority": ("priority", "bool", None, "priority INTEGER NOT NULL DEFAULT 1"),
    "alert_sound": ("alert_sound", "bool", None, "alert_sound INTEGER NOT NULL DEFAULT 1"),
    # v4.1.3 / v4.1.4
    "result_mode": ("result_mode", "enum", RESULT_MODES, "result_mode TEXT NOT NULL DEFAULT 'manual'"),
    "count_label": ("count_label", "text", 20, "count_label TEXT NOT NULL DEFAULT ''"),
    "count_win": ("count_win", "enum", ("fewer", "more"), "count_win TEXT NOT NULL DEFAULT 'fewer'"),
    "subtitle": ("subtitle", "text", 40, "subtitle TEXT NOT NULL DEFAULT ''"),
    "result_question": ("result_question", "text", 60, "result_question TEXT NOT NULL DEFAULT ''"),
    "cleanup_sec": ("cleanup_sec", "int", (0, 1800), "cleanup_sec INTEGER NOT NULL DEFAULT 0"),
    "cleanup_text": ("cleanup_text", "text", 40, "cleanup_text TEXT NOT NULL DEFAULT ''"),
    # v4.1.5
    "art": ("art", "text", 16, "art TEXT NOT NULL DEFAULT ''"),
    "table_card_note": ("table_card_note", "text", 80, "table_card_note TEXT NOT NULL DEFAULT ''"),
    # v4.1.6
    "max_players_cap": ("max_players_cap", "int", (0, 20), "max_players_cap INTEGER NOT NULL DEFAULT 0"),
    "rounds": ("rounds", "int", (1, 3), "rounds INTEGER NOT NULL DEFAULT 1"),
    # v4.1.7
    "team_mode": ("team_mode", "bool", None, "team_mode INTEGER NOT NULL DEFAULT 0"),
    "space_required": ("space_required", "text", 60, "space_required TEXT NOT NULL DEFAULT ''"),
    "safety_notes": ("safety_json", "list", (6, 60), "safety_json TEXT NOT NULL DEFAULT '[]'"),
    "tag_placement_note": ("tag_placement_note", "text", 80, "tag_placement_note TEXT NOT NULL DEFAULT ''"),
    # v4.1.8
    "timer_enabled": ("timer_enabled", "bool", None, "timer_enabled INTEGER NOT NULL DEFAULT 0"),
    "timer_ready_sec": ("timer_ready_sec", "int", (0, 10), "timer_ready_sec INTEGER NOT NULL DEFAULT 3"),
    "timer_play_sec": ("timer_play_sec", "int", (10, 600), "timer_play_sec INTEGER NOT NULL DEFAULT 60"),
    "timer_sound": ("timer_sound", "bool", None, "timer_sound INTEGER NOT NULL DEFAULT 1"),
    "timer_sound_all": ("timer_sound_all", "bool", None, "timer_sound_all INTEGER NOT NULL DEFAULT 0"),
    "timer_auto_call": ("timer_auto_call", "bool", None, "timer_auto_call INTEGER NOT NULL DEFAULT 1"),
    "allow_finish_first": ("allow_finish_first", "bool", None, "allow_finish_first INTEGER NOT NULL DEFAULT 0"),
    # v4.6.0 승·패 보상: 이 게임의 기본 보상(0 = 전체 공통값 station_reward_base). 승리 = 기본 × 승리 배수(올림), 패배 = 기본
    "reward_base": ("reward_base", "int", (0, 1000), "reward_base INTEGER NOT NULL DEFAULT 0"),
    # v4.10.0 태그를 찍으면 버튼 없이 바로 참가(2명 게임은 순서대로 2명씩) + 간단한 관리자 화면(/manage/<id>, app/station_board.py)
    "auto_match": ("auto_match", "bool", None, "auto_match INTEGER NOT NULL DEFAULT 0"),
    # v4.10.10 0 = 정해진 승리 보상. 1 이상이면 관리자 화면에서 승리 포인트를 직접 넣고, 한 판에 이 값까지 줄 수 있다
    "win_points_max": ("win_points_max", "int", (0, 100000), "win_points_max INTEGER NOT NULL DEFAULT 0"),
}
SEEDABLE = [f for f in FIELDS if f != "tag"]

BASE_SCHEMA = """
CREATE TABLE IF NOT EXISTS stations (
  id TEXT PRIMARY KEY,
  tag TEXT NOT NULL DEFAULT '',
  emoji TEXT NOT NULL DEFAULT '🎲',
  name TEXT NOT NULL DEFAULT '',
  description TEXT NOT NULL DEFAULT '',
  desc_ru TEXT NOT NULL DEFAULT '',
  desc_zh TEXT NOT NULL DEFAULT '',
  photos_json TEXT NOT NULL DEFAULT '[]',
  howto_cards_json TEXT NOT NULL DEFAULT '[]',
  min_players INTEGER NOT NULL DEFAULT 2,
  max_players INTEGER NOT NULL DEFAULT 4,
  coins_win INTEGER NOT NULL DEFAULT 30,
  coins_draw INTEGER NOT NULL DEFAULT 20,
  coins_lose INTEGER NOT NULL DEFAULT 10,
  stars_win INTEGER NOT NULL DEFAULT 3,
  stars_draw INTEGER NOT NULL DEFAULT 2,
  stars_lose INTEGER NOT NULL DEFAULT 1,
  reward_limit INTEGER NOT NULL DEFAULT 2,
  cooldown_sec INTEGER NOT NULL DEFAULT 0,
  count_mission INTEGER NOT NULL DEFAULT 0,
  allow_draw INTEGER NOT NULL DEFAULT 0,
  pin_hash TEXT,
  active INTEGER NOT NULL DEFAULT 1,
  archived INTEGER NOT NULL DEFAULT 0,
  sort_order INTEGER NOT NULL DEFAULT 0,
  seed_defaults_json TEXT NOT NULL DEFAULT '{}',
  created_at REAL NOT NULL,
  updated_at REAL NOT NULL
);
"""
EXTRA_SCHEMA = """
CREATE TABLE IF NOT EXISTS station_matches (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  station_id TEXT NOT NULL,
  set_no INTEGER NOT NULL DEFAULT 1,
  status TEXT NOT NULL,                 -- gather | playing | result_wait | done | cancelled | forced | result_cancelled
  created_at REAL NOT NULL,
  started_at REAL,
  result_wait_at REAL,
  ended_at REAL,
  end_reason TEXT,
  timer_state TEXT NOT NULL DEFAULT 'none',   -- none | running | ended
  timer_ready_sec INTEGER,
  timer_play_sec INTEGER,
  timer_pressed_at REAL,
  timer_start_at REAL,
  timer_end_at REAL,
  timer_end_reason TEXT,
  timer_stopped_at REAL,
  redo_count INTEGER NOT NULL DEFAULT 0,
  finish_first_by INTEGER,
  sound_device TEXT,
  teams_json TEXT,
  saved_by TEXT,
  summary TEXT,
  cleanup_until REAL,
  cleanup_done_at REAL,
  cancelled_at REAL
);
CREATE INDEX IF NOT EXISTS ix_sm_station ON station_matches(station_id, status);
CREATE TABLE IF NOT EXISTS station_participants (
  match_id INTEGER NOT NULL,
  student_id INTEGER NOT NULL,
  name TEXT NOT NULL,
  grade TEXT NOT NULL DEFAULT '',
  seq INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL,                 -- called | arrived | cancelled | noshow | unseated
  joined_at REAL NOT NULL,
  called_at REAL,
  deadline REAL,
  arrived_at REAL,
  queue_id INTEGER,
  outcome TEXT,
  counts_json TEXT,
  team TEXT,
  coins INTEGER NOT NULL DEFAULT 0,
  stars INTEGER NOT NULL DEFAULT 0,
  star_gain INTEGER NOT NULL DEFAULT 0,
  rewarded INTEGER NOT NULL DEFAULT 0,
  practice INTEGER NOT NULL DEFAULT 0,
  no_reward_note TEXT,
  rank_up_json TEXT,
  result_seen INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (match_id, student_id)
);
CREATE INDEX IF NOT EXISTS ix_sp_student ON station_participants(student_id, status);
CREATE TABLE IF NOT EXISTS station_queue (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  station_id TEXT NOT NULL,
  student_id INTEGER NOT NULL,
  joined_at REAL NOT NULL,
  pos REAL NOT NULL,
  prio INTEGER NOT NULL DEFAULT 0,      -- 0 = 이 게임 보상 아직 남음, 1 = 연습 경기
  status TEXT NOT NULL,                 -- waiting | called | seated | left | removed | closed
  noshow_count INTEGER NOT NULL DEFAULT 0,
  match_id INTEGER,
  pre_text TEXT,
  pre_at REAL,
  notice TEXT,
  notice_seen INTEGER NOT NULL DEFAULT 1,
  updated_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS ix_sq_station ON station_queue(station_id, status);
CREATE INDEX IF NOT EXISTS ix_sq_student ON station_queue(student_id, status);
CREATE TABLE IF NOT EXISTS station_calls (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  station_id TEXT NOT NULL,
  match_id INTEGER,
  kind TEXT NOT NULL,                   -- finish | help | timer
  student_id INTEGER,
  student_name TEXT NOT NULL DEFAULT '',
  created_at REAL NOT NULL,
  pressed_at REAL NOT NULL,
  urgent INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'open',  -- open | acked | resolved
  acked_at REAL,
  acked_by TEXT,
  resolved_at REAL,
  resolved_by TEXT
);
CREATE INDEX IF NOT EXISTS ix_sc_status ON station_calls(status, id);
CREATE TABLE IF NOT EXISTS station_pin_state (
  scope TEXT PRIMARY KEY,
  fails INTEGER NOT NULL DEFAULT 0,
  locked_until REAL NOT NULL DEFAULT 0,
  alert_at REAL,
  alert_text TEXT
);
CREATE TABLE IF NOT EXISTS station_tokens (
  token_hash TEXT PRIMARY KEY,
  match_id INTEGER NOT NULL,
  station_id TEXT NOT NULL,
  created_at REAL NOT NULL,
  expires_at REAL NOT NULL,
  used_at REAL
);
CREATE TABLE IF NOT EXISTS teacher_sessions (
  token_hash TEXT PRIMARY KEY,
  scope_json TEXT NOT NULL,             -- "*" = 전체(공통 비밀번호), 아니면 현장 게임 id 목록
  created_at REAL NOT NULL,
  expires_at REAL NOT NULL,
  last_seen REAL,
  revoked INTEGER NOT NULL DEFAULT 0
);
"""
EXTRA_COLUMNS = [
    ("stations", "paused", "paused INTEGER NOT NULL DEFAULT 0"),
    ("stations", "pending_defaults_json", "pending_defaults_json TEXT NOT NULL DEFAULT '{}'"),
    ("help_requests", "handled_by", "handled_by TEXT"),
    ("teacher_sessions", "staff_id", "staff_id INTEGER"),   # v4.6.0 담당자 비밀번호로 연 호출판 로그인(그 사람 바꾸면 끊음)   # v4.1.2 호출 목록 통합: 처리한 곳(관리자 PC / 호출판)
]


def _cols(c, table):
    return {r["name"] for r in c.execute(f"PRAGMA table_info({table})")}


def ensure_schema():
    c = db.connect()
    c.executescript(BASE_SCHEMA)
    c.executescript(EXTRA_SCHEMA)
    have = _cols(c, "stations")
    for f, (col, _k, _a, ddl) in FIELDS.items():
        if col not in have:
            c.execute(f"ALTER TABLE stations ADD COLUMN {ddl}")
    for table, col, ddl in EXTRA_COLUMNS:
        cols = _cols(c, table)
        if cols and col not in cols:
            c.execute(f"ALTER TABLE {table} ADD COLUMN {ddl}")


# ---------------------------------------------------------------- 값 변환
def _jload(s, default):
    try:
        v = json.loads(s) if s else default
        return v if v is not None else default
    except (TypeError, ValueError):
        return default


def _canon(v):
    return json.dumps(v, ensure_ascii=False, sort_keys=True)


def field_value(row, f):
    col, kind, _a, _d = FIELDS[f]
    v = row[col]
    if kind == "bool":
        return bool(v)
    if kind in ("cards", "list"):
        return _jload(v, [])
    if kind == "float":
        return float(v)
    return v


def to_db(f, v):
    col, kind, _a, _d = FIELDS[f]
    if kind == "bool":
        return 1 if v else 0
    if kind in ("cards", "list"):
        return json.dumps(v, ensure_ascii=False)
    return v


def clean_text(v, limit):
    if v is None:
        return ""
    s = str(v).replace("\r", "").replace("\n", " ")
    s = "".join(ch for ch in s if ch >= " ")
    return s.strip()[:limit]


class StationError(Exception):
    def __init__(self, msg, status=400, **extra):
        super().__init__(msg)
        self.status = status
        self.extra = extra


def clean_field(f, v):
    """관리자 입력 1개를 검사·정리. 잘못되면 StationError."""
    col, kind, arg, _d = FIELDS[f]
    if kind == "text":
        return clean_text(v, arg)
    if kind in ("int", "float"):
        try:
            x = float(v)
        except (TypeError, ValueError):
            raise StationError(f"'{f}' 값은 숫자로 입력해 주세요.")
        if math.isnan(x) or x < arg[0] or x > arg[1]:
            raise StationError(f"'{f}' 값은 {arg[0]}~{arg[1]} 사이로 입력해 주세요.")
        return int(round(x)) if kind == "int" else round(x, 1)
    if kind == "bool":
        if f == "allow_draw":
            return False   # v4.6.0 무승부 없음: 켤 수 없다(이전 방식 값은 남겨 둠)
        return bool(v)
    if kind == "enum":
        if v not in arg:
            raise StationError(f"'{f}' 값이 올바르지 않습니다.")
        return v
    if kind == "list":
        if not isinstance(v, list):
            v = [x for x in str(v or "").split("\n")]
        out = [clean_text(x, arg[1]) for x in v]
        return [x for x in out if x][: arg[0]]
    if kind == "cards":
        if not isinstance(v, list):
            raise StationError("설명 카드 형식이 올바르지 않습니다.")
        out = []
        for it in v[:6]:
            if not isinstance(it, dict):
                continue
            card = {"icon": clean_text(it.get("icon"), 8), "text": clean_text(it.get("text"), 60)}
            for k in ("text_ru", "text_zh"):
                if it.get(k):
                    card[k] = clean_text(it.get(k), 90)
            if it.get("bad"):
                card["bad"] = True
            if card["text"]:
                out.append(card)
        return out
    return v


# ---------------------------------------------------------------- 초기 구성안·마이그레이션
def load_seed():
    with open(SEED_FILE, encoding="utf-8") as f:
        return json.load(f)


def seed_values(seed, st):
    vals = dict(seed.get("defaults", {}))
    vals.update({k: v for k, v in st.items() if k in FIELDS})
    if not vals.get("art"):
        vals["art"] = st.get("art") or ""
    return {k: v for k, v in vals.items() if k in SEEDABLE}


def column_default(f):
    """ADD COLUMN 으로 막 생긴 항목의 기본값(관리자가 고치지 않은 값으로 본다)."""
    ddl = FIELDS[f][3]
    m = ddl.split("DEFAULT", 1)
    if len(m) < 2:
        return None
    raw = m[1].strip()
    if raw.startswith("'"):
        raw = raw.strip("'")
        return _jload(raw, []) if FIELDS[f][1] in ("cards", "list") else raw
    try:
        x = float(raw)
    except ValueError:
        return None
    kind = FIELDS[f][1]
    if kind == "bool":
        return bool(x)
    return int(x) if kind == "int" else x


def _same(f, a, b):
    kind = FIELDS[f][1]
    if kind in ("cards", "list"):
        return _canon(a) == _canon(b)
    if kind == "float":
        try:
            return abs(float(a) - float(b)) < 1e-9
        except (TypeError, ValueError):
            return False
    if kind == "bool":
        return bool(a) == bool(b)
    return a == b


def _insert_station(c, st_id, tag, vals, active, order):
    t = now()
    cols = ["id", "tag", "active", "sort_order", "seed_defaults_json", "created_at", "updated_at"]
    args = [st_id, tag, active, order, _canon(vals), t, t]
    for f, v in vals.items():
        cols.append(FIELDS[f][0])
        args.append(to_db(f, v))
    c.execute(f"INSERT INTO stations({','.join(cols)}) VALUES({','.join('?' * len(cols))})", args)


def migrate(fresh=False):
    """초기 구성안 적용(멱등).
    - 없는 현장 게임은 추가: 새로 설치 = 켜짐, 이미 설치된 프로그램 업데이트 = 꺼짐(태그도 같음).
    - 있는 게임은 항목마다: 지금 값이 예전 기본값(지난 seed 값·history·열 기본값)과 같으면 새 기본값으로,
      관리자가 고친 값이면 그대로 두고 pending_defaults 에 '새 기본값' 으로 기록(관리자 화면 [새 기본값 적용]).
    - id·태그 코드·경기 기록·보상 내역은 바꾸지 않는다."""
    seed = load_seed()
    hist = seed.get("history", {})
    ver = int(seed.get("version", 1))
    done_ver = db.get_setting("stations_seed_version", 0) or 0
    exists = {r["id"]: r for r in db.q("SELECT * FROM stations")}
    need_backup = exists and done_ver < ver
    if need_backup:
        db.backup_db("before_stations_v" + str(ver))
    log = []
    with db.tx() as c:
        order = (c.execute("SELECT COALESCE(MAX(sort_order),0) FROM stations").fetchone()[0] or 0)
        for st in seed["stations"]:
            vals = seed_values(seed, st)
            row = exists.get(st["id"])
            if row is None:
                order += 10
                active = 1 if fresh else 0
                _insert_station(c, st["id"], st["tag"], vals, active, order)
                c.execute("INSERT OR IGNORE INTO tags(code,name,kind,game_id,active,token,created_at) VALUES(?,?, 'STATION', ?, ?, ?, ?)",
                          (st["tag"], vals.get("name") or st["tag"], st["id"], active, secrets.token_urlsafe(6), now()))
                log.append(f"{st['id']}: 추가" + (" · 켬" if active else " · 꺼짐"))
                continue
            sd = _jload(row["seed_defaults_json"], {})
            pending = _jload(row["pending_defaults_json"], {}) if "pending_defaults_json" in row.keys() else {}
            sets, changed, kept = {}, [], []
            for f, new in vals.items():
                cur = field_value(row, f)
                if _same(f, cur, new):
                    pending.pop(f, None)
                    continue
                if f in sd and _same(f, sd[f], new):
                    continue   # 기본값은 그대로인데 관리자가 고친 값 → 유지(새 기본값 아님)
                prev = [h[f] for h in hist.get(st["id"], []) if f in h]
                if f in sd:
                    prev.append(sd[f])
                else:
                    prev.append(column_default(f))
                    if f in seed.get("defaults", {}):
                        prev.append(seed["defaults"][f])
                if any(_same(f, cur, p) for p in prev):
                    sets[FIELDS[f][0]] = to_db(f, new)
                    pending.pop(f, None)
                    changed.append(f)
                else:
                    pending[f] = new
                    kept.append(f)
            sets["seed_defaults_json"] = _canon(vals)
            sets["pending_defaults_json"] = _canon(pending)
            if changed:
                sets["updated_at"] = now()
            c.execute(f"UPDATE stations SET {','.join(k + '=?' for k in sets)} WHERE id=?", list(sets.values()) + [st["id"]])
            if "name" in changed:   # 태그 이름도 새 게임 이름으로(관리자가 태그 이름을 바꾸지 않았을 때만)
                c.execute("UPDATE tags SET name=? WHERE kind='STATION' AND game_id=? AND name=?",
                          (vals["name"], st["id"], row["name"]))
            if changed or kept:
                log.append(f"{st['id']}: 갱신 {changed} / 관리자 수정 유지 {kept}")
            # 태그가 없어졌으면(관리자가 지운 게 아니라 예전 버전에 없던 경우) 다시 만들지 않는다 — 태그는 관리자가 관리
        db.set_setting("stations_seed_version", ver, c)
        if log:
            db.log_admin("stations_seed", "; ".join(log)[:2000], c)
    return log


def ensure(fresh=False):
    ensure_schema()
    migrate(fresh)


# ---------------------------------------------------------------- 조회 도우미
def station_row(sid, c=None):
    return (c or db.connect()).execute("SELECT * FROM stations WHERE id=?", (sid,)).fetchone()


def all_stations(c=None, include_archived=False):
    sql = "SELECT * FROM stations" + ("" if include_archived else " WHERE archived=0") + " ORDER BY sort_order, created_at"
    return (c or db.connect()).execute(sql).fetchall()


def visible_stations(c=None):
    return [s for s in all_stations(c) if s["active"]]


def eff_max(s):
    cap = s["max_players_cap"] or 0
    return max(1, min(s["max_players"], cap) if cap > 0 else s["max_players"])


def max_minutes(s):
    return float(s["max_min"]) if s["max_min"] and s["max_min"] > 0 else float(s["avg_min"]) * 2


def avg_minutes(s, c=None):
    """평균 경기 시간: 실제 기록 5건 이상이면 최근 기록 평균(준비 카운트다운 포함 실제 경기 시간), 아니면 관리자 기본값×판 수."""
    rows = (c or db.connect()).execute(
        "SELECT started_at, COALESCE(result_wait_at, ended_at) AS e FROM station_matches WHERE station_id=? AND status='done' "
        "AND started_at IS NOT NULL ORDER BY id DESC LIMIT 10", (s["id"],)).fetchall()
    durs = [(r["e"] - r["started_at"]) / 60.0 for r in rows if r["e"] and r["e"] > r["started_at"]]
    if len(durs) >= AVG_MIN_RECORDS:
        return sum(durs) / len(durs), True
    rounds = s["rounds"] if s["rounds"] and s["rounds"] > 1 else 1
    return float(s["avg_min"]) * rounds, False


def photos(s):
    return [f"/media/stations/{k}_p.webp" for k in _jload(s["photos_json"], [])][:3]


def board_name(name):
    if not db.get_setting("board_name_mask", False) or not name:
        return name
    if len(name) <= 2:
        return name[0] + "*"
    return name[0] + "*" * (len(name) - 2) + name[-1]


def _student(c, sid):
    return c.execute("SELECT * FROM students WHERE id=?", (sid,)).fetchone()


def _open_matches(c, station_id):
    return c.execute(f"SELECT * FROM station_matches WHERE station_id=? AND status IN ({','.join('?' * len(OPEN_MATCH))}) ORDER BY id",
                     [station_id] + list(OPEN_MATCH)).fetchall()


def _participants(c, mid, statuses=("called", "arrived")):
    return c.execute(f"SELECT * FROM station_participants WHERE match_id=? AND status IN ({','.join('?' * len(statuses))}) ORDER BY seq",
                     [mid] + list(statuses)).fetchall()


def _queue(c, s, statuses=("waiting",)):
    order = "prio, pos" if s["priority"] else "pos"
    return c.execute(f"SELECT * FROM station_queue WHERE station_id=? AND status IN ({','.join('?' * len(statuses))}) ORDER BY {order}, id",
                     [s["id"]] + list(statuses)).fetchall()


def _rewarded_count(c, station_id, student_id):
    return c.execute("SELECT COUNT(*) FROM station_participants p JOIN station_matches m ON m.id=p.match_id "
                     "WHERE m.station_id=? AND p.student_id=? AND p.rewarded=1 AND m.status='done'",
                     (station_id, student_id)).fetchone()[0]


def _reward_left(c, s, student_id):
    if s["reward_limit"] <= 0:
        return True
    return _rewarded_count(c, s["id"], student_id) < s["reward_limit"]


# ---------------------------------------------------------------- v4.6.0 보상: 기본 보상 × 승리 배수
REWARD_BASE_DEFAULT = 20
WIN_MULT_DEFAULT = 1.5


def reward_settings():
    try:
        base = int(db.get_setting("station_reward_base", REWARD_BASE_DEFAULT))
    except (TypeError, ValueError):
        base = REWARD_BASE_DEFAULT
    try:
        mult = float(db.get_setting("station_win_mult", WIN_MULT_DEFAULT))
    except (TypeError, ValueError):
        mult = WIN_MULT_DEFAULT
    return max(0, base), max(1.0, mult)


def base_reward(s):
    own = s["reward_base"] if "reward_base" in s.keys() else 0
    return int(own) if own and own > 0 else reward_settings()[0]


def reward_coins(s, outcome):
    """패배 = 기본 보상, 승리 = 기본 보상 × 승리 배수(소수점 올림). 제외 = 0. (예전 무승부 기록은 패배와 같게 계산)"""
    if outcome == "excluded":
        return 0
    base = base_reward(s)
    if outcome == "win":
        mult = reward_settings()[1]
        return int((Decimal(base) * Decimal(str(mult))).to_integral_value(rounding=ROUND_CEILING))
    return base


def reward_for(s, outcome, points=None):
    """줄 포인트. points = 선생님이 넣은 승리 포인트(직접 넣는 게임만, 없으면 정해진 보상)."""
    if not s["win_points_max"] or outcome != "win" or points is None:
        return reward_coins(s, outcome)
    if isinstance(points, bool) or not re.fullmatch(r"[0-9]{1,6}", str(points)):
        raise StationError("포인트는 0 이상의 숫자로 넣어 주세요.")
    if int(points) > s["win_points_max"]:
        raise StationError(f"한 판에 {s['win_points_max']}까지만 줄 수 있어요.")
    return int(points)


def _overdue(s, m, t):
    """v4.10.6 결과를 넣지 않은 채 오래 지난 경기(바로 참가 게임만). 자리를 막지 않을 뿐, 경기는 열려 있어 결과를 넣을 수 있다."""
    return bool(s["auto_match"] and m["status"] in ("playing", "result_wait") and m["started_at"]
                and t - m["started_at"] >= max(ABANDON_SEC, max_minutes(s) * 60))


def _set_state(c, s, set_no, matches, t):
    """한 세트의 상태 key 와 그 세트의 열린 경기(없으면 None)."""
    m = next((x for x in matches if x["set_no"] == set_no and not _overdue(s, x, t)), None)
    if m:
        return m["status"], m
    cl = c.execute("SELECT * FROM station_matches WHERE station_id=? AND set_no=? AND cleanup_until IS NOT NULL "
                   "AND cleanup_done_at IS NULL AND status='done' ORDER BY id DESC LIMIT 1", (s["id"], set_no)).fetchone()
    if cl and cl["cleanup_until"] > t:
        return "cleanup", cl
    return "free", None


# ---------------------------------------------------------------- 학생이 지금 있는 곳
def _places(c, student_id):
    """학생이 들어가 있는 곳 전부(기다리는 곳 먼저, 그다음 경기 중, 같은 종류는 최근 것 먼저).
    v4.10.6 결과를 기다리는 경기가 남아 있어도 다른 게임을 할 수 있어 여러 곳일 수 있다."""
    out = [{"kind": "match", "station_id": r["station_id"], "match_id": r["match_id"], "status": r["mstatus"], "pstatus": r["status"]}
           for r in c.execute(f"SELECT p.*, m.station_id, m.status AS mstatus FROM station_participants p JOIN station_matches m ON m.id=p.match_id "
                              f"WHERE p.student_id=? AND p.status IN ('called','arrived') AND m.status IN ({','.join('?' * len(OPEN_MATCH))}) "
                              f"ORDER BY m.id DESC", [student_id] + list(OPEN_MATCH))]
    out += [{"kind": "queue", "station_id": q["station_id"], "queue_id": q["id"], "status": "waiting"}
            for q in c.execute("SELECT * FROM station_queue WHERE student_id=? AND status='waiting' ORDER BY id DESC", (student_id,))]
    return sorted(out, key=lambda w: w["status"] in ("playing", "result_wait"))


def student_where(c, student_id, sid=None):
    """{'kind': 'match'|'queue', 'station_id', 'match_id', 'status', 'pstatus'} 또는 None. sid 를 주면 그 게임에 있는 것을 먼저."""
    ws = _places(c, student_id)
    return next((w for w in ws if w["station_id"] == sid), ws[0] if ws else None)


def _blocks(c, w):
    """다른 게임 참가를 막는 곳인가: 경기 중이라도 '바로 참가' 게임이면 막지 않는다(결과는 선생님이 나중에 넣어도 됨)."""
    if w["status"] not in ("playing", "result_wait"):
        return True
    return not station_row(w["station_id"], c)["auto_match"]


# ---------------------------------------------------------------- 시간에 따른 변화(tick)
def _new_match(c, s, set_no, t):
    cur = c.execute("INSERT INTO station_matches(station_id,set_no,status,created_at) VALUES(?,?, 'gather', ?)", (s["id"], set_no, t))
    return cur.lastrowid


def _next_seq(c, mid):
    return (c.execute("SELECT COALESCE(MAX(seq),0) FROM station_participants WHERE match_id=?", (mid,)).fetchone()[0] or 0) + 1


def _add_participant(c, mid, st, status, t, deadline=None, queue_id=None):
    c.execute("INSERT OR REPLACE INTO station_participants(match_id,student_id,name,grade,seq,status,joined_at,called_at,deadline,arrived_at,queue_id) "
              "VALUES(?,?,?,?,?,?,?,?,?,?,?)",
              (mid, st["id"], st["name"], st["grade"] or "", _next_seq(c, mid), status, t,
               t if status == "called" else None, deadline, t if status == "arrived" else None, queue_id))


def _fill_from_queue(c, s, mid, t):
    """빈자리를 줄 앞에서부터 불러 채운다(최대 인원까지)."""
    if s["paused"]:
        return 0
    room = eff_max(s) - len(_participants(c, mid))
    n = 0
    for q in _queue(c, s):
        if room <= 0:
            break
        if any(w.get("queue_id") != q["id"] and _blocks(c, w) for w in _places(c, q["student_id"])):
            continue
        st = _student(c, q["student_id"])
        if not st or st["disabled"]:
            c.execute("UPDATE station_queue SET status='removed', updated_at=? WHERE id=?", (t, q["id"]))
            continue
        c.execute("UPDATE station_queue SET status='called', match_id=?, pre_text=NULL, updated_at=? WHERE id=?", (mid, t, q["id"]))
        _add_participant(c, mid, st, "called", t, deadline=t + s["arrival_sec"], queue_id=q["id"])
        room -= 1
        n += 1
    return n


def _pre_notify(c, s, text, t):
    """줄 맨 앞 학생들(최대 인원만큼)에게 '곧 차례예요' 미리 알림."""
    for q in _queue(c, s)[: eff_max(s) * max(1, s["sets"])]:
        c.execute("UPDATE station_queue SET pre_text=?, pre_at=?, updated_at=? WHERE id=?", (text, t, t, q["id"]))


def _close_calls(c, match_id, t, by="자동"):
    c.execute("UPDATE station_calls SET status='resolved', resolved_at=?, resolved_by=? WHERE match_id=? AND status<>'resolved' AND kind<>'help'",
              (t, by, match_id))


def _start_match(c, s, m, t):
    """경기 시작: 도착하지 않은(불린) 학생은 줄 맨 앞으로 되돌린다."""
    for p in _participants(c, m["id"], ("called",)):
        c.execute("UPDATE station_participants SET status='unseated' WHERE match_id=? AND student_id=?", (m["id"], p["student_id"]))
        if p["queue_id"]:
            mn = c.execute("SELECT COALESCE(MIN(pos),0) FROM station_queue WHERE station_id=? AND status='waiting'", (s["id"],)).fetchone()[0]
            c.execute("UPDATE station_queue SET status='waiting', match_id=NULL, pos=?, notice=?, notice_seen=0, updated_at=? WHERE id=?",
                      ((mn or 0) - 1, "경기가 먼저 시작되어 줄 맨 앞에서 다음 차례를 기다려요", t, p["queue_id"]))
    for p in _participants(c, m["id"], ("arrived",)):
        if p["queue_id"]:
            c.execute("UPDATE station_queue SET status='seated', updated_at=? WHERE id=?", (t, p["queue_id"]))
    c.execute("UPDATE station_matches SET status='playing', started_at=? WHERE id=?", (t, m["id"]))


def _to_result_wait(c, s, mid, t, reason=None):
    c.execute("UPDATE station_matches SET status='result_wait', result_wait_at=COALESCE(result_wait_at, ?) WHERE id=? AND status='playing'",
              (t, mid))
    _pre_notify(c, s, "🔔 곧 차례예요! 준비해 주세요", t)


def _end_timer(c, s, m, t, reason, by_student=None):
    if m["timer_state"] != "running":
        return False
    end_at = min(t, m["timer_end_at"]) if reason == "time" else t
    c.execute("UPDATE station_matches SET timer_state='ended', timer_end_reason=?, timer_stopped_at=?, finish_first_by=COALESCE(?, finish_first_by) "
              "WHERE id=?", (reason, end_at, by_student, m["id"]))
    _to_result_wait(c, s, m["id"], t)
    if reason in ("time", "finish_first") and s["timer_auto_call"]:
        if not c.execute("SELECT 1 FROM station_calls WHERE match_id=? AND kind IN ('finish','timer') AND status<>'resolved'", (m["id"],)).fetchone():
            c.execute("INSERT INTO station_calls(station_id,match_id,kind,student_id,student_name,created_at,pressed_at) VALUES(?,?, 'timer', ?, ?, ?, ?)",
                      (s["id"], m["id"], by_student, "", t, t))
    return True


def _free_set_call_next(c, s, set_no, t):
    """비어 있는 세트에 다음 차례를 부른다. 줄이 비어 있으면 그대로 비어 있음."""
    if s["paused"] or s["archived"] or not s["active"]:
        return None
    from . import event_state
    if event_state.is_ended():
        return None
    if not _queue(c, s):
        return None
    mid = _new_match(c, s, set_no, t)
    _fill_from_queue(c, s, mid, t)
    if not _participants(c, mid):
        c.execute("UPDATE station_matches SET status='cancelled', ended_at=?, end_reason='empty' WHERE id=?", (t, mid))
        return None
    return mid


def tick(c, s, t=None):
    """저장된 시각으로 상태를 맞춘다(쓰기 트랜잭션 안에서 호출). 반환: 최신 station row."""
    t = now() if t is None else t
    from . import event_state
    ended = event_state.is_ended()
    if ended:
        for q in _queue(c, s):
            c.execute("UPDATE station_queue SET status='closed', notice=?, notice_seen=0, updated_at=? WHERE id=?",
                      ("행사가 끝나 줄이 닫혔어요", t, q["id"]))
    for m in _open_matches(c, s["id"]):
        if m["status"] == "gather":
            if ended:
                for p in _participants(c, m["id"]):
                    if p["queue_id"]:
                        c.execute("UPDATE station_queue SET status='closed', notice=?, notice_seen=0, updated_at=? WHERE id=?",
                                  ("행사가 끝나 줄이 닫혔어요", t, p["queue_id"]))
                c.execute("UPDATE station_matches SET status='cancelled', ended_at=?, end_reason='event_end' WHERE id=?", (t, m["id"]))
                continue
            late = [p for p in _participants(c, m["id"], ("called",)) if p["deadline"] and p["deadline"] <= t]
            for p in late:
                c.execute("UPDATE station_participants SET status='noshow' WHERE match_id=? AND student_id=?", (m["id"], p["student_id"]))
                q = c.execute("SELECT * FROM station_queue WHERE id=?", (p["queue_id"],)).fetchone() if p["queue_id"] else None
                if not q:
                    continue
                n = q["noshow_count"] + 1
                if s["noshow_rule"] == "back_once" and n == 1:
                    mx = c.execute("SELECT COALESCE(MAX(pos),0) FROM station_queue WHERE station_id=? AND status='waiting'", (s["id"],)).fetchone()[0]
                    c.execute("UPDATE station_queue SET status='waiting', match_id=NULL, noshow_count=?, pos=?, notice=?, notice_seen=0, "
                              "pre_text=NULL, updated_at=? WHERE id=?", (n, (mx or q["pos"]) + 1, "시간이 지나 줄 뒤로 갔어요", t, q["id"]))
                else:
                    c.execute("UPDATE station_queue SET status='removed', noshow_count=?, notice=?, notice_seen=0, updated_at=? WHERE id=?",
                              (n, "두 번 오지 않아 줄에서 빠졌어요. 다시 줄을 설 수 있어요", t, q["id"]))
            gone = [p for p in _participants(c, m["id"], ("arrived",)) if s["auto_match"] and p["arrived_at"] and t - p["arrived_at"] >= ABANDON_SEC]
            for p in gone:   # v4.10.6 짝을 못 만난 채 오래 지난 학생(떠났을 수 있음)과 새로 온 학생이 짝이 되지 않게
                c.execute("UPDATE station_participants SET status='cancelled' WHERE match_id=? AND student_id=?", (m["id"], p["student_id"]))
                if p["queue_id"]:
                    c.execute("UPDATE station_queue SET status='left', updated_at=? WHERE id=?", (t, p["queue_id"]))
            if late or gone:
                _fill_from_queue(c, s, m["id"], t)
            parts = _participants(c, m["id"])
            if not parts:
                c.execute("UPDATE station_matches SET status='cancelled', ended_at=?, end_reason='empty' WHERE id=?", (t, m["id"]))
                continue
            arrived = [p for p in parts if p["status"] == "arrived"]
            if len(arrived) >= eff_max(s):
                _start_match(c, s, m, t)
        elif m["status"] == "playing" and m["timer_state"] == "running" and m["timer_end_at"] and t >= m["timer_end_at"]:
            _end_timer(c, s, m, t, "time")
    # 정리 시간 끝 → 정식 차례 알림
    for m in c.execute("SELECT * FROM station_matches WHERE station_id=? AND status='done' AND cleanup_until IS NOT NULL AND cleanup_done_at IS NULL",
                       (s["id"],)).fetchall():
        if m["cleanup_until"] <= t:
            c.execute("UPDATE station_matches SET cleanup_done_at=? WHERE id=?", (m["cleanup_until"], m["id"]))
    s = station_row(s["id"], c)
    matches = _open_matches(c, s["id"])
    for set_no in range(1, max(1, s["sets"]) + 1):
        key, _m = _set_state(c, s, set_no, matches, t)
        if key == "free":
            if _free_set_call_next(c, s, set_no, t):
                matches = _open_matches(c, s["id"])
    return s


def tick_all(t=None):
    with db.tx() as c:
        for s in all_stations(c):
            tick(c, s, t)


def tick_one(sid):
    with db.tx() as c:
        s = station_row(sid, c)
        if s:
            tick(c, s)


# ---------------------------------------------------------------- 상태·예상 시간
def state_of(c, s, t=None):
    """{'key','emoji','label','text','sets':[...]} — 학생·현황판·관리자 공통."""
    t = now() if t is None else t
    matches = _open_matches(c, s["id"])
    sets = []
    for set_no in range(1, max(1, s["sets"]) + 1):
        key, m = _set_state(c, s, set_no, matches, t)
        item = {"set_no": set_no, "key": key, "match_id": m["id"] if m and key in OPEN_MATCH else None}
        if key == "gather":
            item["count"] = len(_participants(c, m["id"]))
        if key == "cleanup":
            item["cleanup_left"] = max(0, int(math.ceil(m["cleanup_until"] - t)))
        sets.append(item)
    if s["paused"]:
        key = "paused"
    else:
        keys = [x["key"] for x in sets]
        if any(x["key"] == "gather" and x["count"] < eff_max(s) for x in sets):
            key = "gather"
        elif "free" in keys:
            key = "free"
        else:
            key = next(k for k in ("result_wait", "cleanup", "gather", "playing") if k in keys)
    emoji, label = STATE_INFO[key]
    text = emoji + " " + label
    if key == "gather":
        g = next((x for x in sets if x["key"] == "gather"), None)
        if g:
            text += f" ({g['count']}/{eff_max(s)}명)"
    return {"key": key, "emoji": emoji, "label": label, "text": text, "sets": sets}


def estimate(c, s, ahead, t=None):
    """예상 대기(분). 내 앞 인원·최대 인원·세트 수, 지금 경기 남은 시간(결과 입력 대기 = 1분), 정리 시간 포함."""
    t = now() if t is None else t
    avg, _learned = avg_minutes(s, c)
    clean = (s["cleanup_sec"] or 0) / 60.0
    per = avg + clean
    matches = _open_matches(c, s["id"])
    rem = []
    for set_no in range(1, max(1, s["sets"]) + 1):
        key, m = _set_state(c, s, set_no, matches, t)
        if key == "free":
            rem.append(0.0)
        elif key == "gather":
            rem.append(per)
        elif key == "playing":
            el = (t - (m["started_at"] or t)) / 60.0
            rem.append(max(1.0, avg - el) + clean)
        elif key == "result_wait":
            rem.append(RESULT_WAIT_EST_MIN + clean)
        elif key == "cleanup":
            rem.append(max(0.0, (m["cleanup_until"] - t) / 60.0))
    busy = min(rem) if rem else 0.0
    cap = eff_max(s) * max(1, s["sets"])
    est = busy + (ahead // cap) * per
    return est


def est_text(est):
    if est <= 0.01:
        return "바로 가능"
    return f"약 {max(1, int(math.ceil(est - 1e-9)))}분"


# ---------------------------------------------------------------- 학생 동작
def _require_open(s, c=None):
    from . import event_state
    if not s or s["archived"] or not s["active"]:
        raise StationError("현재 운영하지 않는 현장 게임이에요.", 404)
    if event_state.is_ended():
        raise StationError(event_state.ended_msg(), 403, event_ended=True)


def _tag_missing(c, s, student_id):
    """탐험 모드에서 이 학생이 이 게임 태그를 아직 한 번도 찍지 않았으면 True."""
    if db.get_setting("mode", "tour") != "tour":
        return False
    codes = [r["code"] for r in c.execute("SELECT code FROM tags WHERE kind='STATION' AND game_id=?", (s["id"],))]
    codes += [r["code"] for r in c.execute("SELECT code FROM tag_aliases WHERE to_code IN (SELECT code FROM tags WHERE kind='STATION' AND game_id=?)", (s["id"],))]
    if not codes:
        return False
    return not c.execute(f"SELECT 1 FROM tag_visits WHERE student_id=? AND tag_code IN ({','.join('?' * len(codes))})",
                         [student_id] + codes).fetchone()


def _tour_check(c, s, student_id):
    if _tag_missing(c, s, student_id):
        raise StationError("이 게임은 테이블의 NFC 태그를 찍어야 참가할 수 있어요!", 403, need_tag=True)


def _cooldown_check(c, s, student_id, t):
    if not s["cooldown_sec"]:
        return
    r = c.execute("SELECT MAX(m.ended_at) FROM station_participants p JOIN station_matches m ON m.id=p.match_id "
                  "WHERE m.station_id=? AND p.student_id=? AND m.status='done' AND p.status='arrived'", (s["id"], student_id)).fetchone()[0]
    if r and t - r < s["cooldown_sec"]:
        left = int(math.ceil((s["cooldown_sec"] - (t - r)) / 60.0))
        raise StationError(f"이 게임은 {left}분 뒤에 다시 참가할 수 있어요.", 429)


def _leave_current(c, where, t, reason="다른 게임으로 바꿈"):
    if where["kind"] == "queue":
        c.execute("UPDATE station_queue SET status='left', updated_at=? WHERE id=?", (t, where["queue_id"]))
    else:
        _cancel_participation(c, where["match_id"], where["student_id"], t)


def _switch_check(c, s, st, confirm, t):
    """이미 이 게임에 있으면 그곳을 돌려준다. 다른 게임에서 기다리는 중이면 그곳을 나온다(confirm)."""
    places = _places(c, st["id"])
    for w in places:
        if w["station_id"] != s["id"]:
            continue
        m = c.execute("SELECT * FROM station_matches WHERE id=?", (w["match_id"],)).fetchone() if w["kind"] == "match" else None
        if not m or not _overdue(s, m, t):
            return w
    others = [w for w in places if w["station_id"] != s["id"] and _blocks(c, w)]
    if any(w["status"] in ("playing", "result_wait") for w in others):
        raise StationError("지금 경기 중이라 다른 게임에 참가할 수 없어요. 경기가 끝난 뒤에 해 주세요.", 409, playing=True)
    for w in others:
        if not confirm:
            other = station_row(w["station_id"], c)
            oname = (other["emoji"] + " " + other["name"]) if other else "다른 게임"
            what = "줄에 서" if w["kind"] == "queue" else "경기에 참가해"
            raise StationError(f"이미 {oname} {what} 있어요. 바꿀까요?", 409, need_switch=True, other=oname)
        w["student_id"] = st["id"]
        _leave_current(c, w, t)
    return None


def join(st, sid, confirm=False):
    """[경기 참가하기] — 비어 있거나 모집 중(빈자리, 줄 없음)일 때 바로 참가(도착한 것으로 봄)."""
    t = now()
    with db.tx() as c:
        s = station_row(sid, c)
        _require_open(s)
        s = tick(c, s, t)
        if s["paused"]:
            raise StationError("지금은 쉬는 중이에요.", 409, paused=True)
        _tour_check(c, s, st["id"])
        cur = _switch_check(c, s, st, confirm, t)
        if cur:
            return {"already": True}
        _cooldown_check(c, s, st["id"], t)
        if _queue(c, s):
            raise StationError("기다리는 친구가 있어요. 줄을 서 주세요.", 409, queue_instead=True)
        matches = _open_matches(c, s["id"])
        target = None
        for m in matches:
            if m["status"] == "gather" and len(_participants(c, m["id"])) < eff_max(s):
                target = m["id"]
                break
        if target is None:
            for set_no in range(1, max(1, s["sets"]) + 1):
                key, _m = _set_state(c, s, set_no, matches, t)
                if key == "free":
                    target = _new_match(c, s, set_no, t)
                    break
        if target is None:
            raise StationError("지금은 경기 중이에요. 다음 경기 줄을 서 주세요.", 409, queue_instead=True)
        _add_participant(c, target, st, "arrived", t)
        m = c.execute("SELECT * FROM station_matches WHERE id=?", (target,)).fetchone()
        if len(_participants(c, target, ("arrived",))) >= eff_max(s):
            _start_match(c, s, m, t)
        return {"joined": True, "match_id": target}


def queue_join(st, sid, confirm=False):
    t = now()
    with db.tx() as c:
        s = station_row(sid, c)
        _require_open(s)
        s = tick(c, s, t)
        if s["paused"]:
            raise StationError("지금은 쉬는 중이에요.", 409, paused=True)
        _tour_check(c, s, st["id"])
        cur = _switch_check(c, s, st, confirm, t)
        if cur:
            return {"already": True}
        _cooldown_check(c, s, st["id"], t)
        mx = c.execute("SELECT COALESCE(MAX(pos),0) FROM station_queue WHERE station_id=? AND status IN ('waiting','called')", (s["id"],)).fetchone()[0]
        prio = 0 if _reward_left(c, s, st["id"]) else 1
        c.execute("INSERT INTO station_queue(station_id,student_id,joined_at,pos,prio,status,updated_at) VALUES(?,?,?,?,?, 'waiting', ?)",
                  (s["id"], st["id"], t, (mx or 0) + 1, prio, t))
        tick(c, s, t)   # 세트가 비어 있으면 바로 부른다
        return {"queued": True}


def _cancel_participation(c, mid, student_id, t):
    m = c.execute("SELECT * FROM station_matches WHERE id=?", (mid,)).fetchone()
    p = c.execute("SELECT * FROM station_participants WHERE match_id=? AND student_id=?", (mid, student_id)).fetchone()
    if not m or not p or m["status"] not in OPEN_MATCH:
        return False
    c.execute("UPDATE station_participants SET status='cancelled' WHERE match_id=? AND student_id=?", (mid, student_id))
    if p["queue_id"]:
        c.execute("UPDATE station_queue SET status='left', updated_at=? WHERE id=?", (t, p["queue_id"]))
    s = station_row(m["station_id"], c)
    left = _participants(c, mid)
    if not left:
        c.execute("UPDATE station_matches SET status='cancelled', ended_at=?, end_reason='all_cancelled' WHERE id=?", (t, mid))
        _close_calls(c, mid, t)
        tick(c, s, t)   # 다음 차례
    elif m["status"] == "gather":
        _fill_from_queue(c, s, mid, t)
    return True


def leave(st, sid):
    """[참가 취소] / [줄 나가기]. 결과가 입력된 뒤에는 취소할 수 없다(이미 닫힌 경기)."""
    t = now()
    with db.tx() as c:
        s = station_row(sid, c)
        if not s:
            raise StationError("현장 게임을 찾을 수 없어요.", 404)
        tick(c, s, t)
        w = student_where(c, st["id"], sid)
        if not w or w["station_id"] != sid:
            raise StationError("참가하거나 줄 선 기록이 없어요.", 409)
        if w["kind"] == "queue":
            c.execute("UPDATE station_queue SET status='left', updated_at=? WHERE id=?", (t, w["queue_id"]))
        else:
            _cancel_participation(c, w["match_id"], st["id"], t)
        return {"left": True}


def arrive(st, sid):
    """태그를 다시 찍어 도착 확인(/t/<code> 에서 호출). 반환: 메시지 또는 None."""
    t = now()
    with db.tx() as c:
        s = station_row(sid, c)
        if not s:
            return None
        tick(c, s, t)
        r = c.execute("SELECT p.*, m.id AS mid FROM station_participants p JOIN station_matches m ON m.id=p.match_id "
                      "WHERE m.station_id=? AND p.student_id=? AND p.status='called' AND m.status='gather'", (sid, st["id"])).fetchone()
        if not r:
            return None
        c.execute("UPDATE station_participants SET status='arrived', arrived_at=? WHERE match_id=? AND student_id=?", (t, r["mid"], st["id"]))
        m = c.execute("SELECT * FROM station_matches WHERE id=?", (r["mid"],)).fetchone()
        if len(_participants(c, m["id"], ("arrived",))) >= eff_max(s):
            _start_match(c, s, m, t)
        return "도착 확인! 친구들이 모이면 경기를 시작해요."


def _my_match(c, sid, student_id, statuses=OPEN_MATCH):
    r = c.execute(f"SELECT m.* FROM station_participants p JOIN station_matches m ON m.id=p.match_id WHERE m.station_id=? AND p.student_id=? "
                  f"AND p.status='arrived' AND m.status IN ({','.join('?' * len(statuses))}) ORDER BY m.id DESC LIMIT 1",
                  [sid, student_id] + list(statuses)).fetchone()
    return r


def start(st, sid, device_id=None, with_timer=False):
    """[경기 시작] (타이머 게임은 [▶ 게임 시작하기] = 경기 시작 + 타이머 시작)."""
    t = now()
    with db.tx() as c:
        s = station_row(sid, c)
        if not s:
            raise StationError("현장 게임을 찾을 수 없어요.", 404)
        s = tick(c, s, t)
        m = _my_match(c, sid, st["id"])
        if not m:
            raise StationError("이 경기의 참가자만 시작할 수 있어요.", 403)
        if m["status"] == "gather":
            from . import event_state
            if event_state.is_ended():
                raise StationError(event_state.ended_msg(), 403, event_ended=True)
            n = len(_participants(c, m["id"], ("arrived",)))
            if n < s["min_players"]:
                raise StationError(f"참가자가 {s['min_players']}명 이상 필요해요.", 409)
            _start_match(c, s, m, t)
            m = c.execute("SELECT * FROM station_matches WHERE id=?", (m["id"],)).fetchone()
        if s["timer_enabled"]:
            if m["status"] == "playing" and m["timer_state"] == "none":
                _timer_start(c, s, m, t, device_id)
        return {"started": True, "match_id": m["id"]}


def _timer_start(c, s, m, t, device_id):
    ready = int(s["timer_ready_sec"])
    play_s = int(s["timer_play_sec"])
    c.execute("UPDATE station_matches SET timer_state='running', timer_ready_sec=?, timer_play_sec=?, timer_pressed_at=?, timer_start_at=?, "
              "timer_end_at=?, timer_end_reason=NULL, timer_stopped_at=NULL, sound_device=? WHERE id=?",
              (ready, play_s, t, t + ready, t + ready + play_s, (str(device_id)[:40] if device_id else None), m["id"]))


def timer_redo(st, sid):
    t = now()
    with db.tx() as c:
        tick(c, station_row(sid, c), t)
        m = _my_match(c, sid, st["id"], ("playing",))
        if not m or m["timer_state"] != "running":
            raise StationError("진행 중인 타이머가 없어요.", 409)
        if m["redo_count"] >= REDO_MAX:
            raise StationError(f"다시 하기는 한 경기에서 {REDO_MAX}번까지만 할 수 있어요.", 409)
        if t > m["timer_start_at"] + REDO_WINDOW_SEC:
            raise StationError(f"다시 하기는 시작 후 {REDO_WINDOW_SEC}초 안에만 할 수 있어요.", 409)
        c.execute("UPDATE station_matches SET timer_state='none', timer_start_at=NULL, timer_end_at=NULL, timer_pressed_at=NULL, "
                  "redo_count=redo_count+1 WHERE id=?", (m["id"],))
        return {"redo": True, "redo_count": m["redo_count"] + 1}


def timer_finish_first(st, sid):
    t = now()
    with db.tx() as c:
        s = tick(c, station_row(sid, c), t)
        if not s["allow_finish_first"]:
            raise StationError("이 게임은 먼저 끝내기를 쓰지 않아요.", 403)
        m = _my_match(c, sid, st["id"], ("playing",))
        if not m or m["timer_state"] != "running" or t < (m["timer_start_at"] or 0):
            raise StationError("경기 중에만 누를 수 있어요.", 409)
        _end_timer(c, s, m, t, "finish_first", by_student=st["id"])
        return {"finished": True}


def teacher_timer_stop(mid, by):
    t = now()
    with db.tx() as c:
        m = c.execute("SELECT * FROM station_matches WHERE id=?", (mid,)).fetchone()
        if not m:
            raise StationError("경기를 찾을 수 없습니다.", 404)
        s = tick(c, station_row(m["station_id"], c), t)
        m = c.execute("SELECT * FROM station_matches WHERE id=?", (mid,)).fetchone()
        if m["timer_state"] != "running":
            raise StationError("진행 중인 타이머가 없습니다.", 409)
        _end_timer(c, s, m, t, "teacher")
        db.log_admin("station_timer_stop", f"{s['id']} #{mid} by {by}", c)
        return {"stopped": True}


def cleanup_done(st_or_none, sid, by="student"):
    """[정리 끝] — 방금 경기한 학생·누구나(학생 로그인)·선생님."""
    t = now()
    with db.tx() as c:
        s = station_row(sid, c)
        if not s:
            raise StationError("현장 게임을 찾을 수 없어요.", 404)
        rows = c.execute("SELECT * FROM station_matches WHERE station_id=? AND status='done' AND cleanup_until IS NOT NULL "
                         "AND cleanup_done_at IS NULL AND cleanup_until>?", (sid, t)).fetchall()
        if not rows:
            tick(c, s, t)
            return {"done": False}
        for m in rows:
            c.execute("UPDATE station_matches SET cleanup_done_at=? WHERE id=?", (t, m["id"]))
        tick(c, s, t)
        return {"done": True}


# ---------------------------------------------------------------- 선생님 호출(끝났어요·도움)
def call(st, sid, kind):
    if kind not in ("finish", "help"):
        raise StationError("호출 종류가 올바르지 않아요.")
    t = now()
    with db.tx() as c:
        s = station_row(sid, c)
        if not s:
            raise StationError("현장 게임을 찾을 수 없어요.", 404)
        s = tick(c, s, t)
        m = _my_match(c, sid, st["id"], ("playing", "result_wait"))
        if not m:
            raise StationError("경기 참가자만 선생님을 부를 수 있어요.", 403)
        kinds = ("finish", "timer") if kind == "finish" else ("help",)
        ex = c.execute(f"SELECT * FROM station_calls WHERE match_id=? AND kind IN ({','.join('?' * len(kinds))}) ORDER BY id DESC LIMIT 1",
                       [m["id"]] + list(kinds)).fetchone()
        if ex and ex["status"] != "resolved":
            if ex["status"] == "open" and t - ex["created_at"] >= CALL_RECALL_SEC and t - ex["pressed_at"] >= CALL_REPEAT_SEC:
                c.execute("UPDATE station_calls SET urgent=1, pressed_at=? WHERE id=?", (t, ex["id"]))
                return {"recalled": True, "urgent": True, "message": "다시 불렀어요! (급함)"}
            return {"already": True, "message": "이미 불렀어요"}
        if ex and t - ex["pressed_at"] < CALL_REPEAT_SEC:
            return {"already": True, "message": "이미 불렀어요"}
        c.execute("INSERT INTO station_calls(station_id,match_id,kind,student_id,student_name,created_at,pressed_at) VALUES(?,?,?,?,?,?,?)",
                  (sid, m["id"], kind, st["id"], st["name"], t, t))
        if kind == "finish":
            if m["timer_state"] == "running":
                c.execute("UPDATE station_matches SET timer_state='ended', timer_end_reason='finish_call', timer_stopped_at=? WHERE id=?", (t, m["id"]))
            _to_result_wait(c, s, m["id"], t)
        return {"called": True, "message": "선생님을 불렀어요"}


def _call_scope_ok(scope, station_id):
    return scope == "*" or (isinstance(scope, list) and station_id in scope)


def ack_call(cid, by, scope="*"):
    t = now()
    with db.tx() as c:
        r = c.execute("SELECT * FROM station_calls WHERE id=?", (cid,)).fetchone()
        if not r or not _call_scope_ok(scope, r["station_id"]):
            raise StationError("호출을 찾을 수 없습니다.", 404)
        if r["status"] == "open":
            c.execute("UPDATE station_calls SET status='acked', acked_at=?, acked_by=? WHERE id=?", (t, by, cid))
        return {"acked": True}


def resolve_call(cid, by, scope="*"):
    t = now()
    with db.tx() as c:
        r = c.execute("SELECT * FROM station_calls WHERE id=?", (cid,)).fetchone()
        if not r or not _call_scope_ok(scope, r["station_id"]):
            raise StationError("호출을 찾을 수 없습니다.", 404)
        if r["status"] != "resolved":
            c.execute("UPDATE station_calls SET status='resolved', resolved_at=?, resolved_by=?, acked_at=COALESCE(acked_at, ?), "
                      "acked_by=COALESCE(acked_by, ?) WHERE id=?", (t, by, t, by, cid))
        return {"resolved": True}


def call_list(scope="*", t=None, include_help=True):
    """통합 호출 목록(현장 게임 호출 + v3.7 학생 도움 요청). 급함·도움은 맨 위."""
    t = now() if t is None else t
    tick_all(t)
    c = db.connect()
    out = []
    names = {}
    for r in c.execute("SELECT * FROM station_calls WHERE status<>'resolved' ORDER BY id").fetchall():
        if not _call_scope_ok(scope, r["station_id"]):
            continue
        s = station_row(r["station_id"], c)
        if not s:
            continue
        m = c.execute("SELECT * FROM station_matches WHERE id=?", (r["match_id"],)).fetchone() if r["match_id"] else None
        if r["match_id"] not in names:
            names[r["match_id"]] = [p["name"] for p in _participants(c, r["match_id"], ("arrived",))] if r["match_id"] else []
        red = bool(r["urgent"]) or r["kind"] == "help"
        out.append({"id": "c" + str(r["id"]), "call_id": r["id"], "type": "station", "kind": r["kind"],
                    "kind_label": CALL_KIND_LABEL.get(r["kind"], r["kind"]) + (" · 급함" if r["urgent"] else ""),
                    "station_id": s["id"], "station_name": s["name"], "emoji": s["emoji"], "match_id": r["match_id"],
                    "match_status": m["status"] if m else None, "caller": r["student_name"], "participants": names[r["match_id"]],
                    "urgent": bool(r["urgent"]), "red": red, "status": r["status"], "created_at": r["created_at"],
                    "elapsed_sec": int(t - r["created_at"]), "acked_at": r["acked_at"], "acked_by": r["acked_by"] or "",
                    "safety_notes": field_value(s, "safety_notes"), "timer": timer_info(m, s, t) if m else None,
                    "can_result": bool(m and m["status"] in ("playing", "result_wait")),
                    "can_resolve": r["kind"] == "help"})
    if include_help and scope == "*":
        from . import helpreq
        for r in db.q("SELECT * FROM help_requests WHERE status IN ('open','going')" + helpreq.NOT_NFC + " ORDER BY id"):
            out.append({"id": "h" + str(r["id"]), "help_id": r["id"], "type": "help", "kind": "student_help",
                        "kind_label": "학생 도움 요청 · " + helpreq.REASON_LABEL.get(r["reason"], r["reason"]),
                        "station_id": None, "station_name": (r["tag_location"] or r["tag_name"] or ""), "emoji": "🙋",
                        "match_id": None, "caller": r["name"], "participants": [r["name"]], "urgent": False, "red": True,
                        "status": "acked" if r["status"] == "going" else "open", "created_at": r["created_at"],
                        "elapsed_sec": int(t - r["created_at"]), "acked_at": r["going_at"], "acked_by": r["handled_by"] or "",
                        "safety_notes": [], "timer": None,
                        "can_result": False, "can_resolve": True})
    out.sort(key=lambda x: (0 if x["red"] else 1, x["created_at"]))
    return out


def ack_help(hid, by, action):
    from . import helpreq
    r = helpreq.set_status(hid, action)
    with db.tx() as c:
        c.execute("UPDATE help_requests SET handled_by=? WHERE id=?", (by, hid))
    return r


def running_timers(scope="*", t=None):
    """호출판·관리자: 타이머가 도는 경기(호출이 없어도 [타이머 강제 종료]를 쓸 수 있게)."""
    t = now() if t is None else t
    c = db.connect()
    out = []
    for m in c.execute("SELECT * FROM station_matches WHERE status IN ('playing','result_wait') AND timer_state='running' ORDER BY id").fetchall():
        if not _call_scope_ok(scope, m["station_id"]):
            continue
        s = station_row(m["station_id"], c)
        out.append({"match_id": m["id"], "station_id": s["id"], "emoji": s["emoji"], "station_name": s["name"],
                    "participants": [p["name"] for p in _participants(c, m["id"], ("arrived",))], "timer": timer_info(m, s, t)})
    return out


def call_stats(t=None):
    t = now() if t is None else t
    rows = db.q("SELECT created_at, acked_at FROM station_calls WHERE acked_at IS NOT NULL")
    hrows = db.q("SELECT created_at, going_at AS acked_at FROM help_requests WHERE going_at IS NOT NULL")
    d = [r["acked_at"] - r["created_at"] for r in list(rows) + list(hrows)]
    late = []
    for r in db.q("SELECT c.*, s.name, s.emoji FROM station_calls c JOIN stations s ON s.id=c.station_id WHERE c.status='open' AND c.created_at<?",
                  (t - CALL_WARN_SEC,)):
        late.append({"text": f"{r['emoji']} {r['name']} — {CALL_KIND_LABEL.get(r['kind'], r['kind'])} 호출이 {int((t - r['created_at']) // 60)}분째 확인되지 않았어요"})
    for r in db.q("SELECT * FROM help_requests WHERE status='open' AND created_at<?", (t - CALL_WARN_SEC,)):
        late.append({"text": f"🙋 {r['name']} 학생 도움 요청이 {int((t - r['created_at']) // 60)}분째 확인되지 않았어요"})
    return {"avg_response_sec": round(sum(d) / len(d)) if d else None, "responded": len(d), "late": late}


# ---------------------------------------------------------------- 타이머 정보(클라이언트는 서버 시각 + 시계 차이 보정으로 표시)
def timer_info(m, s, t=None):
    t = now() if t is None else t
    if not m or not s["timer_enabled"] and m["timer_state"] == "none":
        return None
    ready = m["timer_ready_sec"] if m["timer_ready_sec"] is not None else s["timer_ready_sec"]
    play_s = m["timer_play_sec"] if m["timer_play_sec"] is not None else s["timer_play_sec"]
    d = {"enabled": bool(s["timer_enabled"]), "state": m["timer_state"], "ready_sec": ready, "play_sec": play_s,
         "pressed_at": m["timer_pressed_at"], "start_at": m["timer_start_at"], "end_at": m["timer_end_at"],
         "end_reason": m["timer_end_reason"], "end_reason_label": END_REASON_LABEL.get(m["timer_end_reason"] or "", ""),
         "stopped_at": m["timer_stopped_at"], "redo_count": m["redo_count"], "redo_max": REDO_MAX,
         "redo_until": (m["timer_start_at"] + REDO_WINDOW_SEC) if m["timer_start_at"] else None,
         "sound": bool(s["timer_sound"]), "sound_all": bool(s["timer_sound_all"]), "sound_device": m["sound_device"],
         "finish_first_by": m["finish_first_by"], "allow_finish_first": bool(s["allow_finish_first"])}
    if m["timer_state"] == "running":
        d["remaining"] = max(0.0, m["timer_end_at"] - t)
        d["phase"] = "ready" if t < m["timer_start_at"] else "play"
    elif m["timer_state"] == "ended":
        d["phase"] = "ended"
        d["remaining"] = max(0.0, (m["timer_end_at"] or 0) - (m["timer_stopped_at"] or t))
    else:
        d["phase"] = "none"
    return d


# ---------------------------------------------------------------- 비밀번호(4자리)·잠금·토큰·호출판 세션
def _h(v):
    return hashlib.sha256(v.encode()).hexdigest()


def valid_pin(pin):
    return isinstance(pin, str) and len(pin) == PIN_RE_LEN and pin.isdigit()


def pin_configured(s=None):
    if s is not None and s["pin_hash"]:
        return True
    return bool(db.get_setting("station_pin_hash"))


def phone_result_ready(s=None):
    """v4.6.0 학생 휴대폰 [선생님 결과 입력] 버튼: 설정이 켜져 있고(기본 끔) 쓸 수 있는 비밀번호가 있을 때만."""
    if not db.get_setting("station_phone_result", False):
        return False
    from . import staff
    if staff.staff_mode():
        return s is None or staff.station_has_staff(s["id"])
    return pin_configured(s)


def _pin_state(c, scope):
    r = c.execute("SELECT * FROM station_pin_state WHERE scope=?", (scope,)).fetchone()
    return r


def _pin_check(c, scope, ok, t, alert_text):
    """잠금 중이면 바로 예외. 틀렸으면 실패 횟수를 기록하고 (트랜잭션이 커밋되도록) 오류를 '반환'한다."""
    r = _pin_state(c, scope)
    if r and r["locked_until"] > t:
        left = int(math.ceil((r["locked_until"] - t) / 60.0))
        raise StationError(f"비밀번호를 여러 번 틀려 {left}분 동안 잠겼어요.", 429, locked=True)
    if ok:
        c.execute("INSERT INTO station_pin_state(scope,fails,locked_until) VALUES(?,0,0) ON CONFLICT(scope) DO UPDATE SET fails=0", (scope,))
        return
    fails = (r["fails"] if r else 0) + 1
    if fails >= PIN_FAIL_MAX:
        c.execute("INSERT INTO station_pin_state(scope,fails,locked_until,alert_at,alert_text) VALUES(?,0,?,?,?) "
                  "ON CONFLICT(scope) DO UPDATE SET fails=0, locked_until=excluded.locked_until, alert_at=excluded.alert_at, alert_text=excluded.alert_text",
                  (scope, t + PIN_LOCK_SEC, t, alert_text))
        db.log_admin("station_pin_lock", alert_text, c)
        return StationError(f"비밀번호를 {PIN_FAIL_MAX}번 틀려 {PIN_LOCK_SEC // 60}분 동안 잠겼어요.", 429, locked=True)
    c.execute("INSERT INTO station_pin_state(scope,fails,locked_until) VALUES(?,?,0) ON CONFLICT(scope) DO UPDATE SET fails=excluded.fails",
              (scope, fails))
    return StationError("비밀번호가 맞지 않아요", 403, wrong_pin=True)


def _pin_match(c, pin, stored, station_id=None):
    """PIN 확인(PBKDF2). 예전 소금 없는 SHA-256 해시가 남아 있으면 맞을 때 PBKDF2 로 바꿔 저장한다(v4.2 보안 정리).
    station_id=None 이면 공통 비밀번호(settings.station_pin_hash)."""
    ok, upgrade = security.check_pin_hash(pin, stored)
    if ok and upgrade and c is not None:
        new = security.hash_secret(pin)
        if station_id is None:
            db.set_setting("station_pin_hash", new, c)
        else:
            c.execute("UPDATE stations SET pin_hash=? WHERE id=?", (new, station_id))
        db.log_admin("station_pin_upgrade", f"{station_id or '공통'} 비밀번호 저장 형식을 PBKDF2 로 바꿈", c)
    return ok


def check_station_pin(s, pin, c=None):
    if s["pin_hash"]:
        return _pin_match(c, pin, s["pin_hash"], s["id"])
    gh = db.get_setting("station_pin_hash")
    return bool(gh) and _pin_match(c, pin, gh)


def pin_for_match(mid, pin):
    """학생 휴대폰에서 선생님이 4자리 입력 → 2분짜리 결과 입력 토큰(그 경기 전용, 1회용)."""
    t = now()
    pin = str(pin or "")
    with db.tx() as c:
        m = c.execute("SELECT * FROM station_matches WHERE id=?", (mid,)).fetchone()
        if not m:
            raise StationError("경기를 찾을 수 없어요.", 404)
        s = station_row(m["station_id"], c)
        from . import staff
        if not db.get_setting("station_phone_result", False):   # v4.6.0 기본 끔: 담당 선생님 휴대폰(/staff)에서 결과 입력
            raise StationError("학생 휴대폰에서는 결과를 넣지 않아요. 담당 선생님 휴대폰에서 넣어 주세요.", 403, phone_off=True)
        if staff.staff_mode(c):   # 담당자가 있으면 그 게임 담당자 비밀번호로만
            ok = staff.match_pin(c, pin, s["id"]) is not None
        else:
            if not pin_configured(s):
                raise StationError("선생님 비밀번호가 아직 정해지지 않았어요. 관리자 화면에서 정해 주세요.", 409)
            ok = valid_pin(pin) and check_station_pin(s, pin, c)
        err = _pin_check(c, "st:" + s["id"], ok, t, f"{s['tag'] or s['id']} 비밀번호 오류 {PIN_FAIL_MAX}회")
        if not err:
            tok = secrets.token_urlsafe(24)
            c.execute("INSERT INTO station_tokens(token_hash,match_id,station_id,created_at,expires_at) VALUES(?,?,?,?,?)",
                      (_h(tok), mid, s["id"], t, t + RESULT_TOKEN_SEC))
    if err:
        raise err
    return {"token": tok, "expires_in": RESULT_TOKEN_SEC}


def result_token_ok(tok, mid):
    if not tok:
        return False
    r = db.q1("SELECT * FROM station_tokens WHERE token_hash=?", (_h(str(tok)),))
    return bool(r and r["match_id"] == mid and not r["used_at"] and r["expires_at"] > now())


def teacher_login(pin, client_key="?"):
    """호출판 입장: 공통 비밀번호 = 전체, 테이블별 비밀번호 = 그 테이블만. 반환 (token, scope)."""
    t = now()
    pin = str(pin or "")
    from . import staff
    with db.tx() as c:
        scope = None
        staff_id = None
        if staff.staff_mode(c):   # v4.6.0 담당자가 있으면 담당자 비밀번호만(그 사람이 맡은 게임만)
            r = staff.match_pin(c, pin)
            if r and staff.station_ids(r):
                scope, staff_id = staff.station_ids(r), r["id"]
        elif valid_pin(pin):
            gh = db.get_setting("station_pin_hash")
            if gh and _pin_match(c, pin, gh):
                scope = "*"
            else:
                ids = [s["id"] for s in all_stations(c) if s["pin_hash"] and _pin_match(c, pin, s["pin_hash"], s["id"])]
                scope = ids or None
        err = _pin_check(c, "teacher:" + str(client_key)[:60], scope is not None, t, f"호출판 비밀번호 오류 {PIN_FAIL_MAX}회 ({client_key})")
        if not err:
            tok = secrets.token_urlsafe(32)
            c.execute("INSERT INTO teacher_sessions(token_hash,scope_json,created_at,expires_at,last_seen,staff_id) VALUES(?,?,?,?,?,?)",
                      (_h(tok), json.dumps(scope), t, t + TEACHER_SESSION_SEC, t, staff_id))
    if err:
        raise err
    return tok, scope


def teacher_session(tok):
    if not tok:
        return None
    r = db.q1("SELECT * FROM teacher_sessions WHERE token_hash=?", (_h(str(tok)),))
    if not r or r["revoked"] or r["expires_at"] <= now():
        return None
    from . import staff
    if staff.staff_mode() and not r["staff_id"]:   # 담당자를 등록한 뒤에는 예전 비밀번호로 연 호출판 로그인은 쓰지 않음
        return None
    return {"scope": json.loads(r["scope_json"]), "expires_at": r["expires_at"], "hash": r["token_hash"]}


def teacher_logout(tok):
    with db.tx() as c:
        c.execute("UPDATE teacher_sessions SET revoked=1 WHERE token_hash=?", (_h(str(tok or "")),))


def revoke_teacher_sessions(c, why):
    c.execute("UPDATE teacher_sessions SET revoked=1 WHERE revoked=0")
    db.log_admin("teacher_sessions_revoked", why, c)


def set_global_pin(pin):
    if pin and not valid_pin(str(pin)):
        raise StationError("선생님 비밀번호는 숫자 4자리로 정해 주세요.")
    with db.tx() as c:
        db.set_setting("station_pin_hash", security.hash_secret(str(pin)) if pin else None, c)
        revoke_teacher_sessions(c, "공통 비밀번호 변경")
        db.log_admin("station_pin_global", "공통 비밀번호 변경" if pin else "공통 비밀번호 삭제", c)


def set_station_pin(sid, pin):
    if pin and not valid_pin(str(pin)):
        raise StationError("선생님 비밀번호는 숫자 4자리로 정해 주세요.")
    with db.tx() as c:
        if not station_row(sid, c):
            raise StationError("현장 게임을 찾을 수 없습니다.", 404)
        c.execute("UPDATE stations SET pin_hash=?, updated_at=? WHERE id=?", (security.hash_secret(str(pin)) if pin else None, now(), sid))
        revoke_teacher_sessions(c, f"{sid} 비밀번호 변경")
        db.log_admin("station_pin_table", f"{sid}: " + ("변경" if pin else "삭제(공통 사용)"), c)


def pin_alerts(t=None):
    t = now() if t is None else t
    return [{"scope": r["scope"], "text": r["alert_text"], "at": r["alert_at"], "locked": r["locked_until"] > t}
            for r in db.q("SELECT * FROM station_pin_state WHERE alert_at IS NOT NULL AND alert_at>? ORDER BY alert_at DESC", (t - 1800,))]


# ---------------------------------------------------------------- 결과 입력
def result_form(mid, t=None):
    """결과 입력 화면 데이터(선생님만: 학생 응답에는 쓰지 않음)."""
    t = now() if t is None else t
    tick_all(t)
    c = db.connect()
    m = c.execute("SELECT * FROM station_matches WHERE id=?", (mid,)).fetchone()
    if not m:
        raise StationError("경기를 찾을 수 없어요.", 404)
    s = station_row(m["station_id"], c)
    parts = _participants(c, mid, ("arrived",))
    initial = {}
    if m["finish_first_by"]:
        initial = {str(p["student_id"]): ("win" if p["student_id"] == m["finish_first_by"] else "lose") for p in parts}
    return {"match_id": mid, "status": m["status"], "station": {
        "id": s["id"], "name": s["name"], "emoji": s["emoji"], "result_mode": s["result_mode"], "result_question": s["result_question"],
        "count_label": s["count_label"] or "개수", "count_win": s["count_win"], "rounds": s["rounds"] or 1, "team_mode": bool(s["team_mode"]),
        "allow_draw": False, "min_players": s["min_players"],
        "coins_win_now": reward_coins(s, "win"), "coins_lose_now": reward_coins(s, "lose"),
        "safety_notes": field_value(s, "safety_notes")},
        "participants": [{"student_id": p["student_id"], "name": p["name"], "grade": p["grade"], "seq": p["seq"]} for p in parts],
        "teams_enabled": bool(s["team_mode"]) and len(parts) > 2,
        "finish_first_by": m["finish_first_by"], "initial": initial,
        "can_save": m["status"] in ("playing", "result_wait") or (m["status"] == "gather" and len(parts) >= s["min_players"]),
        "timer": timer_info(m, s, t)}


def auto_teams(participants):
    """[자동으로 나누기] — 참가 순서대로 번갈아 A·B."""
    ps = sorted(participants, key=lambda p: p.get("seq", 0))
    return {str(p["student_id"]): ("A" if i % 2 == 0 else "B") for i, p in enumerate(ps)}


def suggest(station, sids, action, data):
    """결과 미리 선택(서버 한 곳에서 계산 → 학생 폰·호출판·관리자 화면이 같은 규칙).
    action: pick(고른 사람) | team(고른 팀) | count(개수·판별 합계) | all_win | all_lose"""
    sids = [str(x) for x in sids]
    if action in ("all_win", "all_lose"):
        return {s: ("win" if action == "all_win" else "lose") for s in sids}
    if action == "pick":
        picked = {str(x) for x in (data.get("picked") or [])}
        loser_mode = station["result_mode"] == "pick_loser"
        if data.get("as") in ("win", "lose"):   # v4.6.0 빠른 버튼: [이 사람만 승리, 나머지 패배] / [이 사람만 패배, 나머지 승리]
            loser_mode = data["as"] == "lose"
        return {s: (("lose" if loser_mode else "win") if s in picked else ("win" if loser_mode else "lose")) for s in sids}
    if action == "team":
        teams = {str(k): v for k, v in (data.get("teams") or {}).items()}
        team = data.get("team")
        return {s: ("win" if teams.get(s) == team else "lose") for s in sids}
    if action == "count":
        return suggest_ex(station, sids, action, data)["outcomes"]
    raise StationError("알 수 없는 동작입니다.")


TIE_MSG = "같은 점수예요. 승자를 직접 골라 주세요"


def suggest_ex(station, sids, action, data):
    """suggest + 개수 같음 안내. 개수 도우미(v4.1.3)는 승·패만 고르고, 승자가 갈리지 않으면(같은 점수) 자동으로 고르지 않는다.
    반환 {"outcomes": {...(고른 사람만)}, "tie": bool, "message": str}"""
    if action != "count":
        return {"outcomes": suggest(station, sids, action, data), "tie": False, "message": ""}
    sids = [str(x) for x in sids]
    counts = data.get("counts") or {}
    tot = {}
    for s in sids:
        v = counts.get(s, counts.get(int(s)) if s.isdigit() else None)
        if v is None:
            raise StationError("모든 참가자의 개수를 넣어 주세요.")
        vals = v if isinstance(v, list) else [v]
        try:
            tot[s] = sum(int(x) for x in vals)
        except (TypeError, ValueError):
            raise StationError("개수는 숫자로 넣어 주세요.")
    if not tot:
        return {"outcomes": {}, "tie": False, "message": ""}
    values = list(tot.values())
    out = {}
    tie = False
    if station["count_win"] == "more":   # 가장 많은 사람 승리, 나머지 패배. 1등이 여럿이면 1등끼리는 선생님이 직접
        top = max(values)
        tie = values.count(top) > 1
        for s, v in tot.items():
            if v != top:
                out[s] = "lose"
            elif not tie:
                out[s] = "win"
    else:   # 적은 쪽 승리: 가장 많은 사람 패배, 나머지 승리. 모두 같으면 선생님이 직접
        lo, hi = min(values), max(values)
        if lo == hi:
            tie = True
        else:
            for s, v in tot.items():
                out[s] = "lose" if v == hi else "win"
    return {"outcomes": out, "tie": tie, "message": TIE_MSG if tie else ""}


def summary_text(outcomes, names):
    groups = {}
    for sid, o in outcomes.items():
        groups.setdefault(o, []).append(names.get(str(sid), str(sid)))
    parts = [f"{OUTCOME_LABEL[o]}: {', '.join(groups[o])}" for o in OUTCOMES if groups.get(o)]
    return " / ".join(parts) + " — 저장할까요?"


def _validate_result(s, parts, payload):
    outcomes_in = payload.get("outcomes") or {}
    outcomes = {}
    for p in parts:
        o = outcomes_in.get(str(p["student_id"]), outcomes_in.get(p["student_id"]))
        if o not in OUTCOMES:
            raise StationError("아직 고르지 않은 참가자가 있어요.", 400, missing=True)
        if o == "draw":
            raise StationError("무승부는 쓰지 않아요. 승리 또는 패배를 골라 주세요.")
        outcomes[str(p["student_id"])] = o
    if all(o == "excluded" for o in outcomes.values()):
        raise StationError("모든 참가자를 제외할 수는 없어요. 경기를 닫으려면 관리자 화면의 [경기 강제 종료]를 쓰세요.")
    counts = {}
    rounds = s["rounds"] or 1
    for k, v in (payload.get("counts") or {}).items():
        vals = v if isinstance(v, list) else [v]
        try:
            vals = [max(0, min(999, int(x))) for x in vals][:rounds]
        except (TypeError, ValueError):
            raise StationError("개수는 숫자로 넣어 주세요.")
        counts[str(k)] = vals
    teams = {}
    for k, v in (payload.get("teams") or {}).items():
        if v in ("A", "B"):
            teams[str(k)] = v
    return outcomes, counts, teams


def save_result(mid, payload, by, auth_token=None):
    """결과 저장(한 트랜잭션, 멱등). confirmed 가 없으면 확인 문구만 돌려준다."""
    t = now()
    from . import event_state, rank_groups
    with db.tx() as c:
        m = c.execute("SELECT * FROM station_matches WHERE id=?", (mid,)).fetchone()
        if not m:
            raise StationError("경기를 찾을 수 없어요.", 404)
        s = station_row(m["station_id"], c)
        if m["status"] == "done":
            return {"duplicate": True, "summary": m["summary"], "match_id": mid}
        s = tick(c, s, t)
        m = c.execute("SELECT * FROM station_matches WHERE id=?", (mid,)).fetchone()
        parts = _participants(c, mid, ("arrived",))
        if m["status"] not in ("playing", "result_wait") and not (m["status"] == "gather" and len(parts) >= s["min_players"]):
            if m["status"] == "gather":
                raise StationError(f"참가자가 {s['min_players']}명 이상 필요해요", 409)
            raise StationError("이미 닫힌 경기예요.", 409)
        if len(parts) < s["min_players"]:
            raise StationError(f"참가자가 {s['min_players']}명 이상 필요해요", 409)
        outcomes, counts, teams = _validate_result(s, parts, payload)
        points = payload.get("points") if isinstance(payload.get("points"), dict) else {}
        names = {str(p["student_id"]): p["name"] for p in parts}
        summary = summary_text(outcomes, names)
        if not payload.get("confirmed"):
            return {"need_confirm": True, "summary": summary}
        if m["status"] == "gather":
            _start_match(c, s, m, t)
        reward_ok = event_state.reward_allowed(m["started_at"] or t, t)
        per = {}
        for p in parts:
            sid = p["student_id"]
            o = outcomes[str(sid)]
            coins = stars = gain = 0
            rewarded = practice = 0
            note = None
            if o != "excluded":
                stars = s["stars_" + o]
                if not reward_ok:
                    note = "행사가 끝나 보상이 지급되지 않았어요."
                elif _reward_left(c, s, sid):
                    coins = reward_for(s, o, points.get(str(sid)))   # v4.6.0: 승 = 기본×배수(올림), 패 = 기본 (예전 승30/무20/패10 값은 쓰지 않음)
                    rewarded = 1
                else:
                    practice = 1
                    note = "이 게임 보상은 모두 받았어요(연습 경기)"
                if not reward_ok:
                    stars = 0
                best = c.execute("SELECT COALESCE(MAX(p.stars),0) FROM station_participants p JOIN station_matches mm ON mm.id=p.match_id "
                                 "WHERE mm.station_id=? AND p.student_id=? AND mm.status='done'", (s["id"], sid)).fetchone()[0] or 0
                gain = max(0, stars - best)
            before = rank_groups.position(sid, c) if o != "excluded" else None
            if coins or gain:
                c.execute("UPDATE students SET coins_earned=coins_earned+?, stars=stars+? WHERE id=?", (coins, gain, sid))
            if coins:
                c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,memo,stars,activity,created_at) VALUES(?,?,'station',?,?,?,?,?)",
                          (sid, coins, f"station:{s['id']}:{mid}", f"현장 게임 {OUTCOME_LABEL[o]}", gain, s["name"], t))
            sb = 0
            if coins:   # v4.5.0 산타 출동: 경기 시작 또는 결과 저장 시각(서버)이 출동 시간 안이면 기본 코인에만
                from . import santa
                sb = santa.apply(c, "station", sid, coins, f"station:{mid}:{sid}", (m["started_at"], t), s["name"])
            ru = rank_groups.rank_up(before, rank_groups.position(sid, c)) if before else None
            if o != "excluded" and s["count_mission"] and reward_ok:
                c.execute("INSERT INTO completions(student_id,game_id,best_score,best_stars,plays,rewarded_plays,coins_total,completed,first_completed_at,last_at) "
                          "VALUES(?,?,0,?,1,?,?,1,?,?) ON CONFLICT(student_id,game_id) DO UPDATE SET best_stars=MAX(best_stars,excluded.best_stars), "
                          "plays=plays+1, rewarded_plays=rewarded_plays+excluded.rewarded_plays, coins_total=coins_total+excluded.coins_total, completed=1, "
                          "first_completed_at=COALESCE(first_completed_at, excluded.first_completed_at), last_at=excluded.last_at",
                          (sid, s["id"], stars, rewarded, coins, t, t))
            c.execute("UPDATE station_participants SET outcome=?, counts_json=?, team=?, coins=?, stars=?, star_gain=?, rewarded=?, practice=?, "
                      "no_reward_note=?, rank_up_json=?, result_seen=0 WHERE match_id=? AND student_id=?",
                      (o, json.dumps(counts.get(str(sid))) if str(sid) in counts else None, teams.get(str(sid)), coins, stars, gain,
                       rewarded, practice, note, json.dumps(ru, ensure_ascii=False) if ru else None, mid, sid))
            per[str(sid)] = {"outcome": o, "coins": coins, "stars": stars, "practice": bool(practice), "santa_bonus": sb}
        clean = int(s["cleanup_sec"] or 0)
        c.execute("UPDATE station_matches SET status='done', ended_at=?, end_reason=COALESCE(end_reason,'result'), saved_by=?, summary=?, teams_json=?, "
                  "cleanup_until=?, timer_state=CASE WHEN timer_state='running' THEN 'ended' ELSE timer_state END WHERE id=?",
                  (t, by, summary.replace(" — 저장할까요?", ""), json.dumps(teams) if teams else None, (t + clean) if clean else None, mid))
        if auth_token:
            c.execute("UPDATE station_tokens SET used_at=? WHERE token_hash=?", (t, _h(str(auth_token))))
        _close_calls(c, mid, t, by)
        if clean:
            _pre_notify(c, s, "🔔 곧 차례예요! " + (s["cleanup_text"] or "정리하는 중"), t)
        db.log_admin("station_result", f"{s['id']} #{mid} by {by}: {summary}"[:500], c)
        tick(c, s, t)   # 정리 시간이 0이면 바로 다음 차례
        return {"saved": True, "summary": summary.replace(" — 저장할까요?", ""), "results": per, "match_id": mid,
                "cleanup_sec": clean}


# ---------------------------------------------------------------- 관리자 동작
def force_end(mid, by="admin"):
    t = now()
    with db.tx() as c:
        m = c.execute("SELECT * FROM station_matches WHERE id=?", (mid,)).fetchone()
        if not m or m["status"] not in OPEN_MATCH:
            raise StationError("진행 중인 경기가 아닙니다.", 409)
        s = station_row(m["station_id"], c)
        for p in _participants(c, mid):
            if p["status"] == "called" and p["queue_id"]:
                c.execute("UPDATE station_queue SET status='left', updated_at=? WHERE id=?", (t, p["queue_id"]))
        c.execute("UPDATE station_matches SET status='forced', ended_at=?, end_reason='forced', "
                  "timer_state=CASE WHEN timer_state='running' THEN 'ended' ELSE timer_state END WHERE id=?", (t, mid))
        _close_calls(c, mid, t, by)
        db.log_admin("station_force_end", f"{s['id']} #{mid} 경기 강제 종료(보상 없음) by {by}", c)
        tick(c, s, t)
        return {"forced": True}


def cancel_result(mid, by="admin"):
    """30분 이내 결과 취소: 지급 코인을 관리자 조정(-)으로 되돌림. 잔액 부족이면 취소하지 않고 안내."""
    t = now()
    from . import shop
    with db.tx() as c:
        m = c.execute("SELECT * FROM station_matches WHERE id=?", (mid,)).fetchone()
        if not m or m["status"] != "done":
            raise StationError("취소할 수 있는 결과가 아닙니다.", 409)
        if t - (m["ended_at"] or 0) > RESULT_CANCEL_SEC:
            raise StationError("결과 입력 후 30분이 지나 취소할 수 없습니다.", 409)
        s = station_row(m["station_id"], c)
        parts = c.execute("SELECT * FROM station_participants WHERE match_id=? AND status='arrived'", (mid,)).fetchall()
        short = []
        from . import santa
        for p in parts:
            back = p["coins"] + santa.bonus_pending(c, p["student_id"], f"station:{mid}:")   # v4.5.0 산타 보너스도 함께 되돌림
            if back > 0:
                st = _student(c, p["student_id"])
                avail = st["coins_earned"] - st["coins_spent"] - shop.reserved_coins(c, st["id"])
                if avail < back:
                    short.append(f"{st['name']}(남은 코인 {avail}, 되돌릴 코인 {back})")
        if short:
            raise StationError("이미 상품 교환으로 코인을 써서 되돌릴 수 없는 학생이 있어 취소하지 않았습니다: " + ", ".join(short), 409, short=short)
        for p in parts:
            if p["coins"] > 0 or p["star_gain"] > 0:
                c.execute("UPDATE students SET coins_earned=coins_earned-?, stars=MAX(0, stars-?) WHERE id=?",
                          (p["coins"], p["star_gain"], p["student_id"]))
            if p["coins"] > 0:
                c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,memo,stars,activity,created_at) VALUES(?,?,'admin',?,?,?,?,?)",
                          (p["student_id"], -p["coins"], f"station_cancel:{s['id']}:{mid}", "현장 게임 결과 취소", -p["star_gain"], s["name"], t))
            santa.reverse_for(c, p["student_id"], f"station:{mid}:", "산타 출동 보너스 취소(현장 게임 결과 취소)", t)
            c.execute("UPDATE station_participants SET rewarded=0 WHERE match_id=? AND student_id=?", (mid, p["student_id"]))
            if s["count_mission"]:
                other = c.execute("SELECT 1 FROM station_participants pp JOIN station_matches mm ON mm.id=pp.match_id WHERE mm.station_id=? "
                                  "AND pp.student_id=? AND mm.status='done' AND mm.id<>? AND pp.outcome<>'excluded'",
                                  (s["id"], p["student_id"], mid)).fetchone()
                if not other:
                    c.execute("UPDATE completions SET completed=0 WHERE student_id=? AND game_id=?", (p["student_id"], s["id"]))
        c.execute("UPDATE station_matches SET status='result_cancelled', cancelled_at=? WHERE id=?", (t, mid))
        db.log_admin("station_result_cancel", f"{s['id']} #{mid} 결과 취소 by {by}: {m['summary']}"[:500], c)
        return {"cancelled": True}


def set_paused(sid, paused):
    t = now()
    with db.tx() as c:
        s = station_row(sid, c)
        if not s:
            raise StationError("현장 게임을 찾을 수 없습니다.", 404)
        c.execute("UPDATE stations SET paused=?, updated_at=? WHERE id=?", (1 if paused else 0, t, sid))
        db.log_admin("station_pause" if paused else "station_reopen", sid, c)
        tick(c, station_row(sid, c), t)


def queue_remove(qid):
    t = now()
    with db.tx() as c:
        q = c.execute("SELECT * FROM station_queue WHERE id=?", (qid,)).fetchone()
        if not q or q["status"] not in ("waiting", "called"):
            raise StationError("줄에 있는 학생이 아닙니다.", 404)
        if q["status"] == "called" and q["match_id"]:
            c.execute("UPDATE station_participants SET status='cancelled' WHERE match_id=? AND student_id=?", (q["match_id"], q["student_id"]))
        c.execute("UPDATE station_queue SET status='removed', notice=?, notice_seen=0, updated_at=? WHERE id=?",
                  ("선생님이 줄에서 뺐어요", t, qid))
        db.log_admin("station_queue_remove", f"{q['station_id']} queue#{qid}", c)
        tick(c, station_row(q["station_id"], c), t)


def queue_move(qid, direction):
    with db.tx() as c:
        q = c.execute("SELECT * FROM station_queue WHERE id=?", (qid,)).fetchone()
        if not q or q["status"] != "waiting":
            raise StationError("줄에 있는 학생이 아닙니다.", 404)
        s = station_row(q["station_id"], c)
        lst = list(_queue(c, s))
        i = next(i for i, x in enumerate(lst) if x["id"] == qid)
        j = i - 1 if direction == "up" else i + 1
        if j < 0 or j >= len(lst):
            return {"moved": False}
        other = lst[j]
        c.execute("UPDATE station_queue SET pos=?, prio=? WHERE id=?", (other["pos"], other["prio"], q["id"]))
        c.execute("UPDATE station_queue SET pos=?, prio=? WHERE id=?", (q["pos"], q["prio"], other["id"]))
        db.log_admin("station_queue_move", f"{s['id']} queue#{qid} {direction}", c)
        return {"moved": True}


def queue_clear(sid):
    t = now()
    with db.tx() as c:
        n = c.execute("UPDATE station_queue SET status='removed', notice=?, notice_seen=0, updated_at=? WHERE station_id=? AND status='waiting'",
                      ("선생님이 줄을 비웠어요", t, sid)).rowcount
        db.log_admin("station_queue_clear", f"{sid}: {n}명", c)
        return {"cleared": n}


def call_next_now(sid):
    """[다음 차례 지금 부르기]: 정리 중이면 정리를 끝내고, 모집 중 빈자리는 채운다."""
    t = now()
    with db.tx() as c:
        s = station_row(sid, c)
        if not s:
            raise StationError("현장 게임을 찾을 수 없습니다.", 404)
        c.execute("UPDATE station_matches SET cleanup_done_at=? WHERE station_id=? AND status='done' AND cleanup_until IS NOT NULL "
                  "AND cleanup_done_at IS NULL", (t, sid))
        for m in _open_matches(c, sid):
            if m["status"] == "gather":
                _fill_from_queue(c, s, m["id"], t)
        tick(c, s, t)
        db.log_admin("station_call_next", sid, c)
        return {"ok": True}


def apply_new_defaults(sid, fields=None):
    with db.tx() as c:
        s = station_row(sid, c)
        if not s:
            raise StationError("현장 게임을 찾을 수 없습니다.", 404)
        pending = _jload(s["pending_defaults_json"], {})
        keys = [f for f in (fields or list(pending)) if f in pending and f in FIELDS]
        if not keys:
            return {"applied": []}
        sets = {FIELDS[f][0]: to_db(f, pending[f]) for f in keys}
        for f in keys:
            pending.pop(f)
        sets["pending_defaults_json"] = _canon(pending)
        sets["updated_at"] = now()
        c.execute(f"UPDATE stations SET {','.join(k + '=?' for k in sets)} WHERE id=?", list(sets.values()) + [sid])
        db.log_admin("station_apply_defaults", f"{sid}: {keys}", c)
        return {"applied": keys}


def pending_defaults(s):
    p = _jload(s["pending_defaults_json"], {})
    return {f: v for f, v in p.items() if f in FIELDS and not _same(f, field_value(s, f), v)}


def update_station(sid, data):
    with db.tx() as c:
        s = station_row(sid, c)
        if not s:
            raise StationError("현장 게임을 찾을 수 없습니다.", 404)
        vals = {}
        for f, v in data.items():
            if f in FIELDS and f != "tag":
                vals[f] = clean_field(f, v)
        cur = {f: field_value(s, f) for f in FIELDS}
        cur.update(vals)
        if "name" in vals and not vals["name"]:
            raise StationError("이름을 입력해 주세요.")
        cap = cur["max_players_cap"] or 0
        if cap > 0 and cur["max_players"] > cap:
            raise StationError(f"이 게임의 최대 인원은 {cap}명보다 크게 할 수 없어요(최대 인원 상한).", 400, cap=cap)
        if cur["min_players"] > cur["max_players"]:
            raise StationError("최소 인원이 최대 인원보다 클 수 없어요.")
        sets = {FIELDS[f][0]: to_db(f, v) for f, v in vals.items()}
        for k in ("active", "archived", "count_mission"):
            if k in data and k not in vals:
                sets[k] = 1 if data[k] else 0
        if not sets:
            return {"updated": []}
        sets["updated_at"] = now()
        c.execute(f"UPDATE stations SET {','.join(k + '=?' for k in sets)} WHERE id=?", list(sets.values()) + [sid])
        if "active" in data:
            c.execute("UPDATE tags SET active=? WHERE kind='STATION' AND game_id=?", (1 if data["active"] else 0, sid))
        db.log_admin("station_update", f"{sid}: {sorted(sets)}"[:500], c)
        tick(c, station_row(sid, c))
        return {"updated": sorted(vals)}


def create_station(data):
    name = clean_text(data.get("name"), 30)
    if not name:
        raise StationError("이름을 입력해 주세요.")
    seed = load_seed()
    vals = {k: v for k, v in seed.get("defaults", {}).items() if k in SEEDABLE}
    vals.update({"name": name, "emoji": clean_text(data.get("emoji"), 8) or "🎲", "description": clean_text(data.get("description"), 300),
                 "howto_cards": [], "avg_min": 5})
    with db.tx() as c:
        for _ in range(50):
            sid = "st_" + secrets.token_hex(3)
            if not station_row(sid, c):
                break
        order = (c.execute("SELECT COALESCE(MAX(sort_order),0) FROM stations").fetchone()[0] or 0) + 10
        _insert_station(c, sid, "", vals, 1, order)
        c.execute("UPDATE stations SET seed_defaults_json='{}' WHERE id=?", (sid,))
        db.log_admin("station_create", f"{sid} {name}", c)
    return {"id": sid}


def link_tag(sid, code):
    code = str(code or "").strip().upper()
    import re
    if not re.match(r"^[A-Z0-9_\-]{1,24}$", code):
        raise StationError("태그 코드는 영문 대문자·숫자·_·- 1~24자입니다.")
    with db.tx() as c:
        s = station_row(sid, c)
        if not s:
            raise StationError("현장 게임을 찾을 수 없습니다.", 404)
        t = c.execute("SELECT * FROM tags WHERE code=?", (code,)).fetchone()
        if t and t["kind"] not in ("STATION", "NEW"):
            raise StationError("다른 종류(미션·상점 등)로 쓰는 태그입니다. NFC 태그 관리에서 확인해 주세요.")
        if t:
            c.execute("UPDATE tags SET kind='STATION', game_id=?, name=? WHERE code=?", (sid, s["name"], code))
        else:
            c.execute("INSERT INTO tags(code,name,kind,game_id,active,token,created_at) VALUES(?,?, 'STATION', ?, ?, ?, ?)",
                      (code, s["name"], sid, 1 if s["active"] else 0, secrets.token_urlsafe(6), now()))
        c.execute("UPDATE stations SET tag=? WHERE id=?", (code, sid))
        db.log_admin("station_tag", f"{sid} ← {code}", c)


# ---------------------------------------------------------------- 화면용 데이터
def rewards_text(s):
    if s["win_points_max"]:
        return (f"🏆 승리 = 선생님이 정한 코인 {'★' * s['stars_win']} · 😢 패배 +{reward_coins(s, 'lose')}코인 {'★' * s['stars_lose']} "
                f"(승리는 한 판에 {s['win_points_max']}까지)")
    return (f"🏆 승리 +{reward_coins(s, 'win')}코인 {'★' * s['stars_win']} · "
            f"😢 패배 +{reward_coins(s, 'lose')}코인 {'★' * s['stars_lose']} (참가 보상)")


def public_station(s):
    return {"id": s["id"], "name": s["name"], "emoji": s["emoji"], "art": s["art"] or s["emoji"], "subtitle": s["subtitle"],
            "description": s["description"], "desc_ru": s["desc_ru"], "desc_zh": s["desc_zh"], "photos": photos(s),
            "howto_cards": field_value(s, "howto_cards"), "min_players": s["min_players"], "max_players": eff_max(s),
            "sets": s["sets"], "allow_draw": False, "rewards_text": rewards_text(s), "reward_limit": s["reward_limit"],
            "coins_win_now": reward_coins(s, "win"), "coins_lose_now": reward_coins(s, "lose"),
            "space_required": s["space_required"], "safety_notes": field_value(s, "safety_notes"),
            "cleanup_text": s["cleanup_text"], "count_mission": bool(s["count_mission"]),
            "timer": {"enabled": bool(s["timer_enabled"]), "ready_sec": s["timer_ready_sec"], "play_sec": s["timer_play_sec"],
                      "sound": bool(s["timer_sound"]), "sound_all": bool(s["timer_sound_all"]),
                      "allow_finish_first": bool(s["allow_finish_first"])},
            "alert_sound": bool(s["alert_sound"]), "paused": bool(s["paused"]), "auto_match": bool(s["auto_match"])}


def _my_record(c, s, student_id):
    r = c.execute("SELECT SUM(p.outcome='win') AS w, SUM(p.outcome='lose') AS l, SUM(p.outcome='draw') AS d, MAX(p.stars) AS st "
                  "FROM station_participants p JOIN station_matches m ON m.id=p.match_id WHERE m.station_id=? AND p.student_id=? "
                  "AND m.status='done' AND p.outcome IN ('win','lose','draw')", (s["id"], student_id)).fetchone()
    return {"win": r["w"] or 0, "lose": r["l"] or 0, "draw": r["d"] or 0, "stars": r["st"] or 0,
            "rewarded": _rewarded_count(c, s["id"], student_id), "reward_limit": s["reward_limit"]}


def zone(student_id):
    """미션 지도 '🎲 보드게임 존' (상태·대기 인원·예상 시간·내 기록)."""
    t = now()
    tick_all(t)
    c = db.connect()
    out = []
    for s in visible_stations(c):
        stt = state_of(c, s, t)
        qn = len(_queue(c, s))
        est = estimate(c, s, qn, t)
        line = stt["emoji"] + " " + stt["label"]
        if stt["key"] == "free" and not qn:
            line = "🟢 바로 가능"
        elif stt["key"] == "paused":
            line = "⏸ 잠시 멈춤"
        else:
            if stt["key"] == "gather":
                line = stt["text"]
            if qn:
                line += f" · 대기 {qn}명"
            if stt["key"] != "gather" or qn:
                line += " · " + est_text(est)
        out.append({"id": s["id"], "name": s["name"], "emoji": s["emoji"], "art": s["art"] or s["emoji"],
                    "photo": (photos(s) or [None])[0], "state": stt["key"], "state_text": line, "queue": qn,
                    "est_text": est_text(est), "record": _my_record(c, s, student_id) if student_id else None})
    return out


def free_stations():
    t = now()
    c = db.connect()
    out = []
    for s in visible_stations(c):
        if state_of(c, s, t)["key"] == "free" and not _queue(c, s):
            out.append(s["emoji"] + " " + s["name"])
    return out


def _match_view(c, s, m, t, me_id=None, board=False):
    parts = _participants(c, m["id"])
    nm = board_name if board else (lambda x: x)
    calls = c.execute("SELECT * FROM station_calls WHERE match_id=? ORDER BY id", (m["id"],)).fetchall()
    fin = next((x for x in reversed(calls) if x["kind"] in ("finish", "timer")), None)
    hlp = next((x for x in reversed(calls) if x["kind"] == "help"), None)

    def cview(x):
        if not x:
            return None
        return {"kind": x["kind"], "status": x["status"], "caller": nm(x["student_name"]), "urgent": bool(x["urgent"]),
                "created_at": x["created_at"], "pressed_at": x["pressed_at"], "acked": x["status"] != "open",
                "can_recall_at": x["created_at"] + CALL_RECALL_SEC if x["status"] == "open" else None,
                "repeat_at": x["pressed_at"] + CALL_REPEAT_SEC}
    elapsed = (t - m["started_at"]) if m["started_at"] else 0
    v = {"id": m["id"], "set_no": m["set_no"], "status": m["status"], "started_at": m["started_at"],
         "elapsed_sec": int(elapsed), "over_max": bool(m["started_at"] and elapsed > max_minutes(s) * 60 and m["status"] in ("playing", "result_wait")),
         "participants": [{"name": nm(p["name"]), "status": p["status"], "me": p["student_id"] == me_id,
                           "deadline": p["deadline"] if p["status"] == "called" else None} for p in parts],
         "arrived": sum(1 for p in parts if p["status"] == "arrived"), "max": eff_max(s), "min": s["min_players"],
         "finish_call": cview(fin), "help_call": cview(hlp), "timer": timer_info(m, s, t)}
    return v


def student_view(st, sid):
    t = now()
    with db.tx() as c:
        s = station_row(sid, c)
        if not s or s["archived"]:
            raise StationError("현재 운영하지 않는 현장 게임이에요.", 404)
        s = tick(c, s, t)
    c = db.connect()
    from . import event_state
    stt = state_of(c, s, t)
    q = _queue(c, s)
    me = {"role": "none"}
    w = student_where(c, st["id"], sid)
    match = None
    if w and w["station_id"] == sid:
        if w["kind"] == "queue":
            ahead = next(i for i, x in enumerate(q) if x["id"] == w["queue_id"])
            est = estimate(c, s, ahead, t)
            qr = c.execute("SELECT * FROM station_queue WHERE id=?", (w["queue_id"],)).fetchone()
            me = {"role": "queue", "pos": ahead + 1, "ahead": ahead, "est_text": est_text(est), "pre_text": qr["pre_text"]}
        else:
            m = c.execute("SELECT * FROM station_matches WHERE id=?", (w["match_id"],)).fetchone()
            p = c.execute("SELECT * FROM station_participants WHERE match_id=? AND student_id=?", (m["id"], st["id"])).fetchone()
            me = {"role": "called" if w["pstatus"] == "called" else m["status"], "deadline": p["deadline"] if w["pstatus"] == "called" else None}
            match = _match_view(c, s, m, t, st["id"])
    elif w:
        o = station_row(w["station_id"], c)
        me = {"role": "elsewhere", "other": (o["emoji"] + " " + o["name"]) if o else "", "other_id": w["station_id"],
              "other_kind": w["kind"], "playing": w["status"] in ("playing", "result_wait") and _blocks(c, w)}
    if match is None:
        om = [m for m in _open_matches(c, sid) if not _overdue(s, m, t)]
        if om:
            match = _match_view(c, s, om[0], t, st["id"])
            match["mine"] = False
    else:
        match["mine"] = True
    res = c.execute("SELECT p.*, m.ended_at, m.summary FROM station_participants p JOIN station_matches m ON m.id=p.match_id WHERE m.station_id=? "
                    "AND p.student_id=? AND m.status='done' AND p.result_seen=0 AND p.outcome IS NOT NULL AND m.ended_at>? ORDER BY m.id DESC LIMIT 1",
                    (sid, st["id"], t - RESULT_SHOW_SEC)).fetchone()
    result = None
    if res:
        result = result_card(c, res, st["id"])
    qn = len(q)
    cleaning = [x for x in stt["sets"] if x["key"] == "cleanup"]
    ended = event_state.is_ended()
    room = any(x["key"] == "free" or (x["key"] == "gather" and x["count"] < eff_max(s)) for x in stt["sets"])
    can_join = (not s["paused"] and not ended and me["role"] in ("none", "elsewhere") and not me.get("playing")
                and not q and room)
    can_queue = (not s["paused"] and not ended and me["role"] in ("none", "elsewhere") and not me.get("playing") and not can_join)
    return {"station": public_station(s), "state": stt, "queue_len": qn, "est_text": est_text(estimate(c, s, qn, t)),
            "me": me, "match": match, "result": result, "server_now": t, "event_ended": ended,
            "cleanup": {"active": bool(cleaning), "left": cleaning[0]["cleanup_left"] if cleaning else 0, "text": s["cleanup_text"]},
            "can_join": can_join, "can_queue": can_queue, "need_tag": (can_join or can_queue) and _tag_missing(c, s, st["id"]), "pin_ready": phone_result_ready(s),
            "record": _my_record(c, s, st["id"]),
            "reward_done": s["reward_limit"] > 0 and _rewarded_count(c, s["id"], st["id"]) >= s["reward_limit"]}


def result_card(c, p, student_id):
    from . import play as _play, rank_groups
    st = _student(c, student_id)
    o = p["outcome"]
    if o == "excluded":
        title = "이번 경기에서 제외되었어요"
    elif o == "win":
        title = "🏆 승리!"
    elif o == "draw":
        title = "🤝 무승부!"
    else:
        title = "다음엔 이길 수 있어요!"
    coin_line = f"+{p['coins']}코인" if p["coins"] else ""
    return {"match_id": p["match_id"], "outcome": o, "title": title, "coins": p["coins"], "stars": p["stars"],
            "coin_line": coin_line, "note": p["no_reward_note"] or "", "practice": bool(p["practice"]),
            "rank_up": _jload(p["rank_up_json"], None), "me": _play.student_summary(st) if st else None,
            "rank_band": rank_groups.position(student_id)}


def result_seen(student_id, mid):
    with db.tx() as c:
        c.execute("UPDATE station_participants SET result_seen=1 WHERE match_id=? AND student_id=?", (mid, student_id))


def me_status(st):
    """학생 공통 조회(지도·게임·상점 화면 3~5초): 줄·차례 알림·미리 알림·결과·안내."""
    t = now()
    c0 = db.connect()
    w0 = student_where(c0, st["id"])
    sids = set()
    if w0:
        sids.add(w0["station_id"])
    for r in c0.execute("SELECT DISTINCT station_id FROM station_queue WHERE student_id=? AND notice_seen=0", (st["id"],)):
        sids.add(r["station_id"])
    if sids:
        with db.tx() as c:
            for sid in sids:
                s = station_row(sid, c)
                if s:
                    tick(c, s, t)
    c = db.connect()
    w = student_where(c, st["id"])
    out = {"server_now": t, "entry": None, "notices": [], "result": None}
    if w:
        s = station_row(w["station_id"], c)
        e = {"station_id": s["id"], "name": s["name"], "emoji": s["emoji"], "kind": w["kind"], "alert_sound": bool(s["alert_sound"]),
             "paused": bool(s["paused"])}
        if w["kind"] == "queue":
            q = _queue(c, s)
            ahead = next(i for i, x in enumerate(q) if x["id"] == w["queue_id"])
            qr = c.execute("SELECT * FROM station_queue WHERE id=?", (w["queue_id"],)).fetchone()
            e.update({"status": "queue", "pos": ahead + 1, "est_text": est_text(estimate(c, s, ahead, t)), "pre_text": qr["pre_text"]})
        else:
            p = c.execute("SELECT * FROM station_participants WHERE match_id=? AND student_id=?", (w["match_id"], st["id"])).fetchone()
            e.update({"status": "called" if p["status"] == "called" else w["status"], "match_id": w["match_id"],
                      "deadline": p["deadline"] if p["status"] == "called" else None})
        out["entry"] = e
    for q in c.execute("SELECT q.*, s.name, s.emoji FROM station_queue q JOIN stations s ON s.id=q.station_id WHERE q.student_id=? AND q.notice_seen=0 "
                       "AND q.notice IS NOT NULL ORDER BY q.id", (st["id"],)):
        out["notices"].append({"id": q["id"], "text": f"{q['emoji']} {q['name']}: {q['notice']}"})
    res = c.execute("SELECT p.*, s.name AS st_name, s.emoji AS st_emoji, s.id AS sid FROM station_participants p JOIN station_matches m ON m.id=p.match_id "
                    "JOIN stations s ON s.id=m.station_id WHERE p.student_id=? AND m.status='done' AND p.result_seen=0 AND p.outcome IS NOT NULL "
                    "AND m.ended_at>? ORDER BY m.id DESC LIMIT 1", (st["id"], t - RESULT_SHOW_SEC)).fetchone()
    if res:
        rc = result_card(c, res, st["id"])
        rc.update({"station_id": res["sid"], "station_name": res["st_name"], "emoji": res["st_emoji"]})
        out["result"] = rc
    return out


def notices_seen(student_id, ids):
    ids = [int(i) for i in ids if str(i).isdigit()]
    if not ids:
        return
    with db.tx() as c:
        c.execute(f"UPDATE station_queue SET notice_seen=1 WHERE student_id=? AND id IN ({','.join('?' * len(ids))})", [student_id] + ids)


def board_view():
    t = now()
    tick_all(t)
    c = db.connect()
    out = []
    for s in visible_stations(c):
        stt = state_of(c, s, t)
        playing, nxt, timers = [], [], []
        for m in _open_matches(c, s["id"]):
            names = [board_name(p["name"]) for p in _participants(c, m["id"])]
            if m["status"] == "gather":
                nxt.extend(names)
            else:
                playing.extend(names)
            ti = timer_info(m, s, t)
            if ti and ti["state"] == "running":
                timers.append(ti)
        for q in _queue(c, s)[: eff_max(s)]:
            st = _student(c, q["student_id"])
            if st and not nxt:
                nxt.append(board_name(st["name"]))
        out.append({"id": s["id"], "name": s["name"], "emoji": s["emoji"], "state": stt["key"], "state_text": stt["text"],
                    "playing": playing, "next": nxt, "queue": len(_queue(c, s)), "timers": timers})
    calls = []
    for x in call_list("*", t, include_help=False):
        calls.append({"emoji": x["emoji"], "station_name": x["station_name"], "kind_label": x["kind_label"], "elapsed_sec": x["elapsed_sec"],
                      "red": x["red"], "acked": x["status"] == "acked"})
    return {"stations": out, "calls": calls, "server_now": t, "board_sound": bool(db.get_setting("board_timer_sound", False))}


def admin_view(t=None):
    t = now() if t is None else t
    tick_all(t)
    c = db.connect()
    out = []
    for s in all_stations(c, include_archived=True):
        stt = state_of(c, s, t)
        matches = []
        for m in _open_matches(c, s["id"]):
            mv = _match_view(c, s, m, t)
            mv["participants_full"] = [{"student_id": p["student_id"], "name": p["name"], "grade": p["grade"], "status": p["status"]}
                                       for p in _participants(c, m["id"])]
            matches.append(mv)
        q = []
        for i, r in enumerate(_queue(c, s)):
            st = _student(c, r["student_id"])
            q.append({"id": r["id"], "pos": i + 1, "name": st["name"] if st else "?", "grade": st["grade"] if st else "",
                      "prio": r["prio"], "noshow": r["noshow_count"], "joined_at": r["joined_at"]})
        avg, learned = avg_minutes(s, c)
        tags = [{"code": tg["code"], "active": bool(tg["active"]), "location": tg["location"]}
                for tg in c.execute("SELECT * FROM tags WHERE kind='STATION' AND game_id=? ORDER BY code", (s["id"],))]
        d = {f: field_value(s, f) for f in FIELDS}
        d.update({"id": s["id"], "active": bool(s["active"]), "archived": bool(s["archived"]), "paused": bool(s["paused"]),
                  "photos": photos(s), "has_own_pin": bool(s["pin_hash"]), "state": stt, "matches": matches, "queue": q,
                  "avg_effective": round(avg, 1), "avg_learned": learned, "max_effective": round(max_minutes(s), 1),
                  "eff_max": eff_max(s), "tags": tags, "pending_defaults": pending_defaults(s),
                  "match_count": c.execute("SELECT COUNT(*) FROM station_matches WHERE station_id=? AND status='done'", (s["id"],)).fetchone()[0],
                  "players": c.execute("SELECT COUNT(DISTINCT p.student_id) FROM station_participants p JOIN station_matches m ON m.id=p.match_id "
                                       "WHERE m.station_id=? AND m.status='done' AND p.status='arrived'", (s["id"],)).fetchone()[0]})
        out.append(d)
    return out


def warnings(t=None):
    t = now() if t is None else t
    c = db.connect()
    w = []
    for s in visible_stations(c):
        for m in _open_matches(c, s["id"]):
            if m["started_at"] and m["status"] in ("playing", "result_wait") and t - m["started_at"] > max_minutes(s) * 60:
                w.append({"kind": "overtime", "station_id": s["id"], "match_id": m["id"],
                          "text": f"{s['emoji']} {s['name']} 경기 {int((t - m['started_at']) // 60)}분째"})
        qn = len(_queue(c, s))
        if qn >= QUEUE_WARN:
            w.append({"kind": "queue", "station_id": s["id"], "text": f"{s['emoji']} {s['name']} 대기 {qn}명"})
        if s["paused"]:
            w.append({"kind": "paused", "station_id": s["id"], "text": f"{s['emoji']} {s['name']} 잠시 멈춤 상태"})
    for a in pin_alerts(t):
        w.append({"kind": "pin", "text": "🔐 " + (a["text"] or "비밀번호 오류") + (" (잠김)" if a["locked"] else "")})
    from . import staff
    smode = staff.staff_mode(c)
    for s in visible_stations(c):   # v4.6.0 담당자 없는 게임
        if not staff.station_has_staff(s["id"], c):
            w.append({"kind": "nostaff", "station_id": s["id"], "text": f"👩‍🏫 {s['emoji']} {s['name']} 담당자 없음"})
    if not smode and visible_stations(c) and not db.get_setting("station_pin_hash") and not any(s["pin_hash"] for s in visible_stations(c)):
        w.append({"kind": "nopin", "text": "🔐 현장 게임 선생님 비밀번호(4자리)가 아직 없어요. [현장 게임 관리]에서 정해 주세요."})
    for x in call_stats(t)["late"]:
        w.append({"kind": "call_late", "text": "⏰ " + x["text"]})
    return w


def match_records(limit=100):
    rows = db.q("SELECT m.*, s.name, s.emoji FROM station_matches m JOIN stations s ON s.id=m.station_id "
                "WHERE m.status IN ('done','forced','result_cancelled') ORDER BY m.id DESC LIMIT ?", (limit,))
    t = now()
    out = []
    for m in rows:
        ps = db.q("SELECT * FROM station_participants WHERE match_id=? AND status='arrived' ORDER BY seq", (m["id"],))
        out.append({"id": m["id"], "station_id": m["station_id"], "name": m["name"], "emoji": m["emoji"], "set_no": m["set_no"],
                    "status": m["status"], "ended_at": m["ended_at"], "started_at": m["started_at"], "saved_by": m["saved_by"],
                    "summary": m["summary"], "end_reason": m["end_reason"], "timer_end_reason": END_REASON_LABEL.get(m["timer_end_reason"] or "", ""),
                    "redo_count": m["redo_count"], "teams": _jload(m["teams_json"], None),
                    "participants": [{"name": p["name"], "outcome": OUTCOME_LABEL.get(p["outcome"] or "", "-"), "coins": p["coins"],
                                      "counts": _jload(p["counts_json"], None), "team": p["team"], "practice": bool(p["practice"])} for p in ps],
                    "coins_total": sum(p["coins"] for p in ps),
                    "can_cancel": m["status"] == "done" and t - (m["ended_at"] or 0) <= RESULT_CANCEL_SEC})
    return out


def dashboard(t=None):
    t = now() if t is None else t
    tick_all(t)
    c = db.connect()
    rows = []
    for s in visible_stations(c):
        stt = state_of(c, s, t)
        rows.append({"id": s["id"], "name": s["name"], "emoji": s["emoji"], "state_text": stt["text"],
                     "matches": c.execute("SELECT COUNT(*) FROM station_matches WHERE station_id=? AND status='done'", (s["id"],)).fetchone()[0],
                     "players": c.execute("SELECT COUNT(DISTINCT p.student_id) FROM station_participants p JOIN station_matches m ON m.id=p.match_id "
                                          "WHERE m.station_id=? AND m.status='done' AND p.status='arrived'", (s["id"],)).fetchone()[0],
                     "queue": len(_queue(c, s))})
    return {"stations": rows, "warnings": warnings(t), "calls": call_stats(t)}


# ---------------------------------------------------------------- 미션 수 포함 옵션(play.progress 가 사용)
def mission_station_ids(c=None):
    try:
        return [r["id"] for r in (c or db.connect()).execute(
            "SELECT id FROM stations WHERE archived=0 AND active=1 AND count_mission=1 ORDER BY sort_order")]
    except Exception:   # 표가 아직 없을 때(아주 예전 DB)
        return []
