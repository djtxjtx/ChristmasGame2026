"""v4.7.0 인터넷 사이트 모드(Firebase Hosting + Cloud Run) — 백엔드 검사.

※ 실제 Firebase Hosting·Cloud Run·Cloud Storage·Litestream 에 배포해 본 것이 아니다(미검증).
  Firebase Hosting 이 `__session` 쿠키만 넘기는 동작은 '그 쿠키만 주고받는 클라이언트'로 흉내 냈다.
"""
import http.client
import json
import os
import socket
import subprocess
import sys
import tempfile
import time
import urllib.parse

import pytest
from openpyxl import load_workbook

from conftest import ROOT, admin_client

PUB = "https://bemysanta.web.app"
STRONG = "Snow2026Bell!x"


# ================================================================ 도우미
@pytest.fixture()
def cloud_env(tmp_path, monkeypatch):
    monkeypatch.setenv("CG_CLOUD", "1")
    monkeypatch.setenv("PUBLIC_URL", PUB + "/")
    monkeypatch.setenv("ADMIN_INITIAL_PASSWORD", STRONG)
    monkeypatch.setenv("CG_DATA_DIR", str(tmp_path / "data"))
    from app import cloud, config, db, games_registry, security
    cloud.admin_limiter.__init__()
    config.data_dir()
    db.set_db_path(str(tmp_path / "data" / "christmas.db"))
    security.reset_key_cache()
    games_registry._cache["sig"] = None
    from app.server import create_app
    app = create_app()
    app.config["TESTING"] = True
    yield app
    cloud.admin_limiter.__init__()


class Browser:
    """Firebase Hosting 뒤의 브라우저 흉내: https 주소로 요청하고, 서버에는 __session 쿠키만 간다."""

    def __init__(self, app):
        self.c = app.test_client()
        self.c.environ_base["HTTP_X_CG"] = "1"

    def _req(self, m, path, **kw):
        names = [ck.key for ck in self.c._cookies.values()]
        assert all(n == "__session" for n in names), names   # 브라우저에는 __session 하나만 남는다
        return getattr(self.c, m)(path, base_url=PUB, headers={"X-Forwarded-Proto": "https"}, **kw)

    def get(self, path, **kw):
        return self._req("get", path, **kw)

    def post(self, path, **kw):
        return self._req("post", path, **kw)

    def packed(self):
        from app import cloud
        ck = [c for c in self.c._cookies.values() if c.key == "__session"]
        return cloud.unpack(ck[0].value) if ck else {}


def run_mw(environ_cookie, set_cookies, now=1000.0):
    """CookiePacker 를 가짜 앱으로 직접 돌린다 → (앱이 본 Cookie 헤더, 응답 헤더 목록)."""
    from app.cloud import CookiePacker
    seen = {}

    def app(environ, sr):
        seen["cookie"] = environ.get("HTTP_COOKIE", "")
        sr("200 OK", [("Content-Type", "text/plain")] + [("Set-Cookie", v) for v in set_cookies])
        return [b"ok"]

    out = {}

    def sr(status, headers, exc_info=None):
        out["headers"] = headers

    env = {"REQUEST_METHOD": "GET", "PATH_INFO": "/"}
    if environ_cookie:
        env["HTTP_COOKIE"] = environ_cookie
    list(CookiePacker(app, clock=lambda: now)(env, sr))
    return seen["cookie"], out["headers"]


def session_of(headers):
    from app import cloud
    sc = [v for h, v in headers if h.lower() == "set-cookie"]
    assert len(sc) <= 1, sc
    if not sc:
        return None, None
    val = sc[0].split(";")[0].split("=", 1)[1]
    return sc[0], cloud.unpack(val)


# ================================================================ 1. 설정 · 주소
def test_local_mode_unchanged(env, monkeypatch):
    app, _ = env
    monkeypatch.delenv("CG_CLOUD", raising=False)
    from app import cloud, netinfo
    assert not cloud.is_cloud()
    assert netinfo.base_url().startswith("http://") and "web.app" not in netinfo.base_url()
    c = app.test_client()
    r = c.get("/api/ping")
    assert "Strict-Transport-Security" not in r.headers
    ac = admin_client(app)
    assert any(ck.key == "xmas_session" for ck in ac._cookies.values())   # 로컬: 예전 쿠키 그대로
    assert not any(ck.key == "__session" for ck in ac._cookies.values())


