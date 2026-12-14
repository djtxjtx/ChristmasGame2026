"""v3.7 숨은 보물 태그 (tags.kind = 'TREASURE').

- 태그 URL 형식은 그대로(/t/<코드>). 보물 이름·사용 여부는 tags.name / tags.active 를 쓰고,
  보물 전용 값(이모지·발견 문구·보너스 코인·선착순·힌트·인쇄 QR)은 treasures 표에 둔다. 코드에 보물 목록·문구 고정 없음.
- 보물은 미션이 아니다: completions·tag_visits 를 건드리지 않으므로 미션 수·완료율·전체 완료(play.progress)에 영향 없음.
- 지급은 한 트랜잭션(db.tx = BEGIN IMMEDIATE): 발견 기록(treasure_finds PRIMARY KEY(student_id, tag_code)) +
  선착순 확인 + coin_ledger(kind='treasure') + students.coins_earned / treasure_coins 증가.
  같은 학생이 다시 찍거나 네트워크 재전송이 와도 PRIMARY KEY 때문에 1회만 지급된다.
- 보너스 코인 0 이면 코인 지급·코인 기록 없이 '발견'만 기록한다(+0코인 표시 없음).
- [행사 종료] 뒤에는 발견도 기록하지 않고 코인도 주지 않는다(선착순 자리를 쓰지 않음).
  [행사 다시 진행]을 누르면 다시 찾을 수 있다.

랭킹 포함 설정(settings.treasure_in_ranking, 기본 True)
- 보물 코인은 항상 coins_earned 에 더해지고 따로 students.treasure_coins 에도 쌓인다.
  → 상점에서 쓸 수 있는 코인(coins_earned - coins_spent - 예약)은 설정과 무관하게 항상 보물 코인을 포함한다.
- 랭킹 점수 = coins_earned (켜짐) / coins_earned - treasure_coins (꺼짐).
  설정은 '이미 받은 보물 코인'까지 포함해 즉시·소급 적용된다(켜고 끌 때마다 같은 규칙으로 다시 계산, 데이터 변경 없음).
- 이미 확정된 최종 순위(final_results)는 [최종 순위 다시 계산] 때만 바뀐다.
"""
import time

from . import db

KIND = "TREASURE"
LIMITS = {"name": 30, "emoji": 8, "found_msg": 40, "hint": 60}
MAX_BONUS = 500
MAX_FIRST_COME = 10000
SETTING_RANK = "treasure_in_ranking"

MSG_ALREADY = "이미 찾은 보물이에요"
MSG_EXHAUSTED = "아쉽게도 보물이 모두 발견됐어요"
MSG_INACTIVE = "현재 운영하지 않는 미션입니다"
MSG_ENDED = "행사가 끝나서 보물 코인은 받을 수 없어요"

SCHEMA = """
CREATE TABLE IF NOT EXISTS treasures (
  tag_code TEXT PRIMARY KEY,
  emoji TEXT NOT NULL DEFAULT '🎁',
  found_msg TEXT NOT NULL DEFAULT '',
  bonus_coins INTEGER NOT NULL DEFAULT 0,
  first_come INTEGER NOT NULL DEFAULT 0,      -- 0 = 제한 없음
  hint TEXT NOT NULL DEFAULT '',
  show_hint INTEGER NOT NULL DEFAULT 0,       -- 지도에 힌트 표시
  print_qr INTEGER NOT NULL DEFAULT 0,        -- 안내 카드에 QR 포함(기본 NFC 전용)
  created_at REAL NOT NULL,
  updated_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS treasure_finds (
  student_id INTEGER NOT NULL,
  tag_code TEXT NOT NULL,
  coins INTEGER NOT NULL DEFAULT 0,
  found_at REAL NOT NULL,
  ledger_id INTEGER,
  PRIMARY KEY (student_id, tag_code)
);
CREATE INDEX IF NOT EXISTS ix_tf_tag ON treasure_finds(tag_code);
"""


def _now():
    return time.time()


def ensure_schema():
    """테이블·열 추가만(CREATE IF NOT EXISTS / ADD COLUMN). bootstrap.init_all 의 시작 백업 뒤에 호출된다."""
    conn = db.connect()
    conn.executescript(SCHEMA)
    cols = [r["name"] for r in conn.execute("PRAGMA table_info(students)")]
    if "treasure_coins" not in cols:
        conn.execute("ALTER TABLE students ADD COLUMN treasure_coins INTEGER NOT NULL DEFAULT 0")
    if db.get_setting(SETTING_RANK, "__missing__") == "__missing__":
        db.set_setting(SETTING_RANK, True)


