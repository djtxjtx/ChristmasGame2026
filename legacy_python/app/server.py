"""Flask 웹 서버: 학생용 모바일 사이트, 교사용 관리자 사이트, NFC 태그 라우팅."""
import html
import json
import os
import re
import time
from urllib.parse import quote
from datetime import timedelta
from functools import wraps

from flask import Flask, Response, abort, jsonify, redirect, request, send_file, send_from_directory, session

from . import bootstrap, config, db, games_registry, levels, play, practice, promo, security, shop
from . import rank_groups as _rank_groups   # v3.4 학년대별 랭킹
from . import event_state as _event_state   # v3.6 행사 진행 상태(진행 중/종료됨)
from . import help_i18n                      # v3.4 도움말 번역(ru·zh)

PAGES_DIR = os.path.join(config.STATIC_DIR, "student")
ADMIN_DIR = os.path.join(config.STATIC_DIR, "admin")
TAG_CODE_RE = re.compile(r"^[A-Za-z0-9_\-]{1,24}$")
GAME_ID_RE = re.compile(r"^[a-z0-9_\-]{2,40}$")


def create_app(init=True):
    if init:
        bootstrap.init_all(backup=False)
    app = Flask(__name__, static_folder=None)
    app.secret_key = db.get_setting("secret_key")
    app.config.update(
        SESSION_COOKIE_HTTPONLY=True,
        SESSION_COOKIE_SAMESITE="Lax",
        SESSION_COOKIE_NAME="xmas_session",
        PERMANENT_SESSION_LIFETIME=timedelta(days=3),
        MAX_CONTENT_LENGTH=64 * 1024 * 1024,
        JSON_AS_ASCII=False,
    )
    app.json.ensure_ascii = False
    register(app)
    from . import cloud
    cloud.install(app)   # v4.7.0 인터넷 사이트 모드(CG_CLOUD=1)일 때만: __session 쿠키 묶기·캐시 금지·HSTS·ProxyFix
    return app


# ---------------------------------------------------------------- 공통 도우미

def page(name, folder=PAGES_DIR, **vars):
    with open(os.path.join(folder, name), encoding="utf-8") as f:
        text = f.read()
    for k, v in vars.items():
        text = text.replace("{{" + k + "}}", html.escape(str(v), quote=True))
    # v4.1.10 선물 상점 켬/끔: 모든 화면에 플래그 하나(<html data-shop>) + 상태별 문구({{shop:키}}, app/seed/shop_texts.json)
    from . import shopflag
    on = shopflag.enabled()
    text = text.replace('<html lang="ko"', '<html lang="ko" data-shop="' + ("on" if on else "off") + '"', 1)
    if "{{shop:" in text:
        tx = shopflag.texts(on)
        text = re.sub(r"\{\{shop:([a-z_]{1,40})\}\}", lambda m: html.escape(tx.get(m.group(1), ""), quote=True), text)
    # v4.8.3 인터넷 사이트 방식 표시(<html data-cloud>): 화면이 '학원 Wi-Fi 연결' 안내를 하지 않게
    from . import cloud
    if cloud.is_cloud():
        text = text.replace('<html lang="ko"', '<html lang="ko" data-cloud="on"', 1)
    # v4.5.0 🧪 리허설 띠: 모든 화면에 상태 플래그 + 공통 스크립트 하나(켜져 있을 때만 띠가 보임)
    on_r = practice.rehearsing()
    text = text.replace('<html lang="ko"', '<html lang="ko" data-rehearsal="' + ("on" if on_r else "off") + '" data-rehearsal-text="' +
                        html.escape(practice.banner_text(), quote=True) + '"', 1)
    # v4.6.0 포인트 이름: 학생·마켓·담당 선생님·랭킹 화면에서 보이는 '코인' 글자를 설정한 이름으로(관리자 PC 화면·DB·코드는 그대로)
    pn = ""
    if not os.path.abspath(folder).startswith((os.path.abspath(ADMIN_DIR), os.path.abspath(os.path.join(config.STATIC_DIR, "teacher")))):
        from . import staff as _staff
        pn = _staff.point_name()
        text = text.replace('<html lang="ko"', '<html lang="ko" data-point-name="' + html.escape(pn, quote=True) + '"', 1)
    # v4.8.1 화면 오류 처리(쉬운 말 띠 + 오류 기록) — 다른 스크립트보다 먼저 읽히게 <head> 맨 앞에
    text = text.replace("<head>", '<head><script src="/static/common/errlog.js?v=481"></script>', 1)
    i = text.rfind("</body>")
    if i >= 0:
        extra = '<script src="/static/common/rehearsal.js?v=450"></script>'
        if pn and pn != "코인":
            extra += '<script src="/static/common/pointname.js?v=460"></script>'
        text = text[:i] + extra + text[i:]
    resp = Response(text, mimetype="text/html")
    resp.headers["Cache-Control"] = "no-store"
    return resp


def message_page(title, body, link="/map", link_text="미션 지도로 가기", status=200, auto_go=0):
    # auto_go: 몇 초 뒤 link 로 자동 이동(0 = 안 함, v4.1.10 상점 끔 안내)
    r = page("message.html", title=title, body=body, link=link, link_text=link_text, auto_go=int(auto_go or 0))
    r.status_code = status
    return r


def err(msg, status=400, **extra):
    d = {"ok": False, "error": msg}
    d.update(extra)
    return jsonify(d), status


def body():
    d = request.get_json(silent=True)
    return d if isinstance(d, dict) else {}   # v4.8.1 목록·글자 등 dict 가 아닌 JSON 은 빈 요청으로


def current_student():
    sid = session.get("sid")
    if not sid:
        return None
    st = db.q1("SELECT * FROM students WHERE id=?", (sid,))
    if not st or st["disabled"] or st["session_ver"] != session.get("sv") or not practice.login_allowed(st):
        session.pop("sid", None)   # v4.5.0: 연습 학생은 리허설 중에만
        return None
    if not st["last_seen"] or time.time() - st["last_seen"] > 30:
        with db.tx() as c:
            c.execute("UPDATE students SET last_seen=? WHERE id=?", (time.time(), st["id"]))
    return st


