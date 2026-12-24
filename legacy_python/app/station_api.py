"""v4.1~v4.1.8 현장 보드게임 라우트: 학생 화면·API, 선생님 호출판(/teacher/calls), 관리자 API, 현황판, 인쇄물.

보안
- 모든 POST 는 X-CG 헤더가 있어야 한다(학생·호출판·관리자 공통).
- 결과 입력(.../match/<id>/form|suggest|result)은 셋 중 하나가 있어야 한다:
  관리자 로그인 / 호출판 선생님 세션(그 테이블 권한) / 학생 휴대폰에서 선생님이 4자리를 넣어 받은 2분짜리 1회용 토큰(그 경기 전용).
- 호출판은 HttpOnly 쿠키(xmas_teacher, 2시간) + X-CG 가 모두 맞아야 하고, 학원 Wi-Fi(사설 주소)에서만 열린다.
  호출판 세션으로는 관리자 API(학생·코인·설정 등)가 열리지 않는다(server.admin_required 가 403).
- 학생 응답에는 비밀번호·해시·선생님 세션 토큰이 들어가지 않는다. 인쇄물에도 비밀번호를 넣지 않는다.
"""
import html
import io
import json
import os
import re
from urllib.parse import quote

import qrcode
from flask import Response, jsonify, redirect, request, send_file, send_from_directory

from . import config, db, netinfo, promo, stations
from .stations import StationError

SID_RE = re.compile(r"^[a-z0-9_\-]{2,40}$")
TEACHER_COOKIE = "xmas_teacher"
STATIC_TEACHER = os.path.join(config.STATIC_DIR, "teacher")


def _lan_ok():
    return netinfo.venue_ok(request.remote_addr)


def tag_scan(tag, st, admin, nxt, message_page):
    """현장 게임 태그를 찍었을 때: 로그인 → (불린 학생이면) 도착 확인 → 게임 화면."""
    s = stations.station_row(tag["game_id"]) if tag["game_id"] else None
    if admin and not st:
        what = (s["emoji"] + " " + s["name"]) if s else "연결된 현장 게임 없음"
        return message_page("✅ 카드 확인: " + tag["code"], "연결: 현장 보드게임 " + what + ". 학생 휴대폰으로 찍으면 이 게임 화면이 열려요.",
                            link="/admin", link_text="관리자 화면으로")
    if not s or s["archived"] or not s["active"]:
        return message_page("현재 운영하지 않는 현장 게임이에요", "다른 게임을 찾아보세요!")
    if not st:
        return redirect("/login?next=" + quote(nxt, safe="/?="))
    from . import play
    play.record_tag_visit(st["id"], tag)
    msg = stations.arrive(st, s["id"])
    if not msg:   # v4.10.0 자동 매칭 게임: 태그를 찍으면 바로 참가(자리가 없으면 줄)
        from . import station_board
        done = station_board.scan_join(st, s["id"])
        return redirect("/station/" + s["id"] + ("?" + done + "=1" if done else ""))
    return redirect("/station/" + s["id"] + "?arrived=1")


