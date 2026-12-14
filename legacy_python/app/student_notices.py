"""v4.1.9 학생 알림(공통 알림 상자 + 알림함).

- 알림 1건 = student_notices 1행. (student_id, ref) 가 UNIQUE 라서 같은 일(같은 지급·같은 교환·같은 경기 결과)에는
  알림이 한 번만 생긴다. 조회할 때마다 원본 기록(코인 내역·교환·공지·도움 요청·보물·현장 게임 결과·곧 차례 미리 알림)을
  훑어 아직 없는 알림만 INSERT OR IGNORE 로 만든다(원본을 바꾸지 않음, 학생 데이터 삭제 없음).
- 확인(ack): 화면에서 닫히거나 표시 시간이 끝나면 /api/notices/seen. 기존 확인 표시(orders.student_seen,
  coin_ledger.student_seen, station_queue.notice_seen)도 함께 켜서 예전 화면과 상태가 같다.
- 제외(계속 보여야 하는 것): 🔔 차례예요 호출, 경기 타이머, 오류·네트워크 안내, 고정 공지(띠) — 여기서 만들지 않는다.
- 설정: notice_toast_sec(3~30, 기본 10), notice_sound(학생 알림 소리 전체, 기본 켬). 학생 기기별 소리 끄기는 화면(localStorage).
- 설치·업데이트 시각(notices_since) 이전의 보물·도움·공지·현장 게임 결과는 알림으로 만들지 않는다(업데이트 직후 알림 폭탄 방지).
"""
import zlib

from flask import jsonify

from . import db

SCHEMA = """
CREATE TABLE IF NOT EXISTS student_notices (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  student_id INTEGER NOT NULL,
  kind TEXT NOT NULL,
  ref TEXT NOT NULL,
  icon TEXT NOT NULL DEFAULT '🔔',
  text TEXT NOT NULL,
  link TEXT NOT NULL DEFAULT '',
  created_at REAL NOT NULL,
  seen_at REAL,
  opened_at REAL,
  UNIQUE(student_id, ref)
);
CREATE INDEX IF NOT EXISTS ix_sn_student ON student_notices(student_id, id);
"""
DEFAULT_SEC = 10
LIST_MAX = 100

def now():
    # play 모듈의 시계를 함께 쓴다(테스트에서 시간을 앞당길 수 있게, stations.py 와 같은 방식).
    from . import play
    return play.time.time()


def ensure_schema():
    db.connect().executescript(SCHEMA)
    if db.get_setting("notices_since") is None:
        db.set_setting("notices_since", now())
    if db.get_setting("notice_toast_sec") is None:
        db.set_setting("notice_toast_sec", DEFAULT_SEC)
    if db.get_setting("notice_sound") is None:
        db.set_setting("notice_sound", True)


def toast_sec():
    try:
        v = int(db.get_setting("notice_toast_sec", DEFAULT_SEC))
    except (TypeError, ValueError):
        v = DEFAULT_SEC
    return max(3, min(30, v))


def _shop_on():
    from . import shopflag
    return shopflag.enabled()