def test_public_url_parsing(monkeypatch):
    from app import cloud
    monkeypatch.setenv("CG_CLOUD", "1")
    for raw, want in ((PUB, PUB), (PUB + "/", PUB), ("https://BeMySanta-2026.web.app", "https://bemysanta-2026.web.app"),
                      ("https://x.web.app/path", ""), ("ftp://x", ""), ("", "")):
        monkeypatch.setenv("PUBLIC_URL", raw)
        assert cloud.public_url() == want, raw


def test_public_url_everywhere(cloud_env):
    from app import db, netinfo
    a = Browser(cloud_env)
    assert a.post("/api/admin/login", json={"password": STRONG}).get_json()["ok"]
    assert netinfo.base_url() == PUB
    tags = a.get("/api/admin/tags").get_json()["tags"]
    t3 = [t for t in tags if t["code"] == "GAME03"][0]
    assert t3["url"] == PUB + "/t/GAME03" and t3["qr_url"] == PUB + "/t/GAME03?q=1"
    # QR 그림 안 주소
    import cv2
    import numpy as np
    img = cv2.imdecode(np.frombuffer(a.get("/api/admin/tags/GAME03/qr.png").data, np.uint8), cv2.IMREAD_COLOR)
    assert cv2.QRCodeDetector().detectAndDecode(img)[0] == PUB + "/t/GAME03?q=1"
    # 업체용 엑셀
    from io import BytesIO
    ws = load_workbook(BytesIO(a.get("/api/admin/tags/vendor.xlsx").data)).active
    urls = [r[2].value for r in ws.iter_rows(min_row=2)]
    assert urls and all(u.startswith(PUB + "/t/") for u in urls)
    # 담당자 카드 QR 주소
    sid = db.q1("SELECT id FROM staff_members WHERE no=4")["id"]
    a.post(f"/api/admin/staff/{sid}", json={"name": "박다트", "pin": "4821"})
    img = cv2.imdecode(np.frombuffer(a.get(f"/api/admin/staff/{sid}/qr.png").data, np.uint8), cv2.IMREAD_COLOR)
    assert cv2.QRCodeDetector().detectAndDecode(img)[0].startswith(PUB + "/staff?n=4")
    # NFC 담당 화면: 학원 주소 = 사이트 주소, 크롬 설정 안내 숨김 표시
    n8 = db.q1("SELECT id FROM staff_members WHERE no=8")["id"]
    a.post(f"/api/admin/staff/{n8}", json={"name": "최태그", "pin": "8642"})
    s = Browser(cloud_env)
    assert s.post("/api/staff/login", json={"pin": "8642", "no": 8}).get_json()["ok"]
    v = s.get("/api/staff/nfc").get_json()
    assert v["base_url"] == PUB and v["cloud"] is True
    # 바로 쓰기 확인은 사이트 주소로
    assert s.post("/api/staff/nfc/verify_write", json={"code": "GAME03", "url": PUB + "/t/GAME03"}).get_json()["ok"]
    assert db.q1("SELECT verified_host FROM tags WHERE code='GAME03'")["verified_host"] == "bemysanta.web.app"


# ================================================================ 2. 쿠키 묶기(__session)
def test_pack_login_sets_single_session_cookie():
    seen, h = run_mw("", ["xmas_session=abc; HttpOnly; Path=/; SameSite=Lax; Max-Age=600"])
    assert seen == ""
    line, st = session_of(h)
    assert st == {"xmas_session": ["abc", 1600.0]}
    assert "Secure" in line and "HttpOnly" in line and "SameSite=Lax" in line and "Path=/" in line and "Max-Age=600" in line
    assert all(k.lower() != "set-cookie" or v.startswith("__session=") for k, v in h)


def test_pack_request_unpacks_and_merges_multiple():
    from app.cloud import _b64e
    v = _b64e({"xmas_session": ["s1", 5000], "xmas_staff": ["t2", 0]})
    seen, h = run_mw("__session=" + v, ["xmas_kiosk=k3; Max-Age=100; Path=/; HttpOnly"])
    assert sorted(seen.split("; ")) == ["xmas_session=s1", "xmas_staff=t2"]
    _, st = session_of(h)
    assert st == {"xmas_session": ["s1", 5000.0], "xmas_staff": ["t2", 0.0], "xmas_kiosk": ["k3", 1100.0]}