# ---------------------------------------------------------------- 랭킹 점수
def in_ranking():
    return bool(db.get_setting(SETTING_RANK, True))


def score_sql():
    """랭킹 점수 SQL 식 (students 표 기준). 랭킹·순위·최종 순위 계산에서 coins_earned 대신 쓴다."""
    from . import practice   # v4.5.0: 평소 = 연습 중 얻은 코인 제외, 리허설 중 = 연습 코인만
    base = "coins_earned" if in_ranking() else "(coins_earned-treasure_coins)"
    return practice.score_wrap(base, exclude_treasure=not in_ranking())


def score_of(st):
    """학생 행(sqlite Row/dict) → 랭킹 점수."""
    try:   # v4.5.0: 연습 기록 반영(score_sql 과 같은 식)
        r = db.q1(f"SELECT {score_sql()} AS s FROM students WHERE id=?", (st["id"],))
        if r:
            return r["s"]
    except (IndexError, KeyError):
        pass
    earned = st["coins_earned"]
    if in_ranking():
        return earned
    try:
        return earned - (st["treasure_coins"] or 0)
    except (IndexError, KeyError):
        r = db.q1("SELECT treasure_coins FROM students WHERE id=?", (st["id"],))
        return earned - (r["treasure_coins"] if r else 0)


# ---------------------------------------------------------------- 입력 정리
def _clean(v, key):
    if v is None:
        return ""
    s = str(v).replace("\r", "").replace("\n", " ")
    s = "".join(ch for ch in s if ch >= " ").strip()
    return s[: LIMITS[key]]


def _int(v, lo, hi, default=0):
    try:
        return max(lo, min(hi, int(v)))
    except (TypeError, ValueError):
        return default


def config_of(code, conn=None):
    c = conn or db.connect()
    r = c.execute("SELECT * FROM treasures WHERE tag_code=?", (code,)).fetchone()
    if r:
        return dict(r)
    return {"tag_code": code, "emoji": "🎁", "found_msg": "", "bonus_coins": 0, "first_come": 0, "hint": "",
            "show_hint": 0, "print_qr": 0}


# ---------------------------------------------------------------- 발견·지급
def claim(student_id, code):
    """('found'|'already'|'exhausted'|'inactive'|'ended', info). 한 트랜잭션에서 확인·기록·지급."""
    from . import event_state
    with db.tx() as c:
        tag = c.execute("SELECT * FROM tags WHERE code=? AND kind=?", (code, KIND)).fetchone()
        if not tag or not tag["active"]:
            return "inactive", None
        cfg = config_of(code, c)
        info = {"code": code, "name": tag["name"], "emoji": cfg["emoji"] or "🎁", "found_msg": cfg["found_msg"] or "",
                "coins": 0}
        prev = c.execute("SELECT * FROM treasure_finds WHERE student_id=? AND tag_code=?", (student_id, code)).fetchone()
        if prev:
            info["coins"] = prev["coins"]
            info["found_at"] = prev["found_at"]
            return "already", info
        if event_state.is_ended():
            return "ended", info
        limit = int(cfg["first_come"] or 0)
        if limit > 0:
            n = c.execute("SELECT COUNT(*) FROM treasure_finds WHERE tag_code=?", (code,)).fetchone()[0]
            if n >= limit:
                return "exhausted", info
        coins = int(cfg["bonus_coins"] or 0)
        coins = coins if coins >= 1 else 0
        now = _now()
        c.execute("INSERT INTO treasure_finds(student_id,tag_code,coins,found_at) VALUES(?,?,?,?)",
                  (student_id, code, coins, now))
        if coins:
            cur = c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,memo,activity,created_at) "
                            "VALUES(?,?,'treasure',?,?,?,?)",
                            (student_id, coins, "treasure:" + code, "숨은 보물", tag["name"], now))
            c.execute("UPDATE treasure_finds SET ledger_id=? WHERE student_id=? AND tag_code=?", (cur.lastrowid, student_id, code))
            c.execute("UPDATE students SET coins_earned=coins_earned+?, treasure_coins=treasure_coins+? WHERE id=?",
                      (coins, coins, student_id))
        info["coins"] = coins
        info["found_at"] = now
        if coins:   # v4.5.0 산타 출동(대상 '보물 태그 보상'이 켜져 있을 때만, 기본 끔)
            from . import santa
            info["santa_bonus"] = santa.apply(c, "treasure", student_id, coins, "treasure:" + code, (now,), tag["name"])
    return "found", info