def _candidates(c, st, since, t):
    """원본 기록에서 알림 후보 [(kind, ref, icon, text, link, at)] (읽기만)."""
    sid = st["id"]
    out = []
    # 선생님 선물·코인 대결(지급 1건 = 알림 1건)
    for r in c.execute("SELECT id, kind, delta, stars, activity, memo, created_at FROM coin_ledger WHERE student_id=? "
                       "AND kind IN ('teacher','duel') AND student_seen=0", (sid,)).fetchall():
        parts = []
        if r["delta"]:
            parts.append(f"코인 {'+' if r['delta'] > 0 else ''}{r['delta']}")
        if r["stars"]:
            parts.append(f"별 {'+' if r['stars'] > 0 else ''}{r['stars']}")
        memo = f" ({r['memo']})" if r["memo"] else ""
        if r["kind"] == "duel":
            icon = "⚔️"
            text = (f"코인 대결 승리! 코인 +{r['delta']}" if (r["delta"] or 0) > 0 else f"코인 대결에서 졌어요. 코인 {r['delta']} 다음엔 이길 수 있어요!") + memo
        elif (r["delta"] or 0) >= 0 and (r["stars"] or 0) >= 0:
            icon, text = "🎅", f"선생님 선물! '{r['activity'] or ''}' 활동 보상 " + " · ".join(parts) + memo
        else:
            icon, text = "📝", f"선생님이 '{r['activity'] or ''}' 활동 기록을 조정했어요: " + " · ".join(parts) + memo
        out.append(("award", f"ledger:{r['id']}", icon, text, "/me", r["created_at"] or t))
    # v4.3.1 관리자 코인 차감(알림 켬일 때만 student_seen=0 + notice_text)
    for r in c.execute("SELECT id, notice_text, created_at FROM coin_ledger WHERE student_id=? AND kind IN ('deduct','recover') "
                       "AND student_seen=0 AND notice_text IS NOT NULL", (sid,)).fetchall():
        out.append(("deduct", f"ledger:{r['id']}", "🪙", r["notice_text"], "/me", r["created_at"] or t))
    # 상품 교환 승인·거절(상점을 끈 동안에는 새 알림을 만들지 않음 — 지난 알림은 알림함에 남음)
    if _shop_on():
        for r in c.execute("SELECT o.id, o.status, o.reject_reason, o.decided_at, p.name FROM orders o JOIN products p ON p.id=o.product_id "
                           "WHERE o.student_id=? AND o.student_seen=0 AND o.status IN ('approved','rejected')", (sid,)).fetchall():
            if r["status"] == "approved":
                icon, text = "🎁", f"'{r['name']}' 교환이 승인됐어요! 선생님께 선물을 받으세요."
            else:
                icon, text = "📦", f"'{r['name']}' 교환이 거절됐어요. 코인은 차감되지 않았어요." + (f" ({r['reject_reason']})" if r["reject_reason"] else "")
            out.append(("order", f"order:{r['id']}:{r['status']}", icon, text, "/shop", r["decided_at"] or t))
    # 선생님 공지(v3.7): 시간이 정해진 공지만 팝업 1번. '내릴 때까지'(고정) 공지는 띠로만 계속 보인다.
    from . import announce
    a = announce.for_student(st)
    if a and not a.get("pinned") and (a.get("created_at") or t) >= since:
        out.append(("announce", f"ann:{a['id']}", "📢", a["text"], "", a.get("created_at") or t))
    # v4.5.0 산타 출동: 시작(전체 화면)·1분 전·끝 — 최근 15분 사건만
    from . import santa
    for ref, text, at in santa.notice_events(t, since=max(since, t - 15 * 60)):
        out.append(("santa" if ref.endswith(":start") else "santa_note", ref, "🎅", text, "", at))
    # 도움 요청 응답(선생님이 오고 계세요)
    for r in c.execute("SELECT id, going_at FROM help_requests WHERE student_id=? AND going_at IS NOT NULL AND going_at>=?",
                       (sid, since)).fetchall():
        out.append(("help", f"help:{r['id']}:going", "🏃", "선생님이 오고 계세요! 지금 있는 곳에서 기다려 주세요", "", r["going_at"]))
    # 숨은 보물 발견
    for r in c.execute("SELECT f.tag_code, f.coins, f.found_at, t.name FROM treasure_finds f LEFT JOIN tags t ON t.code=f.tag_code "
                       "WHERE f.student_id=? AND f.found_at>=?", (sid, since)).fetchall():
        text = f"보물 '{r['name'] or r['tag_code']}' 발견!" + (f" 코인 +{r['coins']}" if r["coins"] else "")
        out.append(("treasure", f"treasure:{r['tag_code']}", "💎", text, "/map", r["found_at"]))
    # 현장 게임 결과 저장(경기 1번 = 알림 1건)
    for r in c.execute("SELECT p.*, m.ended_at, s.id AS st_id, s.name AS st_name, s.emoji AS st_emoji "
                       "FROM station_participants p JOIN station_matches m ON m.id=p.match_id JOIN stations s ON s.id=m.station_id "
                       "WHERE p.student_id=? AND m.status='done' AND p.outcome IS NOT NULL AND m.ended_at>=?", (sid, since)).fetchall():
        o = r["outcome"]
        title = {"win": "🏆 승리!", "draw": "🤝 무승부!", "excluded": "이번 경기에서 제외되었어요"}.get(o, "다음엔 이길 수 있어요!")
        extra = f" +{r['coins']}코인" if r["coins"] else (" (연습 경기)" if r["practice"] else "")
        out.append(("station", f"station:{r['match_id']}", r["st_emoji"], f"{r['st_name']} 결과: {title}{extra}",
                    f"/station/{r['st_id']}", r["ended_at"]))
    # 곧 차례예요(미리 알림 1번 = 1건), 줄 안내(줄에서 빠졌어요 등)
    for r in c.execute("SELECT q.id, q.pre_text, q.pre_at, q.notice, q.notice_seen, q.updated_at, q.noshow_count, s.id AS st_id, s.name, s.emoji "
                       "FROM station_queue q JOIN stations s ON s.id=q.station_id WHERE q.student_id=? AND "
                       "((q.status='waiting' AND q.pre_text IS NOT NULL AND q.pre_at IS NOT NULL) OR (q.notice_seen=0 AND q.notice IS NOT NULL))",
                       (sid,)).fetchall():
        if r["pre_text"] and r["pre_at"]:
            out.append(("pre", f"pre:{r['id']}:{int(r['pre_at'])}", "🔔", f"{r['emoji']} {r['name']}: {r['pre_text']}",
                        f"/station/{r['st_id']}", r["pre_at"]))
        if r["notice"] and not r["notice_seen"]:
            out.append(("queue", f"queue:{r['id']}:{zlib.crc32(r['notice'].encode())}", r["emoji"], f"{r['name']}: {r['notice']}",
                        f"/station/{r['st_id']}", r["updated_at"]))
    return out


