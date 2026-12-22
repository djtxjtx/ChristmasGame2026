"""v4.2.0 ~ v4.2.2 🎅 산타 마켓 라우트: 키오스크(/kiosk), 산타 마켓 관리 화면(/santa-market), 학생 안내(/market), 관리자 API.

보안
- 키오스크·관리 화면 API 는 X-CG 헤더 + 학원 Wi-Fi(사설 주소) + 각자의 HttpOnly 쿠키(xmas_kiosk / xmas_market)가 모두 맞아야 한다.
- 키오스크 쿠키·관리 화면 쿠키로는 관리자 API 가 열리지 않는다(server.admin_required 가 403). 서로의 API 도 열리지 않는다.
- 키오스크 응답에는 다른 학생의 코인을 넣지 않는다(이름 버튼은 이름·동명이인 학년만). PIN 해시·토큰은 어떤 응답에도 없다.
- v4.9.0 관리자로 들어온 기기는 연결 코드·직원 PIN 없이 바로 키오스크로 열 수 있다(/api/admin/market/open_here).
  학생용으로 열면 그 브라우저의 관리자 로그인은 끝난다.
- 꺼진 운영 방식의 화면·API 는 열리지 않는다(market_mode: staff | kiosk | both).
- /market-staff(v4.2.0 직원 화면)는 v4.2.2 에서 없앴다 → /santa-market 안내만 한다.
"""
import io
import os
import re

import qrcode
from flask import Response, jsonify, request, send_from_directory, session

from . import config, db, market, netinfo
from .market import MarketError

KIOSK_COOKIE = "xmas_kiosk"
STAFF_COOKIE = "xmas_market"
KIOSK_COOKIE_SEC = 180 * 86400
STATIC_MARKET = os.path.join(config.STATIC_DIR, "market")


def _lan_ok():
    return netinfo.venue_ok(request.remote_addr)