def is_admin():
    if not session.get("admin"):
        return False
    return session.get("apv") == db.get_setting("admin_pw_ver", 0)


def remote_is_local():
    # 프록시 헤더는 신뢰하지 않는다(직접 접속한 주소만 사용)
    # v4.7.0 인터넷 사이트 모드에는 '서버 컴퓨터'가 없다 — 서버 컴퓨터 전용 기능(첫 설정·비밀번호 보기 등)은 늘 꺼짐
    from . import cloud
    if cloud.is_cloud():
        return False
    return security.is_local(request.remote_addr or "")


def sensitive_view_ok():
    """학생 비밀번호 보기·로그인 카드 인쇄·명단 결과 파일처럼 비밀번호가 보이는 관리자 기능.
    학원 PC 방식: HTTP(암호화 안 됨)라 서버 컴퓨터(localhost)에서만.
    v4.7.0 인터넷 사이트 방식: 모든 접속이 HTTPS 이고 관리자 로그인 뒤에만 열리므로 허용
    (첫 관리자 비밀번호 설정은 여전히 화면에서 불가 — remote_is_local 은 False)."""
    from . import cloud
    if cloud.is_cloud():
        return True
    return remote_is_local()


def student_required(fn):
    @wraps(fn)
    def w(*a, **k):
        st = current_student()
        if not st:
            return err("로그인이 필요해요.", 401, login_required=True)
        return fn(st, *a, **k)
    return w


def admin_required(fn):
    @wraps(fn)
    def w(*a, **k):
        if not is_admin():
            if request.cookies.get("xmas_teacher"):   # v4.1.2 호출판 로그인(선생님 4자리)으로는 관리자 기능을 열 수 없다
                return err("호출판에서는 쓸 수 없는 기능입니다.", 403)
            if request.cookies.get("xmas_kiosk") or request.cookies.get("xmas_market"):   # v4.2 키오스크·산타 마켓 관리 화면도 마찬가지
                return err("키오스크·마켓 관리 화면에서는 쓸 수 없는 기능입니다.", 403)
            if request.cookies.get("xmas_staff"):   # v4.6.0 담당 선생님 화면(/staff) 로그인으로도 관리자 기능은 열리지 않는다
                return err("담당 선생님 화면에서는 쓸 수 없는 기능입니다.", 403)
            return err("관리자 로그인이 필요합니다.", 401, admin_login=True)
        if request.method in ("POST", "PUT", "DELETE") and request.headers.get("X-CG") != "1":
            return err("잘못된 요청입니다.", 403)
        return fn(*a, **k)
    return w


def mode_label(m):
    return {"free": "자유 게임 모드", "tour": "NFC 미션 투어 모드", "ordered": "지정 순서 미션 모드"}.get(m, m)


def event_remaining():
    """v3.6: 행사 시간 제한 없음 — 남은 시간은 어디에도 표시하지 않는다(항상 None).
    예전 설정 event_minutes/event_start_at 은 DB 에 남겨 두고 사용만 중단한다."""
    return None


def game_icon_url(g):
    if g["icon_file"]:
        return f"/media/games/{g['icon_file']}"
    return None


# ---------------------------------------------------------------- 라우트 등록

