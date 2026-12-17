"""v4.8.1 오류 기록 — 화면(JavaScript)·서버에서 난 오류를 모아 관리자 전문가 모드 [오류 기록]에서 본다.

- 학생·선생님 화면에는 쉬운 말만 보인다(static/common/errlog.js 의 "잠시 문제가 생겼어요" 띠, 서버 오류는 한국어 JSON·안내 화면).
- 실제 오류 내용은 여기(DB 표 client_errors)와 서버 로그(logs/server.log)에 남긴다: 시각, 화면 주소, 기기·브라우저, 오류 메시지.
- 개인정보: 학생 이름은 남기지 않고 학생 번호(students.id)만 남긴다. 비밀번호·토큰·쿼리 문자열(?뒤)은 남기지 않는다.
- 표는 CREATE IF NOT EXISTS 로만 만든다. 학생 데이터가 아니므로 오래된 오류는 MAX_ROWS 를 넘을 때 오래된 것부터 정리한다.
"""
import io
import logging
import re
import threading
import time

from . import db

MAX_ROWS = 5000            # 표에 남길 최대 줄 수(넘으면 오래된 오류부터 정리)
RATE_PER_MIN = 30          # 한 기기(IP)에서 1분에 받을 최대 보고 수(같은 오류가 끝없이 반복될 때 서버 보호)
_rate = {}
_rate_lock = threading.Lock()
log = logging.getLogger("cg.errlog")

SCHEMA = """
CREATE TABLE IF NOT EXISTS client_errors (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  at REAL NOT NULL,
  kind TEXT NOT NULL DEFAULT 'js',
  page TEXT NOT NULL DEFAULT '',
  device TEXT NOT NULL DEFAULT '',
  browser TEXT NOT NULL DEFAULT '',
  who TEXT NOT NULL DEFAULT '',
  message TEXT NOT NULL DEFAULT '',
  detail TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS idx_client_errors_at ON client_errors(at);
"""


def ensure_schema():
    with db.tx() as c:   # 한 문장씩(멱등)
        for stmt in [s.strip() for s in SCHEMA.split(";") if s.strip()]:
            c.execute(stmt)


def _clean(v, n):
    s = str(v if v is not None else "")
    s = re.sub(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]", "", s).strip()
    return s[:n]


def clean_page(p):
    """화면 주소에서 ?뒤(토큰·이름이 들어갈 수 있음)와 #뒤를 뗀다."""
    p = _clean(p, 300)
    p = re.sub(r"^https?://[^/]+", "", p)
    p = p.split("?")[0].split("#")[0]
    # 로그인 카드 주소(/l/<토큰>)·설치 주소(/setup/<토큰>)의 토큰은 가린다
    p = re.sub(r"^/(l|setup)/[^/]+", r"/\1/…", p)
    return p[:200] or "/"


def device_of(ua):
    ua = ua or ""
    if "iPhone" in ua:
        dev = "아이폰"
    elif "iPad" in ua or ("Macintosh" in ua and "Mobile" in ua):
        dev = "아이패드"
    elif "Android" in ua:
        dev = "안드로이드"
    elif "Windows" in ua:
        dev = "윈도우 PC"
    elif "Macintosh" in ua:
        dev = "맥"
    else:
        dev = "기타"
    if "KAKAOTALK" in ua:
        br = "카카오톡"
    elif "NAVER" in ua:
        br = "네이버"
    elif "SamsungBrowser" in ua:
        br = "삼성 인터넷"
    elif "Edg/" in ua:
        br = "엣지"
    elif "CriOS" in ua or ("Chrome/" in ua and "Chromium" not in ua):
        br = "크롬"
    elif "FxiOS" in ua or "Firefox/" in ua:
        br = "파이어폭스"
    elif "Safari/" in ua:
        br = "사파리"
    else:
        br = "기타"
    return dev, br


def rate_ok(ip):
    now = time.time()
    with _rate_lock:
        xs = [t for t in _rate.get(ip, []) if now - t < 60]
        if len(xs) >= RATE_PER_MIN:
            _rate[ip] = xs
            return False
        xs.append(now)
        _rate[ip] = xs
        if len(_rate) > 2000:   # 오래된 IP 정리(메모리만)
            for k in [k for k, v in _rate.items() if not v or now - v[-1] > 120]:
                _rate.pop(k, None)
        return True


