"""v4.7.0 인터넷 사이트 모드(Firebase Hosting + Google Cloud Run).

켜는 법: 환경변수 CG_CLOUD=1 + PUBLIC_URL=https://bemysanta.web.app (사이트 주소, 코드에 고정하지 않음).
학원 PC 의 ChristmasGame.exe(로컬 모드)는 이 값이 없으므로 지금까지와 똑같이 동작한다.

인터넷 모드에서 달라지는 것
- 태그 주소·QR·담당자 카드·업체용 엑셀 등 모든 주소 = PUBLIC_URL (netinfo.base_url).
- Firebase Hosting 은 이름이 `__session` 인 쿠키 하나만 Cloud Run 으로 넘긴다. 그래서 앱의 모든 쿠키(관리자·학생·담당자·
  키오스크 …)를 `__session` 하나에 담아 주고받는다(CookiePacker WSGI 미들웨어). 앱 코드는 예전 쿠키 이름을 그대로 쓴다.
- 동적 응답은 CDN 이 저장하지 못하게 Cache-Control: private, no-store. 정적 파일(/static, /games)만 짧게 캐시.
- HSTS, Google 앞단(X-Forwarded-Proto/For) 신뢰(ProxyFix), "서버 컴퓨터에서만" 기능은 꺼짐(누구도 서버 컴퓨터가 아님).
- 처음 관리자 비밀번호는 비밀 값(ADMIN_INITIAL_PASSWORD, Secret Manager)으로만 정한다. 방문자가 첫 설정을 가로챌 수 없다.
- 관리자 비밀번호는 강한 규칙(12자 이상, 영문+숫자), 로그인은 접속 주소별 잠금 + 전체 속도 제한.
"""
import base64
import json
import logging
import os
import re
import threading
import time
from email.utils import parsedate_to_datetime
from urllib.parse import urlsplit

PACK_COOKIE = "__session"
PACK_MAX_AGE_DEFAULT = 12 * 3600          # 만료 시각이 없는(브라우저 세션) 쿠키를 담아 둘 시간
STATIC_PREFIXES = ("/static/", "/games/")
STATIC_MAX_AGE = 300


# ---------------------------------------------------------------- 설정
def is_cloud():
    return os.environ.get("CG_CLOUD", "").strip().lower() in ("1", "true", "yes", "on")


def public_url():
    """PUBLIC_URL (끝 / 없이). https 만 허용. 없으면 빈 값."""
    u = (os.environ.get("PUBLIC_URL") or "").strip().rstrip("/")
    if not u:
        return ""
    p = urlsplit(u)
    if p.scheme not in ("https", "http") or not p.netloc or p.path not in ("", "/") or p.query or p.fragment:
        logging.error("PUBLIC_URL 형식이 올바르지 않습니다: %r", u)
        return ""
    return f"{p.scheme}://{p.netloc.lower()}"


def port():
    try:
        return int(os.environ.get("PORT") or 8080)
    except ValueError:
        return 8080


# ---------------------------------------------------------------- 관리자 비밀번호
PW_MIN = 12


def password_problem(pw):
    """인터넷 모드 관리자 비밀번호 규칙. 문제가 없으면 None, 있으면 쉬운 말 문장."""
    pw = str(pw or "")
    if len(pw) < PW_MIN:
        return f"인터넷 사이트에서는 관리자 비밀번호를 {PW_MIN}자 이상으로 정해 주세요(영문과 숫자를 섞어서)."
    if not re.search(r"[A-Za-z]", pw) or not re.search(r"[0-9]", pw):
        return "관리자 비밀번호에 영문과 숫자를 함께 넣어 주세요."
    if len(set(pw)) < 5:
        return "같은 글자를 반복하지 말고 더 다양한 글자로 정해 주세요."
    low = pw.lower()
    for bad in ("password", "qwerty", "123456", "admin", "christmas", "santa", "abcdef", "teacher"):
        if bad in low and len(set(low.replace(bad, ""))) < 5:
            return "너무 쉬운 비밀번호예요. 다른 비밀번호로 정해 주세요."
    return None


def apply_initial_admin_password():
    """인터넷 모드 첫 실행: 관리자 비밀번호가 아직 없으면 ADMIN_INITIAL_PASSWORD(비밀 값)로 정한다.
    이미 정해져 있으면(복원된 DB 등) 건드리지 않는다. 약한 비밀번호는 거절(로그에만 남김)."""
    from . import db, security
    if not is_cloud() or db.get_setting("admin_pw_hash"):
        return False
    pw = os.environ.get("ADMIN_INITIAL_PASSWORD") or ""
    if not pw:
        logging.error("인터넷 모드: ADMIN_INITIAL_PASSWORD 가 없어 관리자 비밀번호를 정하지 못했습니다.")
        return False
    prob = password_problem(pw)
    if prob:
        logging.error("인터넷 모드: ADMIN_INITIAL_PASSWORD 가 규칙에 맞지 않습니다: %s", prob)
        return False
    db.set_setting("admin_pw_hash", security.hash_secret(pw))
    db.set_setting("admin_pw_ver", 1)
    db.log_admin("admin_initial_password", "인터넷 모드 첫 실행: 비밀 값으로 관리자 비밀번호 설정")
    return True


