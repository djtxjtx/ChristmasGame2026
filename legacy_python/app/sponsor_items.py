"""v4.8.0 협찬 아이템 — 협찬 기업의 상품을 학생의 '게임 아이템'처럼.

- 관리자가 [🎁 협찬 아이템]에서 아이템을 만든다: 협찬사(sponsors 표) 연결, 이름·그림/이모지·설명·사용 방법·등급,
  미션 성공 시 나올 확률(%), 전체 수량, 학생 1명당 최대 개수, 사용 가능 여부. 코드에 협찬사·아이템 목록·문구 고정 없음.
- 학생이 얻는 방법: ① 미니게임 미션 성공 때 확률로 '아이템 획득'(한 번 성공에 최대 1개) ② 관리자가 직접 주기(전체·학년·이름).
- 학생 [🎒 아이템 가방]: 가진 아이템(등급 테두리 + 협찬사 로고) + 아이템 도감(아직 못 얻은 아이템은 그림자).
  [사용하기]를 누르면 사용 완료 화면(4자리 사용 번호·시각)이 나오고, 협찬 부스·선생님께 보여 주면 된다. 한 번만 사용.
- 아이템은 코인·별·랭킹·미션 수에 영향을 주지 않는다(별도 표). 학생 기록은 지우지 않는다(관리자 '사용 취소'는 사용 표시만 되돌림).
- 리허설(v4.5.0): student_items 는 practice.RECORD_TABLES 에 등록되어 연습 중 생긴 줄은 is_practice=1 이 되고 '연습 기록 지우기' 대상이 된다.
- [행사 종료] 뒤에는 미션 보상과 같이 아이템도 나오지 않는다(play.submit_result 가 보상 전에 돌려보냄). 이미 가진 아이템 사용은 가능.
- 표·열은 CREATE IF NOT EXISTS 만. 협찬 간판 자리 2곳(map_top, item_bag)은 promo_slots 에 없을 때만 추가.
"""
import random
import time

from . import db, promo

RARITY = {"common": "보통", "rare": "희귀", "epic": "영웅", "legendary": "전설"}
LIMITS = {"name": 30, "emoji": 8, "description": 120, "use_text": 60}
MAX_PCT = 100
MAX_TOTAL = 100000
MAX_PER_STUDENT = 99

SCHEMA = """
CREATE TABLE IF NOT EXISTS sponsor_items (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  sponsor_id INTEGER,
  name TEXT NOT NULL,
  emoji TEXT NOT NULL DEFAULT '🎁',
  description TEXT NOT NULL DEFAULT '',
  use_text TEXT NOT NULL DEFAULT '',
  image_key TEXT,
  rarity TEXT NOT NULL DEFAULT 'rare',
  drop_pct INTEGER NOT NULL DEFAULT 0,        -- 미션 성공 시 나올 확률(%) 0 = 나오지 않음(관리자가 주기만)
  total_limit INTEGER NOT NULL DEFAULT 0,     -- 전체 수량 0 = 제한 없음
  per_student INTEGER NOT NULL DEFAULT 1,
  usable INTEGER NOT NULL DEFAULT 1,
  show_locked INTEGER NOT NULL DEFAULT 1,     -- 아직 못 얻은 학생의 도감에 그림자로 보이기
  active INTEGER NOT NULL DEFAULT 0,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at REAL NOT NULL,
  updated_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS student_items (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  student_id INTEGER NOT NULL,
  item_id INTEGER NOT NULL,
  source TEXT NOT NULL,                       -- drop(미션 성공) | gift(관리자)
  ref TEXT NOT NULL DEFAULT '',
  got_at REAL NOT NULL,
  seen INTEGER NOT NULL DEFAULT 0,
  used_at REAL,
  use_code TEXT
);
CREATE INDEX IF NOT EXISTS ix_si_student ON student_items(student_id);
CREATE INDEX IF NOT EXISTS ix_si_item ON student_items(item_id);
"""

NEW_SLOTS = [
    ("map_top", "미션 지도 맨 위 협찬 간판 (가장 잘 보이는 자리)", 4),
    ("item_bag", "아이템 가방 화면 협찬 간판", 4),
]


