"""v4.6.0~ 담당 선생님(운영자) — 담당자 데이터·로그인·담당 선생님 화면(/staff) 데이터.

원칙
- 담당자·담당 게임·보상 값은 코드에 없다. staff_members 표(+ 처음 한 번 app/seed/staff.json)와 관리자 화면에서 온다.
- 담당자마다 이름, 4자리 비밀번호(PBKDF2 해시만 저장), 담당 업무(산타 마켓 / 현장 게임 여러 개). 이름을 비워 두면 역할 이름으로 보인다.
- v4.10.3 바로 로그인 QR: 담당자마다 무작위 키(login_key). QR 주소 = /staff?n=번호#k=키 — '#' 뒤는 서버 기록·링크 미리보기에 남지 않는다.
  키는 관리자 화면의 QR 그림과 담당자 카드에만 들어가고 JSON 응답·글자로는 내보내지 않는다. [새 QR] 을 만들면 예전 QR 과 로그인이 바로 끊긴다.
- v4.10.3 처음 비밀번호(settings.staff_initial_pin, 데이터 파일에서 옴): 여러 담당자가 함께 쓰는 비밀번호라 누구인지 한 번 더 고른다(choose).
- 예전 비밀번호(v4.1 공통·테이블 결과 입력 비밀번호, v4.1.2 호출판, v4.2 산타 마켓 직원 PIN)는 지우지 않고 "이전 방식"으로 남긴다.
  자기 비밀번호를 정한 담당자가 한 명이라도 있으면(staff_mode) 담당자 비밀번호만 쓴다. 모두 처음 비밀번호면,
  미리 정해 둔 예전 비밀번호가 하나도 없을 때만 그렇게 한다(모두 아는 처음 비밀번호가 예전 비밀번호를 대신하지 않게).
- 담당자의 담당 업무·비밀번호를 바꾸거나 지우면 그 사람의 로그인(담당 화면·호출판·마켓)을 바로 끊는다(gen 증가 + revoked).
- 비밀번호 5번 틀리면 5분 잠금 + 관리자 경고(v4.1 규칙, stations._pin_check 를 함께 씀).
- 담당하지 않은 게임·기능은 서버가 403 으로 막는다. 응답·인쇄물에 비밀번호·해시·로그인 토큰을 넣지 않는다(담당자 카드의 QR 그림만 예외).
- 스키마는 CREATE TABLE IF NOT EXISTS / ADD COLUMN 만. 바꾸기 전 자동 백업(before_v460).
"""
import hashlib
import json
import os
import secrets

from . import db, security, stations
from .stations import StationError

SEED_FILE = os.path.join(os.path.dirname(__file__), "seed", "staff.json")
COOKIE = "xmas_staff"
RESULT_UNDO_SEC = 300          # v4.6.1 담당 화면 [방금 결과 되돌리기] 5분
URGENCY = {"result_wait": 1, "coming": 2, "cleanup": 3, "playing": 4, "free_queue": 5, "free": 6, "paused": 7, "off": 8}

DEFAULTS = {
    "station_reward_base": 20,          # v4.6.0 현장 게임 기본 보상(패배) — 게임별로 바꿀 수 있음(stations.reward_base)
    "station_win_mult": 1.5,            # 승리 = 기본 × 1.5 (올림)
    "station_phone_result": False,      # 학생 휴대폰 [선생님 결과 입력] 버튼(기본 끔)
    "point_name": "포인트",              # 화면에 보이는 '코인' 대신 쓰는 이름(DB·코드는 coins 그대로)
    "staff_session_hours": 8,           # 담당 화면 로그인 유지(v4.6.0 4시간 → v4.6.1 기본 8시간)
    "market_give_max": 50,              # 산타 마켓 한 번에 줄 수 있는 최대 포인트
    "market_reasons_give": ["보드게임", "착한 행동", "기타"],
    "market_reasons_take": ["간식 구매", "기타"],
    "staff_undo_min": 5,                # 담당 화면 되돌리기 가능 시간(분) — 그 뒤에는 관리자 PC 에서만
    "nfc_lock_enabled": False,          # v4.6.5 NFC 담당 화면 [태그 잠그기](영구, 기본 끔·숨김)
    "tag_stale_min": 30,                # v4.6.4 행사 중 이 시간(분) 동안 아무도 NFC 로 안 찍은 게임 태그 → NFC 담당에게 '문제 태그'
}

