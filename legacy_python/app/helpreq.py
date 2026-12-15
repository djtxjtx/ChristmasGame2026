"""v3.7 🙋 선생님 도와주세요 (학생 도움 요청).

- 학생(로그인 세션 필수)이 이유(태그·게임·로그인/비밀번호·선물 교환·기타)를 골라 보낸다.
- 서버 저장: 학생 이름·학년, 이유, 마지막으로 찍은 태그의 위치·시각(tag_visits + tags.location), 요청 화면, 요청 시각.
- 학생 1명당 열린 요청(open·going)은 1건. 해결 후 1분 동안은 새 요청 불가(COOLDOWN_SEC, 시계는 테스트에서 바꿔 끼움).
- 선생님 [가는 중] → 학생 화면 "선생님이 오고 있어요 🏃" (이미 있는 주기 조회 응답의 xnotice.help 로 전달).
- 해결된 요청은 기록으로 남긴다(자동 삭제 없음).
- 이유 이름(한국어)은 화면 문구이고, 러시아어·중국어 번역은 데이터(app/seed/help_texts.json ui_helpreq_* → settings.help_texts).
"""
import time

from flask import jsonify, request

from . import db

REASONS = [("tag", "태그가 안 돼요"), ("game", "게임이 안 돼요"), ("login", "로그인·비밀번호"), ("gift", "선물 교환"), ("other", "기타")]
REASON_LABEL = dict(REASONS)
SCREENS = {"map": "미션 지도", "intro": "게임 소개", "result": "게임 결과", "pause": "게임 일시정지", "shop": "선물 상점",
           "me": "내 정보", "ranking": "랭킹", "other": "기타 화면"}
COOLDOWN_SEC = 60
RESOLVED_SHOW_SEC = 600     # 해결 뒤 이 시간 동안은 학생 화면에 '해결됨' 상태를 알려 준다(요청 버튼 다시 보임)

_clock = time.time   # 테스트에서 바꿔 끼울 수 있음

SCHEMA = """
CREATE TABLE IF NOT EXISTS help_requests (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  student_id INTEGER NOT NULL,
  name TEXT NOT NULL,
  grade TEXT NOT NULL DEFAULT '',
  reason TEXT NOT NULL,
  screen TEXT NOT NULL DEFAULT '',
  tag_code TEXT,
  tag_name TEXT NOT NULL DEFAULT '',
  tag_location TEXT NOT NULL DEFAULT '',
  tag_at REAL,
  status TEXT NOT NULL DEFAULT 'open',      -- open | going | resolved
  created_at REAL NOT NULL,
  going_at REAL,
  resolved_at REAL
);
CREATE INDEX IF NOT EXISTS idx_help_requests_student ON help_requests(student_id, id);
CREATE INDEX IF NOT EXISTS idx_help_requests_status ON help_requests(status, id);
"""


def now():
    return _clock()


def ensure_schema():
    db.connect().executescript(SCHEMA)


class HelpError(Exception):
    def __init__(self, msg, status=400, **extra):
        super().__init__(msg)
        self.status = status
        self.extra = extra


def last_tag(student_id, conn=None):
    r = (conn or db.connect()).execute(
        "SELECT v.tag_code, v.last_at, t.name, t.location FROM tag_visits v LEFT JOIN tags t ON t.code=v.tag_code "
        "WHERE v.student_id=? ORDER BY v.last_at DESC LIMIT 1", (student_id,)).fetchone()
    if not r:
        return None
    return {"code": r["tag_code"], "at": r["last_at"], "name": r["name"] or "", "location": r["location"] or ""}


def _row(r):
    return {"id": r["id"], "student_id": r["student_id"], "name": r["name"], "grade": r["grade"], "reason": r["reason"],
            "reason_label": REASON_LABEL.get(r["reason"], r["reason"]), "screen": r["screen"],
            "screen_label": SCREENS.get(r["screen"], r["screen"] or "-"),
            "tag_code": r["tag_code"], "tag_name": r["tag_name"], "tag_location": r["tag_location"], "tag_at": r["tag_at"],
            "status": r["status"], "created_at": r["created_at"], "going_at": r["going_at"], "resolved_at": r["resolved_at"]}


def create(st, reason, screen):
    reason = str(reason or "")
    if reason not in REASON_LABEL:
        raise HelpError("도움이 필요한 이유를 골라 주세요.")
    screen = str(screen or "")
    if screen not in SCREENS:
        screen = "other"
    at = now()
    with db.tx() as c:
        open_ = c.execute("SELECT * FROM help_requests WHERE student_id=? AND status IN ('open','going') ORDER BY id DESC LIMIT 1",
                          (st["id"],)).fetchone()
        if open_:
            raise HelpError("이미 선생님께 알렸어요. 지금 있는 곳에서 기다려 주세요.", 409, help=student_view(_row(open_), at))
        last = c.execute("SELECT resolved_at FROM help_requests WHERE student_id=? AND status='resolved' "
                         "ORDER BY resolved_at DESC LIMIT 1", (st["id"],)).fetchone()
        if last and last["resolved_at"] and at - last["resolved_at"] < COOLDOWN_SEC:
            wait = int(COOLDOWN_SEC - (at - last["resolved_at"])) + 1
            raise HelpError(f"조금 전에 선생님이 도와주셨어요. {wait}초 뒤에 다시 부를 수 있어요.", 429, retry_after=wait)
        tag = last_tag(st["id"], c)
        route = "nfc" if (reason == "tag" and _nfc_mode(c)) else ""   # v4.6.4 '태그가 안 돼요' → NFC 등록 담당에게만
        cur = c.execute(
            "INSERT INTO help_requests(student_id,name,grade,reason,screen,tag_code,tag_name,tag_location,tag_at,status,created_at,route) "
            "VALUES(?,?,?,?,?,?,?,?,?, 'open', ?, ?)",
            (st["id"], st["name"], st["grade"] or "", reason, screen, tag["code"] if tag else None,
             tag["name"] if tag else "", tag["location"] if tag else "", tag["at"] if tag else None, at, route))
        rid = cur.lastrowid
        row = c.execute("SELECT * FROM help_requests WHERE id=?", (rid,)).fetchone()
    return _row(row)


