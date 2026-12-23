"""v4.6.0~v4.6.3 담당 선생님 라우트: 담당 선생님 휴대폰 화면(/staff)·API, 산타 마켓 포인트 주기·빼기, 관리자 담당자 관리, 인쇄물.

보안
- /staff 화면·API 는 학원 PC 방식이면 학원 Wi-Fi(사설 주소)에서만(인터넷 사이트 방식은 어디서나, netinfo.venue_ok), 모든 POST 는 X-CG 헤더가 있어야 한다.
- 로그인: 담당자 4자리 비밀번호(PBKDF2 해시와 비교) → HttpOnly 쿠키 xmas_staff(기본 8시간, 관리자 설정). 5번 틀리면 5분 잠금 + 관리자 경고.
- 담당하지 않은 게임·산타 마켓 기능은 서버가 403. 담당 업무·비밀번호가 바뀌면 그 사람 로그인은 바로 끊긴다.
- xmas_staff 쿠키로는 관리자 API 가 열리지 않는다(server.admin_required).
- 응답·인쇄물에 비밀번호·해시를 넣지 않는다. v4.10.3 담당자 QR 그림에는 바로 로그인 키가 들어간다(/staff?n=번호#k=키, 관리자만 볼 수 있음).
"""
import html
import io
import os
import time

import qrcode
from flask import Response, jsonify, redirect, request, send_file

from . import config, db, market, netinfo, staff
from .market import MarketError
from .stations import StationError

STATIC_STAFF = os.path.join(config.STATIC_DIR, "staff")


def _lan_ok():
    return netinfo.venue_ok(request.remote_addr)