def ensure_schema():
    conn = db.connect()
    conn.executescript(SCHEMA)
    with db.tx() as c:
        top = c.execute("SELECT COALESCE(MAX(sort_order), 0) FROM promo_slots").fetchone()[0]
        for i, (key, label, rot) in enumerate(NEW_SLOTS):
            c.execute("INSERT OR IGNORE INTO promo_slots(key,label,enabled,max_items,per_page,rotate_sec,sort_order) "
                      "VALUES(?,?,1,5,1,?,?)", (key, label, rot, top + 1 + i))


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


def clean_fields(b, partial=False):
    """관리자 입력 → 저장할 값. 잘못된 값은 ValueError(한국어 안내)."""
    f = {}
    if "name" in b or not partial:
        f["name"] = _clean(b.get("name"), "name")
        if not f["name"]:
            raise ValueError("아이템 이름을 입력해 주세요.")
    for k in ("emoji", "description", "use_text"):
        if k in b or not partial:
            f[k] = _clean(b.get(k), k)
    if "emoji" in f and not f["emoji"]:
        f["emoji"] = "🎁"
    if "rarity" in b or not partial:
        r = str(b.get("rarity") or "rare")
        if r not in RARITY:
            raise ValueError("등급을 골라 주세요.")
        f["rarity"] = r
    if "sponsor_id" in b or not partial:
        sid = b.get("sponsor_id")
        if sid in (None, "", 0, "0"):
            f["sponsor_id"] = None
        else:
            sid = _int(sid, 1, 10 ** 9, 0)
            if not db.q1("SELECT 1 FROM sponsors WHERE id=?", (sid,)):
                raise ValueError("협찬사를 찾을 수 없어요.")
            f["sponsor_id"] = sid
    nums = {"drop_pct": (0, MAX_PCT, 0), "total_limit": (0, MAX_TOTAL, 0), "per_student": (1, MAX_PER_STUDENT, 1),
            "sort_order": (-9999, 9999, 0)}
    for k, (lo, hi, d) in nums.items():
        if k in b or not partial:
            f[k] = _int(b.get(k), lo, hi, d)
    for k in ("usable", "show_locked", "active"):
        if k in b or not partial:
            v = b.get(k)
            f[k] = 1 if (v is True or str(v).lower() in ("1", "true", "on", "yes")) else 0
    return f


# ---------------------------------------------------------------- 표시용
def _sponsor_map():
    now = time.time()
    out = {}
    for s in db.q("SELECT * FROM sponsors"):
        vis = promo._visible_now(s, now)
        out[s["id"]] = {"name": s["name"], "logo": promo.logo_url(s["logo_key"], "s") if vis else None,
                        "visible": vis, "short_text": s["short_text"] if vis else ""}
    return out


def public_item(row, sponsors=None):
    sponsors = sponsors if sponsors is not None else _sponsor_map()
    sp = sponsors.get(row["sponsor_id"]) if row["sponsor_id"] else None
    return {
        "id": row["id"], "name": row["name"], "emoji": row["emoji"] or "🎁", "description": row["description"],
        "use_text": row["use_text"], "image": promo.logo_url(row["image_key"], "s"),
        "rarity": row["rarity"], "rarity_label": RARITY.get(row["rarity"], ""), "usable": bool(row["usable"]),
        "sponsor": ({"name": sp["name"], "logo": sp["logo"], "text": sp["short_text"]} if sp and sp["visible"] else None),
    }


def feature_on():
    return bool(db.q1("SELECT 1 FROM sponsor_items WHERE active=1 LIMIT 1"))


# ---------------------------------------------------------------- 지급
def _can_grant(c, item, student_id):
    if item["total_limit"] > 0:
        given = c.execute("SELECT COUNT(*) FROM student_items WHERE item_id=?", (item["id"],)).fetchone()[0]
        if given >= item["total_limit"]:
            return False
    mine = c.execute("SELECT COUNT(*) FROM student_items WHERE item_id=? AND student_id=?",
                     (item["id"], student_id)).fetchone()[0]
    return mine < max(1, item["per_student"])


def _grant(c, item, student_id, source, ref, now):
    if not _can_grant(c, item, student_id):
        return None
    cur = c.execute("INSERT INTO student_items(student_id,item_id,source,ref,got_at) VALUES(?,?,?,?,?)",
                    (student_id, item["id"], source, ref, now))
    return cur.lastrowid


