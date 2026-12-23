"""v4.6.4 NFC 등록 담당 — 담당 선생님 화면(/staff) 안의 태그 등록·확인·고장 대응.

v3.8 등록 도우미(app/tag_setup.py, /setup/<토큰>)를 다시 만들지 않고 그 함수(태그 목록·주소·확인 기록·설치 장소 목록)를 그대로 쓴다.
- NFC 등록 담당(staff_members.nfc=1)이 이름·비밀번호와 함께 등록되면(nfc_mode) /setup/<토큰> 방식은 "이전 방식"으로 쉬고
  담당자 로그인(/staff)으로 쓴다. 토큰 기능·데이터는 지우지 않는다(담당자가 없으면 예전처럼 동작).
- "확인 완료"는 오직 실제로 태그를 찍어 /t/<코드> 접속이 들어온 경우에만 기록한다(tag_setup.mark_verified).
  NFC 등록 담당 휴대폰(xmas_staff 쿠키, nfc 담당)으로 찍으면 학생 방문·접속 수로 세지 않고 '확인'으로 처리한다.
  QR(?q=1)로 연 것은 태그 확인이 아니다(QR 은 NFC 태그가 써졌다는 증거가 아님).
- 태그 상태: 아직 안 함 / 썼음(확인 전) / 확인 완료 / 고장. 정렬: 아직 안 함 → 썼음 → 고장 → 확인 완료.
- 행사 중(행사 시작 뒤) 문제 태그: 학생 "태그가 안 돼요"(도움 요청 v3.7, NFC 담당에게만), 정한 시간(기본 30분) 동안
  아무도 NFC 로 찍지 않은 게임 태그, 고장 표시 태그.
- [잠시 끄기](tags.nfc_off): NFC 로 열면 "이 태그는 점검 중이에요. 근처 QR 을 찍어 주세요". 인쇄된 QR 주소(?q=1)는 그대로 열린다.
- 담당자는 태그가 여는 게임 바꾸기·태그 만들기/지우기를 할 수 없다(관리자 API — 서버 403).
- 스키마: ADD COLUMN / CREATE TABLE IF NOT EXISTS 만. 바꾸기 전 자동 백업(before_v464, 이미 설치된 프로그램만 1회).
"""
import os

from . import config, db, netinfo, stations, tag_setup
from .stations import StationError

DEFAULTS = {"tag_stale_min": 30}   # 값·저장은 staff.DEFAULTS(관리자 [담당 선생님 → 설정]) — 여기는 읽을 때 기본값
STATE_LABEL = {"todo": "아직 안 함", "written": "썼음(확인 전)", "done": "확인 완료", "broken": "고장"}
STATE_ORDER = {"todo": 0, "written": 1, "broken": 2, "done": 3}
GAME_KINDS = ("GAME", "STATION")
NOTE_MAX = 60

SCHEMA = """
CREATE TABLE IF NOT EXISTS tag_checks (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  code TEXT NOT NULL,
  action TEXT NOT NULL,
  staff_id INTEGER,
  staff_name TEXT NOT NULL DEFAULT '',
  detail TEXT NOT NULL DEFAULT '',
  created_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS ix_tag_checks_code ON tag_checks(code, id);
"""
TAG_COLS = {
    "written_at": "REAL",          # [태그에 다 썼어요]
    "verified_staff": "TEXT",      # 확인한 담당자 이름
    "broken_at": "REAL",           # 고장 표시
    "broken_note": "TEXT",
    "nfc_off": "INTEGER NOT NULL DEFAULT 0",   # 잠시 끄기(NFC 로 열면 점검 안내, QR 은 열림)
    "nfc_off_at": "REAL",
    "photo": "TEXT",               # 설치 사진(uploads/tags/<키>_s.webp)
    "last_nfc_at": "REAL",         # 마지막으로 NFC(QR 아님)로 찍힌 시각
    "stale_clear_at": "REAL",      # 미사용 경고를 찍어서 확인으로 지운 시각
    "replaced_at": "REAL",         # [새 태그로 바꾸기]
    "planned_location": "TEXT",    # v4.6.5 놓을 장소(미리, 관리자) — [📍 여기서 쓰기]
    "locked_at": "REAL",           # v4.6.5 [태그 잠그기](makeReadOnly) 한 시각
}
SESSION_COLS = {"nfc_expect": "TEXT", "nfc_scan_code": "TEXT", "nfc_scan_at": "REAL", "nfc_scan_ok": "INTEGER"}


def now():
    return stations.now()


