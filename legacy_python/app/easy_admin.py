"""v4.4.0 쉬운 관리 모드 (/admin/easy) — 기존 관리자 API 를 그대로 쓰는 큰 글씨 화면.

여기에는 화면(페이지)과 꼭 필요한 작은 기능만 둔다. 같은 일을 하는 기능을 따로 만들지 않는다.
- /admin/easy                쉬운 관리 모드 화면(관리자 로그인 필요, 없으면 큰 글씨 로그인 화면)
- /admin/easy/print          A4 한 장 사용 안내(인쇄용)
- GET/POST /api/admin/easy/config   쉬운 모드 설정(타일 순서·숨기기, 자주 쓰는 공지, 자동 로그아웃 시간, 시작 모드, 담당자)
- POST /api/admin/reauth     전문가 모드로 갈 때 관리자 비밀번호 한 번 더 확인(세션에 expert_ok 표시)
- GET /api/admin/easy/status  "오늘 현황" 숫자 카드(읽기만)
- GET /api/admin/easy/todo   "지금 확인할 일"(최대 3개) — 기존 호출·도움 요청·재고 데이터를 읽기만 한다.

시작 모드(settings.admin_start_mode, 기본 easy = 학원 PC): 큰 글씨 로그인 화면에서 로그인하면 이 값에 따라 쉬운/전문가 모드로 간다.
쉬운 모드로 들어간 세션은 /admin(전문가 모드)을 열 때 비밀번호를 한 번 더 받아야 한다.
"""
import json
import time

from flask import jsonify, redirect, session

from . import coinadj, db, security

TILES = [   # (키, 기본 그림, 기본 이름) — 순서·보이기는 설정(easy_tiles)
    ("students", "👦", "학생 찾기"),
    ("coins", "🪙", "코인 주기 · 빼기"),
    ("notice", "📢", "공지 올리기"),
    ("stations", "🎲", "보드게임 결과 · 줄 보기"),
    ("market", "🎅", "산타 마켓"),
    ("status", "📊", "오늘 현황"),
    ("missions", "🎖️", "미션 포인트 주기"),   # v4.10.8 선생님이 확인하는 미션(teacher_missions)
]
TILE_KEYS = [t[0] for t in TILES]
DEFAULT_QUICK = ["간식 시간이에요", "10분 뒤 행사가 끝나요", "모두 강당으로 모여 주세요"]
DEFAULT_GIVE = ["착한 행동 칭찬", "보드게임 참여", "선생님 도움"]
DEFAULTS = {
    "easy_give_reasons": DEFAULT_GIVE,
    "admin_start_mode": "easy",
    "easy_tiles": [{"key": k, "visible": True} for k in TILE_KEYS],
    "easy_quick_notices": DEFAULT_QUICK,
    "easy_logout_min": 120,
    "easy_contact_name": "",
    "easy_contact_phone": "",
}
_reauth_fail = {"count": 0, "until": 0}


def ensure():
    for k, v in DEFAULTS.items():
        if db.get_setting(k) is None:
            db.set_setting(k, v)


def _clean(s, n):
    s = "".join(ch if ch >= " " else " " for ch in str(s or "")).strip()
    return s[:n]


def config():
    tiles = db.get_setting("easy_tiles", None)
    seen, out = set(), []
    for t in tiles if isinstance(tiles, list) else []:
        k = t.get("key") if isinstance(t, dict) else None
        if k in TILE_KEYS and k not in seen:
            seen.add(k)
            out.append({"key": k, "visible": bool(t.get("visible", True))})
    for k in TILE_KEYS:
        if k not in seen:
            out.append({"key": k, "visible": True})
    names = {k: (e, n) for k, e, n in TILES}
    for t in out:
        t["emoji"], t["name"] = names[t["key"]]
    quick = db.get_setting("easy_quick_notices", None)
    quick = [q for q in (_clean(x, 60) for x in (quick if isinstance(quick, list) else DEFAULT_QUICK)) if q][:8]
    give = db.get_setting("easy_give_reasons", None)
    give = [g for g in (_clean(x, 30) for x in (give if isinstance(give, list) else DEFAULT_GIVE)) if g][:8]
    try:
        logout = max(10, min(12 * 60, int(db.get_setting("easy_logout_min", 120))))
    except (TypeError, ValueError):
        logout = 120
    mode = db.get_setting("admin_start_mode", "easy")
    return {"tiles": out, "quick_notices": quick, "give_reasons": give, "logout_min": logout, "start_mode": mode if mode in ("easy", "expert") else "easy",
            "contact_name": _clean(db.get_setting("easy_contact_name", ""), 30),
            "contact_phone": _clean(db.get_setting("easy_contact_phone", ""), 30),
            "event_name": db.get_setting("event_name", "")}


