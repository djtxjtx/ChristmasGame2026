"""v4.10.0 현장 게임 관리자 화면(/manage/<현장 게임 id>)과 '태그를 찍으면 바로 참가'.

- 대상: stations.auto_match 가 켜진 현장 게임(데이터). 게임 이름·개수는 코드에 없다.
- 학생이 태그를 찍으면 버튼 없이 바로 참가한다. 최대 인원이 2명이면 찍은 순서대로 2명씩 한 팀, 1명이면 혼자 바로 진행.
  v4.10.6 다른 게임에서 짝·차례를 기다리던 중이면 그곳을 나와 이 게임으로 옮긴다. 다른 게임의 결과가 아직 안 들어갔어도 바로 참가한다.
  자리(세트 수)가 다 찼으면 줄을 선다. 참가·줄·보상 규칙은 app/stations.py 의 것을 그대로 쓴다.
- 관리자 화면: 진행 중인 팀(학생)마다 승·패를 골라 저장, 최근 5경기는 승·패를 다시 골라 고칠 수 있다(포인트·별 차이도 함께 바로잡음).
  v4.10.10 stations.win_points_max 가 1 이상인 게임은 승리 포인트를 선생님이 직접 넣는다(한 판에 그 값까지).
- 볼 수 있는 사람: 관리자 로그인 또는 그 게임을 맡은 담당 선생님(/staff 로그인). 모든 POST 는 X-CG 헤더 필요.
"""
import os

from flask import jsonify, redirect, request

from . import config, db, netinfo, practice, santa, shop, staff, stations
from .stations import StationError

RECENT = 5
STATIC_STAFF = os.path.join(config.STATIC_DIR, "staff")


# ---------------------------------------------------------------- 태그를 찍으면 바로 참가
def scan_join(st, sid):
    """반환 'joined' | 'queued' | None(자동 참가 안 함 → 학생 화면이 이유와 버튼을 보여 준다)."""
    s = stations.station_row(sid)
    if not s or not s["auto_match"]:
        return None
    try:
        try:
            return "joined" if stations.join(st, sid, confirm=True).get("joined") else None
        except StationError as e:
            if not e.extra.get("queue_instead"):
                raise
            return "queued" if stations.queue_join(st, sid, confirm=True).get("queued") else None
    except StationError:   # 멈춤·행사 종료 등
        return None


# ---------------------------------------------------------------- 관리자 화면 데이터
def _versus(s):
    return stations.eff_max(s) >= 2


def _recent_rows(c, sid):
    return c.execute("SELECT * FROM station_matches WHERE station_id=? AND status='done'" + practice.and_real() +
                     " ORDER BY ended_at DESC, id DESC LIMIT ?", (sid, RECENT)).fetchall()


def _people(ps):
    return [{"student_id": p["student_id"], "name": p["name"], "grade": p["grade"], "outcome": p["outcome"], "coins": p["coins"]} for p in ps]