# ---------------------------------------------------------------- 관리자 로그인 속도 제한(인터넷 모드)
class LoginLimiter:
    """접속 주소별: 5번 틀리면 15분 잠금. 전체: 10분 안에 50번 틀리면 5분 동안 모두 잠금(무차별 대입 방지)."""
    PER_IP_FAILS, PER_IP_LOCK = 5, 15 * 60
    GLOBAL_WINDOW, GLOBAL_FAILS, GLOBAL_LOCK = 10 * 60, 50, 5 * 60

    def __init__(self, clock=time.time):
        self.clock = clock
        self.lock = threading.Lock()
        self.ip = {}          # ip -> [count, until]
        self.fails = []       # 전체 실패 시각
        self.global_until = 0

    def blocked(self, ip):
        now = self.clock()
        with self.lock:
            if self.global_until > now:
                return int(self.global_until - now)
            c = self.ip.get(ip)
            if c and c[1] > now:
                return int(c[1] - now)
        return 0

    def fail(self, ip):
        now = self.clock()
        with self.lock:
            c = self.ip.setdefault(ip, [0, 0])
            c[0] += 1
            if c[0] >= self.PER_IP_FAILS:
                c[0], c[1] = 0, now + self.PER_IP_LOCK
            self.fails = [t for t in self.fails if now - t < self.GLOBAL_WINDOW] + [now]
            if len(self.fails) >= self.GLOBAL_FAILS:
                self.global_until = now + self.GLOBAL_LOCK
                self.fails = []
            if len(self.ip) > 5000:   # 메모리 보호
                self.ip = {k: v for k, v in self.ip.items() if v[1] > now}

    def ok(self, ip):
        with self.lock:
            self.ip.pop(ip, None)


admin_limiter = LoginLimiter()


# ---------------------------------------------------------------- 쿠키 묶기(__session)
def _b64e(d):
    raw = json.dumps(d, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    return base64.urlsafe_b64encode(raw).decode("ascii").rstrip("=")


def _b64d(s):
    try:
        s = s.strip().strip('"')
        raw = base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))
        d = json.loads(raw.decode("utf-8"))
        if not isinstance(d, dict):
            return {}
        out = {}
        for k, v in d.items():
            if isinstance(k, str) and isinstance(v, list) and len(v) == 2 and isinstance(v[0], str) and isinstance(v[1], (int, float)):
                out[k] = [v[0], float(v[1])]
        return out
    except Exception:
        return {}


def parse_cookie_header(h):
    """'a=1; b=2' → [(a,1),(b,2)] (값은 그대로)."""
    out = []
    for part in (h or "").split(";"):
        if "=" in part:
            k, v = part.split("=", 1)
            k = k.strip()
            if k:
                out.append((k, v.strip()))
    return out


def parse_set_cookie(value, now):
    """Set-Cookie 한 줄 → (이름, 값, 만료시각 또는 0(브라우저 세션) 또는 None(지움))."""
    parts = value.split(";")
    if "=" not in parts[0]:
        return None
    name, val = parts[0].split("=", 1)
    name, val = name.strip(), val.strip()
    exp = 0.0
    max_age = None
    expires = None
    for a in parts[1:]:
        if "=" in a:
            k, v = a.split("=", 1)
            k, v = k.strip().lower(), v.strip()
        else:
            k, v = a.strip().lower(), ""
        if k == "max-age":
            try:
                max_age = int(v)
            except ValueError:
                pass
        elif k == "expires":
            try:
                expires = parsedate_to_datetime(v).timestamp()
            except Exception:
                pass
    if max_age is not None:
        exp = None if max_age <= 0 else now + max_age
    elif expires is not None:
        exp = None if expires <= now else expires
    return name, val, exp