SCHEMA = """
CREATE TABLE IF NOT EXISTS staff_members (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  no INTEGER NOT NULL DEFAULT 0,
  role TEXT NOT NULL DEFAULT '',
  name TEXT NOT NULL DEFAULT '',
  pin_hash TEXT,
  market INTEGER NOT NULL DEFAULT 0,
  stations_json TEXT NOT NULL DEFAULT '[]',
  active INTEGER NOT NULL DEFAULT 1,
  gen INTEGER NOT NULL DEFAULT 1,
  seed_no INTEGER UNIQUE,
  created_at REAL NOT NULL,
  updated_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS staff_sessions (
  token_hash TEXT PRIMARY KEY,
  staff_id INTEGER NOT NULL,
  gen INTEGER NOT NULL,
  created_at REAL NOT NULL,
  expires_at REAL NOT NULL,
  last_seen REAL,
  client TEXT NOT NULL DEFAULT '',
  revoked INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS ix_staff_sess ON staff_sessions(staff_id, revoked);
"""


def now():
    return stations.now()


def _h(v):
    return hashlib.sha256(str(v).encode()).hexdigest()   # 무작위 토큰 조회용(비밀번호에는 쓰지 않음)


# ---------------------------------------------------------------- 스키마·초기 배치
def prepare(fresh):
    """v4.6.0 스키마·데이터 변경 전 1회 자동 백업(이미 설치된 프로그램만). stations.ensure 보다 먼저 부른다."""
    if db.get_setting("v460_backup_done"):
        return None
    path = None if fresh else db.backup_db("before_v460")
    db.set_setting("v460_backup_done", True)
    return path


def ensure():
    c = db.connect()
    c.executescript(SCHEMA)
    for k, v in DEFAULTS.items():
        if db.get_setting(k, "__missing__") == "__missing__":
            db.set_setting(k, v)
    with open(SEED_FILE, encoding="utf-8") as f:
        seed = json.load(f)
    t = now()
    with db.tx() as c:
        seeded = db.get_setting("v460_staff_seeded")   # 처음 한 번만(관리자가 지운 줄을 다시 만들지 않음)
        for st in ([] if seeded else seed.get("staff", [])):
            if c.execute("SELECT 1 FROM staff_members WHERE seed_no=?", (st["no"],)).fetchone():
                continue
            _insert_seed(c, st, t)
        if not seeded:
            db.set_setting("v460_staff_seeded", True, c)
        # v4.6.4 8번째 담당자(NFC 등록 담당): 이미 쓰던 프로그램에도 한 번만 추가(관리자가 지운 줄은 다시 만들지 않음)
        if not db.get_setting("v464_nfc_seeded"):
            for st in seed.get("staff", []):
                if st.get("nfc") and not c.execute("SELECT 1 FROM staff_members WHERE seed_no=?", (st["no"],)).fetchone():
                    _insert_seed(c, st, t)
            db.set_setting("v464_nfc_seeded", True, c)
        # v4.6.0 무승부 없앰: 기존 무승부 허용 설정을 한 번 모두 끈다(값 이름·열은 남김, 경기 기록은 그대로)
        if not db.get_setting("v460_draw_off"):
            n = c.execute("UPDATE stations SET allow_draw=0 WHERE allow_draw=1").rowcount
            db.set_setting("v460_draw_off", True, c)
            if n:
                db.log_admin("v460_draw_off", f"무승부 허용 {n}개 게임 → 끔(승·패만)", c)


def _insert_seed(c, st, t):
    no = st["no"]
    if c.execute("SELECT 1 FROM staff_members WHERE no=?", (no,)).fetchone():   # 관리자가 같은 번호를 이미 쓰면 맨 뒤 번호
        no = (c.execute("SELECT COALESCE(MAX(no),0) FROM staff_members").fetchone()[0] or 0) + 1
    c.execute("INSERT INTO staff_members(no,role,name,market,nfc,stations_json,seed_no,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?)",
              (no, st.get("role", ""), "", 1 if st.get("market") else 0, 1 if st.get("nfc") else 0,
               json.dumps(st.get("stations") or []), st["no"], t, t))


# ---------------------------------------------------------------- 조회
def _jl(s):
    try:
        v = json.loads(s or "[]")
        return [str(x) for x in v] if isinstance(v, list) else []
    except (TypeError, ValueError):
        return []


def registered(r):
    return bool(r and r["active"] and (r["name"] or r["role"] or "").strip() and r["pin_hash"])


def shown_name(r):
    """화면·기록에 쓰는 이름. 이름을 비워 두었으면 역할, 그것도 없으면 번호."""
    return (r["name"] or "").strip() or (r["role"] or "").strip() or f"담당 {r['no']}"


def initial_pin():
    return str(db.get_setting("staff_initial_pin", "") or "")


def _old_pin_exists(c):
    return bool(db.get_setting("station_pin_hash") or db.get_setting("market_staff_pin_hash")
                or c.execute("SELECT 1 FROM stations WHERE pin_hash IS NOT NULL AND pin_hash<>''").fetchone())