def view(sid):
    stations.tick_one(sid)
    t = stations.now()
    c = db.connect()
    s = stations.station_row(sid, c)
    if not s or s["archived"]:
        raise StationError("현장 게임을 찾을 수 없어요.", 404)
    playing, waiting = [], []
    for m in stations._open_matches(c, sid):
        ps = stations._participants(c, m["id"])
        item = {"match_id": m["id"], "set_no": m["set_no"], "people": _people(p for p in ps if p["status"] == "arrived"),
                "coming": [p["name"] for p in ps if p["status"] == "called"]}
        if m["status"] == "gather":
            waiting.append(item)
            continue
        item["can_save"] = len(item["people"]) >= s["min_players"]
        item["minutes"] = int((t - (m["started_at"] or t)) // 60)
        item["called"] = bool(c.execute("SELECT 1 FROM station_calls WHERE match_id=? AND status<>'resolved'", (m["id"],)).fetchone())
        ti = stations.timer_info(m, s, t)   # 시간을 재는 게임만: none(아직) | running(재는 중) | ended(끝)
        item["timer"] = ti["state"] if ti and ti["enabled"] else None
        playing.append(item)
    recent = [{"match_id": m["id"], "ended_at": m["ended_at"], "people": _people(stations._participants(c, m["id"], ("arrived",)))}
              for m in _recent_rows(c, sid)]
    queue = [stations._student(c, q["student_id"])["name"] for q in stations._queue(c, s)]
    return {"station": {"id": s["id"], "name": s["name"], "emoji": s["emoji"], "subtitle": s["subtitle"], "active": bool(s["active"]),
                        "paused": bool(s["paused"]), "versus": _versus(s), "coins_win": stations.reward_coins(s, "win"),
                        "coins_lose": stations.reward_coins(s, "lose"), "win_points_max": s["win_points_max"]},
            "playing": playing, "waiting": waiting, "queue": queue, "recent": recent, "server_now": t,
            "point_name": staff.point_name(), "rehearsal": practice.rehearsing()}


# ---------------------------------------------------------------- 저장·고치기
def _pair_check(outs):
    if len(outs) == 2 and set(outs) != {"win", "lose"}:
        raise StationError("두 명 중 이긴 학생과 진 학생을 한 명씩 골라 주세요.")


def _match_of(sid, mid):
    try:
        m = db.q1("SELECT * FROM station_matches WHERE id=?", (int(mid),))
    except (TypeError, ValueError):
        m = None
    if not m or m["station_id"] != sid:
        raise StationError("경기를 찾을 수 없어요.", 404)
    return m


def _outcomes(v):
    if not isinstance(v, dict):
        raise StationError("결과를 골라 주세요.")
    return {str(k): o for k, o in v.items()}


def save(sid, mid, outcomes, by, points=None):
    m = _match_of(sid, mid)
    outs = _outcomes(outcomes)
    _pair_check(list(outs.values()))
    r = stations.save_result(m["id"], {"outcomes": outs, "points": points, "confirmed": True}, by)
    if r.get("duplicate"):
        raise StationError("다른 화면에서 이미 결과를 저장했어요. 아래 최근 기록에서 고칠 수 있어요.", 409)
    return r


def _best_stars(c, sid, student_id):
    return c.execute("SELECT COALESCE(MAX(p.stars),0) FROM station_participants p JOIN station_matches m ON m.id=p.match_id "
                     "WHERE m.station_id=? AND p.student_id=? AND m.status='done'", (sid, student_id)).fetchone()[0]


def change(sid, mid, outcomes, by, points=None):
    """최근 5경기의 승·패를 다시 고른다. 받은 포인트·산타 보너스·별을 새 결과에 맞춘다(한 트랜잭션).
    포인트를 이미 써서 돌려받을 수 없으면 아무것도 바꾸지 않는다."""
    want = _outcomes(outcomes)
    points = points if isinstance(points, dict) else {}
    t = stations.now()
    with db.tx() as c:
        m = _match_of(sid, mid)
        if m["id"] not in [r["id"] for r in _recent_rows(c, sid)]:
            raise StationError(f"최근 {RECENT}경기만 고칠 수 있어요.", 409)
        s = stations.station_row(sid, c)
        parts = stations._participants(c, m["id"], ("arrived",))
        final = {}
        for p in parts:
            o = p["outcome"] if p["outcome"] == "excluded" else want.get(str(p["student_id"]), p["outcome"])
            if o not in ("win", "lose", "excluded"):
                raise StationError("승리 또는 패배를 골라 주세요.")
            final[p["student_id"]] = o
        _pair_check([o for o in final.values() if o != "excluded"])
        run = santa.run_for(c, "station", (m["started_at"], m["ended_at"]))
        prefix = f"station:{m['id']}:"
        plan, short = [], []
        for p in parts:
            o, uid = final[p["student_id"]], p["student_id"]
            given = points.get(str(uid)) if o == "win" and s["win_points_max"] else None
            if o == p["outcome"] and given is None:
                continue
            coins = stations.reward_for(s, o, given) if p["rewarded"] else 0
            if o == p["outcome"] and coins == p["coins"]:
                continue
            old_bonus = santa.bonus_pending(c, uid, prefix)
            bonus = santa.bonus_of(coins, run["mult"]) if (old_bonus and run) else 0
            diff = coins + bonus - p["coins"] - old_bonus
            st = stations._student(c, uid)
            left = st["coins_earned"] - st["coins_spent"] - shop.reserved_coins(c, uid)
            if diff < 0 and left < -diff:
                short.append(f"{p['name']}(남은 {left}, 돌려받을 {-diff})")
            plan.append((p, o, coins, old_bonus))
        if short:
            raise StationError(f"이미 {staff.point_name()}를 써서 돌려받을 수 없어 고치지 않았어요: " + ", ".join(short), 409, short=True)
        if not plan:
            return {"changed": 0}
        for p, o, coins, old_bonus in plan:
            uid = p["student_id"]
            n = c.execute("SELECT COUNT(*) FROM coin_ledger WHERE student_id=? AND ref LIKE ?", (uid, f"station_edit:{sid}:{m['id']}:%")).fetchone()[0]
            before = _best_stars(c, sid, uid)
            stars = s["stars_" + o] if (p["rewarded"] or p["practice"]) else 0   # 행사 종료 뒤 결과(보상 없음)는 별도 없음
            c.execute("UPDATE station_participants SET outcome=?, coins=?, stars=?, rank_up_json=NULL, result_seen=0 WHERE match_id=? AND student_id=?",
                      (o, coins, stars, m["id"], uid))
            star_diff = _best_stars(c, sid, uid) - before
            diff = coins - p["coins"]
            c.execute("UPDATE station_participants SET star_gain=star_gain+? WHERE match_id=? AND student_id=?", (star_diff, m["id"], uid))
            c.execute("UPDATE students SET coins_earned=coins_earned+?, stars=MAX(0, stars+?) WHERE id=?", (diff, star_diff, uid))
            c.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,memo,stars,activity,created_at) VALUES(?,?,'admin',?,?,?,?,?)",
                      (uid, diff, f"station_edit:{sid}:{m['id']}:{n + 1}",
                       f"현장 게임 결과 고침({stations.OUTCOME_LABEL.get(p['outcome'], '-')}→{stations.OUTCOME_LABEL[o]})", star_diff, s["name"], t))
            if old_bonus:
                santa.reverse_for(c, uid, prefix, "산타 출동 보너스 다시 계산(현장 게임 결과 고침)", t)
                santa.apply(c, "station", uid, coins, f"{prefix}{uid}:{n + 1}", (m["started_at"], m["ended_at"]), s["name"])
            if s["count_mission"]:
                c.execute("UPDATE completions SET coins_total=MAX(0, coins_total+?), best_stars=? WHERE student_id=? AND game_id=?",
                          (diff, _best_stars(c, sid, uid), uid, sid))
        summary = stations.summary_text({str(k): o for k, o in final.items()}, {str(p["student_id"]): p["name"] for p in parts})
        summary = summary.replace(" — 저장할까요?", "")
        c.execute("UPDATE station_matches SET summary=?, saved_by=? WHERE id=?", (summary, by + "(고침)", m["id"]))
        moved = "".join(f" [{p['name']} {p['coins']}→{coins}]" for p, _o, coins, _b in plan)
        db.log_admin("station_result_change", f"{sid} #{m['id']} by {by}: {m['summary']} → {summary}{moved}"[:500], c)
        return {"changed": len(plan)}