def register(app, helpers):
    err, body = helpers["err"], helpers["body"]
    admin_required, is_admin = helpers["admin_required"], helpers["is_admin"]
    student_required, current_student = helpers["student_required"], helpers["current_student"]
    page, message_page = helpers["page"], helpers["message_page"]

    def ok(**kw):
        d = {"ok": True}
        d.update(kw)
        return jsonify(d)

    def serr(e):
        return err(str(e), e.status, **e.extra)

    def xcg():
        return request.headers.get("X-CG") == "1"

    # ------------------------------------------------ 페이지
    @app.route("/station/<sid>")
    def station_page(sid):
        if not SID_RE.match(sid):
            return message_page("현장 게임을 찾을 수 없어요", "선생님께 알려 주세요.", status=404)
        if not current_student():
            return redirect("/login?next=/station/" + sid)
        return page("station.html", station_id=sid)

    @app.route("/teacher/calls")
    def teacher_calls_page():
        if not _lan_ok():
            return message_page("학원 Wi-Fi 에서만 열려요", "선생님 호출판은 학원 안에서만 쓸 수 있어요.", status=403)
        from . import staff
        if staff.staff_mode():   # v4.6.0 담당 선생님이 등록되면 호출판은 담당 선생님 화면(/staff)으로 합쳐진다
            return redirect("/staff")
        return page("calls.html", folder=STATIC_TEACHER)

    @app.route("/media/stations/<name>")
    def media_stations(name):
        if not re.match(r"^[0-9a-f]{20}_(s|p)\.webp$", name):
            return Response(status=404)
        return send_from_directory(os.path.join(config.data_dir(), "uploads", "stations"), name, max_age=31536000)

    # ------------------------------------------------ 학생 API
    def student_post(fn):
        def w(st, *a, **k):
            if not xcg():
                return err("잘못된 요청입니다.", 403)
            try:
                return fn(st, *a, **k)
            except StationError as e:
                return serr(e)
        w.__name__ = fn.__name__
        return student_required(w)

    @app.route("/api/stations/zone")
    @student_required
    def st_zone(st):
        return ok(stations=stations.zone(st["id"]), free=stations.free_stations())

    @app.route("/api/stations/me")
    @student_required
    def st_me(st):
        return ok(**stations.me_status(st))

    @app.route("/api/stations/me/seen", methods=["POST"])
    @student_post
    def st_me_seen(st):
        b = body()
        stations.notices_seen(st["id"], b.get("notice_ids") or [])
        if str(b.get("result_match") or "").isdigit():
            stations.result_seen(st["id"], int(b["result_match"]))
        return ok()

    @app.route("/api/stations/<sid>")
    @student_required
    def st_view(st, sid):
        if not SID_RE.match(sid):
            return err("현장 게임을 찾을 수 없어요.", 404)
        try:
            return ok(**stations.student_view(st, sid))
        except StationError as e:
            return serr(e)

    @app.route("/api/stations/<sid>/<action>", methods=["POST"])
    @student_post
    def st_action(st, sid, action):
        b = body()
        if action == "join":
            return ok(**stations.join(st, sid, bool(b.get("confirm"))))
        if action == "queue":
            return ok(**stations.queue_join(st, sid, bool(b.get("confirm"))))
        if action == "arrive":   # v4.10.6 [왔어요! 시작하기] — 태그를 이미 찍고 줄을 선 '바로 참가' 게임만
            if not (stations.station_row(sid) or {"auto_match": 0})["auto_match"]:
                return err("테이블의 태그를 찍어 주세요.", 409)
            return ok(arrived=bool(stations.arrive(st, sid)))
        if action == "leave":
            return ok(**stations.leave(st, sid))
        if action == "start":
            return ok(**stations.start(st, sid, b.get("device_id")))
        if action == "call":
            return ok(**stations.call(st, sid, b.get("kind")))
        if action == "cleanup_done":
            return ok(**stations.cleanup_done(st, sid))
        if action == "timer_redo":
            return ok(**stations.timer_redo(st, sid))
        if action == "timer_finish":
            return ok(**stations.timer_finish_first(st, sid))
        return err("알 수 없는 동작입니다.", 404)

    # ------------------------------------------------ 결과 입력(관리자 / 호출판 / 선생님 4자리 토큰)
    def teacher_sess():
        if not xcg() or not _lan_ok():
            return None
        return stations.teacher_session(request.cookies.get(TEACHER_COOKIE))

    def result_auth(mid):
        """반환 (by, token) 또는 None."""
        if not xcg():
            return None
        if is_admin():
            return "관리자 PC", None
        if _lan_ok():   # v4.6.0 담당 선생님 화면(/staff) — 자기가 맡은 게임만
            from . import staff
            ss = staff.session(request.cookies.get(staff.COOKIE))
            if ss:
                m = db.q1("SELECT station_id FROM station_matches WHERE id=?", (mid,))
                if m and staff.can_station(ss, m["station_id"]):
                    return "담당 " + ss["name"], None
        ts = teacher_sess()
        if ts:
            m = db.q1("SELECT station_id FROM station_matches WHERE id=?", (mid,))
            if m and stations._call_scope_ok(ts["scope"], m["station_id"]):
                return "호출판", None
        tok = request.headers.get("X-Result-Token")
        if tok and stations.result_token_ok(tok, mid):
            return "선생님 비밀번호(학생 휴대폰)", tok
        return None

    @app.route("/api/stations/match/<int:mid>/pin", methods=["POST"])
    def st_pin(mid):
        if not xcg():
            return err("잘못된 요청입니다.", 403)
        try:
            return ok(**stations.pin_for_match(mid, body().get("pin")))
        except StationError as e:
            return serr(e)

    @app.route("/api/stations/match/<int:mid>/form")
    def st_form(mid):
        a = result_auth(mid)
        if not a:
            return err("선생님 확인이 필요해요.", 403, need_pin=True)
        try:
            return ok(**stations.result_form(mid))
        except StationError as e:
            return serr(e)

    @app.route("/api/stations/match/<int:mid>/suggest", methods=["POST"])
    def st_suggest(mid):
        a = result_auth(mid)
        if not a:
            return err("선생님 확인이 필요해요.", 403, need_pin=True)
        b = body()
        try:
            form = stations.result_form(mid)
            s = stations.station_row(form["station"]["id"])
            sids = [p["student_id"] for p in form["participants"]]
            if b.get("action") == "auto_teams":
                return ok(teams=stations.auto_teams(form["participants"]))
            r = stations.suggest_ex(s, sids, b.get("action"), b)   # v4.6.0: 같은 점수면 고르지 않고 안내(tie, message)
            return ok(outcomes=r["outcomes"], tie=r["tie"], message=r["message"])
        except StationError as e:
            return serr(e)

    @app.route("/api/stations/match/<int:mid>/result", methods=["POST"])
    def st_result(mid):
        a = result_auth(mid)
        if not a:
            return err("선생님 확인이 필요해요. (2분이 지나면 다시 비밀번호를 넣어 주세요)", 403, need_pin=True)
        try:
            return ok(**stations.save_result(mid, body(), a[0], auth_token=a[1]))
        except StationError as e:
            return serr(e)

    # ------------------------------------------------ 선생님 호출판 (/teacher/calls)
    def teacher_api(fn):
        def w(*a, **k):
            if not _lan_ok():
                return err("학원 Wi-Fi 에서만 쓸 수 있어요.", 403)
            if not xcg():
                return err("잘못된 요청입니다.", 403)
            ts = stations.teacher_session(request.cookies.get(TEACHER_COOKIE))
            if not ts:
                return err("선생님 비밀번호로 다시 들어와 주세요.", 401, teacher_login=True)
            try:
                return fn(ts, *a, **k)
            except StationError as e:
                return serr(e)
        w.__name__ = fn.__name__
        return w

    @app.route("/api/teacher/login", methods=["POST"])
    def teacher_login():
        if not _lan_ok():
            return err("학원 Wi-Fi 에서만 쓸 수 있어요.", 403)
        if not xcg():
            return err("잘못된 요청입니다.", 403)
        try:
            tok, scope = stations.teacher_login(body().get("pin"), request.remote_addr or "?")
        except StationError as e:
            return serr(e)
        resp = ok(scope_all=scope == "*")
        resp.set_cookie(TEACHER_COOKIE, tok, max_age=stations.TEACHER_SESSION_SEC, httponly=True, samesite="Strict", path="/")
        return resp

    @app.route("/api/teacher/logout", methods=["POST"])
    def teacher_logout():
        stations.teacher_logout(request.cookies.get(TEACHER_COOKIE))
        resp = ok()
        resp.delete_cookie(TEACHER_COOKIE, path="/")
        return resp

    def scope_label(scope):
        if scope == "*":
            return "전체 현장 게임"
        names = [s["emoji"] + " " + s["name"] for s in (stations.station_row(i) for i in scope) if s]
        return ", ".join(names)

    @app.route("/api/teacher/calls")
    @teacher_api
    def teacher_calls(ts):
        return ok(calls=stations.call_list(ts["scope"]), timers=stations.running_timers(ts["scope"]),
                  scope_label=scope_label(ts["scope"]), scope_all=ts["scope"] == "*",
                  expires_at=ts["expires_at"], server_now=stations.now())

    @app.route("/api/teacher/calls/<cid>/<action>", methods=["POST"])
    @teacher_api
    def teacher_call_action(ts, cid, action):
        return _call_action(cid, action, "호출판", ts["scope"])

    @app.route("/api/teacher/match/<int:mid>/timer_stop", methods=["POST"])
    @teacher_api
    def teacher_timer_stop(ts, mid):
        m = db.q1("SELECT station_id FROM station_matches WHERE id=?", (mid,))
        if not m or not stations._call_scope_ok(ts["scope"], m["station_id"]):
            return err("경기를 찾을 수 없습니다.", 404)
        return ok(**stations.teacher_timer_stop(mid, "호출판"))

    def _call_action(cid, action, by, scope):
        m = re.match(r"^([ch])(\d+)$", cid)
        if not m or action not in ("ack", "resolve"):
            return err("잘못된 요청입니다.", 404)
        if m.group(1) == "c":
            fn = stations.ack_call if action == "ack" else stations.resolve_call
            return ok(**fn(int(m.group(2)), by, scope))
        if scope != "*":
            return err("호출을 찾을 수 없습니다.", 404)
        from .helpreq import HelpError
        try:
            stations.ack_help(int(m.group(2)), by, "going" if action == "ack" else "resolve")
        except HelpError as e:
            return err(str(e), e.status)
        return ok()

    # ------------------------------------------------ 현황판 (/board)
    @app.route("/api/board/stations")
    def board_stations():
        return ok(**stations.board_view())

    # ------------------------------------------------ 관리자
    def admin_api(fn):
        def w(*a, **k):
            try:
                return fn(*a, **k)
            except StationError as e:
                return serr(e)
        w.__name__ = fn.__name__
        return admin_required(w)

    def admin_settings():
        return {"board_name_mask": bool(db.get_setting("board_name_mask", False)),
                "board_timer_sound": bool(db.get_setting("board_timer_sound", False)),
                "station_admin_sound": bool(db.get_setting("station_admin_sound", True)),
                "print_qr": bool(db.get_setting("qr_enabled", True))}

    @app.route("/api/admin/stations")
    @admin_api
    def adm_list():
        from . import staff as _staff
        return ok(stations=stations.admin_view(), global_pin_set=bool(db.get_setting("station_pin_hash")),
                  staff_mode=_staff.staff_mode(),   # v4.8.1 담당 선생님 비밀번호로 운영 중이면 예전 비밀번호 칸은 숨김(값은 그대로)
                  settings=admin_settings(), warnings=stations.warnings(), server_now=stations.now(),
                  fields={f: {"kind": v[1], "arg": v[2]} for f, v in stations.FIELDS.items()},
                  teacher_url=netinfo.base_url() + "/teacher/calls")

    @app.route("/api/admin/stations", methods=["POST"])
    @admin_api
    def adm_create():
        return ok(**stations.create_station(body()))

    @app.route("/api/admin/stations/settings", methods=["POST"])
    @admin_api
    def adm_settings():
        b = body()
        with db.tx() as c:
            for k in ("board_name_mask", "board_timer_sound", "station_admin_sound"):
                if k in b:
                    db.set_setting(k, bool(b[k]), c)
        return ok(settings=admin_settings())

    @app.route("/api/admin/stations/pin", methods=["POST"])
    @admin_api
    def adm_global_pin():
        stations.set_global_pin(body().get("pin") or None)
        return ok(message="선생님 공통 비밀번호를 저장했습니다. 호출판 로그인은 모두 해제됐어요.")

    @app.route("/api/admin/stations/records")
    @admin_api
    def adm_records():
        return ok(records=stations.match_records(int(request.args.get("limit") or 100)))

    @app.route("/api/admin/stations/calls")
    @admin_api
    def adm_calls():
        return ok(calls=stations.call_list("*"), stats=stations.call_stats(), server_now=stations.now(),
                  sound=bool(db.get_setting("station_admin_sound", True)))

    @app.route("/api/admin/stations/calls/<cid>/<action>", methods=["POST"])
    @admin_api
    def adm_call_action(cid, action):
        return _call_action(cid, action, "관리자 PC", "*")

    @app.route("/api/admin/stations/dashboard")
    @admin_api
    def adm_dash():
        return ok(**stations.dashboard())

    @app.route("/api/admin/stations/queue/<int:qid>/<action>", methods=["POST"])
    @admin_api
    def adm_queue(qid, action):
        if action == "remove":
            stations.queue_remove(qid)
            return ok()
        if action == "move":
            return ok(**stations.queue_move(qid, "up" if body().get("dir") == "up" else "down"))
        return err("알 수 없는 동작입니다.", 404)

    @app.route("/api/admin/stations/match/<int:mid>/<action>", methods=["POST"])
    @admin_api
    def adm_match(mid, action):
        if action == "force_end":
            return ok(**stations.force_end(mid, "관리자 PC"))
        if action == "cancel_result":
            return ok(**stations.cancel_result(mid, "관리자 PC"))
        if action == "timer_stop":
            return ok(**stations.teacher_timer_stop(mid, "관리자 PC"))
        return err("알 수 없는 동작입니다.", 404)

    @app.route("/api/admin/stations/<sid>", methods=["POST"])
    @admin_api
    def adm_update(sid):
        return ok(**stations.update_station(sid, body()))

    @app.route("/api/admin/stations/<sid>/<action>", methods=["POST"])
    @admin_api
    def adm_station_action(sid, action):
        b = body()
        if action == "pin":
            stations.set_station_pin(sid, b.get("pin") or None)
            return ok(message="이 테이블 비밀번호를 저장했습니다. 호출판 로그인은 모두 해제됐어요.")
        if action == "pause":
            stations.set_paused(sid, bool(b.get("paused")))
            return ok()
        if action == "apply_defaults":
            return ok(**stations.apply_new_defaults(sid, b.get("fields")))
        if action == "tag":
            stations.link_tag(sid, b.get("code"))
            return ok()
        if action == "call_next":
            return ok(**stations.call_next_now(sid))
        if action == "queue_clear":
            return ok(**stations.queue_clear(sid))
        if action == "cleanup_done":
            return ok(**stations.cleanup_done(None, sid, "admin"))
        if action == "photo":
            return _photo(sid)
        return err("알 수 없는 동작입니다.", 404)

    def _photo(sid):
        s = stations.station_row(sid)
        if not s:
            return err("현장 게임을 찾을 수 없습니다.", 404)
        keys = stations._jload(s["photos_json"], [])
        if request.form.get("remove") is not None:
            try:
                keys.pop(int(request.form.get("remove")))
            except (ValueError, IndexError):
                return err("사진을 찾을 수 없습니다.")
        else:
            if len(keys) >= 3:
                return err("사진은 최대 3장까지 올릴 수 있어요.")
            f = request.files.get("file")
            if not f:
                return err("파일을 선택해 주세요.")
            data = f.read(config.MAX_UPLOAD_BYTES + 1)
            try:
                key, _w, _h = promo.process_image(data, f.filename or "", os.path.join(config.data_dir(), "uploads", "stations"),
                                                  {"s": (320, 320), "p": (900, 900)})
            except promo.UploadError as e:
                return err(str(e))
            keys.append(key)
        with db.tx() as c:
            c.execute("UPDATE stations SET photos_json=?, updated_at=? WHERE id=?", (json.dumps(keys), stations.now(), sid))
        return ok(photos=[f"/media/stations/{k}_p.webp" for k in keys])

    # ------------------------------------------------ 인쇄물: 테이블 안내 카드 · 호출판 QR (비밀번호 없음)
    @app.route("/api/admin/teacher_calls_qr.png")
    @admin_required
    def teacher_calls_qr():
        img = qrcode.make(netinfo.base_url() + "/teacher/calls", error_correction=qrcode.constants.ERROR_CORRECT_M, box_size=8, border=3)
        buf = io.BytesIO()
        img.save(buf, "PNG")
        buf.seek(0)
        return send_file(buf, mimetype="image/png", max_age=0)

    @app.route("/admin/print/teacher_calls")
    def print_teacher_calls():
        if not is_admin():
            return redirect("/admin")
        e = html.escape
        url = netinfo.base_url() + "/teacher/calls"
        doc = f"""<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>선생님 호출판 QR</title>
<style>body{{font-family:'Malgun Gothic','Apple SD Gothic Neo',sans-serif;text-align:center;padding:10mm}} img{{width:70mm;height:70mm;image-rendering:pixelated}}
.bar{{padding:8px;background:#eee}} @media print{{.bar{{display:none}}}}</style></head><body>
<div class="bar"><button onclick="print()">인쇄하기</button> · 선생님만 보는 안내입니다. 비밀번호는 인쇄하지 않습니다.</div>
<h1>📣 현장 보드게임 선생님 호출판</h1><p>학원 Wi-Fi 에 연결한 선생님 휴대폰 카메라로 찍으세요.</p>
<img src="/api/admin/teacher_calls_qr.png" alt="QR"><p>{e(url)}</p>
<p>들어갈 때 선생님 4자리 비밀번호(관리자에게 따로 전달받기)를 입력해요. 2시간 동안 유지됩니다.</p></body></html>"""
        return Response(doc, mimetype="text/html", headers={"Cache-Control": "no-store"})

    @app.route("/admin/print/stations")
    def print_stations():
        if not is_admin():
            return redirect("/admin")
        e = html.escape
        qr_on = bool(db.get_setting("qr_enabled", True))
        base = netinfo.base_url()
        ev = promo.event_info("p")
        ids = [x for x in (request.args.get("ids") or "").split(",") if x]
        from . import staff
        pname = staff.point_name()   # v4.6.0 포인트 이름
        cards = []
        for s in stations.visible_stations():
            if ids and s["id"] not in ids:
                continue
            tags = db.q("SELECT * FROM tags WHERE kind='STATION' AND game_id=? ORDER BY code", (s["id"],))
            t = tags[0] if tags else None
            ph = stations.photos(s)
            pic = f'<img class="ph" src="{e(ph[0])}" alt="">' if ph else f'<div class="art">{e(s["art"] or s["emoji"])}</div>'
            rules = "".join(f'<li>{e(c.get("icon", ""))} {e(c.get("text", ""))}</li>' for c in stations.field_value(s, "howto_cards"))
            safety = stations.field_value(s, "safety_notes")
            safety_html = ("<div class='sf'><b>⚠️ 안전 안내</b><ul>" + "".join(f"<li>{e(x)}</li>" for x in safety) + "</ul></div>") if safety else ""
            space = f"<p class='sp'>📐 필요 공간: {e(s['space_required'])}</p>" if s["space_required"] else ""
            note = f"<p class='note'>{e(s['table_card_note'])}</p>" if s["table_card_note"] else ""
            qr = f'<img class="qr" src="/api/admin/tags/{e(t["code"])}/qr.png" alt="QR">' if (qr_on and t) else ""
            cards.append(f"""<section class="card">
  <div class="ev">{e(ev.get('event_name') or '')}</div>
  <h2>{e(s['emoji'])} {e(s['name'])}</h2>{f'<p class="sub">{e(s["subtitle"])}</p>' if s['subtitle'] else ''}
  {pic}<p class="desc">{e(s['description'])}</p><ul class="rules">{rules}</ul>{space}{safety_html}{note}
  <div class="flow"><span>📱 태그 찍고 참가</span>→<span>🎲 경기</span>→<span>🙋 선생님 호출</span>→<span>👩‍🏫 선생님 결과 입력</span></div>
  <p class="meta">👥 {s['min_players']}~{stations.eff_max(s)}명 · 🏆 이기면 {f"선생님이 정한 {e(pname)}" if s['win_points_max'] else f"{stations.reward_coins(s, 'win')}{e(pname)}"}</p>
  <div class="nfc">📱 NFC</div>{qr}<p class="meta">{('태그 ' + e(t['code'])) if t else '태그 미연결'}{(' · ' + e(t['location'])) if t and t['location'] else ''}</p>
  {f'<p class="url">{e(netinfo.tag_url(t, base))}</p>' if t else ''}
</section>""")
        doc = f"""<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>현장 보드게임 테이블 안내 카드</title>
<style>
@page {{ size: A4; margin: 10mm; }}
body {{ font-family:'Malgun Gothic','Apple SD Gothic Neo',sans-serif; margin:0; color:#222; }}
.bar {{ padding:10px; background:#eee; }} @media print {{ .bar {{ display:none; }} }}
.grid {{ display:grid; grid-template-columns:repeat(2,1fr); gap:6mm; padding:4mm; }}
.card {{ border:2px solid #0a5; border-radius:10px; padding:5mm; text-align:center; break-inside:avoid; page-break-inside:avoid; }}
.ev {{ font-size:10pt; color:#b22; font-weight:bold; min-height:1em; }} h2 {{ margin:1mm 0; font-size:18pt; }} .sub {{ margin:0; color:#555; }}
.ph {{ max-width:60mm; max-height:40mm; object-fit:contain; }} .art {{ font-size:40pt; }}
.desc {{ font-size:10pt; }} .rules {{ text-align:left; font-size:10pt; margin:1mm 0; padding-left:6mm; }}
.flow {{ display:flex; flex-wrap:wrap; gap:1mm; justify-content:center; align-items:center; font-size:9pt; font-weight:bold; margin:2mm 0; }}
.flow span {{ border:1px solid #0a5; border-radius:3mm; padding:0.5mm 2mm; }}
.sf {{ text-align:left; font-size:9pt; background:#fff4e0; border-radius:2mm; padding:1mm 3mm; }} .sf ul {{ margin:0; padding-left:5mm; }}
.sp,.note {{ font-size:9.5pt; margin:1mm 0; }} .note {{ font-weight:bold; color:#a40; }}
.nfc {{ font-size:12pt; font-weight:bold; color:#0a5; }} .qr {{ width:32mm; height:32mm; image-rendering:pixelated; }}
.meta {{ font-size:9pt; color:#555; margin:1mm 0; }} .url {{ font-size:7.5pt; color:#777; word-break:break-all; margin:0; }}
</style></head><body>
<div class="bar"><button onclick="print()">인쇄하기</button> · 테이블 위에 세워 두는 안내 카드입니다. 선생님 비밀번호는 인쇄되지 않습니다.</div>
<div class="grid">{''.join(cards) or '<p>인쇄할 현장 게임이 없습니다.</p>'}</div></body></html>"""
        return Response(doc, mimetype="text/html", headers={"Cache-Control": "no-store"})