def save_config(b):
    with db.tx() as c:
        if "tiles" in b:
            tiles = b["tiles"]
            if not isinstance(tiles, list):
                raise ValueError("타일 목록 형식이 올바르지 않아요.")
            out = [{"key": t.get("key"), "visible": bool(t.get("visible", True))} for t in tiles
                   if isinstance(t, dict) and t.get("key") in TILE_KEYS]
            if not any(t["visible"] for t in out):
                raise ValueError("타일을 하나 이상 보이게 해 주세요.")
            db.set_setting("easy_tiles", out, c)
        if "quick_notices" in b:
            q = b["quick_notices"]
            if not isinstance(q, list):
                raise ValueError("자주 쓰는 공지 형식이 올바르지 않아요.")
            q = [x for x in (_clean(v, 60) for v in q) if x][:8]
            db.set_setting("easy_quick_notices", q, c)
        if "give_reasons" in b:
            g = b["give_reasons"]
            if not isinstance(g, list):
                raise ValueError("코인 주는 이유 형식이 올바르지 않아요.")
            db.set_setting("easy_give_reasons", [x for x in (_clean(v, 30) for v in g) if x][:8], c)
        if "logout_min" in b:
            try:
                v = int(b["logout_min"])
            except (TypeError, ValueError):
                raise ValueError("자동 로그아웃 시간은 분 단위 숫자로 넣어 주세요.")
            if not 10 <= v <= 720:
                raise ValueError("자동 로그아웃 시간은 10분 ~ 12시간(720분) 사이로 넣어 주세요.")
            db.set_setting("easy_logout_min", v, c)
        if "start_mode" in b:
            if b["start_mode"] not in ("easy", "expert"):
                raise ValueError("시작 모드는 쉬운 관리 모드 또는 전문가 모드예요.")
            db.set_setting("admin_start_mode", b["start_mode"], c)
        for k in ("contact_name", "contact_phone"):
            if k in b:
                db.set_setting("easy_" + k, _clean(b[k], 30), c)
        db.log_admin("easy_config", json.dumps({k: b[k] for k in b if k in ("tiles", "quick_notices", "give_reasons", "logout_min", "start_mode")},
                                               ensure_ascii=False)[:500], c)
    return config()


def _dur_text(m):
    h, mm = divmod(int(m), 60)
    return (f"{h}시간" if h else "") + (" " if h and mm else "") + (f"{mm}분" if mm else "")


def todo():
    """지금 확인할 일(최대 3개): 보드게임 선생님 호출 → 학생 도움 요청 → 산타 마켓 재고 부족."""
    out = []
    try:
        from . import stations
        for cl in stations.call_list("*"):
            if cl.get("status") in ("open", "acked") and cl.get("type") == "station":
                out.append({"icon": "🔔", "text": f"{cl['station_name']} 테이블에서 선생님을 불렀어요", "go": "stations"})
    except Exception:
        pass
    try:
        for r in db.q("SELECT h.id, s.name FROM help_requests h JOIN students s ON s.id=h.student_id WHERE h.status IN ('open') AND COALESCE(h.route,'')<>'nfc' ORDER BY h.id DESC LIMIT 3"):
            out.append({"icon": "🙋", "text": f"{r['name']} 학생이 도움을 요청했어요", "go": "expert_help"})
    except Exception:
        pass
    try:
        from . import market
        if market.enabled():
            for it in market.dashboard().get("low_stock", []):
                out.append({"icon": "⚠️", "text": f"{it['name']}이(가) {it['stock']}개 남았어요", "go": "market"})
    except Exception:
        pass
    return out[:3]