_rng = random.SystemRandom()


def roll_drop(c, student_id, ref, now=None, rng=None):
    """미션 성공 1번 → 확률에 따라 아이템 최대 1개. 같은 트랜잭션(c) 안에서 호출된다. 반환: 학생 화면용 dict 또는 None."""
    rng = rng or _rng
    now = now or time.time()
    items = c.execute("SELECT * FROM sponsor_items WHERE active=1 AND drop_pct>0 ORDER BY sort_order, id").fetchall()
    if not items:
        return None
    items = list(items)
    rng.shuffle(items)
    for it in items:
        if rng.random() * 100 >= it["drop_pct"]:
            continue
        sid = _grant(c, it, student_id, "drop", ref, now)
        if sid:
            d = public_item(it)
            d["owned_id"] = sid
            return d
    return None


def admin_grant(item_id, target):
    """관리자 주기. target: {"all": true} | {"grades": [...]} | {"names": [...]} → (받은 수, 건너뜀 수, 못 찾은 이름)."""
    from . import practice
    item = db.q1("SELECT * FROM sponsor_items WHERE id=?", (item_id,))
    if not item:
        raise ValueError("아이템을 찾을 수 없어요.")
    real = " AND is_practice=0" if not practice.rehearsing() else ""
    missing = []
    if target.get("all"):
        rows = db.q("SELECT id FROM students WHERE disabled=0" + real)
    elif target.get("grades"):
        grades = [str(g) for g in target["grades"]][:20]
        rows = db.q(f"SELECT id FROM students WHERE disabled=0{real} AND grade IN ({','.join('?' * len(grades))})", grades) if grades else []
    else:
        names = [str(n).strip() for n in (target.get("names") or []) if str(n).strip()][:500]
        rows = []
        for n in names:
            r = db.q1("SELECT id FROM students WHERE name=? AND disabled=0", (n,))
            if r:
                rows.append(r)
            else:
                missing.append(n)
    if not rows and not missing:
        raise ValueError("받을 학생을 골라 주세요.")
    got = skipped = 0
    now = time.time()
    with db.tx() as c:
        item = c.execute("SELECT * FROM sponsor_items WHERE id=?", (item_id,)).fetchone()
        for r in rows:
            if _grant(c, item, r["id"], "gift", "admin", now):
                got += 1
            else:
                skipped += 1
        c.execute("INSERT INTO admin_log(at,action,detail) VALUES(?,?,?)",
                  (now, "item_grant", f"{item['name']} 주기: {got}명 받음, {skipped}명 건너뜀(한도)"))
    return got, skipped, missing


# ---------------------------------------------------------------- 학생
def student_view(student_id):
    sponsors = _sponsor_map()
    mine = db.q("SELECT si.*, i.name AS i_name FROM student_items si JOIN sponsor_items i ON i.id=si.item_id "
                "WHERE si.student_id=? ORDER BY si.got_at DESC, si.id DESC", (student_id,))
    items = {r["id"]: r for r in db.q("SELECT * FROM sponsor_items")}
    owned = []
    unseen = []
    for r in mine:
        it = items.get(r["item_id"])
        if not it:
            continue
        d = public_item(it, sponsors)
        d.update({"owned_id": r["id"], "got_at": r["got_at"], "used_at": r["used_at"], "use_code": r["use_code"] or "",
                  "source": r["source"]})
        owned.append(d)
        if not r["seen"]:
            unseen.append(d)
    have = {r["item_id"] for r in mine}
    book = []
    for it in sorted(items.values(), key=lambda x: (x["sort_order"], x["id"])):
        if not it["active"] and it["id"] not in have:
            continue
        if it["id"] not in have and not it["show_locked"]:
            continue
        d = public_item(it, sponsors)
        d["owned"] = it["id"] in have
        d["how"] = ("미션 성공 때 나올 수 있어요" if it["drop_pct"] > 0 else "선생님이 주시는 아이템이에요") if it["active"] else ""
        book.append(d)
    return {"enabled": feature_on() or bool(owned), "owned": owned, "unseen": unseen, "book": book}