# ---------------------------------------------------------------- 라우트
def register(app, helpers):
    err, body, is_admin = helpers["err"], helpers["body"], helpers["is_admin"]
    page, message_page = helpers["page"], helpers["message_page"]

    def who():
        """반환 (이름, 볼 수 있는 게임 id 목록 | None = 전체) 또는 None."""
        if is_admin():
            return "관리자", None
        if netinfo.venue_ok(request.remote_addr):
            ss = staff.session(request.cookies.get(staff.COOKIE))
            if ss and ss["stations"]:
                return "담당 " + ss["name"], ss["stations"]
        return None

    def boards(ids):
        return [{"id": s["id"], "name": s["name"], "emoji": s["emoji"]} for s in stations.visible_stations()
                if s["auto_match"] and (ids is None or s["id"] in ids)]

    @app.route("/manage")
    @app.route("/manage/<sid>")
    def manage_page(sid=""):
        w = who()
        if not w:
            return message_page("선생님만 볼 수 있어요", "관리자 화면에 먼저 로그인하거나, 담당 선생님 비밀번호로 들어와 주세요.",
                                link="/staff", link_text="담당 선생님으로 들어가기", status=403)
        lst = boards(w[1])
        if sid and not any(b["id"] == sid for b in lst):
            return message_page("열 수 없는 게임이에요", "맡은 게임이 아니거나 꺼져 있어요.", link="/manage", link_text="다른 게임 보기", status=404)
        if not sid and len(lst) == 1:
            return redirect("/manage/" + lst[0]["id"])
        return page("manage.html", folder=STATIC_STAFF, station_id=sid)

    def api(fn):
        def w(sid=None, **k):
            if request.method == "POST" and request.headers.get("X-CG") != "1":
                return err("잘못된 요청입니다.", 403)
            me = who()
            if not me:
                return err("다시 로그인해 주세요.", 401, manage_login=True)
            if sid is not None and me[1] is not None and sid not in me[1]:
                return err("담당하지 않은 게임이에요.", 403, not_mine=True)
            try:
                return jsonify(dict(fn(me, sid, **k), ok=True))
            except StationError as e:
                return err(str(e), e.status, **e.extra)
        w.__name__ = "manage_" + fn.__name__
        return w

    @app.route("/api/manage")
    @api
    def index(me, _sid):
        return {"boards": boards(me[1])}

    @app.route("/api/manage/<sid>")
    @api
    def show(me, sid):
        return view(sid)

    @app.route("/api/manage/<sid>/<action>", methods=["POST"])
    @api
    def act(me, sid, action):
        b = body()
        if action == "result":
            save(sid, b.get("match_id"), b.get("outcomes"), me[0], b.get("points"))
        elif action == "change":
            change(sid, b.get("match_id"), b.get("outcomes"), me[0], b.get("points"))
        elif action == "cancel":
            stations.force_end(_match_of(sid, b.get("match_id"))["id"], me[0])
        elif action in ("pause", "reopen"):
            stations.set_paused(sid, action == "pause")
        else:
            raise StationError("알 수 없는 동작입니다.", 404)
        return view(sid)