def _add_cols(c, table, cols):
    have = {r["name"] for r in c.execute(f"PRAGMA table_info({table})")}
    for k, typ in cols.items():
        if k not in have:
            c.execute(f"ALTER TABLE {table} ADD COLUMN {k} {typ}")


def prepare(fresh):
    """v4.6.4 스키마 바꾸기 전 1회 자동 백업(이미 설치된 프로그램만)."""
    if db.get_setting("v464_backup_done"):
        return None
    path = None if fresh else db.backup_db("before_v464")
    db.set_setting("v464_backup_done", True)
    return path


def ensure_schema():
    """staff.ensure 보다 먼저(8번째 담당자 seed 에 nfc 열이 필요). help_requests·staff 표가 있은 뒤에 부른다."""
    c = db.connect()
    c.executescript(SCHEMA)
    _add_cols(c, "tags", TAG_COLS)
    _add_cols(c, "help_requests", {"route": "TEXT NOT NULL DEFAULT ''"})   # 'nfc' = NFC 등록 담당에게만
    from . import staff
    c.executescript(staff.SCHEMA)
    _add_cols(c, "staff_members", {"nfc": "INTEGER NOT NULL DEFAULT 0",
                                   "login_key": "TEXT NOT NULL DEFAULT ''", "pin_initial": "INTEGER NOT NULL DEFAULT 0"})   # v4.10.3 바로 로그인 QR·처음 비밀번호
    _add_cols(c, "staff_sessions", SESSION_COLS)


# ---------------------------------------------------------------- 담당자
def nfc_mode(c=None):
    """자기 비밀번호를 정한 NFC 등록 담당이 있으면 True → /setup/<토큰>(이전 방식) 대신 담당자 로그인."""
    from . import staff
    try:
        return any(staff.registered(r) and r["nfc"] and not r["pin_initial"] for r in staff.members(c))
    except Exception:
        return False


def need_nfc(ss):
    if not ss.get("nfc"):
        raise StationError("NFC 등록 담당 선생님만 쓸 수 있어요.", 403, not_mine=True)


# ---------------------------------------------------------------- 태그 상태
def state_of(t, cur=None):
    if t["broken_at"]:
        return "broken"
    if tag_setup.status_of(t, cur) == "verified":
        return "done"
    if t["written_at"] and (not t["verified_at"] or t["written_at"] >= t["verified_at"]):
        return "written"
    return "todo"


def _rewrite(t, cur):
    return tag_setup.status_of(t, cur) == "rewrite"


def photo_url(key):
    return f"/media/tags/{key}_s.webp" if key else None


def item(t, games, cur, base):
    s = state_of(t, cur)
    d = tag_setup.tag_item(t, games, cur, base)
    d.update({"desc": tag_setup.describe(t, games), "state": s, "state_label": STATE_LABEL[s],
              "rewrite": _rewrite(t, cur), "written_at": t["written_at"], "verified_staff": t["verified_staff"] or "",
              "broken": bool(t["broken_at"]), "broken_note": t["broken_note"] or "", "nfc_off": bool(t["nfc_off"]),
              "photo": photo_url(t["photo"]), "last_nfc_at": t["last_nfc_at"], "last_access_at": t["last_access_at"],
              "planned_location": t["planned_location"] or "", "locked": bool(t["locked_at"])})
    return d


def sorted_items(rows=None):
    base = netinfo.base_url()
    cur = base.split("://", 1)[-1].rstrip("/").lower()
    games = {g["id"]: g for g in db.q("SELECT * FROM games")}
    rows = tag_setup.ordered_tags() if rows is None else rows
    items = [item(t, games, cur, base) for t in rows]
    pos = {t["code"]: i for i, t in enumerate(rows)}   # 같은 상태 안에서는 등록 도우미 순서(종류 → 코드)
    items.sort(key=lambda x: (STATE_ORDER[x["state"]], pos[x["code"]]))
    return items


def progress(items=None):
    items = sorted_items() if items is None else items
    st = [x["state"] for x in items]
    return {"total": len(items), "done": st.count("done"), "written": st.count("written"), "todo": st.count("todo"),
            "broken": st.count("broken"), "text": f"확인 완료 {st.count('done')} / {len(items)}"}


def next_tag(items):
    for x in items:
        if x["state"] == "todo":
            return x
    for x in items:
        if x["state"] == "written":
            return x
    return None


# ---------------------------------------------------------------- 행사 중 문제 태그
def event_on():
    from . import event_state, practice
    return practice.event_started() and not event_state.is_ended()