def register(app):

    @app.after_request
    def headers(resp):
        resp.headers.setdefault("X-Content-Type-Options", "nosniff")
        resp.headers.setdefault("Referrer-Policy", "same-origin")
        resp.headers.setdefault("X-Frame-Options", "SAMEORIGIN")
        if request.path.startswith("/api/"):
            resp.headers["Cache-Control"] = "no-store"
        return resp

    # ------------------------------------------------ 정적 파일
    @app.route("/static/<path:p>")
    def static_files(p):
        r = send_from_directory(config.STATIC_DIR, p, max_age=300)
        return r

    @app.route("/games/<module>/<path:p>")
    def game_files(module, p):
        full = games_registry.module_file(module, p)
        if not full:
            abort(404)
        # 모듈 버전(?v=)이 주소에 붙으므로 길게 캐시해도 교체 시 새로 받는다
        return send_file(full, max_age=86400 if request.args.get("v") else 60)

    @app.route("/media/promo/<name>")
    def media_promo(name):
        if not re.match(r"^[0-9a-f]{20}_(s|p)\.webp$", name):
            abort(404)   # 원본(_orig)은 학생 스마트폰에 보내지 않는다
        return send_from_directory(promo.promo_dir(), name, max_age=31536000)

    @app.route("/media/products/<name>")
    def media_products(name):
        if not re.match(r"^[0-9a-f]{20}_(s|p)\.webp$", name):
            abort(404)
        return send_from_directory(os.path.join(config.data_dir(), "uploads", "products"), name, max_age=31536000)

    @app.route("/media/games/<name>")
    def media_games(name):
        if not re.match(r"^[0-9a-f]{20}_(s|p)\.webp$", name):
            abort(404)
        return send_from_directory(os.path.join(config.data_dir(), "uploads", "games"), name, max_age=31536000)

    @app.route("/favicon.ico")
    def favicon():
        return Response(status=204)

    # ------------------------------------------------ 학생 페이지
    @app.route("/")
    def index():
        return redirect("/map" if current_student() else "/login")

    @app.route("/t/<code>")
    def tag_entry(code):
        if not TAG_CODE_RE.match(code):
            return message_page("등록되지 않은 태그예요", "선생님께 알려 주세요.", status=404)
        tag = db.q1("SELECT * FROM tags WHERE code=?", (code.upper(),))
        key = request.args.get("k")
        if not tag:   # v4.10.1 하나로 합친 태그의 예전 코드 → 남은 태그로
            old = db.q1("SELECT * FROM tag_aliases WHERE code=?", (code.upper(),))
            tag = db.q1("SELECT * FROM tags WHERE code=?", (old["to_code"],)) if old else None
            if tag and (key == old["token"] or not old["require_token"]):
                key = tag["token"] if (key or tag["require_token"]) else None
        if not tag:
            return message_page("등록되지 않은 태그예요", "선생님께 알려 주세요.", status=404)
        from . import supervisor   # v3.5: 태그에 기록된 주소(Host) 기억 → 프로그램 창에서 IP 변경 경고
        from . import netinfo
        host = netinfo.seen_host(request.host)   # v4.8.3 인터넷 사이트: 구글 내부 주소가 아니라 사이트 주소
        supervisor.note_tag_host(host)
        from . import nfc_staff   # v4.6.4 NFC 등록 담당 휴대폰(xmas_staff, nfc)이면 학생 방문이 아니라 '찍어서 확인', 아니면 None
        via_qr = request.args.get("q") == "1"   # 인쇄된 QR 주소(?q=1) — NFC 태그 확인·미사용 시간에 세지 않음
        nfc_resp = nfc_staff.staff_scan(tag, host, key, via_qr, message_page)
        if nfc_resp is not None:
            return nfc_resp
        from . import tag_setup   # v3.8 등록 도우미 휴대폰(도우미 쿠키)이면 학생 화면 대신 '기록 확인' 화면, 아니면 None
        helper_resp = tag_setup.helper_scan(tag, host, key, message_page)
        if helper_resp is not None:
            return helper_resp
        if not tag["active"]:
            return message_page("현재 운영하지 않는 미션입니다", "다른 미션 태그를 찾아보세요!")
        if tag["require_token"] and key != tag["token"]:
            return message_page("태그 주소가 올바르지 않아요", "설치된 NFC 태그나 QR코드로 다시 접속해 주세요.")
        with db.tx() as c:
            c.execute("UPDATE tags SET access_count=access_count+1, last_access_at=? WHERE code=?", (time.time(), tag["code"]))
            if not via_qr:   # v4.6.4 마지막으로 NFC 로 찍힌 시각(행사 중 '오래 안 찍힌 태그' 확인)
                c.execute("UPDATE tags SET last_nfc_at=? WHERE code=?", (nfc_staff.now(), tag["code"]))
        if tag["nfc_off"] and not via_qr:   # v4.6.4 [잠시 끄기] — NFC 로는 안내만, 인쇄된 QR(?q=1)로는 그대로 열림
            return message_page("이 태그는 점검 중이에요", "근처 QR 을 찍어 주세요.")
        st = current_student()
        qs = [x for x in (("k=" + key) if key else "", "q=1" if via_qr else "") if x]
        nxt = "/t/" + tag["code"] + ("?" + "&".join(qs) if qs else "")
        admin = is_admin()
        if admin:   # 관리자 휴대폰으로 찍으면 '카드 확인' 기록 (카드에 주소가 제대로 써졌는지 검증)
            from . import tag_setup   # v3.8: 확인 시각 + 접속한 서버 주소(재기록 필요 판단)
            tag_setup.mark_verified(tag["code"], host, "admin")
        if tag["kind"] == "NEW":
            if admin:
                return message_page("✅ 카드 등록 확인: " + tag["code"],
                                    "이 카드가 정상적으로 읽혔어요. 관리자 컴퓨터 > NFC 태그 관리에서 이 카드(" + tag["code"] + ")에 게임을 지정하세요.",
                                    link="/teacher?tab=cards", link_text="카드 등록 화면으로")
            return message_page("아직 준비 중인 카드예요", "선생님이 곧 미션을 연결할 거예요. 다른 미션 카드를 찾아보세요!")
        if admin and not st and tag["kind"] in ("GAME", "JOIN", "SHOP"):
            g = play.game_row(tag["game_id"]) if tag["game_id"] else None
            from . import market as _mk, shopflag as _sf
            shop_what = (_mk.market_name() + " 안내") if (not _sf.enabled() and _mk.tag_active()) else "선물 상점"
            what = {"JOIN": "학생 회원가입", "SHOP": shop_what}.get(tag["kind"]) or ("미니게임: " + g["name"] if g else "미니게임(연결 안 됨)")
            state = "" if (tag["kind"] != "GAME" or (g and g["active"] and not g["archived"])) else " — ⚠️ 연결된 게임이 꺼져 있어요"
            return message_page("✅ 카드 확인: " + tag["code"], "연결: " + what + state + ". 학생 휴대폰으로 찍으면 이 기능이 열려요. 연결 변경은 관리자 컴퓨터 > NFC 태그 관리에서 해요.",
                                link="/teacher?tab=cards", link_text="카드 등록 화면으로")
        if tag["kind"] == "REAL":
            from . import awards
            act = awards.activity_by_id(tag["game_id"]) if tag["game_id"] else None
            if not act:
                return message_page("현재 운영하지 않는 현실 게임입니다", "선생님께 알려 주세요.")
            if is_admin():   # 선생님 휴대폰으로 찍으면 바로 타이머 시작
                return redirect("/teacher?real=" + act["id"] + "&auto=1")
            return message_page("🧑‍🏫 현실 게임: " + act["name"],
                                "선생님과 함께하는 현실 게임이에요! 선생님이 휴대폰으로 이 태그를 찍으면 시작돼요. 이기면 선생님이 코인·별을 줘요.",
                                link="/map" if st else "/login", link_text="미션 지도로 가기" if st else "로그인하기")
        if tag["kind"] == "TREASURE":   # v3.7 숨은 보물 (app/treasure.py) — 미션 아님, 1회 지급
            from . import treasure
            return treasure.handle_scan(tag, st, admin, nxt, message_page)
        if tag["kind"] == "JOIN":
            if not st and not db.get_setting("allow_signup", True):   # v3.5 현장 회원가입 꺼짐
                return message_page("선생님께 로그인 카드를 받으세요", "카드의 로그인 QR 을 찍거나 이름·비밀번호로 로그인해요.",
                                    link="/login", link_text="로그인하기")
            return redirect("/map?joined=1" if st else "/join")
        if tag["kind"] == "STATION":   # v4.1 현장 보드게임 태그 (app/station_api.py)
            from . import station_api
            return station_api.tag_scan(tag, st, admin, nxt, message_page)
        if not st:
            return redirect("/login?next=" + quote(nxt, safe="/?="))
        if tag["kind"] == "SHOP":
            from . import market, shopflag   # v4.2.0: 상점 끔 + 마켓 안내 태그 켬 → 마켓 안내(내 코인·메뉴 읽기 전용)
            if not shopflag.enabled() and market.tag_active():
                return redirect("/market")
            return redirect("/shop")
        game = play.game_row(tag["game_id"]) if tag["game_id"] else None
        if not game or not game["active"] or game["archived"]:
            return message_page("현재 운영하지 않는 미션입니다", "다른 미션 태그를 찾아보세요!")
        play.record_tag_visit(st["id"], tag)
        return redirect("/play/" + game["id"])

    @app.route("/join")
    def join_page():
        if not db.get_setting("allow_signup", True):   # v3.5 현장 회원가입 꺼짐
            return message_page("선생님께 로그인 카드를 받으세요", "카드의 로그인 QR 을 찍거나 이름·비밀번호로 로그인해요.",
                                link="/login", link_text="로그인하기")
        return page("join.html")

    @app.route("/login")
    def login_page():
        return page("login.html")

    @app.route("/map")
    def map_page():
        if not current_student():
            return redirect("/login?next=/map")
        return page("map.html")

    @app.route("/play/<game_id>")
    def play_page(game_id):
        if not GAME_ID_RE.match(game_id):
            abort(404)
        preview = request.args.get("preview") == "1"
        if preview and not is_admin():
            return redirect("/admin")
        if not preview and not current_student():
            return redirect("/login?next=/play/" + game_id)
        return page("play.html", game_id=game_id)

    @app.route("/shop")
    def shop_page():
        if not current_student():
            return redirect("/login?next=/shop")
        return page("shop.html")

    @app.route("/ranking")
    def ranking_page():
        return page("ranking.html", board="0", place="ranking")

    @app.route("/board")
    def board_page():
        if request.args.get("mode") == "awards":   # v3.6 시상 화면 (확정 순위, 3위→2위→1위 순차 공개)
            return page("awards.html")
        return page("ranking.html", board="1", place="board_ranking")

    @app.route("/board/all")
    def board_all_page():   # v4.10.5 모든 학생 랭킹(별 → 포인트 순)
        return page("board_all.html")

    @app.route("/teacher")
    def teacher_page():
        # 선생님 휴대폰 화면 (관리자 비밀번호로 로그인)
        r = page("teacher.html", folder=os.path.join(config.STATIC_DIR, "teacher"))
        return r

    @app.route("/net-test")
    def net_test_page():
        return page("nettest.html")

    # ------------------------------------------------ 학생 API
    @app.route("/api/ping")
    def api_ping():
        return jsonify({"ok": True, "time": time.time(), "server": config.APP_NAME, "version": config.VERSION})

    @app.route("/api/config")
    def api_config():
        return jsonify({"ok": True, "grades": levels.ALL_GRADES,
                        "grade_groups": [{"name": n, "grades": gs} for n, gs in levels.GRADE_GROUPS],
                        "allow_signup": bool(db.get_setting("allow_signup", True)),
                        "event_name": db.get_setting("event_name", ""),
                        "privacy_notice": db.get_setting("privacy_notice", "") or ""})   # v4.7.0 개인정보 안내(설정 문구)

    @app.route("/api/signup", methods=["POST"])
    def api_signup():
        if not db.get_setting("allow_signup", True):
            return err("지금은 회원가입을 받지 않아요. 선생님께 로그인 카드를 받으세요.")
        b = body()
        name = (b.get("name") or "").strip()
        grade = (b.get("grade") or "").strip()
        pin = (b.get("pin") or "").strip()
        if not security.valid_name(name):
            return err("이름은 한글 2~10자로 입력해 주세요.")
        if grade not in levels.ALL_GRADES:
            return err("학년을 선택해 주세요.")
        if not security.valid_pin(pin):
            return err("비밀번호는 숫자 4~8자리로 입력해 주세요.")
        try:
            with db.tx() as c:
                cur = c.execute(
                    "INSERT INTO students(name,grade,pin_hash,pin_enc,created_at,last_seen) VALUES(?,?,?,?,?,?)",
                    (name, grade, security.hash_secret(pin), security.enc_pin(pin), time.time(), time.time()),
                )
                sid = cur.lastrowid
        except Exception as e:  # UNIQUE 위반
            if "UNIQUE" in str(e):
                return err("이미 같은 이름이 있어요. 로그인하거나, 선생님께 다른 이름(예: 이름 뒤에 반 표시)을 여쭤 보세요.", 409)
            raise
        session.permanent = True
        session["sid"] = sid
        session["sv"] = 1
        return jsonify({"ok": True})

    @app.route("/api/login", methods=["POST"])
    def api_login():
        b = body()
        name = (b.get("name") or "").strip()
        pin = (b.get("pin") or "").strip()
        st = db.q1("SELECT * FROM students WHERE name=?", (name,))
        now = time.time()
        if not st or st["disabled"]:
            return err("이름 또는 비밀번호가 맞지 않아요.", 401)
        if not practice.login_allowed(st):
            return err("연습 학생은 리허설 때만 로그인할 수 있어요.", 403)
        if st["locked_until"] > now:
            return err(f"비밀번호를 여러 번 틀렸어요. {int(st['locked_until'] - now) // 60 + 1}분 뒤에 다시 시도하거나 선생님께 말씀해 주세요.", 429)
        if not security.check_secret(pin, st["pin_hash"]):
            with db.tx() as c:
                fc = st["fail_count"] + 1
                lock = now + 300 if fc >= 8 else 0
                c.execute("UPDATE students SET fail_count=?, locked_until=? WHERE id=?", (0 if lock else fc, lock, st["id"]))
            return err("이름 또는 비밀번호가 맞지 않아요.", 401)
        with db.tx() as c:
            c.execute("UPDATE students SET fail_count=0, last_seen=? WHERE id=?", (now, st["id"]))
        session.permanent = True
        session["sid"] = st["id"]
        session["sv"] = st["session_ver"]
        return jsonify({"ok": True})

    @app.route("/api/logout", methods=["POST"])
    def api_logout():
        session.pop("sid", None)
        session.pop("sv", None)
        return jsonify({"ok": True})

    def notifications(st):
        from . import shopflag   # v4.1.10: 상점 끔이면 새 교환 알림을 보내지 않음(지난 알림은 알림함에 남음)
        if not shopflag.enabled():
            rows = []
        else:
            rows = db.q(
                "SELECT o.id, o.status, o.reject_reason, p.name FROM orders o JOIN products p ON p.id=o.product_id "
                "WHERE o.student_id=? AND o.student_seen=0 AND o.status IN ('approved','rejected')", (st["id"],))
        out = [{"type": "order", "id": r["id"], "status": r["status"], "product": r["name"], "reason": r["reject_reason"] or ""} for r in rows]
        for r in db.q("SELECT id, kind, delta, stars, activity, memo FROM coin_ledger WHERE student_id=? AND kind IN ('teacher','duel') "
                      "AND student_seen=0 ORDER BY id", (st["id"],)):
            out.append({"type": "award", "kind": r["kind"], "id": r["id"], "coins": r["delta"], "stars": r["stars"],
                        "activity": r["activity"] or "", "memo": r["memo"] or ""})
        return out

    @app.route("/api/me/status")
    @student_required
    def api_status(st):
        prog = play.progress(st["id"])
        return jsonify({"ok": True, "me": play.student_summary(st),
                        "progress": {k: prog[k] for k in ("total", "completed", "remaining", "rate", "all_complete")},
                        "notifications": notifications(st), "event_remaining": event_remaining(),
                        "event": _event_state.public_status(),
                        "help_lang": help_i18n.student_lang(st)})

    @app.route("/api/notifications/seen", methods=["POST"])
    @student_required
    def api_notif_seen(st):
        ids = [int(i) for i in (body().get("ids") or []) if str(i).isdigit()]
        if ids:
            with db.tx() as c:
                c.execute(f"UPDATE orders SET student_seen=1 WHERE student_id=? AND id IN ({','.join('?' * len(ids))})", [st["id"]] + ids)
        aids = [int(i) for i in (body().get("award_ids") or []) if str(i).isdigit()]
        if aids:
            with db.tx() as c:
                c.execute(f"UPDATE coin_ledger SET student_seen=1 WHERE student_id=? AND kind IN ('teacher','duel') AND id IN ({','.join('?' * len(aids))})",
                          [st["id"]] + aids)
        return jsonify({"ok": True})

    def rank_of(student_id):
        from . import treasure   # v3.7: 랭킹 점수 = coins_earned (보물 코인 랭킹 제외 설정 시 - treasure_coins)
        sc = treasure.score_sql()
        st = db.q1(f"SELECT {sc} AS coins_earned, stars, created_at FROM students WHERE id=?", (student_id,))
        if not st:
            return None
        r = db.q1(
            f"SELECT COUNT(*)+1 AS r FROM students WHERE disabled=0{practice.real_students()} AND {sc}>?",   # v3.4: 같은 코인 = 같은 순위
            (st["coins_earned"],))
        return r["r"]

    @app.route("/api/map")
    @student_required
    def api_map(st):
        mode = db.get_setting("mode", "tour")
        prog = play.progress(st["id"])
        visited = play.visited_games(st["id"])
        tbg = play.tags_by_game()
        comps = {r["game_id"]: r for r in db.q("SELECT * FROM completions WHERE student_id=?", (st["id"],))}
        games = []
        for g in play.active_games():
            ok, reason = play.can_play(st["id"], g, mode, prog)
            c = comps.get(g["id"])
            loc = ", ".join(t["location"] for t in tbg.get(g["id"], []) if t["location"])
            games.append({
                "id": g["id"], "name": g["name"], "icon_emoji": g["icon_emoji"], "icon_url": game_icon_url(g),
                "done": g["id"] in prog["done_ids"], "stars": c["best_stars"] if c else 0,
                "playable": ok, "reason": reason, "visited": g["id"] in visited,
                "hint": g["hint"] or "", "location": loc, "paused": bool(g["paused"]),
                "map_x": g["map_x"], "map_y": g["map_y"],
            })
        from . import crowd   # 붐비지 않는 미션 안내: 색·단계 글자만(인원·이름 없음), 30초 캐시
        crowd_badges, crowd_rec = crowd.map_info(st["id"], mode, prog, play.active_games())
        for gm in games:
            gm["crowd"] = crowd_badges.get(gm["id"])
        return jsonify({
            "recommend": crowd_rec, "crowd_refresh_sec": crowd.CACHE_SEC,
            "ok": True, "me": play.student_summary(st), "mode": mode, "mode_label": mode_label(mode),
            "progress": {k: prog[k] for k in ("total", "completed", "remaining", "rate", "all_complete")},
            "games": games, "rank": rank_of(st["id"]) if db.get_setting("show_ranking_to_students", True) else None,
            "rank_band": _rank_groups.position(st["id"]) if db.get_setting("show_ranking_to_students", True) else None,
            "event_name": db.get_setting("event_name", ""), "notifications": notifications(st),
            "event_remaining": event_remaining(), "event": _event_state.public_status(),
        })

    @app.route("/api/play/<game_id>/info")
    def api_play_info(game_id):
        preview = request.args.get("preview") == "1" and is_admin()
        st = None if preview else current_student()
        if not preview and not st:
            return err("로그인이 필요해요.", 401, login_required=True)
        g = play.game_row(game_id)
        if not g or (not preview and (g["archived"] or not g["active"])):
            return jsonify({"ok": False, "title": "현재 운영하지 않는 미션입니다", "error": "다른 미션을 찾아보세요!"}), 404
        mod = games_registry.get_module(g["module"])
        if not mod or not mod["valid"]:
            return jsonify({"ok": False, "title": "미션을 준비 중이에요", "error": "선생님께 알려 주세요."}), 503
        names = levels.level_names()
        if preview:
            diff = request.args.get("difficulty") if request.args.get("difficulty") in levels.LEVEL_KEYS else "lv1"
            ok, reason = True, ""
        else:
            diff = play.difficulty_for(st)
            ok, reason = play.can_play(st["id"], g)
            from . import event_state
            if not event_state.can_start_game():
                ok, reason = False, event_state.ended_msg()
        # 한 단계 쉽게 / 지금 단계 / 한 단계 어렵게 (lv1 → 보조 모드, lv6 → 도전 모드)
        shift_options = {}
        for step in (-1, 0, 1):
            lv, md, pct = levels.shifted(diff, step)
            label = names.get(lv, lv) + {"assist": " · 보조 모드", "challenge": " · 도전 모드"}.get(md, "")
            shift_options[str(step)] = {"level": lv, "mode": md, "coin_pct": pct, "label": label,
                                        "demo_sec": levels.demo_seconds(lv, md)}
        if preview and request.args.get("mode") in ("assist", "challenge"):
            shift_options["0"]["mode"] = request.args.get("mode")
            shift_options["0"]["demo_sec"] = levels.demo_seconds(diff, request.args.get("mode"))
        table = json.loads(g["coins_by_stars_json"] or "[0]")
        best = max(table) if table else 0
        need = int(g["min_stars_complete"] or 0)
        # 보상 안내는 한 줄로
        rtext = f"⭐{need}개 이상이면 미션 완료!" if need > 0 else "끝까지 하면 미션 완료!"
        coins_badge = f"최대 🪙{best}" if best else ""
        if st:
            comp = db.q1("SELECT * FROM completions WHERE student_id=? AND game_id=?", (st["id"], g["id"]))
            if comp and g["reward_limit"] > 0 and comp["rewarded_plays"] >= g["reward_limit"]:
                coins_badge = "🪙 받음"
        video = games_registry.howto_video(mod)
        return jsonify({
            "ok": True, "playable": ok, "block_reason": reason, "difficulty": diff,
            "difficulty_label": names.get(diff, diff), "reward_text": rtext, "reward_coins": coins_badge,
            "shift_options": shift_options, "allow_shift": bool(db.get_setting("allow_level_shift", True)) and not preview,
            "game": {"id": g["id"], "name": g["name"], "description": g["description"], "howto": g["howto"],
                     "icon_emoji": g["icon_emoji"], "icon_url": game_icon_url(g),
                     "orientation": mod["manifest"].get("orientation", g["orientation"]),
                     "version": mod["version"],
                     "entry_url": f"/games/{g['module']}/{mod['manifest']['entry']}?v={mod['version']}",
                     "style_url": (f"/games/{g['module']}/{mod['manifest']['style']}?v={mod['version']}" if mod["manifest"].get("style") else None),
                     "asset_base": f"/games/{g['module']}/",
                     "howto_cards": games_registry.effective_cards(mod["manifest"], g["howto_cards_json"]),
                     "howto_video": (f"/games/{g['module']}/{video}?v={mod['version']}" if video else None)},
        })

    def owner_check(st, admin_preview):
        def ok(s):
            if s["preview"]:
                return admin_preview
            return st is not None and s["student_id"] == st["id"]
        return ok

    def session_actor():
        return current_student(), is_admin()

    @app.route("/api/session/start", methods=["POST"])
    def api_session_start():
        b = body()
        st, adm = session_actor()
        preview = bool(b.get("preview")) and adm
        if not preview and not st:
            return err("로그인이 필요해요.", 401, login_required=True)
        g = play.game_row(str(b.get("game_id") or ""))
        if not g:
            return err("현재 운영하지 않는 미션입니다.", 404)
        if preview:
            diff = b.get("difficulty") if b.get("difficulty") in levels.LEVEL_KEYS else "lv1"
            mode = b.get("mode") if b.get("mode") in ("assist", "challenge") else "normal"
            base, pct = diff, 100
        else:
            from . import event_state
            if not event_state.can_start_game():   # v3.6: [행사 종료] 후 새 게임 시작 차단
                return err(event_state.ended_msg(), 403, event_ended=True)
            ok, reason = play.can_play(st["id"], g)
            if not ok:
                return err(reason, 403)
            base = play.difficulty_for(st)
            try:
                step = int(b.get("shift") or 0)
            except (TypeError, ValueError):
                step = 0
            if not db.get_setting("allow_level_shift", True):
                step = 0
            diff, mode, pct = levels.shifted(base, step)
        data, e = play.start_session(None if preview else st["id"], g, diff, preview=preview, mode=mode, coin_pct=pct, base_level=base)
        if e:
            return err(e, 503)
        data["ok"] = True
        return jsonify(data)

    @app.route("/api/session/pause", methods=["POST"])
    def api_session_pause():
        st, adm = session_actor()
        play.pause_session(str(body().get("session_id") or ""), owner_check(st, adm))
        return jsonify({"ok": True})

    @app.route("/api/session/resume", methods=["POST"])
    def api_session_resume():
        st, adm = session_actor()
        return jsonify(play.resume_session(str(body().get("session_id") or ""), owner_check(st, adm)))

    @app.route("/api/session/abandon", methods=["POST"])
    def api_session_abandon():
        st, adm = session_actor()
        play.abandon_session(str(body().get("session_id") or ""), owner_check(st, adm))
        return jsonify({"ok": True})

    @app.route("/api/session/submit", methods=["POST"])
    def api_session_submit():
        st, adm = session_actor()
        b = body()
        resp, code = play.submit_result(str(b.get("session_id") or ""), str(b.get("submit_key") or ""),
                                        b.get("result"), owner_check(st, adm))
        return jsonify(resp), code

    @app.route("/api/shop")
    @student_required
    def api_shop(st):
        prods = []
        sponsors = {r["id"]: r for r in db.q("SELECT * FROM sponsors")}
        badge_slot = db.q1("SELECT enabled FROM promo_slots WHERE key='product_badge'")
        badges_on = bool(badge_slot and badge_slot["enabled"]) and not db.get_setting("promo_global_off", False)
        now = time.time()
        conn = db.connect()
        for p in db.q("SELECT * FROM products WHERE active=1 ORDER BY sort_order, id"):
            free = p["stock"] - shop.reserved_stock(conn, p["id"])
            sp = sponsors.get(p["sponsor_id"]) if p["sponsor_id"] else None
            badge = None
            if badges_on and p["show_sponsor"] and sp and promo._visible_now(sp, now):
                badge = f"{sp['name']} 협찬"
            prods.append({"id": p["id"], "name": p["name"], "description": p["description"], "price": p["price"],
                          "available": max(0, free), "limit": p["per_student_limit"],
                          "mine": shop.student_qty(conn, st["id"], p["id"]),
                          "image": f"/media/products/{p['image_file']}_s.webp" if p["image_file"] else None,
                          "badge": badge})
        orders = [dict(r) for r in db.q(
            "SELECT o.id,o.qty,o.price_each,o.status,o.created_at,o.reject_reason,p.name FROM orders o "
            "JOIN products p ON p.id=o.product_id WHERE o.student_id=? ORDER BY o.id DESC LIMIT 30", (st["id"],))]
        return jsonify({"ok": True, "me": play.student_summary(st), "products": prods, "orders": orders,
                        "notifications": notifications(st),
                        "shop_open": not bool(db.get_setting("shop_closed", False))})   # v3.6 event_state.shop_open()

    @app.route("/api/shop/order", methods=["POST"])
    @student_required
    def api_shop_order(st):
        b = body()
        try:
            ok, msg = shop.request_order(st["id"], int(b.get("product_id")), int(b.get("qty") or 1))
        except (TypeError, ValueError):
            return err("잘못된 요청이에요.")
        return (jsonify({"ok": True, "message": msg}) if ok else err(msg))

    @app.route("/api/shop/cancel", methods=["POST"])
    @student_required
    def api_shop_cancel(st):
        try:
            ok = shop.cancel_order(st["id"], int(body().get("order_id")))
        except (TypeError, ValueError):
            ok = False
        return jsonify({"ok": ok}) if ok else err("취소할 수 없는 신청이에요.")

    def ranking_rows(limit):
        from . import treasure   # v3.7: 랭킹 점수 식(보물 코인 포함/제외 설정)
        sc = treasure.score_sql()
        rows = db.q(f"SELECT id,name,grade,{sc} AS coins_earned,stars FROM students WHERE disabled=0{practice.real_students()} "
                    f"ORDER BY {sc} DESC, stars DESC, created_at ASC LIMIT ?", (limit,))
        out, prev, rank = [], None, 0
        for i, r in enumerate(rows):
            key = r["coins_earned"]   # v3.4: 같은 코인 = 같은 순위(표시 순서만 별·가입순)
            if key != prev:
                rank = i + 1
                prev = key
            out.append({"rank": rank, "name": r["name"], "grade": r["grade"], "coins": r["coins_earned"], "stars": r["stars"]})
        return out

    @app.route("/api/ranking")
    def api_ranking():
        board = request.args.get("board") == "1"
        st = current_student()
        if not board and not db.get_setting("show_ranking_to_students", True):
            return err("랭킹이 공개되지 않았어요.", 403)
        n = int(db.get_setting("ranking_size", 20) or 20)
        total = db.q1(f"SELECT COUNT(*) AS c FROM students WHERE disabled=0{practice.real_students()}")["c"]
        from . import treasure   # v3.7 랭킹 점수
        return jsonify({"ok": True, "rows": ranking_rows(n if not board else max(n, 30)), "total": total,
                        "me": ({"rank": rank_of(st["id"]), "name": st["name"], "coins": treasure.score_of(st)} if st else None),
                        "event_name": db.get_setting("event_name", ""), "event_remaining": event_remaining(),
                        "updated": time.time()})

    @app.route("/api/promo")
    def api_promo():
        keys = [k for k in (request.args.get("slots") or "").split(",") if re.match(r"^[a-z_]{2,30}$", k)][:12]
        nocount = request.args.get("nocount") == "1" and is_admin()
        from . import shopflag   # v4.1.10: 상점 끔이면 상점 전용 슬롯(shop_top·product_badge)은 표시 안 함(협찬 데이터는 그대로)
        hide = shopflag.hidden_promo_slots()
        keys = [k for k in keys if k not in hide]
        return jsonify({"ok": True, "slots": promo.resolve_slots(keys, count_stats=not nocount)})

    @app.route("/api/event")
    def api_event():
        return jsonify({"ok": True, **promo.event_info()})

    # ------------------------------------------------ 관리자
    from . import admin_api
    admin_api.register_admin(app, helpers={
        "page": page, "err": err, "body": body, "admin_required": admin_required, "is_admin": is_admin,
        "remote_is_local": remote_is_local, "sensitive_view_ok": sensitive_view_ok, "ranking_rows": ranking_rows, "event_remaining": event_remaining,
        "mode_label": mode_label, "ADMIN_DIR": ADMIN_DIR,
    })
    # v3.5 명단 일괄 등록·로그인 카드·바로 로그인 QR(/l/<token>) (app/roster.py)
    from . import roster
    roster.register_roster(app, helpers={"err": err, "body": body, "admin_required": admin_required, "is_admin": is_admin,
                                         "remote_is_local": sensitive_view_ok, "message_page": message_page})
    # v3.4 도움말 번역 ru·zh (app/help_i18n.py) + 내 정보(/me)
    help_i18n.register(app, helpers={"page": page, "err": err, "body": body, "current_student": current_student,
                                     "student_required": student_required, "admin_required": admin_required})
    # v3.4 학년대별 랭킹 (app/rank_groups.py)
    _rank_groups.register(app, helpers={"err": err, "body": body, "admin_required": admin_required,
                                        "current_student": current_student, "event_remaining": event_remaining})
    # v3.6 선물 교환 일괄 승인·수령 확인 (app/pickup.py)
    from . import pickup as _pickup
    _pickup.register(app, helpers={"err": err, "body": body, "admin_required": admin_required, "is_admin": is_admin,
                                   "current_student": current_student, "page": page, "ADMIN_DIR": ADMIN_DIR})
    # v3.6 최종 순위 확정·시상·최종 결과 Excel·인증서·결과 백업 (app/final_results.py)
    from . import final_results as _final
    _final.register(app, helpers={"err": err, "body": body, "admin_required": admin_required})
    # v3.7 전체 공지 · 🙋 선생님 도와주세요 (app/announce.py, app/helpreq.py, 기존 주기 조회 응답에 덧붙임: app/notice_feed.py)
    from . import notice_feed as _notice_feed
    _notice_feed.register(app, helpers={"err": err, "body": body, "admin_required": admin_required,
                                        "student_required": student_required, "current_student": current_student})
    # v3.7 숨은 보물 태그 (app/treasure.py)
    from . import treasure as _treasure
    _treasure.register(app, helpers={"err": err, "body": body, "admin_required": admin_required,
                                     "student_required": student_required, "current_student": current_student,
                                     "page": page, "message_page": message_page})
    # v3.8 휴대폰 한 대로 NFC 태그 등록(등록 도우미 /setup, 기록 순서표, 업체 주문 CSV) (app/tag_setup.py)
    from . import tag_setup as _tag_setup
    _tag_setup.register(app, helpers={"err": err, "body": body, "admin_required": admin_required, "is_admin": is_admin,
                                      "page": page, "message_page": message_page})
    # v4.1~v4.1.8 현장 보드게임·선생님 호출판·경기 타이머 (app/stations.py, app/station_api.py)
    from . import station_api as _station_api
    _station_api.register(app, helpers={"err": err, "body": body, "admin_required": admin_required, "is_admin": is_admin,
                                        "student_required": student_required, "current_student": current_student,
                                        "page": page, "message_page": message_page})
    from . import station_board as _station_board   # v4.10.0 현장 게임 관리자 화면(/manage/<id>)
    _station_board.register(app, helpers={"err": err, "body": body, "is_admin": is_admin, "page": page, "message_page": message_page})
    # v4.1.10 선물 상점 켜기·끄기 — 상점 API·화면을 한 곳에서 막음 (app/shopflag.py)
    from . import shopflag as _shopflag
    _shopflag.register(app, helpers={"err": err, "admin_required": admin_required, "message_page": message_page})
    # v4.2.0~v4.2.2 🎅 산타 마켓: 키오스크·관리 화면·학생 안내·관리자 (app/market.py, app/market_api.py)
    from . import market_api as _market_api
    _market_api.register(app, helpers={"err": err, "body": body, "admin_required": admin_required, "is_admin": is_admin,
                                       "student_required": student_required, "current_student": current_student,
                                       "page": page, "message_page": message_page})
    # v4.1.9 학생 알림 상자·알림함 (app/student_notices.py)
    from . import easy_admin as _easy   # v4.4.0 쉬운 관리 모드(/admin/easy) — 기존 관리자 API 를 그대로 씀
    _easy.register(app, helpers={"page": page, "err": err, "body": body, "admin_required": admin_required, "is_admin": is_admin,
                                 "ADMIN_DIR": ADMIN_DIR})

    from . import rehearsal_api as _rehearsal_api   # v4.5.0 🧪 리허설 · 🎅 산타 출동 타임
    _rehearsal_api.register(app, helpers={"err": err, "body": body, "admin_required": admin_required})

    from . import coinadj as _coinadj   # v4.3.1~v4.3.2 관리자 코인 차감·되돌리기·코인 조정 기록
    _coinadj.register(app, helpers={"err": err, "body": body, "admin_required": admin_required})

    @app.route("/api/me/ledger")
    @student_required
    def api_me_ledger(st):   # v4.3.1 학생 [내 정보] 코인 내역(지급·사용·차감·되돌리기)
        from . import awards
        return jsonify({"ok": True, "ledger": [{"what": x["what"], "coins": x["coins"], "at": x["at"], "cancelled": x["cancelled"]}
                                               for x in awards.student_ledger(st["id"], 50)]})

    from . import staff_api as _staff_api   # v4.6.0~v4.6.3 담당 선생님 화면(/staff)·담당자 관리·산타 마켓 포인트 주기·빼기
    _staff_api.register(app, helpers={"err": err, "body": body, "admin_required": admin_required, "is_admin": is_admin,
                                      "page": page, "message_page": message_page})

    from . import student_notices as _student_notices
    _student_notices.register(app, helpers={"student_required": student_required, "body": body})
    # v4.8.0 협찬 아이템 (app/sponsor_items.py)
    from . import sponsor_items as _sponsor_items
    _sponsor_items.register(app, helpers={"err": err, "body": body, "admin_required": admin_required,
                                          "student_required": student_required, "current_student": current_student, "page": page})
    # v4.8.1 오류 기록: 화면 오류 보고(/api/client-error)·관리자 [오류 기록]·쉬운 말 오류 화면(404·500)
    from . import errlog as _errlog
    _errlog.register(app, helpers={"err": err, "body": body, "admin_required": admin_required, "message_page": message_page})