def staff_mode(c=None):
    """True → 예전 비밀번호(이전 방식)는 쓰지 않고 담당자 비밀번호만 쓴다."""
    try:
        c = c or db.connect()
        rows = [r for r in members(c) if registered(r)]
        # v4.6.4: NFC 등록만 맡은 담당자는 현장 게임·마켓 비밀번호 방식(이전 방식)을 바꾸지 않는다
        rows = [r for r in rows if not (r["nfc"] and not r["market"] and not _jl(r["stations_json"]))]
        return any(not r["pin_initial"] for r in rows) or (bool(rows) and not _old_pin_exists(c))
    except Exception:   # 표가 아직 없을 때
        return False


def has_market_staff(c=None):
    return any(registered(r) and r["market"] for r in members(c))


def members(c=None):
    return (c or db.connect()).execute("SELECT * FROM staff_members ORDER BY no, id").fetchall()


def member(sid, c=None):
    return (c or db.connect()).execute("SELECT * FROM staff_members WHERE id=?", (sid,)).fetchone()


def station_ids(r):
    return _jl(r["stations_json"])


def staff_for_station(sid, c=None):
    return [r for r in members(c) if registered(r) and sid in station_ids(r)]


def station_has_staff(sid, c=None):
    return bool(staff_for_station(sid, c))


def _station_label(sid, c=None):
    s = stations.station_row(sid, c)
    return (s["emoji"] + " " + s["name"]) if s else sid


def public(r, c=None, admin=False):
    d = {"id": r["id"], "no": r["no"], "role": r["role"], "name": r["name"], "market": bool(r["market"]), "nfc": bool(r["nfc"]),
         "stations": station_ids(r), "station_names": [_station_label(x, c) for x in station_ids(r)],
         "active": bool(r["active"]), "registered": registered(r), "shown_name": shown_name(r)}
    if admin:
        d["has_pin"] = bool(r["pin_hash"])
        d["pin_initial"] = bool(r["pin_initial"])
        cc = c or db.connect()
        d["sessions"] = cc.execute("SELECT COUNT(*) FROM staff_sessions WHERE staff_id=? AND revoked=0 AND gen=? AND expires_at>?",
                                   (r["id"], r["gen"], now())).fetchone()[0]
    return d


# ---------------------------------------------------------------- 관리자: 담당자 저장
def _clean_name(v):
    return stations.clean_text(v, 20)


def _pin_taken(c, pin, except_id=None):
    for r in c.execute("SELECT id, pin_hash FROM staff_members WHERE pin_hash IS NOT NULL").fetchall():
        if r["id"] != except_id and security.check_pin_hash(pin, r["pin_hash"])[0]:
            return True
    return False


def _revoke(c, staff_id, why):
    c.execute("UPDATE staff_members SET gen=gen+1 WHERE id=?", (staff_id,))
    n = c.execute("UPDATE staff_sessions SET revoked=1 WHERE staff_id=? AND revoked=0", (staff_id,)).rowcount
    n += c.execute("UPDATE teacher_sessions SET revoked=1 WHERE staff_id=? AND revoked=0", (staff_id,)).rowcount
    # 산타 마켓 PC 관리 화면(/santa-market) 세션은 누구 것인지 모르니, 담당자가 바뀌면 모두 끊는다(다시 비밀번호).
    n += c.execute("UPDATE market_staff_sessions SET revoked=1 WHERE revoked=0").rowcount
    db.log_admin("staff_logout_forced", f"담당자 #{staff_id} 로그인 끊기({n}개): {why}", c)
    return n