def record(kind, page, ua, who, message, detail=""):
    dev, br = device_of(ua)
    row = (time.time(), _clean(kind, 10) or "js", clean_page(page), dev, br, _clean(who, 40),
           _clean(message, 300) or "(내용 없음)", _clean(detail, 1500))
    log.warning("화면 오류 [%s] %s %s/%s %s: %s", row[1], row[2], dev, br, row[5] or "-", row[6])
    try:
        with db.tx() as c:
            c.execute("INSERT INTO client_errors(at,kind,page,device,browser,who,message,detail) VALUES(?,?,?,?,?,?,?,?)", row)
            n = c.execute("SELECT COUNT(*) FROM client_errors").fetchone()[0]
            if n > MAX_ROWS:
                c.execute("DELETE FROM client_errors WHERE id IN (SELECT id FROM client_errors ORDER BY id LIMIT ?)", (n - MAX_ROWS,))
    except Exception:   # 오류 기록이 실패해도 원래 화면·요청은 계속
        log.exception("오류 기록 저장 실패")


def _row(r):
    return {"id": r["id"], "at": r["at"], "kind": r["kind"], "page": r["page"], "device": r["device"], "browser": r["browser"],
            "who": r["who"], "message": r["message"], "detail": r["detail"]}


def recent(limit=200):
    return [_row(r) for r in db.q("SELECT * FROM client_errors ORDER BY id DESC LIMIT ?", (int(limit),))]


def groups(limit=100):
    """같은 오류 묶어 보기: 종류·화면·메시지가 같으면 한 줄(횟수·처음·마지막·기기 종류)."""
    rows = db.q("SELECT kind, page, message, COUNT(*) AS n, MIN(at) AS first, MAX(at) AS last, "
                "GROUP_CONCAT(DISTINCT device || ' ' || browser) AS devices FROM client_errors "
                "GROUP BY kind, page, message ORDER BY last DESC LIMIT ?", (int(limit),))
    return [{"kind": r["kind"], "page": r["page"], "message": r["message"], "count": r["n"], "first": r["first"],
             "last": r["last"], "devices": sorted(set((r["devices"] or "").split(",")))} for r in rows]


def total():
    return db.q1("SELECT COUNT(*) AS n FROM client_errors")["n"]


def _xsafe(v):
    s = "" if v is None else str(v)
    return "'" + s if s[:1] in ("=", "+", "-", "@") else s


_KIND = {"server": "서버", "input": "잘못된 입력"}


def xlsx():
    from openpyxl import Workbook
    from openpyxl.styles import Font

    def ts(v):
        return time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(v)) if v else ""
    wb = Workbook()
    ws = wb.active
    ws.title = "오류 목록"
    ws.append(["번호", "시각", "종류", "화면 주소", "기기", "브라우저", "누구", "오류 메시지", "자세히"])
    for r in db.q("SELECT * FROM client_errors ORDER BY id DESC"):
        ws.append([r["id"], ts(r["at"]), _KIND.get(r["kind"], "화면"), _xsafe(r["page"]), r["device"], r["browser"],
                   _xsafe(r["who"]), _xsafe(r["message"]), _xsafe(r["detail"])])
    ws2 = wb.create_sheet("같은 오류 묶음")
    ws2.append(["횟수", "종류", "화면 주소", "오류 메시지", "처음", "마지막", "기기·브라우저"])
    for g in groups(1000):
        ws2.append([g["count"], _KIND.get(g["kind"], "화면"), _xsafe(g["page"]), _xsafe(g["message"]),
                    ts(g["first"]), ts(g["last"]), ", ".join(g["devices"])])
    for w in (ws, ws2):
        for cell in w[1]:
            cell.font = Font(bold=True)
        w.freeze_panes = "A2"
    buf = io.BytesIO()
    wb.save(buf)
    return buf.getvalue()


FRIENDLY = "잠시 문제가 생겼어요. 다시 해 주세요."