def register(app, helpers):
    err, body = helpers["err"], helpers["body"]
    admin_required = helpers["admin_required"]
    student_required, current_student = helpers["student_required"], helpers["current_student"]
    page, message_page = helpers["page"], helpers["message_page"]

    def ok(**kw):
        d = {"ok": True}
        d.update(kw)
        return jsonify(d)

    def merr(e):
        return err(str(e), e.status, **e.extra)

    def xcg():
        return request.headers.get("X-CG") == "1"

    def name_vars():
        return {"market_name": market.market_name()}

    # ------------------------------------------------ 페이지
    @app.route("/kiosk")
    def kiosk_page():
        if not _lan_ok():
            return message_page("학원 Wi-Fi 에서만 열려요", "키오스크는 학원 안에서만 쓸 수 있어요.", status=403)
        if not market.kiosk_screen_on():
            return message_page(market.market_name() + " 키오스크를 쓰지 않아요",
                                "지금 운영 방식에서는 키오스크 화면이 꺼져 있어요. 관리자 화면 [마켓 설정]에서 운영 방식을 바꿀 수 있어요.",
                                link="/", link_text="처음으로", status=403)
        return page("kiosk.html", folder=STATIC_MARKET, **name_vars())

    @app.route("/santa-market")
    def santa_page():
        if not _lan_ok():
            return message_page("학원 Wi-Fi 에서만 열려요", "산타 마켓 관리 화면은 학원 안에서만 쓸 수 있어요.", status=403)
        if not market.staff_screen_on():
            return message_page(market.market_name() + " 관리 화면을 쓰지 않아요",
                                "지금 운영 방식에서는 관리 화면(직원 결제)이 꺼져 있어요. 관리자 화면 [마켓 설정]에서 운영 방식을 바꿀 수 있어요.",
                                link="/", link_text="처음으로", status=403)
        return page("santa.html", folder=STATIC_MARKET, **name_vars())

    @app.route("/market-staff")
    def market_staff_removed():
        return message_page("간식마켓 직원 화면은 없어졌어요",
                            "결제·환불·품절 처리는 " + market.market_name() + " 관리 화면(/santa-market)에서 해요.",
                            link="/santa-market", link_text=market.market_name() + " 관리 화면으로")

    @app.route("/market")
    def market_info_page():
        from flask import redirect
        if not current_student():
            return redirect("/login?next=/market")
        if not market.enabled():
            return message_page("지금은 마켓을 운영하지 않아요", "코인은 그대로 모이고 랭킹에 반영돼요.", auto_go=3)
        return page("market.html", **name_vars())

    @app.route("/media/market/<name>")
    def media_market(name):
        if not re.match(r"^[0-9a-f]{20}_(s|p)\.webp$", name):
            return Response(status=404)
        return send_from_directory(os.path.join(config.data_dir(), "uploads", "market"), name, max_age=31536000)

    # ------------------------------------------------ 키오스크 API
    def kiosk_api(fn):
        def w(*a, **k):
            if not xcg() or not _lan_ok():
                return err("잘못된 요청입니다.", 403)
            if not market.kiosk_screen_on():
                return err("지금은 키오스크를 쓰지 않아요.", 403, mode_off=True)
            dev = market.device_for(request.cookies.get(KIOSK_COOKIE))
            if not dev:
                return err("이 기기는 키오스크로 연결되어 있지 않아요.", 401, kiosk_pair=True)
            try:
                return fn(dev, *a, **k)
            except MarketError as e:
                return merr(e)
        w.__name__ = fn.__name__
        return w

    @app.route("/api/kiosk/pair", methods=["POST"])
    def kiosk_pair():
        if not xcg() or not _lan_ok():
            return err("잘못된 요청입니다.", 403)
        if not market.kiosk_screen_on():
            return err("지금은 키오스크를 쓰지 않아요.", 403, mode_off=True)
        try:
            tok, name = market.pair(body().get("code"), request.remote_addr or "?")
        except MarketError as e:
            return merr(e)
        resp = ok(device_name=name)
        resp.set_cookie(KIOSK_COOKIE, tok, max_age=KIOSK_COOKIE_SEC, httponly=True, samesite="Strict", path="/")
        return resp

    @app.route("/api/kiosk/config")
    @kiosk_api
    def kiosk_config(dev):
        return ok(device_name=dev["name"], staff_pin_set=market.staff_pin_set(), **market.public_config())

    @app.route("/api/kiosk/students")
    @kiosk_api
    def kiosk_students(dev):
        return ok(students=market.kiosk_students(request.args.get("band")))

    @app.route("/api/kiosk/find", methods=["POST"])
    @kiosk_api
    def kiosk_find(dev):
        return ok(student=market.kiosk_find(body().get("login_id")))

    @app.route("/api/kiosk/verify", methods=["POST"])
    @kiosk_api
    def kiosk_verify(dev):
        b = body()
        try:
            sid = int(b.get("student_id"))
        except (TypeError, ValueError):
            return err("학생을 골라 주세요.")
        return ok(**market.verify_student(sid, b.get("pin"), f"kiosk:{dev['id']}"))

    @app.route("/api/kiosk/menu", methods=["POST"])
    @kiosk_api
    def kiosk_menu(dev):
        """메뉴 + (확인된 학생이면) 1인 제한 남은 수·현재 코인. 학생 확인 토큰은 본문으로만 받는다."""
        b = body()
        c = db.connect()
        a = market._auth_row(c, b.get("auth"), f"kiosk:{dev['id']}") if b.get("auth") else None
        m = market.menu(a["student_id"] if a else None)
        if a:
            m["coins"] = market.balance(c, a["student_id"])
        m["open"] = market.is_open()
        return ok(**m)

    @app.route("/api/kiosk/order", methods=["POST"])
    @kiosk_api
    def kiosk_order(dev):
        b = body()
        return ok(**market.kiosk_pay(dev, b.get("auth"), b.get("request_id"), b.get("items")))

    @app.route("/api/kiosk/reset", methods=["POST"])
    @kiosk_api
    def kiosk_reset(dev):
        market.drop_auth(body().get("auth"), f"kiosk:{dev['id']}")
        return ok()

    @app.route("/api/kiosk/staff", methods=["POST"])
    @kiosk_api
    def kiosk_staff(dev):
        """구석 3초 누르기 → 직원 PIN 확인(종료·새로고침·음성 설정). 틀리면 5번에 잠금."""
        market.staff_pin_ok(body().get("pin"), f"kiosk:{dev['id']}")
        return ok()

    # ------------------------------------------------ 산타 마켓 관리 화면 API
    def staff_api(fn):
        def w(*a, **k):
            if not xcg() or not _lan_ok():
                return err("잘못된 요청입니다.", 403)
            if not market.staff_screen_on():
                return err("지금은 관리 화면을 쓰지 않아요.", 403, mode_off=True)
            ss = market.staff_session(request.cookies.get(STAFF_COOKIE))
            if not ss:
                if request.cookies.get(KIOSK_COOKIE):
                    return err("키오스크에서는 쓸 수 없는 기능입니다.", 403)
                return err("직원 PIN 으로 들어와 주세요.", 401, staff_login=True)
            try:
                return fn(ss, *a, **k)
            except MarketError as e:
                return merr(e)
        w.__name__ = fn.__name__
        return w

    @app.route("/api/market/staff/login", methods=["POST"])
    def staff_login():
        if not xcg() or not _lan_ok():
            return err("잘못된 요청입니다.", 403)
        if not market.staff_screen_on():
            return err("지금은 관리 화면을 쓰지 않아요.", 403, mode_off=True)
        try:
            tok = market.staff_login(body().get("pin"), request.remote_addr or "?")
        except MarketError as e:
            return merr(e)
        resp = ok()
        resp.set_cookie(STAFF_COOKIE, tok, max_age=market.STAFF_SESSION_SEC, httponly=True, samesite="Strict", path="/")
        return resp

    @app.route("/api/market/staff/logout", methods=["POST"])
    def staff_logout():
        market.staff_logout(request.cookies.get(STAFF_COOKIE))
        resp = ok()
        resp.delete_cookie(STAFF_COOKIE, path="/")
        return resp

    @app.route("/api/market/staff/config")
    @staff_api
    def staff_config(ss):
        return ok(quick_amounts=market.amounts("market_quick_amounts"), plus_amounts=market.amounts("market_plus_amounts"),
                  student_pin=bool(market.setting("market_student_pin")), refund_min=int(market.setting("market_refund_min") or 0), admin=helpers["is_admin"](),
                  expires_at=ss["expires_at"], server_now=market.now(), **market.public_config())

    @app.route("/api/market/staff/menu")
    @staff_api
    def staff_menu(ss):
        return ok(**market.menu())

    @app.route("/api/market/staff/students")
    @staff_api
    def staff_students(ss):
        return ok(students=market.staff_search(request.args.get("q") or "", request.args.get("band")))

    @app.route("/api/market/staff/verify", methods=["POST"])
    @staff_api
    def staff_verify(ss):
        b = body()
        try:
            sid = int(b.get("student_id"))
        except (TypeError, ValueError):
            return err("학생을 골라 주세요.")
        return ok(**market.verify_student(sid, b.get("pin"), "staff"))

    @app.route("/api/market/staff/pay", methods=["POST"])
    @staff_api
    def staff_pay(ss):
        b = body()
        try:
            sid = int(b.get("student_id"))
        except (TypeError, ValueError):
            return err("학생을 골라 주세요.")
        r = market.staff_pay(sid, b.get("amount"), b.get("memo"), b.get("items"), b.get("request_id"), b.get("auth"))
        if not r.get("ok"):
            r = dict(r)
            r.pop("ok", None)
            return jsonify({"ok": False, "error": "코인이 부족해요.", "insufficient": True, **r}), 200
        return jsonify(r)

    @app.route("/api/market/staff/recent")
    @staff_api
    def staff_recent(ss):
        return ok(payments=market.recent(10), refund_min=int(market.setting("market_refund_min") or 0))

    @app.route("/api/market/staff/refund", methods=["POST"])
    @staff_api
    def staff_refund(ss):
        b = body()
        market.staff_pin_ok(b.get("pin"), "refund:" + (request.remote_addr or "?"))   # 환불은 직원 PIN 을 한 번 더
        try:
            oid = int(b.get("order_id"))
        except (TypeError, ValueError):
            return err("결제를 골라 주세요.")
        return ok(**market.refund(oid, "관리 화면"))

    @app.route("/api/market/staff/items/<int:iid>/sold_out", methods=["POST"])
    @staff_api
    def staff_sold_out(ss, iid):
        market.set_sold_out(iid, bool(body().get("sold_out")), "관리 화면")
        return ok(**market.menu())

    # ------------------------------------------------ 학생
    @app.route("/api/market/me")
    @student_required
    def market_me(st):
        return ok(enabled=market.enabled(), name=market.market_name(), orders=market.student_orders(st["id"]))

    @app.route("/api/market/info")
    @student_required
    def market_info(st):
        if not market.enabled():
            return err("지금은 마켓을 운영하지 않아요.", 403, market_off=True)
        c = db.connect()
        m = market.menu(st["id"])
        return ok(name=market.market_name(), coins=market.balance(c, st["id"]), open=market.is_open(), mode=market.mode(), **m)

    # ------------------------------------------------ 관리자
    def adm(fn):
        def w(*a, **k):
            try:
                return fn(*a, **k)
            except MarketError as e:
                return merr(e)
        w.__name__ = fn.__name__
        return admin_required(w)

    @app.route("/api/admin/market")
    @adm
    def adm_market():
        return ok(settings=market.admin_settings(), dashboard=market.dashboard(), devices=market.devices(), **market.admin_menu())

    @app.route("/api/admin/market/settings", methods=["POST"])
    @adm
    def adm_market_settings():
        return ok(settings=market.save_settings(body()), message="저장했습니다.")

    @app.route("/api/admin/market/open_here", methods=["POST"])
    @adm
    def adm_open_here():
        """v4.9.0 지금 이 기기(아이패드)를 키오스크로 연다. screen: kiosk(학생이 직접) | staff(선생님이 결제).
        학생용은 학생이 만지는 기기이므로 이 브라우저의 관리자·선생님·학생 로그인을 모두 끝낸다."""
        screen = body().get("screen")
        if screen == "staff":
            resp = ok(url="/santa-market")
            resp.set_cookie(STAFF_COOKIE, market.open_staff_here(request.remote_addr or "?"), max_age=market.STAFF_SESSION_ADMIN_SEC,
                            httponly=True, samesite="Strict", path="/")
            return resp
        if screen != "kiosk":
            return err("어떤 키오스크를 열지 골라 주세요.")
        from . import staff, station_api
        tok, name = market.open_kiosk_here(request.cookies.get(KIOSK_COOKIE), body().get("name"))
        market.staff_logout(request.cookies.get(STAFF_COOKIE))
        session.clear()
        resp = ok(url="/kiosk", device_name=name)
        for ck in (STAFF_COOKIE, staff.COOKIE, station_api.TEACHER_COOKIE):
            resp.delete_cookie(ck, path="/")
        resp.set_cookie(KIOSK_COOKIE, tok, max_age=KIOSK_COOKIE_SEC, httponly=True, samesite="Strict", path="/")
        return resp

    @app.route("/api/admin/market/staff_pin", methods=["POST"])
    @adm
    def adm_market_pin():
        n = market.set_staff_pin(body().get("pin"))
        return ok(message=f"직원 PIN 을 바꿨습니다. 관리 화면 로그인 {n}개를 끊었습니다.")

    @app.route("/api/admin/market/dashboard")
    @adm
    def adm_market_dash():
        return ok(**market.dashboard())

    @app.route("/api/admin/market/categories", methods=["POST"])
    @adm
    def adm_cat_add():
        return ok(id=market.save_category(None, body()))

    @app.route("/api/admin/market/categories/<int:cid>", methods=["POST"])
    @adm
    def adm_cat_edit(cid):
        return ok(id=market.save_category(cid, body()))

    def _item_payload():
        if request.files or request.form:
            b = {k: v for k, v in request.form.items()}
            f = request.files.get("file")
            key = None
            if f and f.filename:
                from .promo import UploadError
                data = f.read(config.MAX_UPLOAD_BYTES + 1)
                try:
                    key = market.save_image(data, f.filename)
                except UploadError as e:
                    raise MarketError(str(e))
            return b, key
        b = body()
        if b.get("preset"):   # v4.9.0 준비된 상품 그림
            return b, market.save_image(market.preset_data(str(b["preset"])), "preset.png")
        return b, None

    @app.route("/api/admin/market/presets/<key>.png")
    @adm
    def adm_preset_png(key):
        return Response(market.preset_data(key), mimetype="image/png", headers={"Cache-Control": "private, max-age=3600"})

    @app.route("/api/admin/market/items", methods=["POST"])
    @adm
    def adm_item_add():
        b, key = _item_payload()
        return ok(id=market.save_item(None, b, key), **market.admin_menu())

    @app.route("/api/admin/market/items/<int:iid>", methods=["POST"])
    @adm
    def adm_item_edit(iid):
        b, key = _item_payload()
        if "move" in b:
            market.move_item(iid, b["move"])
        elif "sold_out" in b and len(b) == 1:
            market.set_sold_out(iid, b["sold_out"] in (True, 1, "1", "true"), "관리자 PC")
        else:
            market.save_item(iid, b, key)
        return ok(**market.admin_menu())

    @app.route("/api/admin/market/pair", methods=["POST"])
    @adm
    def adm_pair():
        d = market.new_pair_code(body().get("name"))
        d["url"] = netinfo.base_url() + "/kiosk?code=" + d["code"]
        return ok(**d)

    @app.route("/api/admin/market/pair_qr.png")
    @admin_required
    def adm_pair_qr():
        code = request.args.get("code") or ""
        if not re.match(r"^\d{6}$", code):
            return Response(status=404)
        img = qrcode.make(netinfo.base_url() + "/kiosk?code=" + code, box_size=8, border=2)
        buf = io.BytesIO()
        img.save(buf, "PNG")
        return Response(buf.getvalue(), mimetype="image/png", headers={"Cache-Control": "no-store"})

    @app.route("/api/admin/market/devices/<int:did>/revoke", methods=["POST"])
    @adm
    def adm_revoke(did):
        market.revoke_device(did)
        return ok(devices=market.devices())

    @app.route("/api/admin/market/orders")
    @adm
    def adm_orders():
        a = request.args
        return ok(orders=market.orders(a.get("q") or "", a.get("day") or "", a.get("source") or "", a.get("status") or ""))

    @app.route("/api/admin/market/orders/<int:oid>/refund", methods=["POST"])
    @adm
    def adm_refund(oid):
        return ok(**market.refund(oid, "관리자 PC", admin=True))

    @app.route("/api/admin/market/orders.csv")
    @admin_required
    def adm_orders_csv():
        return Response(market.orders_csv(), mimetype="text/csv; charset=utf-8",
                        headers={"Content-Disposition": "attachment; filename=market_orders.csv"})

    @app.route("/api/admin/market/stats")
    @adm
    def adm_stats():
        return ok(**market.stats())
