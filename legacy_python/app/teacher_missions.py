"""v4.10.8 선생님이 확인하는 미션(코스튬 등): 학생 미션 지도에 보이고, 선생님이 관리자 화면에서 학생을 눌러 정해진 코인을 바로 준다.

- 미션 이름·그림·안내·코인은 teacher_missions 표(처음 값 app/seed/teacher_missions.json, 없는 것만 추가). 코드에 미션 이름 고정 없음.
- 지급 기록은 기존 선생님 지급과 같은 coin_ledger(kind='teacher') 한 줄, ref = mission:<미션 id>:<학생 id>:<차례>.
  → 학생 알림·코인 내역·랭킹·지급 취소(awards.cancel)·연습 기록 지우기가 모두 그대로 동작하고, 완료 여부도 이 줄에서만 읽는다.
- 한 학생은 미션마다 한 번만 받는다(취소하면 다시 줄 수 있음). 평소에는 실제 기록, 리허설 중에는 연습 기록만 본다.
- 미니게임이 아니므로 미션 수·완료율·전체 완료(play.progress)에는 들어가지 않는다(코스튬이 없는 학생도 전체 완료 가능).
"""
import json
import os
import time

from . import awards, db, practice, staff

SEED_FILE = os.path.join(os.path.dirname(__file__), "seed", "teacher_missions.json")
LIMITS = {"name": 30, "emoji": 8, "description": 80}

SCHEMA = """
CREATE TABLE IF NOT EXISTS teacher_missions (
  id TEXT PRIMARY KEY,
  emoji TEXT NOT NULL DEFAULT '🎄',
  name TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  coins INTEGER NOT NULL,
  active INTEGER NOT NULL DEFAULT 1,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at REAL NOT NULL
);
"""


def ensure():
    db.connect().executescript(SCHEMA)
    with open(SEED_FILE, encoding="utf-8") as f:
        seed = json.load(f)["missions"]
    with db.tx() as c:
        for i, m in enumerate(seed):   # 이미 있으면 관리자가 고친 값을 그대로 둔다
            c.execute("INSERT OR IGNORE INTO teacher_missions(id,emoji,name,description,coins,active,sort_order,created_at) VALUES(?,?,?,?,?,?,?,?)",
                      (m["id"], m["emoji"], m["name"], m["description"], m["coins"], 1 if m["active"] else 0, (i + 1) * 10, time.time()))


def _missions(active_only=False):
    return db.q("SELECT * FROM teacher_missions" + (" WHERE active=1" if active_only else "") + " ORDER BY sort_order, created_at")


def _given_sql(cols):
    return (f"SELECT {cols} FROM coin_ledger WHERE kind='teacher' AND cancelled=0 AND ref GLOB ?" + practice.and_real())


def for_student(student_id):
    """학생 미션 지도용(켜 둔 미션만)."""
    out = []
    for m in _missions(active_only=True):
        r = db.q1(_given_sql("delta") + " AND student_id=?", (f"mission:{m['id']}:*", student_id))
        out.append({"id": m["id"], "name": m["name"], "icon_emoji": m["emoji"], "description": m["description"],
                    "coins": r["delta"] if r else m["coins"], "done": bool(r)})
    return out


def admin_state():
    missions = []
    for m in _missions():
        given = {r["student_id"]: {"ledger_id": r["id"], "coins": r["delta"], "at": r["created_at"]}
                 for r in db.q(_given_sql("id, student_id, delta, created_at"), (f"mission:{m['id']}:*",))}
        missions.append({"id": m["id"], "emoji": m["emoji"], "name": m["name"], "description": m["description"],
                         "coins": m["coins"], "active": bool(m["active"]), "given": given})
    students = [dict(r) for r in db.q("SELECT id, name, grade FROM students WHERE disabled=0" + practice.real_students() + " ORDER BY name, id")]
    return {"missions": missions, "students": students, "limits": LIMITS, "word": staff.point_name(), "max_coins": awards.MAX_PER_AWARD}