def status():
    """오늘 현황 숫자 카드(읽기만). 숫자는 모두 DB 에서 매번 센다."""
    from . import play, practice, santa
    t = play.time.time()
    rs, ar = practice.real_students(), practice.and_real()
    lt = time.localtime(t)
    start = time.mktime((lt.tm_year, lt.tm_mon, lt.tm_mday, 0, 0, 0, 0, 0, -1))
    c = db.connect()
    out = {
        "students": c.execute(f"SELECT COUNT(*) FROM students WHERE disabled=0{rs}").fetchone()[0],
        "online": c.execute(f"SELECT COUNT(*) FROM students WHERE disabled=0 AND last_seen>?{rs}", (t - 120,)).fetchone()[0],
        "missions_done": c.execute(f"SELECT COUNT(*) FROM completions WHERE completed=1 AND student_id IN (SELECT id FROM students WHERE 1=1{rs})").fetchone()[0],
        "coins_given": c.execute("SELECT COALESCE(SUM(delta),0) FROM coin_ledger WHERE delta>0 AND created_at>=? "
                                 f"AND kind IN ('game','bonus','teacher','duel','station','treasure','santa','market_give','market_give_undo'){ar}", (start,)).fetchone()[0],
        "matches_live": 0, "market_on": False, "market_payments": 0,
        "santa": santa.today_stats(t), "rehearsal": practice.rehearsing(),
    }
    try:
        out["matches_live"] = c.execute(f"SELECT COUNT(*) FROM station_matches WHERE status IN ('playing','result_wait'){ar}").fetchone()[0]
    except Exception:
        pass
    try:
        from . import market
        if market.enabled():
            out["market_on"] = True
            out["market_payments"] = market.dashboard()["today_payments"]
    except Exception:
        pass
    return out


def register(app, helpers):
    page, err, body = helpers["page"], helpers["err"], helpers["body"]
    admin_required, is_admin = helpers["admin_required"], helpers["is_admin"]
    ADMIN_DIR = helpers["ADMIN_DIR"]
    import os
    EASY_DIR = os.path.join(ADMIN_DIR, "easy")

    @app.route("/admin/easy")
    def easy_page():
        if not db.get_setting("admin_pw_hash") or not is_admin():
            return redirect("/admin")
        session["easy"] = True
        return page("easy.html", folder=EASY_DIR)

    @app.route("/admin/easy/print")
    def easy_print():
        if not is_admin():
            return redirect("/admin")
        cfg = config()
        return page("print.html", folder=EASY_DIR, contact_name=cfg["contact_name"] or "(담당자 이름을 전문가 모드에서 넣어 주세요)",
                    contact_phone=cfg["contact_phone"] or "-", logout_text=_dur_text(cfg["logout_min"]),
                    undo_text=_dur_text(max(1, coinadj.undo_sec() // 60)))

    @app.route("/api/admin/easy/config")
    @admin_required
    def easy_config_get():
        d = config()
        d["ok"] = True
        return jsonify(d)

    @app.route("/api/admin/easy/config", methods=["POST"])
    @admin_required
    def easy_config_set():
        try:
            d = save_config(body())
        except ValueError as e:
            return err(str(e))
        d["ok"] = True
        d["message"] = "쉬운 관리 모드 설정을 저장했습니다."
        return jsonify(d)

    @app.route("/api/admin/easy/todo")
    @admin_required
    def easy_todo():
        return jsonify({"ok": True, "items": todo()})

    @app.route("/api/admin/easy/status")
    @admin_required
    def easy_status():
        return jsonify({"ok": True, **status()})

    @app.route("/api/admin/reauth", methods=["POST"])
    @admin_required
    def admin_reauth():
        now = time.time()
        if _reauth_fail["until"] > now:
            return err("비밀번호를 여러 번 틀렸어요. 1분 뒤에 다시 해 주세요.", 429)
        pw = str(body().get("password") or "")
        if not security.check_secret(pw, db.get_setting("admin_pw_hash") or ""):
            _reauth_fail["count"] += 1
            if _reauth_fail["count"] >= 5:
                _reauth_fail.update(count=0, until=now + 60)
            return err("비밀번호가 맞지 않아요. 대문자/한글 입력 상태를 확인해 주세요", 401)
        _reauth_fail["count"] = 0
        session["expert_ok"] = True
        db.log_admin("expert_mode", "쉬운 관리 모드 → 전문가 모드(비밀번호 재확인)")
        return jsonify({"ok": True})
