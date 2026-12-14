"""v3.7 전체 공지 (관리자 → 학생 휴대폰 상단 띠 · 교실 대형 화면).

- 공지: 글 60자 이내(일반 텍스트), 대상(전체 / 학년대 1개 — settings.rank_groups), 게시 시간(내릴 때까지 / 1분 / 5분),
  중요도(일반 / 중요 — 학생 휴대폰에서 지원되면 짧은 진동).
- 빠른 공지 문구는 데이터(settings.announce_quick, 기본값 app/seed/announce_quick.json) — 관리자가 고친다.
- 학생에게는 새 요청을 만들지 않는다. 이미 있는 주기 조회(지도·상점·랭킹·내 정보·게임 소개/일시정지/결과·교실 화면)의
  JSON 응답에 "xnotice" 를 덧붙여(after_request) 전달한다. 화면에서는 textContent 로만 출력한다.
- 게시 기록은 지우지 않는다([공지 내리기]는 cleared_at 만 기록).
"""
import json
import os
import re
import time

from flask import jsonify, request

from . import db, placement

TEXT_MAX = 60
QUICK_MAX = 8
DURATIONS = (0, 60, 300)          # 0 = 내릴 때까지
SETTING_QUICK = "announce_quick"
SEED_FILE = os.path.join(os.path.dirname(__file__), "seed", "announce_quick.json")

_clock = time.time   # 테스트에서 바꿔 끼울 수 있음

SCHEMA = """
CREATE TABLE IF NOT EXISTS announcements (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  text TEXT NOT NULL,
  target TEXT NOT NULL DEFAULT 'all',          -- all | 학년대 key (settings.rank_groups)
  target_name TEXT NOT NULL DEFAULT '전체',     -- 보낼 때의 학년대 이름(기록용)
  important INTEGER NOT NULL DEFAULT 0,
  duration_sec INTEGER NOT NULL DEFAULT 0,      -- 0 = 내릴 때까지
  created_at REAL NOT NULL,
  expires_at REAL,
  cleared_at REAL
);
CREATE INDEX IF NOT EXISTS idx_announcements_live ON announcements(cleared_at, expires_at);
"""


def now():
    return _clock()


def ensure_schema():
    db.connect().executescript(SCHEMA)
    # v4.3.3 "모든 화면에 강제 표시"(기본 끔) — 열 추가만(추가 전 자동 백업)
    db.ensure_columns([("announcements", "force_all", "force_all INTEGER NOT NULL DEFAULT 0")], "announce_force_v433")
    from . import placement
    placement.ensure()


def clean_text(s, limit=TEXT_MAX):
    """제어 문자 제거·한 줄 정리. (정리된 글, 너무 긴지). HTML 은 그대로 '글자'로 저장(화면은 textContent)."""
    s = "".join(ch if ch >= " " else " " for ch in str(s or ""))
    s = re.sub(r"\s+", " ", s).strip()
    return s[:limit], len(s) > limit


# ---------------------------------------------------------------- 빠른 공지 문구 (데이터)
def default_quick():
    try:
        with open(SEED_FILE, encoding="utf-8") as f:
            items = json.load(f).get("items") or []
    except (OSError, ValueError):
        items = []
    return [t for t in (clean_text(x)[0] for x in items) if t][:QUICK_MAX]


def quick_texts():
    v = db.get_setting(SETTING_QUICK, None)
    if not isinstance(v, list):
        return default_quick()
    return [t for t in (clean_text(x)[0] for x in v) if t][:QUICK_MAX]


def save_quick(texts):
    if not isinstance(texts, list):
        raise ValueError("형식이 올바르지 않습니다.")
    out = []
    for x in texts:
        t, cut = clean_text(x)
        if cut:
            raise ValueError(f"빠른 공지 문구는 {TEXT_MAX}자 이내로 써 주세요: {t[:20]}…")
        if t and t not in out:
            out.append(t)
    if len(out) > QUICK_MAX:
        raise ValueError(f"빠른 공지 문구는 {QUICK_MAX}개까지 저장할 수 있습니다.")
    db.set_setting(SETTING_QUICK, out)
    return out


# ---------------------------------------------------------------- 공지
def _bands():
    from . import rank_groups
    return rank_groups.get_groups()


def _row(r, at=None):
    at = now() if at is None else at
    live = r["cleared_at"] is None and (r["expires_at"] is None or r["expires_at"] > at)
    return {"id": r["id"], "text": r["text"], "target": r["target"], "target_name": r["target_name"],
            "important": bool(r["important"]), "duration_sec": r["duration_sec"], "force_all": bool(r["force_all"]), "created_at": r["created_at"],
            "expires_at": r["expires_at"], "cleared_at": r["cleared_at"], "live": live,
            "remaining_sec": (max(0, int(r["expires_at"] - at)) if live and r["expires_at"] else None)}


def send(text, target="all", duration=0, important=False, force_all=False):
    t, cut = clean_text(text)
    if not t:
        raise ValueError("공지 내용을 입력하세요.")
    if cut:
        raise ValueError(f"공지는 {TEXT_MAX}자 이내로 써 주세요.")
    try:
        duration = int(duration or 0)
    except (TypeError, ValueError):
        duration = -1
    if duration not in DURATIONS:
        raise ValueError("게시 시간은 내릴 때까지 / 1분 / 5분 중에서 고르세요.")
    target = str(target or "all")
    if target == "all":
        name = "전체"
    else:
        g = next((x for x in _bands() if x["key"] == target), None)
        if not g:
            raise ValueError("대상 학년대를 찾을 수 없습니다.")
        name = g["name"]
    at = now()
    with db.tx() as c:
        cur = c.execute("INSERT INTO announcements(text,target,target_name,important,duration_sec,created_at,expires_at,force_all) "
                        "VALUES(?,?,?,?,?,?,?,?)", (t, target, name, 1 if important else 0, duration, at, at + duration if duration else None,
                                                    1 if force_all else 0))
        aid = cur.lastrowid
        db.log_admin("announce", f"#{aid} [{name}] {t}" + (" (모든 화면 강제 표시)" if force_all else ""), c)
    return get(aid)