def _josa(word, pair):
    """받침 있으면 pair[0](을/은), 없으면 pair[1](를/는). 한글이 아니면 pair[0]."""
    ch = (word or "").strip()[-1:] or " "
    if "가" <= ch <= "힣":
        return pair[0] if (ord(ch) - 0xAC00) % 28 else pair[1]
    return pair[0]


def headline(name, coins):
    """축하 문구. 코인 0 이면 '+0코인'을 붙이지 않는다."""
    s = f"🎉 숨은 보물 '{name}'{_josa(name, '을를')} 찾았어요!"
    return s + (f" +{coins}코인" if coins and coins > 0 else "")


def student_summary(student_id):
    """지도용: 찾은 보물 수 / 운영 중(활성) 보물 수 + 힌트(표시 켠 보물만)."""
    rows = db.q("SELECT t.code, t.name, r.emoji, r.hint, r.show_hint, f.found_at FROM tags t "
                "LEFT JOIN treasures r ON r.tag_code=t.code "
                "LEFT JOIN treasure_finds f ON f.tag_code=t.code AND f.student_id=? "
                "WHERE t.kind=? AND t.active=1 ORDER BY t.code", (student_id, KIND))
    hints = []
    for r in rows:
        if r["show_hint"] and (r["hint"] or "").strip():
            found = r["found_at"] is not None
            hints.append({"emoji": r["emoji"] or "🎁", "hint": r["hint"], "found": found,
                          "name": r["name"] if found else ""})   # 찾기 전에는 이름을 알려 주지 않는다
    return {"total": len(rows), "found": sum(1 for r in rows if r["found_at"] is not None), "hints": hints}


# ---------------------------------------------------------------- 관리자
def admin_rows():
    out = []
    counts = {r["tag_code"]: r for r in db.q(
        "SELECT tag_code, COUNT(*) AS n, COALESCE(SUM(coins),0) AS coins FROM treasure_finds GROUP BY tag_code")}
    for t in db.q("SELECT * FROM tags WHERE kind=? ORDER BY code", (KIND,)):
        cfg = config_of(t["code"])
        cnt = counts.get(t["code"])
        found = cnt["n"] if cnt else 0
        limit = int(cfg["first_come"] or 0)
        out.append({"code": t["code"], "name": t["name"], "active": bool(t["active"]), "location": t["location"],
                    "emoji": cfg["emoji"], "found_msg": cfg["found_msg"], "bonus_coins": cfg["bonus_coins"],
                    "first_come": limit, "hint": cfg["hint"], "show_hint": bool(cfg["show_hint"]),
                    "print_qr": bool(cfg["print_qr"]), "found": found, "coins_paid": cnt["coins"] if cnt else 0,
                    "remaining": (max(0, limit - found) if limit > 0 else None),
                    "access_count": t["access_count"], "require_token": bool(t["require_token"])})
    return out


def dashboard_rows():
    return [{"code": r["code"], "name": r["name"], "emoji": r["emoji"], "active": r["active"], "found": r["found"],
             "first_come": r["first_come"], "remaining": r["remaining"], "bonus_coins": r["bonus_coins"]}
            for r in admin_rows()]


def _fields(b, cfg):
    out = {}
    if "emoji" in b:
        out["emoji"] = _clean(b["emoji"], "emoji") or "🎁"
    if "found_msg" in b:
        out["found_msg"] = _clean(b["found_msg"], "found_msg")
    if "bonus_coins" in b:
        out["bonus_coins"] = _int(b["bonus_coins"], 0, MAX_BONUS)
    if "first_come" in b:
        out["first_come"] = _int(b["first_come"], 0, MAX_FIRST_COME)
    if "hint" in b:
        out["hint"] = _clean(b["hint"], "hint")
    for k in ("show_hint", "print_qr"):
        if k in b:
            out[k] = 1 if b[k] else 0
    return out