def stale_min():
    try:
        return max(1, int(db.get_setting("tag_stale_min", DEFAULTS["tag_stale_min"])))
    except (TypeError, ValueError):
        return DEFAULTS["tag_stale_min"]


def _linked_active(t):
    if not t["game_id"]:
        return False
    if t["kind"] == "GAME":
        g = db.q1("SELECT active, archived FROM games WHERE id=?", (t["game_id"],))
    else:
        g = db.q1("SELECT active, archived FROM stations WHERE id=?", (t["game_id"],))
    return bool(g and g["active"] and not g["archived"])


def problems(t=None):
    """[{key, code, kind(help|stale|broken|redo), text, since, alert}] — alert=True 이면 담당 휴대폰에 전체 화면 알림."""
    t = now() if t is None else t
    out = []
    tags = {r["code"]: r for r in db.q("SELECT * FROM tags WHERE active=1")}
    for r in db.q("SELECT * FROM help_requests WHERE reason='tag' AND route='nfc' AND status IN ('open','going') ORDER BY id"):
        code = r["tag_code"] if r["tag_code"] in tags else None
        txt = (f"🔔 {code} 태그가 안 된대요" if code else f"🔔 {r['name']} 학생이 태그가 안 된대요")
        out.append({"key": f"help:{r['id']}", "code": code, "kind": "help", "help_id": r["id"], "text": txt,
                    "sub": f"{r['name']} 학생" + (f" · {r['tag_location']}" if r["tag_location"] else "") + (
                        "" if code else " · 어느 태그인지 몰라요(학생이 마지막으로 찍은 태그 없음)"),
                    "since": r["created_at"], "alert": True})
    for code, r in tags.items():
        if r["broken_at"]:
            out.append({"key": f"broken:{code}:{int(r['broken_at'])}", "code": code, "kind": "broken",
                        "text": f"🔔 {code} 태그가 고장이에요", "sub": r["broken_note"] or "", "since": r["broken_at"], "alert": False})
        elif r["replaced_at"] and not r["verified_at"]:
            out.append({"key": f"redo:{code}:{int(r['replaced_at'])}", "code": code, "kind": "redo",
                        "text": f"{code} 새 태그 확인 전이에요", "sub": "주소를 쓰고 찍어서 확인해 주세요", "since": r["replaced_at"], "alert": False})
    if event_on():
        started = float(db.get_setting("event_started_at") or 0)
        lim = stale_min() * 60
        for code, r in tags.items():
            if r["kind"] not in GAME_KINDS or r["nfc_off"] or r["broken_at"] or r["replaced_at"] or not _linked_active(r):
                continue
            base = max(r["last_nfc_at"] or 0, r["stale_clear_at"] or 0, started, r["verified_at"] or 0)
            if t - base >= lim:
                mins = int((t - base) // 60)
                out.append({"key": f"stale:{code}:{int(base)}", "code": code, "kind": "stale",
                            "text": f"🔔 {code} 태그를 {mins}분 동안 아무도 안 찍었어요",
                            "sub": "고장일 수 있어요. 찍어서 확인해 주세요", "since": base + lim, "alert": True})
    return out


def problem_count(ps=None):
    ps = problems() if ps is None else ps
    return len({(p["code"] or p["key"]) for p in ps})


def summary():
    """관리자 대시보드: 태그 확인 완료 N / 전체 · 문제 태그 N개."""
    try:
        pr = progress()
        n = problem_count()
        return {"done": pr["done"], "total": pr["total"], "problems": n, "unverified": pr["total"] - pr["done"],
                "text": f"태그 확인 완료 {pr['done']} / {pr['total']}", "problems_text": f"문제 태그 {n}개"}
    except Exception:   # 대시보드가 멈추지 않게
        return None


def unverified_count():
    pr = progress()
    return pr["total"] - pr["done"]


# ---------------------------------------------------------------- 기록
def _log(c, code, action, ss, detail=""):
    c.execute("INSERT INTO tag_checks(code,action,staff_id,staff_name,detail,created_at) VALUES(?,?,?,?,?,?)",
              (code, action, ss.get("staff_id") if ss else None, (ss or {}).get("name", "") or "", str(detail)[:200], now()))


def _tag(c, code):
    code = str(code or "").strip().upper()
    t = c.execute("SELECT * FROM tags WHERE code=?", (code,)).fetchone()
    if not t:
        raise StationError("태그를 찾을 수 없어요.", 404)
    return t


def _verify(c, t, host, ss, action="verify"):
    """찍은 것이 증거 — /t/<코드> 접속에서만 부른다."""
    tag_setup.mark_verified(t["code"], host, "staff", conn=c)
    c.execute("UPDATE tags SET verified_staff=?, broken_at=NULL, broken_note=NULL, stale_clear_at=?, replaced_at=NULL WHERE code=?",
              (ss["name"], now(), t["code"]))
    n = c.execute("UPDATE help_requests SET status='resolved', resolved_at=? WHERE reason='tag' AND route='nfc' AND tag_code=? "
                  "AND status IN ('open','going')", (now(), t["code"])).rowcount
    if not (t["location"] or "").strip() and (t["planned_location"] or "").strip():   # v4.6.5 놓을 장소가 정해진 태그는 그 장소로
        c.execute("UPDATE tags SET location=? WHERE code=?", (t["planned_location"], t["code"]))
    _log(c, t["code"], action, ss, f"{host}" + (f" · 도움 요청 {n}건 해결" if n else ""))


def staff_scan(tag, host, k, q, message_page):
    """NFC 등록 담당 휴대폰으로 /t/<코드> 를 찍었을 때. 아니면 None(→ 지금까지와 똑같은 동작)."""
    from flask import redirect, request
    from . import staff
    ss = staff.session(request.cookies.get(staff.COOKIE))
    if not ss or not ss.get("nfc"):
        return None
    if q:
        return message_page("QR 로 열었어요", "QR 은 태그 확인이 되지 않아요. 휴대폰 뒷면을 NFC 태그에 대 주세요.",
                            link="/staff", link_text="담당 선생님 화면으로")
    if tag["require_token"] and k != tag["token"]:
        return message_page("⚠️ 태그 주소가 올바르지 않아요", tag["code"] + " 태그에 토큰(?k=)이 빠졌거나 틀렸어요. 담당 선생님 화면에서 주소를 다시 복사해 태그를 다시 써 주세요.",
                            link="/staff", link_text="담당 선생님 화면으로")
    with db.tx() as c:
        s = c.execute("SELECT nfc_expect FROM staff_sessions WHERE token_hash=?", (ss["hash"],)).fetchone()
        expected = s["nfc_expect"] if s else None
        ok = expected in (None, "", tag["code"])
        if ok:
            _verify(c, tag, host, ss)
        else:
            _log(c, tag["code"], "wrong_scan", ss, f"기다린 태그 {expected}")
        c.execute("UPDATE staff_sessions SET nfc_scan_code=?, nfc_scan_at=?, nfc_scan_ok=?, nfc_expect=? WHERE token_hash=?",
                  (tag["code"], now(), 1 if ok else 0, None if ok else expected, ss["hash"]))
    return redirect("/staff?scan=" + tag["code"])


# ---------------------------------------------------------------- 담당 화면 데이터·동작
def view(ss):
    need_nfc(ss)
    items = sorted_items()
    ps = problems()
    row = db.q1("SELECT nfc_expect, nfc_scan_code, nfc_scan_at, nfc_scan_ok FROM staff_sessions WHERE token_hash=?", (ss["hash"],))
    scan = None
    if row and row["nfc_scan_code"] and row["nfc_scan_at"] and now() - row["nfc_scan_at"] < 600:
        ok = bool(row["nfc_scan_ok"])
        scan = {"code": row["nfc_scan_code"], "ok": ok, "at": row["nfc_scan_at"], "expected": row["nfc_expect"],
                "text": "✅ 확인 완료" if ok else f"이 태그는 {row['nfc_scan_code']} 예요. 다시 써 주세요"}
    nxt = next_tag(items)
    return {"tags": items, "progress": progress(items), "next": nxt["code"] if nxt else None,
            "next_desc": nxt["desc"] if nxt else "", "problems": ps, "problem_count": problem_count(ps),
            "event": event_on(), "expected": row["nfc_expect"] if row else None, "scan": scan,
            "locations": location_list(), "stale_min": stale_min(), "base_url": netinfo.base_url(),
            "lock_enabled": lock_enabled(), "cloud": _cloud_on(), "server_now": now()}


def _cloud_on():
    """v4.7.0 인터넷 사이트(https): 크롬 설정(chrome://flags) 없이 바로 쓰기가 되므로 설정 안내를 숨긴다."""
    from . import cloud
    return cloud.is_cloud()


def location_list():
    """장소 버튼: 관리자 '자주 쓰는 설치 장소' + 놓을 장소(미리) + 이미 적힌 장소."""
    out = list(tag_setup.location_choices())
    for r in db.q("SELECT DISTINCT planned_location AS p FROM tags WHERE COALESCE(planned_location,'')<>'' ORDER BY p"):
        if r["p"] not in out:
            out.append(r["p"])
    return out[:40]


def lock_enabled():
    return bool(db.get_setting("nfc_lock_enabled", False))


def _same_url(a, b):
    return str(a or "").strip() == str(b or "").strip()


def verify_write(ss, code, url, how="write"):
    """v4.6.5 바로 쓰기(Web NFC): 휴대폰이 태그에 쓰고 **다시 읽은 주소**(url)가 이 태그의 주소와 같을 때만 확인 완료.
    how='write'(써서 다시 읽음) 또는 'same'(이미 같은 주소가 들어 있음). 주소가 다르면 아무것도 기록하지 않는다."""
    need_nfc(ss)
    from urllib.parse import urlsplit
    bad = None
    with db.tx() as c:
        t = _tag(c, code)
        want = netinfo.tag_url(t)
        if not _same_url(url, want):
            _log(c, t["code"], "web_mismatch", ss, str(url or "")[:120])   # 기록만 남기고(이 트랜잭션은 저장) 확인은 하지 않는다
            bad = True
    if bad:
        raise StationError("다시 읽은 주소가 이 태그 주소와 달라요. 다시 해 주세요.", 409, mismatch=True)
    with db.tx() as c:
        t = _tag(c, code)
        if not _same_url(url, netinfo.tag_url(t)):
            raise StationError("다시 읽은 주소가 이 태그 주소와 달라요. 다시 해 주세요.", 409, mismatch=True)
        host = urlsplit(want).netloc.lower()
        _verify(c, t, host, ss, "web_same" if how == "same" else "web_write")
        c.execute("UPDATE staff_sessions SET nfc_expect=NULL, nfc_scan_code=NULL, nfc_scan_at=NULL, nfc_scan_ok=NULL WHERE token_hash=?",
                  (ss["hash"],))
    return {"code": t["code"], "state": "done", "text": f"✅ {t['code']} 등록 완료" if how != "same" else "이미 등록된 태그예요 ✅"}


def lock(ss, code, url, confirm=0):
    """v4.6.5 [태그 잠그기] 기록 — 관리자 설정으로 켰을 때만, 확인 완료된 태그만, 두 번 확인(confirm=2)."""
    need_nfc(ss)
    if not lock_enabled():
        raise StationError("태그 잠그기는 꺼져 있어요(관리자 설정).", 403, not_mine=True)
    if int(confirm or 0) < 2:
        raise StationError("한 번 더 확인해 주세요.", 409, need_confirm=True)
    with db.tx() as c:
        t = _tag(c, code)
        if state_of(t) != "done":
            raise StationError("확인 완료된 태그만 잠글 수 있어요.", 409)
        if not _same_url(url, netinfo.tag_url(t)):
            raise StationError("다시 읽은 주소가 이 태그 주소와 달라요.", 409, mismatch=True)
        c.execute("UPDATE tags SET locked_at=? WHERE code=?", (now(), t["code"]))
        _log(c, t["code"], "lock", ss)
        db.log_admin("tag_lock", f"{t['code']} 태그 잠그기(다시 쓸 수 없음) (담당 {ss['name']})", c)
    return {"code": t["code"], "locked": True}


def problems_brief():
    ps = problems()
    return {"problems": [p for p in ps if p["alert"]], "problem_count": problem_count(ps)}


def expect(ss, code):
    need_nfc(ss)
    with db.tx() as c:
        code = _tag(c, code)["code"] if code else None
        c.execute("UPDATE staff_sessions SET nfc_expect=?, nfc_scan_code=NULL, nfc_scan_at=NULL, nfc_scan_ok=NULL WHERE token_hash=?",
                  (code, ss["hash"]))
    return {"expected": code}


def written(ss, code):
    need_nfc(ss)
    with db.tx() as c:
        t = _tag(c, code)
        c.execute("UPDATE tags SET written_at=? WHERE code=?", (now(), t["code"]))
        c.execute("UPDATE staff_sessions SET nfc_expect=?, nfc_scan_code=NULL, nfc_scan_at=NULL, nfc_scan_ok=NULL WHERE token_hash=?",
                  (t["code"], ss["hash"]))
        _log(c, t["code"], "written", ss)
    return {"code": t["code"], "state": "written"}


def place(ss, code, location):
    need_nfc(ss)
    from . import promo
    loc = promo.clean_text(location, "academy_text")[:tag_setup.LOC_MAX]
    with db.tx() as c:
        t = _tag(c, code)
        c.execute("UPDATE tags SET location=? WHERE code=?", (loc, t["code"]))
        _log(c, t["code"], "place", ss, loc)
        db.log_admin("tag_staff_location", f"{t['code']}: {loc} (담당 {ss['name']})", c)
    return {"code": t["code"], "location": loc}


def save_photo(ss, code, data, filename):
    need_nfc(ss)
    from . import promo
    if not data:
        raise StationError("사진을 골라 주세요.")
    folder = os.path.join(config.data_dir(), "uploads", "tags")
    os.makedirs(folder, exist_ok=True)
    try:
        key, _w, _h = promo.process_image(data, filename, folder, variants={"s": (640, 640)})
    except promo.UploadError as e:
        raise StationError(str(e))
    with db.tx() as c:
        t = _tag(c, code)
        c.execute("UPDATE tags SET photo=? WHERE code=?", (key, t["code"]))
        _log(c, t["code"], "photo", ss, key)
    return {"code": t["code"], "photo": photo_url(key)}


def broken(ss, code, note=""):
    need_nfc(ss)
    with db.tx() as c:
        t = _tag(c, code)
        c.execute("UPDATE tags SET broken_at=?, broken_note=? WHERE code=?", (now(), stations.clean_text(note, NOTE_MAX), t["code"]))
        _log(c, t["code"], "broken", ss, note)
        db.log_admin("tag_broken", f"{t['code']} 고장 표시 (담당 {ss['name']})", c)
    return {"code": t["code"], "state": "broken"}


def replace(ss, code):
    """[새 태그로 바꾸기] — 같은 태그 코드를 새 태그에 쓴다. 다시 찍어서 확인할 때까지 '확인 완료'가 아니다."""
    need_nfc(ss)
    with db.tx() as c:
        t = _tag(c, code)
        c.execute("UPDATE tags SET verified_at=NULL, verified_host=NULL, verified_by=NULL, verified_staff=NULL, written_at=NULL, "
                  "broken_at=NULL, broken_note=NULL, replaced_at=? WHERE code=?", (now(), t["code"]))
        c.execute("UPDATE staff_sessions SET nfc_expect=?, nfc_scan_code=NULL, nfc_scan_at=NULL, nfc_scan_ok=NULL WHERE token_hash=?",
                  (t["code"], ss["hash"]))
        _log(c, t["code"], "replace", ss, f"이전 확인 {t['verified_at'] or '-'} {t['verified_staff'] or ''}")
        db.log_admin("tag_replace", f"{t['code']} 새 태그로 바꾸기 (담당 {ss['name']})", c)
    return {"code": t["code"], "state": "todo"}


def set_off(ss, code, off, confirm=False):
    need_nfc(ss)
    if not confirm:
        raise StationError("한 번 더 확인해 주세요.", 409, need_confirm=True)
    with db.tx() as c:
        t = _tag(c, code)
        c.execute("UPDATE tags SET nfc_off=?, nfc_off_at=? WHERE code=?", (1 if off else 0, now() if off else None, t["code"]))
        _log(c, t["code"], "off" if off else "on", ss)
        db.log_admin("tag_nfc_off" if off else "tag_nfc_on", f"{t['code']} {'잠시 끄기' if off else '다시 켜기'} (담당 {ss['name']})", c)
    return {"code": t["code"], "nfc_off": bool(off)}


def resolve_help(ss, hid):
    need_nfc(ss)
    with db.tx() as c:
        r = c.execute("SELECT * FROM help_requests WHERE id=? AND reason='tag' AND route='nfc'", (int(hid),)).fetchone()
        if not r:
            raise StationError("도움 요청을 찾을 수 없어요.", 404)
        if r["status"] != "resolved":
            c.execute("UPDATE help_requests SET status='resolved', resolved_at=? WHERE id=?", (now(), r["id"]))
        _log(c, r["tag_code"] or "-", "help_resolve", ss, f"#{r['id']} {r['name']}")
        db.log_admin("helpreq_resolve", f"#{r['id']} {r['name']} (NFC 담당 {ss['name']})", c)
    return {"resolved": True}


def checks(code, limit=20):
    return [dict(r) for r in db.q("SELECT * FROM tag_checks WHERE code=? ORDER BY id DESC LIMIT ?", (code, limit))]