def test_pack_no_change_no_cookie():
    from app.cloud import _b64e
    v = _b64e({"xmas_session": ["s1", 5000]})
    seen, h = run_mw("__session=" + v, [])
    assert seen == "xmas_session=s1" and session_of(h) == (None, None)


def test_pack_logout_deletes_key_and_last_key_clears():
    from app.cloud import _b64e
    v = _b64e({"xmas_session": ["s1", 5000], "xmas_staff": ["t2", 5000]})
    _, h = run_mw("__session=" + v, ['xmas_staff=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=0; Path=/'])
    _, st = session_of(h)
    assert st == {"xmas_session": ["s1", 5000.0]}
    v2 = _b64e({"xmas_staff": ["t2", 5000]})
    _, h2 = run_mw("__session=" + v2, ['xmas_staff=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Path=/'])
    line, st2 = session_of(h2)
    assert st2 == {} and "Max-Age=0" in line


def test_pack_expired_keys_dropped():
    from app.cloud import _b64e
    v = _b64e({"old": ["x", 999], "live": ["y", 2000]})
    seen, h = run_mw("__session=" + v, [], now=1000.0)
    assert seen == "live=y"
    _, st = session_of(h)   # 만료된 것을 뺀 상태로 다시 보냄
    assert st == {"live": ["y", 2000.0]}


def test_pack_expires_attribute_and_session_cookie():
    _, h = run_mw("", ["a=1; Expires=Thu, 01 Jan 2099 00:00:00 GMT", "b=2; Path=/"], now=1000.0)
    line, st = session_of(h)
    assert st["a"][1] > 4e9 and st["b"] == ["2", 0.0]
    assert "Max-Age=" in line


def test_pack_garbage_cookie_is_ignored():
    seen, h = run_mw("__session=%%%garbage; other=1", [])
    assert seen == "other=1"


def test_pack_browser_sets_own_session_name_ignored():
    _, h = run_mw("", ["__session=evil; Path=/"])
    assert session_of(h) == (None, None)


# ================================================================ 3. Flask 앱 전체: __session 만 오가는 브라우저
def test_admin_student_staff_through_session_only(cloud_env):
    from app import db
    a = Browser(cloud_env)
    r = a.post("/api/admin/login", json={"password": STRONG})
    assert r.get_json()["ok"]
    assert "xmas_session" in a.packed()
    assert a.get("/api/admin/dashboard").get_json()["ok"]
    sid = db.q1("SELECT id FROM staff_members WHERE no=4")["id"]
    assert a.post(f"/api/admin/staff/{sid}", json={"name": "박다트", "pin": "4821"}).get_json()["ok"]
    # 학생
    s = Browser(cloud_env)
    assert s.post("/api/signup", json={"name": "김하늘", "grade": "초3", "pin": "1111"}).get_json()["ok"]
    assert s.get("/api/me/status").status_code == 200
    s2 = Browser(cloud_env)
    assert s2.post("/api/login", json={"name": "김하늘", "pin": "1111"}).get_json()["ok"]
    assert s2.get("/api/me/status").get_json()["ok"]
    # 담당 선생님 + 관리자 같은 휴대폰(두 쿠키가 한 __session 안에)
    assert a.post("/api/staff/login", json={"pin": "4821", "no": 4}).get_json()["ok"]
    st = a.packed()
    assert "xmas_staff" in st and "xmas_session" in st
    assert a.get("/api/staff/home").get_json()["ok"]
    assert a.get("/api/admin/dashboard").get_json()["ok"]
    # 담당자 로그아웃 → 담당자만 빠짐, 관리자는 그대로
    a.post("/api/staff/logout", json={})
    assert "xmas_staff" not in a.packed() and "xmas_session" in a.packed()
    assert a.get("/api/staff/home").status_code in (401, 403)
    assert a.get("/api/admin/dashboard").get_json()["ok"]
    # 관리자 로그아웃
    a.post("/api/admin/logout", json={})
    assert a.get("/api/admin/dashboard").status_code == 401