def save(staff_id, data, by="관리자"):
    """새 담당자(staff_id=None) 또는 수정. data: name, role, market, stations[], pin('' = 그대로), clear_pin, active."""
    t = now()
    created = staff_id is None
    first_pin = initial_pin()
    with db.tx() as c:
        if created:
            no = (c.execute("SELECT COALESCE(MAX(no),0) FROM staff_members").fetchone()[0] or 0) + 1
            cur = c.execute("INSERT INTO staff_members(no,role,name,created_at,updated_at) VALUES(?,?,?,?,?)", (no, "", "", t, t))
            staff_id = cur.lastrowid
        r = member(staff_id, c)
        if not r:
            raise StationError("담당자를 찾을 수 없어요.", 404)
        sets, kill = {}, []
        if "name" in data:
            sets["name"] = _clean_name(data.get("name"))
        if "role" in data:
            sets["role"] = stations.clean_text(data.get("role"), 20)
        if "market" in data:
            v = 1 if data.get("market") else 0
            if v != r["market"]:
                sets["market"] = v
                kill.append("담당 업무 변경")
        if "nfc" in data:   # v4.6.4 NFC 등록 담당
            v = 1 if data.get("nfc") else 0
            if v != r["nfc"]:
                sets["nfc"] = v
                kill.append("담당 업무 변경")
        if "stations" in data:
            ids = []
            for x in data.get("stations") or []:
                x = str(x)
                if not stations.station_row(x, c):
                    raise StationError("없는 현장 게임이에요: " + x)
                if x not in ids:
                    ids.append(x)
            if ids != station_ids(r):
                sets["stations_json"] = json.dumps(ids)
                kill.append("담당 게임 변경")
        if "active" in data:
            v = 1 if data.get("active") else 0
            if v != r["active"]:
                sets["active"] = v
                kill.append("사용 끔" if not v else "사용 켬")
        pin = str(data.get("pin") or "").strip()
        if not pin and first_pin and (created or data.get("clear_pin")):
            pin = first_pin   # v4.10.3 새 담당자·[처음 비밀번호로]
        if pin:
            if not stations.valid_pin(pin):
                raise StationError("비밀번호는 숫자 4자리로 정해 주세요.")
            if pin != first_pin and _pin_taken(c, pin, staff_id):
                raise StationError("다른 담당 선생님이 쓰는 비밀번호예요. 다른 숫자로 정해 주세요.", 409, pin_taken=True)
            sets["pin_hash"] = security.hash_secret(pin)
            sets["pin_initial"] = 1 if pin == first_pin else 0
            kill.append("비밀번호 변경")
        elif data.get("clear_pin"):
            sets["pin_hash"], sets["pin_initial"] = None, 0
            kill.append("비밀번호 지움")
        if sets:
            sets["updated_at"] = t
            c.execute(f"UPDATE staff_members SET {','.join(k + '=?' for k in sets)} WHERE id=?", list(sets.values()) + [staff_id])
            db.log_admin("staff_save", f"담당자 #{staff_id} {sorted(k for k in sets if k not in ('pin_hash', 'pin_initial'))}"
                         + (" + 비밀번호" if "pin_hash" in sets else "") + f" ({by})", c)
        if kill:
            _revoke(c, staff_id, ", ".join(kill))
        return public(member(staff_id, c), c, admin=True)


def delete(staff_id, by="관리자"):
    with db.tx() as c:
        r = member(staff_id, c)
        if not r:
            raise StationError("담당자를 찾을 수 없어요.", 404)
        _revoke(c, staff_id, "담당자 지움")
        c.execute("DELETE FROM staff_members WHERE id=?", (staff_id,))
        db.log_admin("staff_delete", f"담당자 #{staff_id} {shown_name(r)} 지움 ({by})", c)


def admin_list():
    c = db.connect()
    out = [public(r, c, admin=True) for r in members(c)]
    st = [{"id": s["id"], "name": s["name"], "emoji": s["emoji"], "active": bool(s["active"]),
           "staff": [shown_name(r) for r in staff_for_station(s["id"], c)]} for s in stations.all_stations(c)]
    return {"staff": out, "stations": st, "staff_mode": staff_mode(c), "settings": settings_view(),
            "initial_pin": initial_pin()}


def settings_view():
    return {k: db.get_setting(k, v) for k, v in DEFAULTS.items()}


def save_settings(b):
    out = {}
    for k, v in (b or {}).items():
        if k not in DEFAULTS:
            continue
        if k == "station_reward_base":
            v = _int(v, 0, 1000, "기본 보상")
        elif k == "station_win_mult":
            try:
                v = round(float(v), 2)
            except (TypeError, ValueError):
                raise StationError("승리 배수는 숫자로 넣어 주세요.")
            if not 1 <= v <= 10:
                raise StationError("승리 배수는 1~10 사이로 넣어 주세요.")
        elif k == "staff_session_hours":
            v = _int(v, 1, 24, "로그인 유지 시간")
        elif k == "market_give_max":
            v = _int(v, 1, 100000, "한 번에 줄 수 있는 최대 포인트")
        elif k == "staff_undo_min":
            v = _int(v, 1, 60, "되돌리기 시간")
        elif k == "tag_stale_min":
            v = _int(v, 5, 600, "태그 미사용 경고 시간")
        elif k in ("station_phone_result", "nfc_lock_enabled"):
            v = bool(v)
        elif k == "point_name":
            v = stations.clean_text(v, 8)
            if not v:
                raise StationError("포인트 이름을 넣어 주세요.")
            if "코인" in v and v != "코인":
                raise StationError("포인트 이름에 '코인'을 섞어 쓸 수 없어요. '코인' 그대로 쓰거나 다른 이름을 넣어 주세요.")
        elif k in ("market_reasons_give", "market_reasons_take"):
            if isinstance(v, str):
                v = v.split("\n")
            v = [stations.clean_text(x, 12) for x in (v or [])]
            v = [x for i, x in enumerate(v) if x and x not in v[:i]][:8]
        out[k] = v
    with db.tx() as c:
        for k, v in out.items():
            db.set_setting(k, v, c)
        if out:
            db.log_admin("staff_settings", ",".join(sorted(out)), c)
    return settings_view()