def get(aid):
    r = db.q1("SELECT * FROM announcements WHERE id=?", (aid,))
    return _row(r) if r else None


def clear(aid=None):
    """[공지 내리기]. aid 가 없으면 게시 중인 공지 모두. 기록은 남긴다. 내린 개수."""
    at = now()
    with db.tx() as c:
        if aid:
            n = c.execute("UPDATE announcements SET cleared_at=? WHERE id=? AND cleared_at IS NULL", (at, aid)).rowcount
        else:
            n = c.execute("UPDATE announcements SET cleared_at=? WHERE cleared_at IS NULL AND (expires_at IS NULL OR expires_at>?)",
                          (at, at)).rowcount
        db.log_admin("announce_clear", str(aid or "all"), c)
    return n


def live(forced_only=False):
    """게시 중인 공지. forced_only=True 면 '모든 화면에 강제 표시' 공지만(꺼진 화면에서 불필요한 조회를 줄임)."""
    at = now()
    rows = db.q("SELECT * FROM announcements WHERE cleared_at IS NULL AND (expires_at IS NULL OR expires_at>?) "
                + ("AND force_all=1 " if forced_only else "") + "ORDER BY id DESC LIMIT 20", (at,))
    return [_row(r, at) for r in rows]


def history(limit=50):
    at = now()
    return [_row(r, at) for r in db.q("SELECT * FROM announcements ORDER BY id DESC LIMIT ?", (limit,))]


def public(a):
    return {"id": a["id"], "text": a["text"], "important": a["important"], "target_name": a["target_name"],
            "target": a["target"], "created_at": a["created_at"],
            "pinned": not a.get("duration_sec"), "force_all": bool(a.get("force_all"))}   # v4.1.9: '내릴 때까지' 공지 = 고정(띠 유지), 시간 공지 = 알림 상자 1번


def for_student(st, rows=None):
    """학생에게 보일 공지 1개(가장 최근). 대상: 전체 또는 학생의 현재 학년이 속한 학년대."""
    rows = live() if rows is None else rows
    if not rows:
        return None
    band = None
    if any(a["target"] != "all" for a in rows):
        from . import rank_groups
        g = rank_groups.group_for_grade(st["grade"])
        band = g["key"] if g else None
    for a in rows:
        if a["target"] == "all" or (band and a["target"] == band):
            return public(a)
    return None


def for_board(forced_only=False):
    """교실 대형 화면: 게시 중인 공지(최근 3개, 대상 학년대 이름 포함)."""
    return [public(a) for a in live(forced_only)[:3]]


# ---------------------------------------------------------------- 라우트
def register(app, helpers):
    err, body, admin_required = helpers["err"], helpers["body"], helpers["admin_required"]

    @app.route("/api/admin/announce")
    @admin_required
    def api_admin_announce():
        return jsonify({"ok": True, "live": live(), "history": history(), "quick": quick_texts(), "max": TEXT_MAX,
                        "bands": [{"key": g["key"], "name": g["name"], "grades": g["grades"]} for g in _bands()],
                        "places": placement.listing(),
                        "durations": [{"sec": 0, "label": "내릴 때까지"}, {"sec": 60, "label": "1분"}, {"sec": 300, "label": "5분"}]})

    @app.route("/api/admin/announce", methods=["POST"])
    @admin_required
    def api_admin_announce_send():
        b = body()
        try:
            a = send(b.get("text"), b.get("target") or "all", b.get("duration") or 0, bool(b.get("important")), bool(b.get("force_all")))
        except ValueError as e:
            return err(str(e))
        return jsonify({"ok": True, "message": "공지를 보냈습니다.", "announcement": a})

    @app.route("/api/admin/announce/clear", methods=["POST"])
    @admin_required
    def api_admin_announce_clear():
        try:
            aid = int(body().get("id") or 0) or None
        except (TypeError, ValueError):
            aid = None
        n = clear(aid)
        return jsonify({"ok": True, "cleared": n, "message": "공지를 내렸습니다." if n else "게시 중인 공지가 없습니다."})

    @app.route("/api/admin/announce/places", methods=["POST"])
    @admin_required
    def api_admin_announce_places():
        from . import placement
        try:
            v = placement.save(body().get("places"))
        except ValueError as e:
            return err(str(e))
        with db.tx() as c:
            db.log_admin("notice_places", json.dumps(v, ensure_ascii=False), c)
        return jsonify({"ok": True, "places": placement.listing(), "message": "공지를 보여줄 화면을 저장했습니다."})

    @app.route("/api/notice/strip")
    def api_notice_strip():
        """v4.3.3 공지 띠가 따로 없는 화면(키오스크·산타 마켓 관리 화면)용: 표시 위치가 꺼져 있으면 강제 공지만."""
        from . import placement
        key = request.args.get("place") or ""
        on = placement.allowed(key)
        return jsonify({"ok": True, "on": on, "board": for_board(forced_only=not on)})

    @app.route("/api/admin/announce/quick", methods=["POST"])
    @admin_required
    def api_admin_announce_quick():
        try:
            q = save_quick(body().get("texts"))
        except ValueError as e:
            return err(str(e))
        with db.tx() as c:
            db.log_admin("announce_quick", str(len(q)), c)
        return jsonify({"ok": True, "quick": q, "message": "빠른 공지 문구를 저장했습니다."})