def test_cache_headers(cloud_env):
    b = Browser(cloud_env)
    for path in ("/api/ping", "/api/config", "/login", "/admin", "/api/admin/dashboard"):
        r = b.get(path)
        assert r.headers["Cache-Control"] == "private, no-store", path
        assert r.headers["Strict-Transport-Security"].startswith("max-age=")
    r = b.get("/static/student/js/auth.js")
    assert r.status_code == 200 and r.headers["Cache-Control"].startswith("public, max-age=")
    st = Browser(cloud_env)
    st.post("/api/signup", json={"name": "이도윤", "grade": "초3", "pin": "2222"})
    r = st.get("/api/me/status")
    assert r.headers["Cache-Control"] == "private, no-store" and "Cookie" in r.headers.get("Vary", "")


# ================================================================ 4. 보안: 첫 설정·강한 비밀번호·잠금
def test_first_run_setup_locked_in_cloud(tmp_path, monkeypatch):
    monkeypatch.setenv("CG_CLOUD", "1")
    monkeypatch.setenv("PUBLIC_URL", PUB)
    monkeypatch.delenv("ADMIN_INITIAL_PASSWORD", raising=False)
    monkeypatch.setenv("CG_DATA_DIR", str(tmp_path / "d"))
    from app import config, db, security
    config.data_dir()
    db.set_db_path(str(tmp_path / "d" / "christmas.db"))
    security.reset_key_cache()
    from app.server import create_app
    app = create_app()
    assert not db.get_setting("admin_pw_hash")
    b = Browser(app)
    page = b.get("/admin").get_data(as_text=True)
    assert 'data-mode="cloud_setup"' in page
    # 아무나(서버 컴퓨터인 척 127.0.0.1 로 와도) 첫 비밀번호를 정할 수 없다
    r = app.test_client().post("/api/admin/setup", json={"password": "abcdefgh1234"}, environ_base={"REMOTE_ADDR": "127.0.0.1"},
                               headers={"X-Forwarded-For": "127.0.0.1"})
    assert r.status_code == 403 and not db.get_setting("admin_pw_hash")


def test_initial_password_from_secret_and_weak_refused(tmp_path, monkeypatch):
    from app import cloud, db
    monkeypatch.setenv("CG_CLOUD", "1")
    monkeypatch.setenv("CG_DATA_DIR", str(tmp_path / "w"))
    from app import config
    config.data_dir()
    db.set_db_path(str(tmp_path / "w" / "christmas.db"))
    db.init_db()
    monkeypatch.setenv("ADMIN_INITIAL_PASSWORD", "short1")
    assert not cloud.apply_initial_admin_password() and not db.get_setting("admin_pw_hash")
    monkeypatch.setenv("ADMIN_INITIAL_PASSWORD", STRONG)
    assert cloud.apply_initial_admin_password() and db.get_setting("admin_pw_hash")
    h = db.get_setting("admin_pw_hash")
    monkeypatch.setenv("ADMIN_INITIAL_PASSWORD", "Another2026Pass")
    assert not cloud.apply_initial_admin_password() and db.get_setting("admin_pw_hash") == h   # 이미 있으면(복원된 DB) 그대로


def test_strong_password_rule(cloud_env):
    from app import cloud
    for bad in ("abc", "abcdefghijkl", "123456789012", "aaaaaaaaaa11", "password1234"):
        assert cloud.password_problem(bad), bad
    assert cloud.password_problem(STRONG) is None
    a = Browser(cloud_env)
    a.post("/api/admin/login", json={"password": STRONG})
    r = a.post("/api/admin/password", json={"old": STRONG, "new": "teacher123"}).get_json()
    assert not r["ok"] and "12자" in r["error"]
    assert a.post("/api/admin/password", json={"old": STRONG, "new": "Rudolph2026Nose"}).get_json()["ok"]


def test_admin_login_lockout_per_ip(cloud_env):
    def attempt(ip, pw):
        c = cloud_env.test_client()
        return c.post("/api/admin/login", json={"password": pw}, base_url=PUB,
                      headers={"X-Forwarded-For": ip, "X-Forwarded-Proto": "https"})
    for _ in range(5):
        assert attempt("203.0.113.7", "wrong").status_code == 401
    assert attempt("203.0.113.7", STRONG).status_code == 429          # 그 주소는 잠김(맞는 비밀번호도)
    assert attempt("198.51.100.9", STRONG).get_json()["ok"]          # 다른 주소는 됨
    from app import cloud, db
    assert db.q1("SELECT COUNT(*) AS c FROM admin_log WHERE action='admin_login_fail'")["c"] == 5
    lim = cloud.LoginLimiter(clock=lambda: 0)
    for i in range(50):
        lim.fail(f"10.0.{i}.1")
    assert lim.blocked("10.9.9.9") > 0   # 전체 속도 제한