def _int(v, lo, hi, label):
    try:
        f = float(v)
    except (TypeError, ValueError):
        raise StationError(f"{label}은(는) 숫자로 넣어 주세요.")
    if f != int(f) or not lo <= f <= hi:
        raise StationError(f"{label}은(는) {lo}~{hi} 사이 정수로 넣어 주세요.")
    return int(f)


def point_name():
    return str(db.get_setting("point_name", DEFAULTS["point_name"]) or "").strip() or DEFAULTS["point_name"]


# ---------------------------------------------------------------- 로그인
def session_sec():
    try:
        return int(db.get_setting("staff_session_hours", DEFAULTS["staff_session_hours"])) * 3600
    except (TypeError, ValueError):
        return DEFAULTS["staff_session_hours"] * 3600


def match_pins(c, pin, need=None, only_id=None):
    """비밀번호가 맞는 담당자 rows. need: 'market' | 현장 게임 id | None"""
    if not stations.valid_pin(pin):
        return []
    out = []
    first = pin == initial_pin()
    for r in members(c):
        if not registered(r) or (only_id and r["id"] != only_id):
            continue
        if need == "market" and not r["market"]:
            continue
        if need and need != "market" and need not in station_ids(r):
            continue
        if security.check_pin_hash(pin, r["pin_hash"])[0]:
            out.append(r)
            if not first:   # 자기 비밀번호는 한 명뿐
                break
    return out


def match_pin(c, pin, need=None, only_id=None):
    return next(iter(match_pins(c, pin, need, only_id)), None)


def _duty_label(r, c=None):
    from . import market
    duties = ([market.market_name()] if r["market"] else []) + (["NFC 등록"] if r["nfc"] else []) + [_station_label(x, c) for x in station_ids(r)]
    return {"no": r["no"], "name": shown_name(r), "duty": " · ".join(duties)}


def _open_session(c, r, client, t, how):
    tok = secrets.token_urlsafe(32)
    c.execute("INSERT INTO staff_sessions(token_hash,staff_id,gen,created_at,expires_at,last_seen,client) VALUES(?,?,?,?,?,?,?)",
              (_h(tok), r["id"], r["gen"], t, t + session_sec(), t, str(client)[:60]))
    db.log_admin("staff_login", f"담당자 #{r['id']} {shown_name(r)} {how}", c)
    return tok


def login_by_key(key, client="?"):
    """v4.10.3 바로 로그인 QR. 키는 추측할 수 없는 길이라 비밀번호 잠금과 따로 다룬다."""
    key = str(key or "")
    with db.tx() as c:
        r = c.execute("SELECT * FROM staff_members WHERE login_key=? AND login_key<>''", (key,)).fetchone()
        if not registered(r):
            raise StationError("이 QR 은 더 이상 쓸 수 없어요. 관리자 선생님께 새 QR 을 받거나 비밀번호로 들어가 주세요.", 403, bad_key=True)
        return _open_session(c, r, client, now(), "QR 로그인"), r


def login_key(staff_id, renew=False):
    """담당자의 바로 로그인 키(없으면 만든다). renew=True 면 새로 만들고 예전 QR·로그인을 끊는다."""
    with db.tx() as c:
        r = member(staff_id, c)
        if not r:
            raise StationError("담당자를 찾을 수 없어요.", 404)
        if r["login_key"] and not renew:
            return r["login_key"]
        key = secrets.token_urlsafe(18)
        c.execute("UPDATE staff_members SET login_key=? WHERE id=?", (key, staff_id))
        if renew:
            _revoke(c, staff_id, "새 QR")
        return key