def register(app, helpers):
    err, body = helpers["err"], helpers["body"]
    admin_required, is_admin = helpers["admin_required"], helpers["is_admin"]
    page, message_page = helpers["page"], helpers["message_page"]

    def ok(**kw):
        d = {"ok": True}
        d.update(kw)
        return jsonify(d)

    def xerr(e):
        return err(str(e), e.status, **e.extra)

    def xcg():
        return request.headers.get("X-CG") == "1"

    # ------------------------------------------------ 페이지
    @app.route("/staff")
    def v46_staff_page():
        if not _lan_ok():
            return message_page("학원 Wi-Fi 에서만 열려요", "담당 선생님 화면은 학원 안에서만 쓸 수 있어요.", status=403)
        return page("staff.html", folder=STATIC_STAFF)

    # ------------------------------------------------ 담당 선생님 API
    def staff_api(fn):
        def w(*a, **k):
            if not _lan_ok():
                return err("학원 Wi-Fi 에서만 쓸 수 있어요.", 403)
            if request.method == "POST" and not xcg():
                return err("잘못된 요청입니다.", 403)
            ss = staff.session(request.cookies.get(staff.COOKIE))
            if not ss:
                return err("비밀번호로 다시 들어와 주세요.", 401, staff_login=True)
            try:
                return fn(ss, *a, **k)
            except (StationError, MarketError) as e:
                return xerr(e)
        w.__name__ = fn.__name__
        return w

    @app.route("/api/staff/hint")
    def v46_staff_hint():
        if not _lan_ok():
            return err("학원 Wi-Fi 에서만 쓸 수 있어요.", 403)
        h = staff.login_hint(request.args.get("n"))
        return ok(staff=h, staff_mode=staff.staff_mode(), point_name=staff.point_name())

    @app.route("/api/staff/login", methods=["POST"])
    def v46_staff_login():
        if not _lan_ok():
            return err("학원 Wi-Fi 에서만 쓸 수 있어요.", 403)
        if not xcg():
            return err("잘못된 요청입니다.", 403)
        b = body()
        try:
            who = request.remote_addr or "?"
            tok, r = staff.login_by_key(b["key"], who) if b.get("key") else staff.login(b.get("pin"), who, b.get("no"))
        except StationError as e:
            return xerr(e)
        resp = ok(name=staff.shown_name(r), no=r["no"], first=not bool(db.get_setting(f"staff_seen_{r['id']}", False)))
        if not db.get_setting(f"staff_seen_{r['id']}", False):
            db.set_setting(f"staff_seen_{r['id']}", True)
        # 브라우저를 껐다 켜도 유지(max_age) — 기본 8시간
        resp.set_cookie(staff.COOKIE, tok, max_age=staff.session_sec(), httponly=True, samesite="Strict", path="/")
        return resp

    @app.route("/api/staff/logout", methods=["POST"])
    def v46_staff_logout():
        staff.logout(request.cookies.get(staff.COOKIE))
        resp = ok()
        resp.delete_cookie(staff.COOKIE, path="/")
        return resp

    @app.route("/api/staff/home")
    @staff_api
    def v46_staff_home(ss):
        return ok(**staff.home(ss))

    @app.route("/api/staff/station/<sid>")
    @staff_api
    def v46_staff_station(ss, sid):
        return ok(**staff.detail(ss, sid))

    @app.route("/api/staff/station/<sid>/<action>", methods=["POST"])
    @staff_api
    def v46_staff_station_action(ss, sid, action):
        return ok(**(staff.act(ss, sid, action, body()) or {}))

    # ------------------------------------------------ 산타 마켓 담당: 포인트 주기·빼기 (v4.6.0 D → v4.6.2 검색 → v4.6.3 주기·빼기)
    def need_market(ss):
        if not ss["market"]:
            raise MarketError("산타 마켓 담당 선생님만 쓸 수 있어요.", 403, not_mine=True)

    @app.route("/api/staff/market/config")
    @staff_api
    def v46_staff_market_config(ss):
        need_market(ss)
        return ok(point_name=staff.point_name(), give_max=market.give_max(), reasons=market.reasons(), undo_min=market.undo_min(),
                  today=market.today_points(), market_name=market.market_name(), server_now=market.now())

    @app.route("/api/staff/market/search")
    @staff_api
    def v46_staff_market_search(ss):
        need_market(ss)
        q = request.args.get("q") or ""
        if not q.strip():
            return ok(students=[], recent=_recent_students(ss))
        return ok(students=market.staff_search(q, None, 30))

    def _recent_students(ss, limit=5):
        """입력이 비었을 때만: 이 선생님이 최근에 처리한 학생 5명(연습·꺼진 학생 제외)."""
        c = db.connect()
        from . import practice
        ok_ids = {r["id"]: r for r in market._active_students(c)}
        out, seen = [], set()
        q = "SELECT student_id FROM market_points WHERE staff_id=?" + ("" if practice.rehearsing() else " AND is_practice=0") + " ORDER BY id DESC LIMIT 50"
        for r in c.execute(q, (ss["staff_id"],)):
            sid = r["student_id"]
            if sid in seen or sid not in ok_ids:
                continue
            seen.add(sid)
            st = ok_ids[sid]
            out.append({"id": sid, "name": st["name"], "grade": st["grade"], "label": st["name"], "coins": market.balance(c, sid)})
            if len(out) >= limit:
                break
        return out

    @app.route("/api/staff/market/student/<int:sid>")
    @staff_api
    def v46_staff_market_student(ss, sid):
        need_market(ss)
        c = db.connect()
        st = next((r for r in market._active_students(c) if r["id"] == sid), None)
        if not st:
            return err("학생을 찾을 수 없어요.", 404)
        return ok(student={"id": st["id"], "name": st["name"], "grade": st["grade"], "coins": market.balance(c, sid)})

    @app.route("/api/staff/market/adjust", methods=["POST"])
    @staff_api
    def v46_staff_market_adjust(ss):
        need_market(ss)
        b = body()
        r = market.points_adjust(b.get("kind"), b.get("student_id"), b.get("amount"), b.get("reason"), b.get("request_id"),
                                 ss["staff_id"], ss["name"], "담당 " + ss["name"])
        return ok(**r)

    @app.route("/api/staff/market/undo", methods=["POST"])
    @staff_api
    def v46_staff_market_undo(ss):
        need_market(ss)
        try:
            pid = int(body().get("id"))
        except (TypeError, ValueError):
            return err("기록을 골라 주세요.")
        return ok(**market.points_undo(pid, "담당 " + ss["name"], admin=False))

    @app.route("/api/staff/market/recent")
    @staff_api
    def v46_staff_market_recent(ss):
        need_market(ss)
        return ok(records=market.points_recent(10), undo_min=market.undo_min(), server_now=market.now())

    @app.route("/api/staff/market/nudge", methods=["POST"])
    @staff_api
    def v46_staff_market_nudge(ss):
        need_market(ss)
        try:
            sid = int(body().get("student_id"))
        except (TypeError, ValueError):
            return err("학생을 골라 주세요.")
        return ok(**market.nudge(sid, ss["name"]))

    # ------------------------------------------------ v4.6.4 NFC 등록 담당 (태그 등록·확인·고장 대응 — app/nfc_staff.py)
    from . import nfc_staff

    def code_of():
        return str(body().get("code") or "")

    @app.route("/api/staff/nfc")
    @staff_api
    def v46_staff_nfc(ss):
        return ok(**nfc_staff.view(ss))

    @app.route("/api/staff/nfc/expect", methods=["POST"])
    @staff_api
    def v46_staff_nfc_expect(ss):
        return ok(**nfc_staff.expect(ss, code_of()))

    @app.route("/api/staff/nfc/written", methods=["POST"])
    @staff_api
    def v46_staff_nfc_written(ss):
        return ok(**nfc_staff.written(ss, code_of()))

    @app.route("/api/staff/nfc/place", methods=["POST"])
    @staff_api
    def v46_staff_nfc_place(ss):
        return ok(**nfc_staff.place(ss, code_of(), body().get("location")))

    @app.route("/api/staff/nfc/photo", methods=["POST"])
    @staff_api
    def v46_staff_nfc_photo(ss):
        f = request.files.get("file")
        data = f.read(config.MAX_UPLOAD_BYTES + 1) if f else b""
        return ok(**nfc_staff.save_photo(ss, request.form.get("code"), data, (f.filename if f else "") or ""))

    @app.route("/api/staff/nfc/broken", methods=["POST"])
    @staff_api
    def v46_staff_nfc_broken(ss):
        return ok(**nfc_staff.broken(ss, code_of(), body().get("note")))

    @app.route("/api/staff/nfc/replace", methods=["POST"])
    @staff_api
    def v46_staff_nfc_replace(ss):
        return ok(**nfc_staff.replace(ss, code_of()))

    @app.route("/api/staff/nfc/off", methods=["POST"])
    @staff_api
    def v46_staff_nfc_off(ss):
        b = body()
        return ok(**nfc_staff.set_off(ss, code_of(), bool(b.get("off")), bool(b.get("confirm"))))

    @app.route("/api/staff/nfc/verify_write", methods=["POST"])   # v4.6.5 바로 쓰기: 다시 읽은 주소가 맞을 때만 확인 완료
    @staff_api
    def v465_staff_nfc_verify_write(ss):
        b = body()
        return ok(**nfc_staff.verify_write(ss, code_of(), b.get("url"), "same" if b.get("how") == "same" else "write"))

    @app.route("/api/staff/nfc/lock", methods=["POST"])   # v4.6.5 [태그 잠그기] 기록(설정 켬·확인 완료·두 번 확인)
    @staff_api
    def v465_staff_nfc_lock(ss):
        b = body()
        return ok(**nfc_staff.lock(ss, code_of(), b.get("url"), b.get("confirm") or 0))

    @app.route("/api/staff/nfc/help/<int:hid>/resolve", methods=["POST"])
    @staff_api
    def v46_staff_nfc_help(ss, hid):
        return ok(**nfc_staff.resolve_help(ss, hid))

    @app.route("/media/tags/<name>")
    def v46_tag_photo(name):
        # 설치 사진: 관리자 또는 NFC 등록 담당만
        ss = staff.session(request.cookies.get(staff.COOKIE))
        if not (is_admin() or (ss and ss.get("nfc"))):
            return err("볼 수 없어요.", 403)
        if not name.endswith("_s.webp") or "/" in name or ".." in name:
            return err("없는 사진이에요.", 404)
        from flask import send_from_directory
        return send_from_directory(os.path.join(config.data_dir(), "uploads", "tags"), name, max_age=0)

    # ------------------------------------------------ 관리자: 담당 선생님
    def adm(fn):
        def w(*a, **k):
            try:
                return fn(*a, **k)
            except (StationError, MarketError) as e:
                return xerr(e)
        w.__name__ = fn.__name__
        return admin_required(w)

    @app.route("/api/admin/staff")
    @adm
    def adm_staff():
        return ok(**staff.admin_list())

    @app.route("/api/admin/staff", methods=["POST"])
    @adm
    def adm_staff_create():
        r = staff.save(None, body())
        return ok(member=r, **staff.admin_list())

    @app.route("/api/admin/staff/<int:sid>", methods=["POST"])
    @adm
    def adm_staff_save(sid):
        r = staff.save(sid, body())
        return ok(member=r, **staff.admin_list())

    @app.route("/api/admin/staff/<int:sid>/delete", methods=["POST"])
    @adm
    def adm_staff_delete(sid):
        staff.delete(sid)
        return ok(**staff.admin_list())

    @app.route("/api/admin/staff/<int:sid>/qr_new", methods=["POST"])
    @adm
    def adm_staff_qr_new(sid):
        staff.login_key(sid, renew=True)
        return ok(**staff.admin_list())

    @app.route("/api/admin/staff/settings", methods=["POST"])
    @adm
    def adm_staff_settings():
        return ok(settings=staff.save_settings(body()), message="저장했습니다.")

    # 산타 마켓 기록(주기·빼기) — 검색·엑셀·되돌리기(관리자는 시간 제한 없음)
    def _records_args():
        a = request.args
        return dict(q=a.get("q") or "", day_from=a.get("from") or "", day_to=a.get("to") or "",
                    staff=a.get("staff") or "", kind=a.get("kind") or "")

    @app.route("/api/admin/market/points")
    @adm
    def adm_points():
        return ok(records=market.points_records(**_records_args()), today=market.today_points(),
                  settings={"give_max": market.give_max(), "reasons": market.reasons(), "undo_min": market.undo_min()})

    @app.route("/api/admin/market/points.xlsx")
    @adm
    def adm_points_xlsx():
        data = market.points_xlsx(market.points_records(**_records_args()))
        fn = time.strftime("santa_market_points_%Y%m%d_%H%M.xlsx")
        db.log_admin("market_points_export", fn)
        return send_file(io.BytesIO(data), as_attachment=True, download_name=fn,
                         mimetype="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", max_age=0)

    @app.route("/api/admin/market/points/<int:pid>/undo", methods=["POST"])
    @adm
    def adm_points_undo(pid):
        return ok(**market.points_undo(pid, "관리자 PC", admin=True))

    # ------------------------------------------------ 인쇄물: 담당자 카드(A6, QR = 바로 로그인) · 역할별 한 장 안내 — 비밀번호 없음
    @app.route("/api/admin/staff/<int:sid>/qr.png")
    @admin_required
    def adm_staff_qr(sid):
        try:
            d = staff.card_data(sid, netinfo.base_url())
        except StationError:
            return ("", 404)   # v4.8.1 없는 담당자 번호 → 500 대신 404
        img = qrcode.make(d["qr"], error_correction=qrcode.constants.ERROR_CORRECT_M, box_size=8, border=3)
        buf = io.BytesIO()
        img.save(buf, "PNG")
        buf.seek(0)
        resp = send_file(buf, mimetype="image/png", max_age=0)
        resp.headers["Cache-Control"] = "no-store"   # 로그인 키가 든 그림
        return resp

    def _pick_ids():
        raw = [x for x in (request.args.get("ids") or "").split(",") if x.strip().isdigit()]
        if raw:
            return [int(x) for x in raw]
        return [r["id"] for r in staff.members() if r["active"] and (r["market"] or r["nfc"] or staff.station_ids(r))]

    @app.route("/admin/print/staff")
    def print_staff_cards():
        if not is_admin():
            return redirect("/admin")
        e = html.escape
        base = netinfo.base_url()
        cards = []
        for sid in _pick_ids():
            try:
                d = staff.card_data(sid, base)
            except StationError:
                continue
            duties = ([market.market_name()] if d["market"] else []) + (["📡 NFC 등록"] if d.get("nfc") else []) + d["stations"]
            cards.append(f"""<section class="card">
  <div class="no">담당 {d['no']}</div>
  <h2>👩‍🏫 {e(d['name'])} 선생님</h2>{f'<p class="role">{e(d["role"])}</p>' if d['role'] and d['role'] != d['name'] else ''}
  <p class="duty">{e(' · '.join(duties) or '담당 업무 없음')}</p>
  <img class="qr" src="/api/admin/staff/{sid}/qr.png" alt="QR">
  <ol class="steps"><li>휴대폰 카메라로 QR 을 찍어요</li><li>비밀번호 없이 바로 들어가요</li><li>화면 아래 큰 버튼만 누르면 돼요</li></ol>
  <p class="url">선생님만 보세요 · 학생에게 보이면 안 돼요<br>{e(d['url'])}</p>
</section>""")
        doc = f"""<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>담당 선생님 카드</title>
<style>
@page {{ size: A4; margin: 8mm; }}
body {{ font-family:'Malgun Gothic','Apple SD Gothic Neo',sans-serif; margin:0; color:#111; }}
.bar {{ padding:10px; background:#eee; }} @media print {{ .bar {{ display:none; }} }}
.grid {{ display:grid; grid-template-columns:repeat(2, 99mm); grid-auto-rows:136mm; gap:4mm; justify-content:center; padding:2mm; }}
.card {{ box-sizing:border-box; border:2px dashed #555; border-radius:6px; padding:5mm; text-align:center; break-inside:avoid; page-break-inside:avoid; overflow:hidden; }}
.no {{ font-size:11pt; color:#555; }} h2 {{ margin:2mm 0 1mm; font-size:20pt; }} .role {{ margin:0; font-size:12pt; color:#333; }}
.duty {{ font-size:13pt; font-weight:bold; margin:2mm 0; }}
.qr {{ width:48mm; height:48mm; image-rendering:pixelated; }}
.steps {{ text-align:left; font-size:13pt; line-height:1.5; margin:2mm 0 1mm 6mm; padding-left:4mm; }}
.url {{ font-size:9pt; color:#444; word-break:break-all; margin:0; }}
</style></head><body>
<div class="bar"><button onclick="print()">인쇄하기</button> · A6 카드(A4 한 장에 4장). QR 을 찍으면 비밀번호 없이 로그인되니 담당 선생님께만 주세요. 잃어버리면 [새 QR]을 만들어 주세요.</div>
<div class="grid">{''.join(cards) or '<p>인쇄할 담당 선생님이 없어요. [👩‍🏫 담당 선생님]에서 담당 업무를 넣어 주세요.</p>'}</div></body></html>"""
        return Response(doc, mimetype="text/html", headers={"Cache-Control": "no-store"})

    GUIDE = {
        "one": ("한 게임 담당 선생님 안내", [
            "화면 아래 큰 버튼 하나만 누르면 돼요. 버튼 글자가 지금 할 일이에요.",
            "📣 다음 학생 부르기 → ▶ 경기 시작 → 🏁 경기 끝 · 결과 입력 → ✅ 정리 다 했어요 순서로 바뀌어요.",
            "결과는 두 번만 눌러요: ① 이긴(또는 진) 학생 이름 누르기 → [다음] ② [✅ 맞아요, 저장].",
            "잘못 넣었으면 5분 안에 [방금 결과 되돌리기]를 눌러요.",
            "학생이 부르면 휴대폰이 울리고 화면 전체에 알림이 떠요. [확인]을 누르면 그 게임 화면으로 가요.",
        ]),
        "many": ("여러 게임 담당 선생님 안내", [
            "첫 화면에 맡은 게임 카드가 급한 순서로 보여요. 맨 위 카드부터 처리해요.",
            "카드 안의 큰 버튼이 지금 할 일이에요. 빨간 테두리 = 학생들이 기다려요.",
            "결과는 두 번만 눌러요: ① 이긴(또는 진) 학생 이름 누르기 → [다음] ② [✅ 맞아요, 저장].",
            "잘못 넣었으면 5분 안에 [방금 결과 되돌리기]를 눌러요.",
            "어느 화면에서든 왼쪽 위 [← 처음으로]를 누르면 첫 화면으로 돌아와요.",
        ]),
        "market": ("산타 마켓 담당 선생님 안내", [
            "학생 이름을 글자판으로 입력해요(두세 글자면 충분해요). 나온 이름 카드를 눌러요.",
            "[➕ 포인트 주기] 또는 [➖ 포인트 빼기]를 누르고, 숫자판으로 숫자를 넣어요.",
            "확인 화면에서 '60 → 90' 처럼 바뀌는 값을 보고 [✅ 맞아요]를 눌러요.",
            "포인트가 모자라면 빼기가 되지 않아요. 학생에게 게임을 하고 오라고 안내해 주세요.",
            "잘못 넣었으면 5분 안에 [최근 기록]에서 [되돌리기]를 눌러요. 그 뒤에는 관리자 PC 에서 해요.",
        ]),
    }
    GUIDE["nfc"] = ("NFC 등록 담당 선생님 안내", [
        "행사 전: 화면 맨 위 '확인 완료 0 / 전체'가 전체가 될 때까지 아래 큰 버튼 [다음 태그]를 눌러요.",
        "안드로이드 크롬(한 번 설정): [📲 태그 쓰기] → 휴대폰 뒷면을 태그에 2초 → '✅ 등록 완료'.",
        "다른 휴대폰: [📋 주소 복사] → NFC Tools 앱에서 태그에 쓰기 → 그 태그를 찍으면 '✅ 확인 완료'.",
        "붙인 장소 버튼을 누르거나 [건너뛰기] → [다음 태그]. 다른 태그라고 나오면 [다시 하기].",
        "행사 중: '문제 있는 태그 N개'만 보면 돼요. 알림이 오면 [찍어서 확인] / [새 태그로 바꾸기] / [잠시 끄기].",
    ])
    PREP = ["학원 Wi-Fi 에 연결했어요", "휴대폰 소리·진동을 켰어요", "화면 자동 꺼짐을 10분으로 바꿨어요",
            "담당자 카드 QR 로 들어가 봤어요", "'홈 화면에 추가(첫 화면에 추가)'를 했어요", "배터리를 충분히 충전했어요"]

    @app.route("/admin/print/staff_guide")
    def print_staff_guide():
        if not is_admin():
            return redirect("/admin")
        e = html.escape
        pages = []
        kinds = request.args.get("kind")
        targets = []
        if kinds in GUIDE:
            targets = [(kinds, None)]
        else:
            for sid in _pick_ids():
                r = staff.member(sid)
                if r:
                    targets.append((staff.guide_kind(r), r))
        for kind, r in targets:
            title, lines = GUIDE[kind]
            who = ""
            if r is not None:
                duties = (["🎅 " + market.market_name()] if r["market"] else []) + (["📡 NFC 등록"] if r["nfc"] else []) + [staff._station_label(x) for x in staff.station_ids(r)]
                who = f"<p class='who'>👩‍🏫 {e(staff.shown_name(r))} 선생님 · {e(' · '.join(duties))}</p>"
            pages.append(f"""<section class="pg"><h1>{e(title)}</h1>{who}
<h2>이렇게 해요</h2><ol>{''.join(f'<li>{e(x)}</li>' for x in lines)}</ol>
<h2>행사 전에 휴대폰 준비</h2><ul class="chk">{''.join(f'<li>☐ {e(x)}</li>' for x in PREP)}</ul>
<p class="foot">비밀번호는 이 종이에 적지 않아요. 모르면 관리자 선생님께 물어봐요.</p></section>""")
        doc = f"""<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>담당 선생님 한 장 안내</title>
<style>
@page {{ size: A4; margin: 15mm; }}
body {{ font-family:'Malgun Gothic','Apple SD Gothic Neo',sans-serif; margin:0; color:#111; }}
.bar {{ padding:10px; background:#eee; }} @media print {{ .bar {{ display:none; }} }}
.pg {{ page-break-after:always; padding:4mm; }} .pg:last-child {{ page-break-after:auto; }}
h1 {{ font-size:24pt; margin:0 0 3mm; }} h2 {{ font-size:16pt; margin:6mm 0 2mm; }} .who {{ font-size:14pt; font-weight:bold; }}
ol, ul {{ font-size:14pt; line-height:1.7; }} .chk {{ list-style:none; padding-left:2mm; }} .foot {{ margin-top:8mm; color:#444; }}
</style></head><body>
<div class="bar"><button onclick="print()">인쇄하기</button> · 담당 선생님마다 한 장씩. 비밀번호는 인쇄하지 않아요.</div>
{''.join(pages) or '<p>인쇄할 담당 선생님이 없어요.</p>'}</body></html>"""
        return Response(doc, mimetype="text/html", headers={"Cache-Control": "no-store"})