def give(mission_id, student_id):
    """한 트랜잭션에서 이미 받았는지 확인하고 지급. 두 번 눌러도, 두 선생님이 함께 눌러도 한 번만."""
    with db.tx() as c:
        m = c.execute("SELECT * FROM teacher_missions WHERE id=?", (mission_id,)).fetchone()
        if not m or not m["active"]:
            raise ValueError("지금은 쉬는 미션이에요.")
        st = c.execute("SELECT name FROM students WHERE id=? AND disabled=0" + practice.real_students(), (student_id,)).fetchone()
        if not st:
            raise ValueError("학생을 찾을 수 없어요.")
        if c.execute(_given_sql("1") + " AND student_id=?", (f"mission:{mission_id}:*", student_id)).fetchone():
            return f"{st['name']} 학생은 이미 받았어요. 한 번만 줄 수 있어요."
        n = c.execute("SELECT COUNT(*) FROM coin_ledger WHERE student_id=? AND ref GLOB ?", (student_id, f"mission:{mission_id}:*")).fetchone()[0]
        c.execute("INSERT INTO coin_ledger(student_id,delta,stars,kind,ref,activity,memo,student_seen,created_at) VALUES(?,?,0,'teacher',?,?,'',0,?)",
                  (student_id, m["coins"], f"mission:{mission_id}:{student_id}:{n + 1}", m["name"], time.time()))
        c.execute("UPDATE students SET coins_earned=coins_earned+? WHERE id=?", (m["coins"], student_id))
        db.log_admin("teacher_mission_give", json.dumps({"mission": mission_id, "student_id": student_id, "coins": m["coins"]}, ensure_ascii=False), c)
    return f"{st['name']} 학생 +{m['coins']} {staff.point_name()} 지급 완료"


def save(mission_id, b):
    vals = {k: awards.clean(b.get(k), n) for k, n in LIMITS.items()}
    if not vals["name"]:
        raise ValueError("미션 이름을 넣어 주세요.")
    try:
        coins = int(b.get("coins"))
    except (TypeError, ValueError):
        raise ValueError(f"{staff.point_name()} 값은 숫자로 넣어 주세요.")
    if not 1 <= coins <= awards.MAX_PER_AWARD:
        raise ValueError(f"{staff.point_name()} 값은 1~{awards.MAX_PER_AWARD} 사이로 넣어 주세요.")
    with db.tx() as c:
        n = c.execute("UPDATE teacher_missions SET emoji=?, name=?, description=?, coins=?, active=? WHERE id=?",
                      (vals["emoji"] or "🎄", vals["name"], vals["description"], coins, 1 if b.get("active") else 0, mission_id)).rowcount
        if not n:
            raise ValueError("미션을 찾을 수 없어요.")
        db.log_admin("teacher_mission_save", json.dumps(dict(vals, id=mission_id, coins=coins, active=bool(b.get("active"))), ensure_ascii=False), c)


def register(app, helpers):
    from flask import jsonify
    err, body, admin_required = helpers["err"], helpers["body"], helpers["admin_required"]

    @app.route("/api/admin/teacher_missions")
    @admin_required
    def teacher_missions_state():
        return jsonify({"ok": True, **admin_state()})

    @app.route("/api/admin/teacher_missions/<mission_id>", methods=["POST"])
    @admin_required
    def teacher_missions_save(mission_id):
        try:
            save(mission_id, body())
        except ValueError as e:
            return err(str(e))
        return jsonify({"ok": True, "message": "미션을 저장했어요."})

    @app.route("/api/admin/teacher_missions/<mission_id>/give", methods=["POST"])
    @admin_required
    def teacher_missions_give(mission_id):
        try:
            return jsonify({"ok": True, "message": give(mission_id, int(body().get("student_id") or 0))})
        except (TypeError, ValueError) as e:
            return err(str(e))