class CookiePacker:
    """WSGI 미들웨어: 브라우저 ↔ 앱 사이에서 쿠키를 `__session` 하나로 묶고 푼다.

    요청: `__session` = base64url(JSON {이름: [값, 만료시각(0=브라우저 세션)]}) → 만료된 것은 빼고 보통 Cookie 헤더로 펼친다.
    응답: 앱이 보낸 Set-Cookie 들을 요청 때 상태에 합친다(만료 시각 유지, 지우기 = 그 이름 삭제) →
          `__session` 한 줄(Secure·HttpOnly·SameSite=Lax·Path=/)로 바꿔 보낸다. 바뀐 것이 없으면 보내지 않는다.
    """

    def __init__(self, app, secure=True, clock=time.time):
        self.app = app
        self.secure = secure
        self.clock = clock

    def __call__(self, environ, start_response):
        now = self.clock()
        pairs = parse_cookie_header(environ.get("HTTP_COOKIE", ""))
        packed = {}
        others = []
        for k, v in pairs:
            if k == PACK_COOKIE:
                packed = _b64d(v)
            else:
                others.append((k, v))
        live = {k: v for k, v in packed.items() if not v[1] or v[1] > now}
        names = {k for k, _ in others}
        merged = others + [(k, v[0]) for k, v in live.items() if k not in names]
        if merged:
            environ["HTTP_COOKIE"] = "; ".join(f"{k}={v}" for k, v in merged)
        else:
            environ.pop("HTTP_COOKIE", None)
        expired = len(live) != len(packed)

        def sr(status, headers, exc_info=None):
            state = dict(live)
            changed = expired
            keep = []
            for h, v in headers:
                if h.lower() != "set-cookie":
                    keep.append((h, v))
                    continue
                p = parse_set_cookie(v, now)
                if not p or p[0] == PACK_COOKIE:
                    continue
                name, val, exp = p
                changed = True
                if exp is None:
                    state.pop(name, None)
                else:
                    state[name] = [val, exp]
            if changed:
                keep.append(("Set-Cookie", self.build(state, now)))
            return start_response(status, keep, exc_info) if exc_info else start_response(status, keep)

        return self.app(environ, sr)

    def build(self, state, now):
        attrs = "; Path=/; HttpOnly; SameSite=Lax" + ("; Secure" if self.secure else "")
        if not state:
            return f"{PACK_COOKIE}=; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT" + attrs
        timed = [v[1] for v in state.values() if v[1]]
        age = int(max(timed) - now) if timed else 0
        if any(not v[1] for v in state.values()):
            age = max(age, PACK_MAX_AGE_DEFAULT)
        value = _b64e(state)
        if len(value) > 3900:
            logging.warning("__session 쿠키가 너무 큽니다(%d 바이트)", len(value))
        return f"{PACK_COOKIE}={value}; Max-Age={max(age, 1)}" + attrs


def unpack(value):
    """테스트·점검용: __session 값 → {이름: [값, 만료]}."""
    return _b64d(value)


# ---------------------------------------------------------------- 앱에 붙이기
def install(app):
    """create_app() 끝에서 부른다. 로컬 모드면 아무것도 하지 않는다."""
    if not is_cloud():
        return app
    from werkzeug.middleware.proxy_fix import ProxyFix

    app.config.update(SESSION_COOKIE_SECURE=True, PREFERRED_URL_SCHEME="https")
    # Google 앞단(Firebase Hosting → Cloud Run)이 붙이는 X-Forwarded-Proto/For/Host 를 한 단계만 믿는다.
    app.wsgi_app = CloudHeaders(app.wsgi_app)
    app.wsgi_app = ProxyFix(app.wsgi_app, x_for=1, x_proto=1, x_host=1)
    app.wsgi_app = CookiePacker(app.wsgi_app, secure=True)
    return app


class CloudHeaders:
    """WSGI: 모든 응답 머리말의 마지막 손질(앱의 after_request 뒤). CDN(Firebase Hosting)이 동적 응답을 저장하지 못하게 한다."""

    def __init__(self, app):
        self.app = app

    def __call__(self, environ, start_response):
        path = environ.get("PATH_INFO", "") or ""
        method = environ.get("REQUEST_METHOD", "GET")

        def sr(status, headers, exc_info=None):
            code = status.split(" ", 1)[0]
            static = method in ("GET", "HEAD") and path.startswith(STATIC_PREFIXES) and code in ("200", "304")
            drop = {"cache-control", "strict-transport-security", "expires", "pragma"} | (set() if static else {"vary"})
            hs = [(k, v) for k, v in headers if k.lower() not in drop]
            if static:
                hs.append(("Cache-Control", f"public, max-age={STATIC_MAX_AGE}"))
            else:
                hs.append(("Cache-Control", "private, no-store"))
                hs.append(("Vary", "Cookie"))
            hs.append(("Strict-Transport-Security", "max-age=31536000"))
            return start_response(status, hs, exc_info) if exc_info else start_response(status, hs)

        return self.app(environ, sr)