def _too_long(b):
    for k in ("found_msg", "hint", "name", "emoji"):
        if k in b and b[k] is not None and len(str(b[k]).strip()) > LIMITS[k]:
            return {"found_msg": f"발견 문구는 {LIMITS['found_msg']}자 이하로 입력해 주세요.",
                    "hint": f"힌트는 {LIMITS['hint']}자 이하로 입력해 주세요.",
                    "name": f"보물 이름은 {LIMITS['name']}자 이하로 입력해 주세요.",
                    "emoji": "이모지는 짧게 입력해 주세요."}[k]
    return None


def save(code, b, create=False):
    """보물 태그 만들기/수정. (ok, 메시지)"""
    import re
    import secrets
    msg = _too_long(b)
    if msg:
        return False, msg
    code = str(code or "").strip().upper()
    if not re.match(r"^[A-Z0-9_\-]{1,24}$", code):
        return False, "태그 관리 코드는 영문 대문자·숫자·_·- 1~24자입니다 (예: GIFT01)."
    now = _now()
    with db.tx() as c:
        t = c.execute("SELECT * FROM tags WHERE code=?", (code,)).fetchone()
        if create:
            name = _clean(b.get("name"), "name") or code
            if t and t["kind"] != "NEW":
                return False, "이미 있는 태그 코드입니다."
            if t:   # 관리자 휴대폰으로 만든 미지정(NEW) 카드 → 보물로 지정 (카드 재기록 불필요)
                c.execute("UPDATE tags SET kind=?, name=?, game_id=NULL WHERE code=?", (KIND, name, code))
            else:
                c.execute("INSERT INTO tags(code,name,kind,location,active,token,created_at) VALUES(?,?,?,?,1,?,?)",
                          (code, name, KIND, _clean(b.get("location"), "name"), secrets.token_urlsafe(6), now))
        elif not t or t["kind"] != KIND:
            return False, "보물 태그를 찾을 수 없습니다."
        cfg = config_of(code, c)
        f = _fields(b, cfg)
        if not c.execute("SELECT 1 FROM treasures WHERE tag_code=?", (code,)).fetchone():
            c.execute("INSERT INTO treasures(tag_code,created_at,updated_at) VALUES(?,?,?)", (code, now, now))
        if f:
            c.execute(f"UPDATE treasures SET {','.join(k + '=?' for k in f)}, updated_at=? WHERE tag_code=?",
                      list(f.values()) + [now, code])
        tsets = {}
        if not create and "name" in b:
            tsets["name"] = _clean(b["name"], "name") or code
        if not create and "location" in b:
            tsets["location"] = _clean(b["location"], "name")
        if "active" in b:
            tsets["active"] = 1 if b["active"] else 0
        if tsets:
            c.execute(f"UPDATE tags SET {','.join(k + '=?' for k in tsets)} WHERE code=?", list(tsets.values()) + [code])
        db.log_admin("treasure_create" if create else "treasure_update", f"{code}: {dict(f, **tsets)}", c)
    return True, ("보물 태그를 만들었습니다." if create else "저장했습니다.")


def set_in_ranking(on):
    with db.tx() as c:
        db.set_setting(SETTING_RANK, bool(on), c)
        db.log_admin("treasure_in_ranking", "on" if on else "off", c)


def print_parts(t, qr_global):
    """인쇄 카드용 (제목, 안내 문구, QR 포함 여부, 표시 띠). 기본은 NFC 전용(QR 없음), 보물별로 QR 선택."""
    cfg = config_of(t["code"])
    title = (cfg["emoji"] or "🎁") + " " + t["name"]
    sub = "숨은 보물! 여기에 스마트폰을 대 보세요"
    return title, sub, bool(qr_global and cfg["print_qr"]), "🎁 보물 태그"


# ---------------------------------------------------------------- 태그 접속 처리 (server.tag_entry 에서 호출)
def handle_scan(tag, st, admin, nxt, message_page):
    from flask import redirect
    if admin and not st:   # 관리자 휴대폰: 카드 확인만(지급 없음)
        cfg = config_of(tag["code"])
        return message_page("✅ 카드 확인: " + tag["code"],
                            "연결: 숨은 보물 " + (cfg["emoji"] or "🎁") + " " + tag["name"] +
                            ". 학생 휴대폰으로 찍으면 보물 발견 화면이 열려요. 설정은 관리자 컴퓨터 > NFC 태그 관리 > 숨은 보물에서 해요.",
                            link="/teacher?tab=cards", link_text="카드 등록 화면으로")
    if not st:
        return redirect("/login?next=" + nxt)
    status, info = claim(st["id"], tag["code"])
    if status == "found":
        return redirect("/treasure/" + tag["code"] + "?new=1")
    if status == "already":
        return redirect("/treasure/" + tag["code"])
    if status == "exhausted":
        return message_page(MSG_EXHAUSTED, "다른 숨은 보물도 찾아보세요!")
    if status == "ended":
        from . import shopflag   # v4.1.10: 상점 끔이면 상점 안내 없이 지도로
        if shopflag.enabled():
            return message_page(MSG_ENDED, shopflag.text("treasure_ended_sub"), link="/shop", link_text="선물 상점 가기")
        return message_page(MSG_ENDED, shopflag.text("treasure_ended_sub"))
    return message_page(MSG_INACTIVE, "다른 미션 태그를 찾아보세요!")