def _nfc_mode(c=None):
    from . import nfc_staff
    return nfc_staff.nfc_mode(c)


# v4.6.4: NFC 등록 담당에게만 가는 요청(route='nfc')은 관리자·호출판의 '열린 요청'에서 뺀다(해결 뒤 기록에는 남음)
NOT_NFC = " AND COALESCE(route,'')<>'nfc'"


def student_view(r, at=None):
    at = now() if at is None else at
    return {"id": r["id"], "status": r["status"], "reason": r["reason"], "reason_label": r["reason_label"],
            "created_at": r["created_at"], "going_at": r["going_at"], "resolved_at": r["resolved_at"]}


def for_student(st):
    """학생 화면용 현재 상태: 열린 요청(open/going) 또는 최근 해결(resolved), 없으면 None."""
    r = db.q1("SELECT * FROM help_requests WHERE student_id=? ORDER BY id DESC LIMIT 1", (st["id"],))
    if not r:
        return None
    at = now()
    if r["status"] == "resolved" and (not r["resolved_at"] or at - r["resolved_at"] > RESOLVED_SHOW_SEC):
        return None
    v = student_view(_row(r), at)
    if r["status"] == "resolved":
        v["cooldown_left"] = max(0, int(COOLDOWN_SEC - (at - (r["resolved_at"] or at))))
    return v


def set_status(rid, action):
    at = now()
    with db.tx() as c:
        r = c.execute("SELECT * FROM help_requests WHERE id=?", (rid,)).fetchone()
        if not r:
            raise HelpError("도움 요청을 찾을 수 없습니다.", 404)
        if action == "going":
            if r["status"] == "resolved":
                raise HelpError("이미 해결된 요청입니다.")
            if r["status"] == "open":
                c.execute("UPDATE help_requests SET status='going', going_at=? WHERE id=?", (at, rid))
        elif action == "resolve":
            if r["status"] != "resolved":
                c.execute("UPDATE help_requests SET status='resolved', resolved_at=? WHERE id=?", (at, rid))
        else:
            raise HelpError("알 수 없는 동작입니다.")
        db.log_admin("helpreq_" + action, f"#{rid} {r['name']}", c)
        row = c.execute("SELECT * FROM help_requests WHERE id=?", (rid,)).fetchone()
    return _row(row)


def admin_list(history_limit=50):
    open_ = [_row(r) for r in db.q("SELECT * FROM help_requests WHERE status IN ('open','going')" + NOT_NFC + " ORDER BY id ASC")]
    hist = [_row(r) for r in db.q("SELECT * FROM help_requests WHERE status='resolved' ORDER BY resolved_at DESC LIMIT ?",
                                  (history_limit,))]
    mx = db.q1("SELECT MAX(id) AS m FROM help_requests")["m"] or 0
    return {"open": open_, "history": hist, "open_count": len(open_), "latest_id": mx, "now": now()}


# ---------------------------------------------------------------- 라우트
def register(app, helpers):
    err, body = helpers["err"], helpers["body"]
    admin_required, student_required = helpers["admin_required"], helpers["student_required"]

    @app.route("/api/help_request", methods=["POST"])
    @student_required
    def api_help_request(st):
        b = body()
        try:
            r = create(st, b.get("reason"), b.get("screen"))
        except HelpError as e:
            return err(str(e), e.status, **e.extra)
        return jsonify({"ok": True, "message": "선생님께 알렸어요. 지금 있는 곳에서 기다려 주세요", "help": student_view(r)})

    @app.route("/api/admin/helpreq")
    @admin_required
    def api_admin_helpreq():
        d = admin_list(10 if request.args.get("brief") == "1" else 50)
        if request.args.get("brief") == "1":
            d["history"] = []
        return jsonify(dict(d, ok=True, reasons=[{"key": k, "label": v} for k, v in REASONS]))

    @app.route("/api/admin/helpreq/<int:rid>", methods=["POST"])
    @admin_required
    def api_admin_helpreq_set(rid):
        try:
            r = set_status(rid, str(body().get("action") or ""))
        except HelpError as e:
            return err(str(e), e.status)
        return jsonify({"ok": True, "request": r,
                        "message": "학생 화면에 '선생님이 오고 있어요'가 표시됩니다." if r["status"] == "going" else "해결로 표시했습니다."})