def mark_seen(student_id, ids=None):
    with db.tx() as c:
        if ids:
            ids = [int(i) for i in ids if str(i).isdigit()][:200]
            if ids:
                c.execute(f"UPDATE student_items SET seen=1 WHERE student_id=? AND id IN ({','.join('?' * len(ids))})",
                          [student_id] + ids)
        else:
            c.execute("UPDATE student_items SET seen=1 WHERE student_id=?", (student_id,))


def use(student_id, owned_id):
    """한 번만 사용. 이미 쓴 아이템이면 그때의 사용 번호를 그대로 돌려준다(다시 눌러도 바뀌지 않음)."""
    now = time.time()
    with db.tx() as c:
        r = c.execute("SELECT si.*, i.usable, i.name FROM student_items si JOIN sponsor_items i ON i.id=si.item_id "
                      "WHERE si.id=? AND si.student_id=?", (owned_id, student_id)).fetchone()
        if not r:
            raise LookupError("내 아이템이 아니에요.")
        if not r["usable"]:
            raise ValueError("이 아이템은 모으기만 하는 아이템이에요.")
        if r["used_at"]:
            return {"used_at": r["used_at"], "use_code": r["use_code"], "already": True}
        code = f"{_rng.randrange(0, 10000):04d}"
        c.execute("UPDATE student_items SET used_at=?, use_code=?, seen=1 WHERE id=?", (now, code, owned_id))
    return {"used_at": now, "use_code": code, "already": False}


# ---------------------------------------------------------------- 관리자 조회
def admin_rows():
    sponsors = {s["id"]: s["name"] for s in db.q("SELECT id,name FROM sponsors")}
    stats = {r["item_id"]: r for r in db.q(
        "SELECT item_id, COUNT(*) AS given, COUNT(DISTINCT student_id) AS owners, SUM(CASE WHEN used_at IS NOT NULL THEN 1 ELSE 0 END) AS used "
        "FROM student_items GROUP BY item_id")}
    out = []
    for it in db.q("SELECT * FROM sponsor_items ORDER BY sort_order, id"):
        s = stats.get(it["id"])
        d = dict(it)
        d.update({"image": promo.logo_url(it["image_key"], "s"), "sponsor_name": sponsors.get(it["sponsor_id"], ""),
                  "rarity_label": RARITY.get(it["rarity"], ""), "given": s["given"] if s else 0,
                  "owners": s["owners"] if s else 0, "used": (s["used"] or 0) if s else 0})
        out.append(d)
    return out


def recent_uses(limit=200):
    return [dict(r) for r in db.q(
        "SELECT si.id, si.used_at, si.use_code, si.got_at, si.source, s.name AS student, s.grade, i.name AS item "
        "FROM student_items si JOIN students s ON s.id=si.student_id JOIN sponsor_items i ON i.id=si.item_id "
        "WHERE si.used_at IS NOT NULL ORDER BY si.used_at DESC LIMIT ?", (limit,))]


def undo_use(owned_id):
    with db.tx() as c:
        r = c.execute("SELECT si.*, s.name AS student, i.name AS item FROM student_items si JOIN students s ON s.id=si.student_id "
                      "JOIN sponsor_items i ON i.id=si.item_id WHERE si.id=?", (owned_id,)).fetchone()
        if not r or not r["used_at"]:
            raise ValueError("사용한 아이템이 아니에요.")
        c.execute("UPDATE student_items SET used_at=NULL, use_code=NULL WHERE id=?", (owned_id,))
        c.execute("INSERT INTO admin_log(at,action,detail) VALUES(?,?,?)",
                  (time.time(), "item_use_undo", f"{r['student']} · {r['item']} 사용 취소(번호 {r['use_code']})"))