def test_sensitive_admin_views_over_https_in_cloud(cloud_env):
    """인터넷 사이트는 HTTPS + 관리자 로그인 뒤라 비밀번호 보기·로그인 카드 인쇄를 허용(첫 설정만 막힘)."""
    s = Browser(cloud_env)
    assert s.post("/api/signup", json={"name": "김카드", "grade": "초3", "pin": "4821"}).get_json()["ok"]
    a = Browser(cloud_env)
    # 로그인 전에는 안 됨
    assert a.get("/api/admin/students").status_code in (401, 403)
    r = a.get("/admin/print/login_cards?all=1", follow_redirects=False)
    assert r.status_code == 302
    a.post("/api/admin/login", json={"password": STRONG})
    d = a.get("/api/admin/students").get_json()
    assert d["can_view_pin"] is True
    sid = [x for x in d["students"] if x["name"] == "김카드"][0]["id"]
    assert a.get(f"/api/admin/students/{sid}/pin").get_json()["pin"] == "4821"
    r = a.get("/admin/print/login_cards?all=1")
    assert r.status_code == 200 and "김카드" in r.get_data(as_text=True)
    assert a.post("/api/admin/setup", json={"password": "Whatever2026x"}).status_code in (400, 403)


def test_cloud_infra_files_valid():
    """Dockerfile·작업 흐름·firebase.json·시작 스크립트 기본 검사(실제 배포는 미검증)."""
    import json, yaml
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    fb = json.load(open(os.path.join(root, "firebase.json"), encoding="utf-8"))
    rw = fb["hosting"]["rewrites"][0]
    assert rw["source"] == "**" and rw["run"]["serviceId"] and rw["run"]["region"]
    assert json.load(open(os.path.join(root, ".firebaserc"), encoding="utf-8"))["projects"]["default"]
    df = open(os.path.join(root, "Dockerfile"), encoding="utf-8").read()
    assert "sha256sum -c" in df and "LITESTREAM_VERSION=0.3." in df and "requirements-cloud.txt" in df
    for line in open(os.path.join(root, "requirements-cloud.txt"), encoding="utf-8"):
        line = line.strip()
        if line and not line.startswith("#"):
            assert "==" in line, line   # 버전 고정
    ep = open(os.path.join(root, "cloud", "entrypoint.sh"), encoding="utf-8").read()
    assert "rm -rf" not in ep and "-if-replica-exists" in ep and "replicate" in ep
    wf_path = os.path.join(os.path.dirname(root), ".github", "workflows", "deploy-cloud.yml")
    wf = yaml.safe_load(open(wf_path, encoding="utf-8"))
    deploy = [st.get("run", "") for st in wf["jobs"]["deploy"]["steps"]]
    joined = "\n".join(deploy)
    assert "--max-instances 1" in joined and "--no-cpu-throttling" in joined
    assert "firebase-tools@" in joined and "deploy --only hosting" in joined
    for st in wf["jobs"]["deploy"]["steps"]:
        if "uses" in st:
            assert "@v" in st["uses"]   # 액션 버전 고정


def test_privacy_notice_from_settings(cloud_env):
    a = Browser(cloud_env)
    assert a.get("/api/config").get_json()["privacy_notice"] == ""
    a.post("/api/admin/login", json={"password": STRONG})
    assert a.post("/api/admin/settings", json={"privacy_notice": "이름·학년은 행사에만 써요.<b>x</b>\n둘째 줄" + "가" * 400}).get_json()["ok"]
    t = Browser(cloud_env).get("/api/config").get_json()["privacy_notice"]
    assert t.startswith("이름·학년은 행사에만 써요.") and len(t) <= 300
    html = Browser(cloud_env).get("/login").get_data(as_text=True)
    assert 'id="privacy-note"' in html and "행사에만" not in html   # 문구는 코드·HTML 이 아니라 설정에서(textContent)