# ---------------------------------------------------------------- 라우트
def register(app, helpers):
    from flask import jsonify, redirect, request
    err, body = helpers["err"], helpers["body"]
    admin_required, student_required = helpers["admin_required"], helpers["student_required"]
    current_student, page, message_page = helpers["current_student"], helpers["page"], helpers["message_page"]

    @app.route("/treasure/<code>")
    def treasure_page(code):
        st = current_student()
        code = (code or "").upper()
        if not st:
            return redirect("/login?next=/t/" + code if code.replace("_", "").replace("-", "").isalnum() else "/login")
        tag = db.q1("SELECT * FROM tags WHERE code=? AND kind=?", (code, KIND))
        f = db.q1("SELECT * FROM treasure_finds WHERE student_id=? AND tag_code=?", (st["id"], code)) if tag else None
        if not tag or not f:
            return message_page("아직 찾지 못한 보물이에요", "숨은 보물 태그를 찾아 스마트폰을 대 보세요!")
        cfg = config_of(code)
        fresh = request.args.get("new") == "1"
        summ = student_summary(st["id"])
        return page("treasure.html", emoji=cfg["emoji"] or "🎁",
                    title=headline(tag["name"], f["coins"]) if fresh else MSG_ALREADY,
                    sub=(cfg["found_msg"] or "") if fresh else f"숨은 보물 '{tag['name']}'{_josa(tag['name'], '은는')} 이미 찾았어요. 다른 보물도 찾아보세요!",
                    note=cfg["found_msg"] if (not fresh and cfg["found_msg"]) else "",
                    progress=(f"찾은 보물 {summ['found']}/{summ['total']}" if summ["total"] else ""),
                    state="new" if fresh else "already")

    @app.route("/api/treasures/summary")
    @student_required
    def api_treasure_summary(st):
        return jsonify(dict(student_summary(st["id"]), ok=True))

    @app.route("/api/admin/treasures")
    @admin_required
    def api_admin_treasures():
        return jsonify({"ok": True, "treasures": admin_rows(), "in_ranking": in_ranking(),
                        "limits": {"found_msg": LIMITS["found_msg"], "hint": LIMITS["hint"], "name": LIMITS["name"],
                                   "max_bonus": MAX_BONUS},
                        "token_in_url": bool(db.get_setting("tag_token_in_url", False)),
                        "qr_enabled": bool(db.get_setting("qr_enabled", True)),
                        "new_cards": [r["code"] for r in db.q("SELECT code FROM tags WHERE kind='NEW' ORDER BY code")]})

    @app.route("/api/admin/treasures", methods=["POST"])
    @admin_required
    def api_admin_treasure_create():
        b = body()
        ok, msg = save(b.get("code"), b, create=True)
        return jsonify({"ok": True, "message": msg}) if ok else err(msg)

    @app.route("/api/admin/treasures/settings", methods=["POST"])
    @admin_required
    def api_admin_treasure_settings():
        b = body()
        if "in_ranking" in b:
            set_in_ranking(bool(b["in_ranking"]))
        return jsonify({"ok": True, "in_ranking": in_ranking(),
                        "message": "저장했습니다. 랭킹 점수가 바로 다시 계산됩니다(이미 받은 보물 코인 포함). 확정된 최종 순위는 [최종 순위 다시 계산] 때만 바뀝니다."})

    @app.route("/api/admin/treasures/<code>", methods=["POST"])
    @admin_required
    def api_admin_treasure_update(code):
        ok, msg = save(code, body(), create=False)
        return jsonify({"ok": True, "message": msg}) if ok else err(msg)