def register(app, helpers):
    from flask import Response, jsonify, request, session
    from werkzeug.exceptions import HTTPException

    err = helpers["err"]
    body = helpers["body"]
    admin_required = helpers["admin_required"]
    message_page = helpers["message_page"]

    def who_now():
        try:
            if session.get("admin"):
                return "관리자"
            if session.get("sid"):
                return "학생 번호 " + str(int(session.get("sid")))
            if request.cookies.get("xmas_staff"):
                return "담당 선생님"
        except Exception:
            pass
        return ""

    @app.route("/api/client-error", methods=["POST"])
    def v481_client_error():
        if request.headers.get("X-CG") != "1":
            return err("잘못된 요청입니다.", 403)
        if not rate_ok(request.remote_addr or "?"):
            return jsonify({"ok": True, "skipped": True})
        b = body()
        record("js", b.get("page") or request.referrer or "", request.headers.get("User-Agent", ""), who_now(),
               b.get("message"), b.get("detail"))
        return jsonify({"ok": True})

    @app.route("/api/admin/errors")
    @admin_required
    def v481_admin_errors():
        return jsonify({"ok": True, "total": total(), "recent": recent(200), "groups": groups(100)})

    @app.route("/api/admin/errors.xlsx")
    @admin_required
    def v481_admin_errors_xlsx():
        r = Response(xlsx(), mimetype="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
        r.headers["Content-Disposition"] = "attachment; filename*=UTF-8''" + "%EC%98%A4%EB%A5%98%EA%B8%B0%EB%A1%9D.xlsx"
        return r

    def friendly_page(status, title, text):
        try:
            return message_page(title, text, link=request.path if status >= 500 else "/", link_text="다시 하기" if status >= 500 else "처음으로",
                                status=status)
        except Exception:
            return Response("<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width, initial-scale=1, viewport-fit=cover'>"
                            "<p style='font-size:20px;padding:24px'>" + FRIENDLY + " <a href='/'>처음으로</a></p>", status=status, mimetype="text/html")

    @app.errorhandler(404)
    def v481_not_found(e):
        if request.path.startswith("/api/"):
            return jsonify({"ok": False, "error": "찾을 수 없어요. 처음 화면에서 다시 해 주세요."}), 404
        if request.path.startswith(("/static/", "/media/", "/games/")) or request.path == "/favicon.ico":
            return Response("", status=404)
        return friendly_page(404, "찾을 수 없는 화면이에요", "주소가 바뀌었거나 없는 화면이에요. 처음 화면에서 다시 들어가 주세요.")

    @app.errorhandler(405)
    def v481_bad_method(e):
        if request.path.startswith("/api/"):
            return jsonify({"ok": False, "error": FRIENDLY}), 405
        return friendly_page(405, "잠시 문제가 생겼어요", "처음 화면에서 다시 해 주세요.")

    @app.errorhandler(413)
    def v481_too_big(e):
        return jsonify({"ok": False, "error": "파일이 너무 커요. 5MB 이하 사진을 골라 주세요."}), 413

    @app.errorhandler(500)
    def v481_server_error(e):
        orig = getattr(e, "original_exception", None) or e
        if isinstance(orig, HTTPException) and orig.code and orig.code < 500:
            return orig
        log.error("서버 오류 %s %s", request.method, request.path, exc_info=orig if isinstance(orig, BaseException) else None)
        # v4.8.1 형식이 틀린 요청 값(숫자 자리에 글자, 글자 자리에 목록 등)으로 생긴 오류는 400 "입력 확인" 으로 답한다.
        # 서버 기록·[오류 기록]에는 그대로 남겨(kind 'input') 진짜 버그가 묻히지 않게 한다.
        bad_input = (request.path.startswith("/api/") and request.method in ("POST", "PUT", "PATCH", "DELETE")
                     and isinstance(orig, (TypeError, AttributeError, ValueError, KeyError)))
        record("input" if bad_input else "server", request.path, request.headers.get("User-Agent", ""), who_now(),
               f"{type(orig).__name__}: {orig}", request.method + " " + request.path)
        if bad_input:
            return jsonify({"ok": False, "error": "입력한 내용을 다시 확인해 주세요."}), 400
        if request.path.startswith("/api/"):
            return jsonify({"ok": False, "error": FRIENDLY}), 500
        return friendly_page(500, "잠시 문제가 생겼어요", "다시 해 주세요. 계속 안 되면 선생님께 말씀해 주세요.")