def login(pin, client="?", no=None, need=None):
    """반환 (token, row). 5번 틀리면 5분 잠금 + 관리자 경고. 여러 명이 같은 처음 비밀번호를 쓰면 choose 목록으로 되묻는다."""
    t = now()
    pin = str(pin or "")
    with db.tx() as c:
        only = None
        if no not in (None, ""):
            try:
                rr = c.execute("SELECT * FROM staff_members WHERE no=?", (int(no),)).fetchone()
            except (TypeError, ValueError):
                rr = None
            only = rr["id"] if rr else -1
        found = match_pins(c, pin, need, only)
        r = found[0] if found else None
        scope = "staff:" + str(client)[:60] + (f"#{only}" if only else "")
        before = stations._pin_state(c, scope)
        err = stations._pin_check(c, scope, r is not None, t,
                                  f"담당 선생님 비밀번호 오류 {stations.PIN_FAIL_MAX}회 ({client})")
        if not err and r["pin_initial"] and not only and before and before["fails"]:
            # 모두 아는 처음 비밀번호로 틀린 횟수를 지워 가며 다른 담당자 비밀번호를 맞혀 보지 못하게 그대로 둔다
            c.execute("UPDATE station_pin_state SET fails=? WHERE scope=?", (before["fails"], scope))
        if not err and len(found) == 1:
            tok = _open_session(c, r, client, t, "로그인")
    if err:
        raise err
    if len(found) > 1:
        raise StationError("맡은 일을 골라 주세요.", 409, choose=[_duty_label(x) for x in found])
    return tok, r


def session(tok):
    if not tok:
        return None
    r = db.q1("SELECT s.*, m.gen AS mgen FROM staff_sessions s JOIN staff_members m ON m.id=s.staff_id WHERE s.token_hash=?", (_h(tok),))
    if not r or r["revoked"] or r["expires_at"] <= now() or r["gen"] != r["mgen"]:
        return None
    m = member(r["staff_id"])
    if not registered(m):
        return None
    return {"hash": r["token_hash"], "staff_id": m["id"], "name": shown_name(m), "no": m["no"], "role": m["role"],
            "market": bool(m["market"]), "nfc": bool(m["nfc"]), "stations": station_ids(m), "expires_at": r["expires_at"]}


def logout(tok):
    with db.tx() as c:
        c.execute("UPDATE staff_sessions SET revoked=1 WHERE token_hash=?", (_h(tok or ""),))


def login_hint(no):
    """QR(/staff?n=번호)로 열었을 때 로그인 화면에 보일 이름(비밀번호 없음)."""
    try:
        r = db.q1("SELECT * FROM staff_members WHERE no=?", (int(no),))
    except (TypeError, ValueError):
        return None
    if not registered(r):
        return None
    return {"no": r["no"], "name": shown_name(r)}


def can_station(ss, sid):
    return bool(ss and sid in ss["stations"])


# ---------------------------------------------------------------- 담당 화면: "지금 할 일"
def _names(ps):
    return ", ".join(p["name"] for p in ps)