# ================================================================ 5. 실제 waitress + __session 만 넘기는 프록시 흉내
def _free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


class SessionOnlyBrowser:
    """Firebase Hosting 흉내: 서버에 __session 쿠키만 전달하고, 응답의 __session 만 저장한다."""

    def __init__(self, port):
        self.port = port
        self.session = None

    def req(self, method, path, body=None):
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=15)
        h = {"X-Forwarded-Proto": "https", "X-Forwarded-For": "203.0.113.50", "X-Forwarded-Host": "bemysanta.web.app",
             "X-CG": "1", "Content-Type": "application/json"}
        if self.session:
            h["Cookie"] = "__session=" + self.session
        c.request(method, path, body=json.dumps(body) if body is not None else None, headers=h)
        r = c.getresponse()
        data = r.read()
        for k, v in r.getheaders():
            if k.lower() == "set-cookie":
                assert v.startswith("__session="), v   # 다른 이름의 쿠키는 나오지 않는다
                name_val = v.split(";")[0].split("=", 1)[1]
                self.session = name_val if "Max-Age=0" not in v else None
        try:
            return r.status, json.loads(data.decode("utf-8")), dict(r.getheaders())
        except ValueError:
            return r.status, None, dict(r.getheaders())


def test_real_waitress_cloud_mode_session_only():
    port = _free_port()
    data = tempfile.mkdtemp(prefix="cg_cloud_")
    envv = dict(os.environ, CG_CLOUD="1", PUBLIC_URL=PUB, PORT=str(port), CG_DATA_DIR=data, ADMIN_INITIAL_PASSWORD=STRONG)
    proc = subprocess.Popen([sys.executable, "-m", "app.main"], cwd=ROOT, env=envv, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    try:
        b = SessionOnlyBrowser(port)
        for _ in range(120):
            try:
                st, j, _h = b.req("GET", "/api/ping")
                if st == 200:
                    break
            except OSError:
                time.sleep(0.25)
        else:
            raise AssertionError("서버가 뜨지 않음")
        adm = SessionOnlyBrowser(port)
        st, j, h = adm.req("POST", "/api/admin/login", {"password": STRONG})
        assert st == 200 and j["ok"] and adm.session
        assert h["Cache-Control"] == "private, no-store" and "Strict-Transport-Security" in h
        st, j, _ = adm.req("GET", "/api/admin/tags")
        assert j["tags"][0]["url"].startswith(PUB + "/t/")
        st, j, _ = adm.req("GET", "/api/admin/staff")
        sid = [r for r in j["staff"] if r["no"] == 4][0]["id"]
        assert adm.req("POST", f"/api/admin/staff/{sid}", {"name": "박다트", "pin": "4821"})[1]["ok"]
        stu = SessionOnlyBrowser(port)
        assert stu.req("POST", "/api/signup", {"name": "박서준", "grade": "초4", "pin": "1234"})[1]["ok"]
        stu2 = SessionOnlyBrowser(port)
        assert stu2.req("POST", "/api/login", {"name": "박서준", "pin": "1234"})[1]["ok"]
        st, j, _ = stu2.req("GET", "/api/me/status")
        assert st == 200 and j["ok"]
        stf = SessionOnlyBrowser(port)
        assert stf.req("POST", "/api/staff/login", {"pin": "4821", "no": 4})[1]["ok"]
        st, j, _ = stf.req("GET", "/api/staff/home")
        assert st == 200 and j["ok"]
        # 쿠키 없이(로그인 전) → 관리자 401
        assert SessionOnlyBrowser(port).req("GET", "/api/admin/dashboard")[0] == 401
        # 첫 설정 API 는 막힘
        assert SessionOnlyBrowser(port).req("POST", "/api/admin/setup", {"password": "x"})[0] in (400, 403)
        st, _, h = b.req("GET", "/static/student/js/auth.js")
        assert st == 200 and h["Cache-Control"].startswith("public")
    finally:
        proc.terminate()
        try:
            out = proc.communicate(timeout=10)[0].decode("utf-8", "replace")
        except Exception:
            proc.kill()
            out = ""
        import shutil
        shutil.rmtree(data, ignore_errors=True)
    assert "Traceback" not in out, out[-2000:]