# ---------------------------------------------------------------- 경로
def register(app, helpers):
    from flask import jsonify, redirect, request
    err, body = helpers["err"], helpers["body"]
    admin_required, student_required = helpers["admin_required"], helpers["student_required"]
    current_student, page = helpers["current_student"], helpers["page"]
    from . import config

    def upload_file(field):
        f = request.files.get(field)
        if not f:
            return None, None
        return f.read(config.MAX_UPLOAD_BYTES + 1), f.filename or ""

    @app.route("/bag")
    def bag_page():
        if not current_student():
            return redirect("/login?next=/bag")
        return page("bag.html")

    @app.route("/api/items")
    @student_required
    def api_items(st):
        return jsonify(dict(student_view(st["id"]), ok=True))

    @app.route("/api/items/seen", methods=["POST"])
    @student_required
    def api_items_seen(st):
        mark_seen(st["id"], (body().get("ids") or None))
        return jsonify({"ok": True})

    @app.route("/api/items/<int:owned_id>/use", methods=["POST"])
    @student_required
    def api_item_use(st, owned_id):
        try:
            r = use(st["id"], owned_id)
        except LookupError as e:
            return err(str(e), 404)
        except ValueError as e:
            return err(str(e))
        return jsonify(dict(r, ok=True))

    # ---- 관리자
    @app.route("/api/admin/sponsor_items")
    @admin_required
    def api_admin_items():
        return jsonify({"ok": True, "items": admin_rows(), "uses": recent_uses(),
                        "sponsors": [{"id": s["id"], "name": s["name"], "active": bool(s["active"]), "archived": bool(s["archived"]),
                                      "logo": promo.logo_url(s["logo_key"], "s")}
                                     for s in db.q("SELECT * FROM sponsors ORDER BY archived, sort_order, id")],
                        "rarity": RARITY, "limits": LIMITS,
                        "grades": [r["grade"] for r in db.q("SELECT DISTINCT grade FROM students ORDER BY grade")]})

    def _save(item_id=None):
        b = request.form.to_dict() if (request.files or request.form) else body()
        try:
            f = clean_fields(b, partial=item_id is not None)
        except ValueError as e:
            return err(str(e))
        data, fname = upload_file("image")
        if data is not None:
            try:
                key, _, _ = promo.process_image(data, fname)
            except promo.UploadError as e:
                return err(str(e))
            f["image_key"] = key
        if b.get("remove_image") in ("1", "true", True):
            f["image_key"] = None
        now = time.time()
        with db.tx() as c:
            if item_id is None:
                f.setdefault("image_key", None)
                cols = list(f.keys()) + ["created_at", "updated_at"]
                cur = c.execute(f"INSERT INTO sponsor_items({','.join(cols)}) VALUES({','.join('?' * len(cols))})",
                                list(f.values()) + [now, now])
                item_id = cur.lastrowid
                action = "item_add"
            else:
                if not c.execute("SELECT 1 FROM sponsor_items WHERE id=?", (item_id,)).fetchone():
                    return err("아이템을 찾을 수 없어요.", 404)
                if f:
                    c.execute(f"UPDATE sponsor_items SET {','.join(k + '=?' for k in f)}, updated_at=? WHERE id=?",
                              list(f.values()) + [now, item_id])
                action = "item_edit"
            name = c.execute("SELECT name FROM sponsor_items WHERE id=?", (item_id,)).fetchone()[0]
            c.execute("INSERT INTO admin_log(at,action,detail) VALUES(?,?,?)", (now, action, name))
        return jsonify({"ok": True, "id": item_id})

    @app.route("/api/admin/sponsor_items", methods=["POST"])
    @admin_required
    def api_admin_item_add():
        return _save(None)

    @app.route("/api/admin/sponsor_items/<int:item_id>", methods=["POST"])
    @admin_required
    def api_admin_item_edit(item_id):
        return _save(item_id)

    @app.route("/api/admin/sponsor_items/<int:item_id>/grant", methods=["POST"])
    @admin_required
    def api_admin_item_grant(item_id):
        b = body()
        try:
            got, skipped, missing = admin_grant(item_id, {"all": bool(b.get("all")), "grades": b.get("grades") or [],
                                                          "names": b.get("names") or []})
        except ValueError as e:
            return err(str(e))
        return jsonify({"ok": True, "got": got, "skipped": skipped, "missing": missing})

    @app.route("/api/admin/sponsor_items/uses/<int:owned_id>/undo", methods=["POST"])
    @admin_required
    def api_admin_item_undo(owned_id):
        try:
            undo_use(owned_id)
        except ValueError as e:
            return err(str(e))
        return jsonify({"ok": True})