def now_task(c, s, t):
    """테이블 상태 → (state, 큰 버튼 글, 버튼 위 문장, 동작, 경기 id). v4.6.1 표."""
    if not s["active"] or s["archived"]:
        return {"state": "off", "label": "꺼져 있어요", "button": "", "text": "이 게임은 지금 꺼져 있어요(관리자에게 알려 주세요)", "action": None}
    if s["paused"]:
        return {"state": "paused", "label": "잠시 멈춤", "button": "▶ 다시 열기", "text": "지금 멈춰 있어요", "action": "reopen"}
    st = stations.state_of(c, s, t)
    sets = st["sets"]
    best = None
    for x in sets:
        k = x["key"]
        m = c.execute("SELECT * FROM station_matches WHERE id=?", (x["match_id"],)).fetchone() if x.get("match_id") else None
        if k == "playing" and m is not None:
            if c.execute("SELECT 1 FROM station_calls WHERE match_id=? AND kind IN ('finish','timer') AND status<>'resolved'", (m["id"],)).fetchone():
                k = "result_wait"
        cand = None
        if k == "result_wait":
            cand = {"state": "result_wait", "label": "결과 기다림", "button": "🏁 결과 입력하기", "text": "학생들이 기다려요",
                    "action": "result", "match_id": m["id"], "blink": True}
        elif k == "playing":
            mins = int((t - (m["started_at"] or t)) // 60)
            cand = {"state": "playing", "label": "경기 중", "button": "🏁 경기 끝 · 결과 입력", "text": f"경기 중이에요 · {mins}분 지났어요",
                    "action": "result", "match_id": m["id"]}
        elif k == "gather":
            arrived = stations._participants(c, m["id"], ("arrived",))
            called = stations._participants(c, m["id"], ("called",))
            text = (_names(arrived) + " 학생이 왔어요") if arrived else (_names(called) + " 학생이 오고 있어요")
            cand = {"state": "coming", "label": "학생 오는 중", "button": "▶ 경기 시작", "text": text, "action": "start",
                    "match_id": m["id"], "arrived": len(arrived), "min": s["min_players"]}
        elif k == "cleanup":
            cand = {"state": "cleanup", "label": "정리 중", "button": "✅ 정리 다 했어요", "text": "도구를 다시 놓아 주세요", "action": "cleanup_done"}
        else:
            qn = len(stations._queue(c, s))
            if qn:
                cand = {"state": "free_queue", "label": "비어 있음", "button": "📣 다음 학생 부르기", "text": f"줄 선 학생 {qn}명이 기다려요",
                        "action": "call_next"}
            else:
                cand = {"state": "free", "label": "비어 있음", "button": "", "text": "기다리는 학생이 없어요", "action": None}
        if best is None or URGENCY[cand["state"]] < URGENCY[best["state"]]:
            best = cand
    return best


def _board_task(c, s, t):
    """v4.10.0 자동 매칭 게임: 카드에는 상태만, 할 일(승·패 고르기)은 그 게임 화면에서."""
    task = now_task(c, s, t)
    if task["state"] in ("off", "paused"):
        return dict(task, button="", action=None)
    n = sum(1 for m in stations._open_matches(c, s["id"]) if m["status"] in ("playing", "result_wait"))
    unit = "팀" if stations.eff_max(s) >= 2 else "명"
    if n:
        return {"state": "playing", "label": "진행 중", "button": "", "action": None, "text": f"{n}{unit}이 하고 있어요"}
    return {"state": "free", "label": "비어 있음", "button": "", "action": None, "text": "하고 있는 학생이 없어요"}


def _station_card(c, s, t, ss):
    task = _board_task(c, s, t) if s["auto_match"] else now_task(c, s, t)
    calls = [x for x in c.execute("SELECT * FROM station_calls WHERE station_id=? AND status='open' ORDER BY id", (s["id"],)).fetchall()]
    return {"id": s["id"], "name": s["name"], "emoji": s["emoji"], "art": s["art"] or s["emoji"], "task": task, "auto_match": bool(s["auto_match"]),
            "urgency": URGENCY.get(task["state"], 9), "queue": len(stations._queue(c, s)),
            "calls": len(calls), "last_call_id": calls[-1]["id"] if calls else None,
            "call_kinds": [stations.CALL_KIND_LABEL.get(x["kind"], x["kind"]) for x in calls]}


def home(ss):
    t = now()
    stations.tick_all(t)
    c = db.connect()
    cards = []
    for sid in ss["stations"]:
        s = stations.station_row(sid, c)
        if s and not s["archived"]:
            cards.append(_station_card(c, s, t, ss))
    calls = []
    for x in stations.call_list(ss["stations"], t, include_help=False) if ss["stations"] else []:
        if x["status"] == "open":
            calls.append({"id": x["id"], "call_id": x["call_id"], "station_id": x["station_id"], "station_name": x["station_name"],
                          "emoji": x["emoji"], "kind_label": x["kind_label"], "created_at": x["created_at"]})
    nfc = None
    if ss.get("nfc"):   # v4.6.4 NFC 등록 담당: 새 문제 태그 알림(3초마다)
        from . import nfc_staff
        nfc = nfc_staff.problems_brief()
    return {"me": {"name": ss["name"], "no": ss["no"], "role": ss["role"], "market": ss["market"], "nfc": ss.get("nfc", False),
                   "stations": ss["stations"]}, "nfc": nfc,
            "cards": cards, "calls": calls, "server_now": t, "expires_at": ss["expires_at"], "point_name": point_name(),
            "rehearsal": _rehearsal()}


def _rehearsal():
    from . import practice
    return practice.rehearsing()


def detail(ss, sid):
    if not can_station(ss, sid):
        raise StationError("담당하지 않은 게임이에요.", 403, not_mine=True)
    t = now()
    stations.tick_one(sid)
    c = db.connect()
    s = stations.station_row(sid, c)
    if not s:
        raise StationError("현장 게임을 찾을 수 없어요.", 404)
    card = _station_card(c, s, t, ss)
    matches = []
    for m in stations._open_matches(c, sid):
        matches.append({"id": m["id"], "set_no": m["set_no"], "status": m["status"],
                        "participants": [{"name": p["name"], "grade": p["grade"], "arrived": p["status"] == "arrived"}
                                         for p in stations._participants(c, m["id"])],
                        "timer": stations.timer_info(m, s, t)})
    queue = []
    for i, q in enumerate(stations._queue(c, s)):
        st = stations._student(c, q["student_id"])
        queue.append({"pos": i + 1, "name": st["name"] if st else "?", "grade": st["grade"] if st else ""})
    # 5분 안 [방금 결과 되돌리기]
    undo = None
    r = c.execute("SELECT * FROM station_matches WHERE station_id=? AND status='done' ORDER BY ended_at DESC LIMIT 1", (sid,)).fetchone()
    if r and t - (r["ended_at"] or 0) <= RESULT_UNDO_SEC:
        undo = {"match_id": r["id"], "summary": r["summary"] or "", "until": (r["ended_at"] or t) + RESULT_UNDO_SEC}
    calls = [{"id": "c" + str(x["id"]), "kind_label": stations.CALL_KIND_LABEL.get(x["kind"], x["kind"]), "status": x["status"],
              "created_at": x["created_at"]} for x in c.execute("SELECT * FROM station_calls WHERE station_id=? AND status<>'resolved' ORDER BY id", (sid,))]
    return {"station": {"id": s["id"], "name": s["name"], "emoji": s["emoji"], "art": s["art"] or s["emoji"],
                        "safety_notes": stations.field_value(s, "safety_notes"), "cleanup_text": s["cleanup_text"],
                        "min_players": s["min_players"], "max_players": stations.eff_max(s), "paused": bool(s["paused"]),
                        "result_mode": s["result_mode"], "result_question": s["result_question"]},
            "card": card, "matches": matches, "queue": queue, "undo": undo, "calls": calls, "server_now": t,
            "point_name": point_name()}


def act(ss, sid, action, body=None):
    """담당 화면 버튼: start | call_next | cleanup_done | pause | reopen | cancel_match | undo_result | ack."""
    if not can_station(ss, sid):
        raise StationError("담당하지 않은 게임이에요.", 403, not_mine=True)
    body = body or {}
    by = "담당 " + ss["name"]
    if action == "call_next":
        return stations.call_next_now(sid)
    if action == "cleanup_done":
        return stations.cleanup_done(None, sid, by)
    if action in ("pause", "reopen"):
        stations.set_paused(sid, action == "pause")
        return {"paused": action == "pause"}
    mid = body.get("match_id")
    try:
        mid = int(mid) if mid is not None else None
    except (TypeError, ValueError):
        mid = None
    if action in ("start", "cancel_match", "undo_result", "timer_stop"):
        if mid is None:
            raise StationError("경기를 골라 주세요.")
        m = db.q1("SELECT * FROM station_matches WHERE id=?", (mid,))
        if not m or m["station_id"] != sid:
            raise StationError("경기를 찾을 수 없어요.", 404)
        if action == "start":
            return staff_start(sid, mid)
        if action == "cancel_match":
            return stations.force_end(mid, by)
        if action == "timer_stop":
            return stations.teacher_timer_stop(mid, by)
        if now() - (m["ended_at"] or 0) > RESULT_UNDO_SEC:
            raise StationError("5분이 지나 여기서는 되돌릴 수 없어요. 관리자 PC 에서 해 주세요.", 409, too_late=True)
        return stations.cancel_result(mid, by)
    if action == "ack":
        cid = str(body.get("call_id") or "")
        if not cid.startswith("c") or not cid[1:].isdigit():
            raise StationError("호출을 찾을 수 없어요.", 404)
        return stations.ack_call(int(cid[1:]), by, ss["stations"])
    raise StationError("알 수 없는 동작입니다.", 404)


def staff_start(sid, mid):
    """[▶ 경기 시작] (선생님): 도착한 학생이 최소 인원 이상이면 시작. 안 온 학생은 줄 맨 앞으로(학생 [시작]과 같음)."""
    t = now()
    with db.tx() as c:
        s = stations.tick(c, stations.station_row(sid, c), t)
        m = c.execute("SELECT * FROM station_matches WHERE id=?", (mid,)).fetchone()
        if m["status"] != "gather":
            return {"started": m["status"] in ("playing", "result_wait")}
        n = len(stations._participants(c, mid, ("arrived",)))
        if n < s["min_players"]:
            raise StationError(f"아직 {s['min_players'] - n}명이 더 와야 시작할 수 있어요.", 409, need_more=s["min_players"] - n)
        stations._start_match(c, s, m, t)
        db.log_admin("station_staff_start", f"{sid} #{mid}", c)
        return {"started": True}


# ---------------------------------------------------------------- 담당자 카드(A6) 인쇄용 데이터 — 비밀번호 없음. qr = 바로 로그인 주소(QR 그림으로만 쓴다)
def card_data(staff_id, base):
    r = member(staff_id)
    if not r:
        raise StationError("담당자를 찾을 수 없어요.", 404)
    return {"no": r["no"], "name": shown_name(r), "role": r["role"], "market": bool(r["market"]), "nfc": bool(r["nfc"]),
            "stations": [_station_label(x) for x in station_ids(r)], "url": f"{base}/staff?n={r['no']}",
            "qr": f"{base}/staff?n={r['no']}#k={login_key(staff_id)}"}


def guide_kind(r):
    ids = station_ids(r)
    if r["nfc"] and not ids and not r["market"]:
        return "nfc"
    if r["market"] and not ids:
        return "market"
    return "one" if len(ids) == 1 else "many"