def sync(st):
    """원본 기록에서 아직 없는 알림만 만든다(멱등, UNIQUE(student_id, ref)). 새 알림이 없으면 쓰기 트랜잭션도 열지 않는다."""
    since = float(db.get_setting("notices_since", 0) or 0)
    t = now()
    c = db.connect()
    cand = _candidates(c, st, since, t)
    if not cand:
        return 0
    have = {r["ref"] for r in c.execute("SELECT ref FROM student_notices WHERE student_id=?", (st["id"],)).fetchall()}
    new = [x for x in cand if x[1] not in have]
    if not new:
        return 0
    new.sort(key=lambda x: x[5] or 0)
    with db.tx() as w:
        for kind, ref, icon, text, link, at in new:
            w.execute("INSERT OR IGNORE INTO student_notices(student_id,kind,ref,icon,text,link,created_at) VALUES(?,?,?,?,?,?,?)",
                      (st["id"], kind, ref, icon or "🔔", str(text)[:200], link, at or t))
    return len(new)


def listing(st, place=None):
    sync(st)
    rows = db.q("SELECT * FROM student_notices WHERE student_id=? ORDER BY id DESC LIMIT ?", (st["id"], LIST_MAX))
    shop = _shop_on()
    items = [{"id": r["id"], "kind": r["kind"], "icon": r["icon"], "text": r["text"],
              "link": (r["link"] if (shop or r["link"] != "/shop") else ""), "created_at": r["created_at"], "seen": r["seen_at"] is not None,
              "opened": r["opened_at"] is not None}
             for r in rows]
    badge = db.q1("SELECT COUNT(*) AS n FROM student_notices WHERE student_id=? AND opened_at IS NULL", (st["id"],))["n"]
    # v4.3.3 공지 표시 위치: 공지(announce) 팝업은 표시 위치가 꺼진 화면에서 띄우지 않는다(알림함에는 남음).
    from . import placement
    forced = {r["id"] for r in db.q("SELECT id FROM announcements WHERE force_all=1")} if any(i["kind"] == "announce" for i in items) else set()
    for i, r in zip(items, rows):
        if i["kind"] == "announce":
            try:
                i["force_all"] = int(r["ref"].split(":")[1]) in forced
            except (IndexError, ValueError):
                i["force_all"] = False
    return {"items": items, "badge": badge, "place": place, "place_on": placement.allowed(place) if place else True, "toast_sec": toast_sec(), "sound": bool(db.get_setting("notice_sound", True)),
            "server_now": now(), "santa": _santa_state()}


def _santa_state():
    from . import santa
    d = santa.public_state()
    d.pop("ok", None)
    return d


def mark_seen(st, ids):
    ids = [int(i) for i in ids if str(i).isdigit()][:200]
    if not ids:
        return 0
    t = now()
    with db.tx() as c:
        q = ",".join("?" * len(ids))
        rows = c.execute(f"SELECT * FROM student_notices WHERE student_id=? AND id IN ({q})", [st["id"]] + ids).fetchall()
        for r in rows:
            kind, _, rest = r["ref"].partition(":")
            if kind == "ledger":
                c.execute("UPDATE coin_ledger SET student_seen=1 WHERE id=? AND student_id=?", (int(rest), st["id"]))
            elif kind == "order":
                c.execute("UPDATE orders SET student_seen=1 WHERE id=? AND student_id=?", (int(rest.split(":")[0]), st["id"]))
            elif kind == "queue":
                c.execute("UPDATE station_queue SET notice_seen=1 WHERE id=? AND student_id=?", (int(rest.split(":")[0]), st["id"]))
        c.execute(f"UPDATE student_notices SET seen_at=? WHERE student_id=? AND seen_at IS NULL AND id IN ({q})", [t, st["id"]] + ids)
    return len(rows)


def mark_opened(st):
    """🔔 알림함을 열었다 = 빨간 배지 0 (알림 상자 표시 여부와 따로)."""
    with db.tx() as c:
        n = c.execute("UPDATE student_notices SET opened_at=? WHERE student_id=? AND opened_at IS NULL", (now(), st["id"])).rowcount
    return n


def register(app, helpers):
    student_required, body = helpers["student_required"], helpers["body"]

    @app.route("/api/notices")
    @student_required
    def notices_list(st):
        from flask import request
        d = listing(st, (request.args.get("place") or "")[:20] or None)
        d["ok"] = True
        return jsonify(d)

    @app.route("/api/notices/seen", methods=["POST"])
    @student_required
    def notices_seen(st):
        n = mark_seen(st, body().get("ids") or [])
        return jsonify({"ok": True, "seen": n})

    @app.route("/api/notices/opened", methods=["POST"])
    @student_required
    def notices_opened(st):
        return jsonify({"ok": True, "opened": mark_opened(st)})
