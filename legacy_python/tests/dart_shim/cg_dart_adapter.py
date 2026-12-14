"""CG_TARGET=dart 테스트 모드: 같은 pytest 테스트를 Dart 서버(christmas_game/packages/server)에 실제 HTTP 로 돌린다.

- Dart 서버 실행 파일은 테스트 세션마다 한 번만 만든다(소스가 바뀌었을 때만 다시 빌드, 결과는 캐시).
- 테스트마다 새 임시 데이터 폴더 + 빈 포트 + CG_TEST_HOOKS=1 로 서버를 띄우고 끝나면 끈다.
- Flask test_client 와 같은 모양의 HTTP 클라이언트(쿠키 유지)와 시계(clock.advance → /__test/clock)를 준다.
- `app` 패키지는 dart_shim/app 의 대역(shim)이 대신한다: db·security·config 는 Python 그대로(같은 DB 파일을 직접 엶),
  games_registry·levels·data_migrations·promo 는 /__test/rpc 로 Dart 구현을 호출한다.
일반 모드(CG_TARGET 없음)에서는 이 파일을 불러오지 않는다.
"""
import atexit
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import uuid
import http.client
from urllib.parse import quote, urlencode, urlsplit

import pytest

HERE = os.path.dirname(os.path.abspath(__file__))
LEGACY_ROOT = os.path.dirname(os.path.dirname(HERE))
REPO = os.path.dirname(LEGACY_ROOT)
DART_WS = os.path.join(REPO, "christmas_game")
SERVER_PKG = os.path.join(DART_WS, "packages", "server")
CORE_PKG = os.path.join(DART_WS, "packages", "core")
PROGRAM_DIR = os.path.join(SERVER_PKG, "assets")
BUILD_DIR = os.path.join(SERVER_PKG, ".dart_tool", "cg_test_server")

# shim 의 `app` 패키지가 진짜 app 보다 먼저 잡히게 한다.
if "app" in sys.modules and not getattr(sys.modules["app"], "IS_DART_SHIM", False):
    raise RuntimeError("CG_TARGET=dart: 진짜 app 패키지가 이미 import 되었습니다")
if HERE in sys.path:
    sys.path.remove(HERE)
sys.path.insert(0, HERE)


# ---------------------------------------------------------------- 빌드

def dart_exe():
    cand = os.environ.get("CG_DART") or shutil.which("dart") or "/opt/flutter-sdk/flutter/bin/cache/dart-sdk/bin/dart"
    return cand


def _latest_source_mtime():
    latest = 0.0
    for root in (os.path.join(SERVER_PKG, "lib"), os.path.join(SERVER_PKG, "bin"), os.path.join(CORE_PKG, "lib")):
        for dp, _, files in os.walk(root):
            for f in files:
                if f.endswith(".dart"):
                    latest = max(latest, os.path.getmtime(os.path.join(dp, f)))
    for f in (os.path.join(SERVER_PKG, "pubspec.yaml"), os.path.join(CORE_PKG, "pubspec.yaml"),
              os.path.join(DART_WS, "pubspec.yaml"), os.path.join(DART_WS, "pubspec.lock")):
        if os.path.exists(f):
            latest = max(latest, os.path.getmtime(f))
    return latest


_built = {}


def server_binary():
    """Dart 서버 실행 파일 경로 (필요할 때만 `dart build cli`)."""
    if "path" in _built:
        return _built["path"]
    exe = os.path.join(BUILD_DIR, "bundle", "bin", "server.exe" if os.name == "nt" else "server")
    stamp = os.path.join(BUILD_DIR, "stamp")
    src = _latest_source_mtime()
    fresh = os.path.exists(exe) and os.path.exists(stamp) and float(open(stamp).read() or 0) >= src
    if not fresh:
        tmp = BUILD_DIR + ".tmp"
        shutil.rmtree(tmp, ignore_errors=True)
        r = subprocess.run([dart_exe(), "build", "cli", "-t", "bin/server.dart", "-o", tmp],
                           cwd=SERVER_PKG, capture_output=True, text=True)
        if r.returncode != 0:
            raise RuntimeError("Dart 서버 빌드 실패:\n" + r.stdout + r.stderr)
        shutil.rmtree(BUILD_DIR, ignore_errors=True)
        os.replace(tmp, BUILD_DIR)
        with open(stamp, "w") as f:
            f.write(repr(src))
    _built["path"] = exe
    return exe


# ---------------------------------------------------------------- 서버 실행

class DartServer:
    def __init__(self, data_dir):
        self.data_dir = str(data_dir)
        self.proc = None
        self.port = None
        self.log_path = os.path.join(os.path.dirname(self.data_dir), "dart_server.log")

    def start(self, timeout=60):
        exe = server_binary()
        env = dict(os.environ)
        env["CG_TEST_HOOKS"] = "1"   # 테스트 훅은 테스트에서만 켠다
        env["CG_DATA_DIR"] = self.data_dir
        self._log = open(self.log_path, "w", encoding="utf-8")
        self.proc = subprocess.Popen([exe, "--port", "0", "--host", "127.0.0.1", "--data-dir", self.data_dir,
                                      "--program-dir", PROGRAM_DIR], stdout=self._log, stderr=subprocess.STDOUT, env=env)
        end = time.time() + timeout
        while time.time() < end:
            if self.proc.poll() is not None:
                raise RuntimeError("Dart 서버가 시작하지 못했습니다:\n" + open(self.log_path, encoding="utf-8").read())
            with open(self.log_path, encoding="utf-8") as f:
                for line in f:
                    if line.startswith("LISTENING "):
                        self.port = int(line.rsplit(":", 1)[1])
                        return self
            time.sleep(0.05)
        self.stop()
        raise RuntimeError("Dart 서버 시작 시간 초과")

    @property
    def base(self):
        return f"http://127.0.0.1:{self.port}"

    def stop(self):
        if self.proc and self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(10)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait()
        self.proc = None
        try:
            self._log.close()
        except Exception:
            pass

    def log(self):
        try:
            return open(self.log_path, encoding="utf-8").read()
        except OSError:
            return ""


CURRENT = {"server": None}
_shared = {}


def current_server():
    """RPC 대상 서버. 픽스처 없이 도는 테스트(순수 함수 검사)는 공용 서버를 하나 띄워 쓴다."""
    if CURRENT["server"] is not None:
        return CURRENT["server"]
    if "srv" not in _shared:
        d = tempfile.mkdtemp(prefix="cg_dart_shared_")
        os.makedirs(os.path.join(d, "data"))
        srv = DartServer(os.path.join(d, "data")).start()
        _shared["srv"] = srv

        def _cleanup():
            srv.stop()
            shutil.rmtree(d, ignore_errors=True)
        atexit.register(_cleanup)
    return _shared["srv"]


# ---------------------------------------------------------------- RPC (/__test/rpc)

def _encode(v):
    import sqlite3
    if isinstance(v, tuple):
        return {"__tuple__": [_encode(x) for x in v]}
    if isinstance(v, sqlite3.Row):
        return {k: _encode(v[k]) for k in v.keys()}
    if isinstance(v, dict):
        return {str(k): _encode(x) for k, x in v.items()}
    if isinstance(v, (list, set)):
        return [_encode(x) for x in v]
    return v


def _decode(v):
    if isinstance(v, dict):
        if len(v) == 1 and "__tuple__" in v:
            return tuple(_decode(x) for x in v["__tuple__"])
        return {k: _decode(x) for k, x in v.items()}
    if isinstance(v, list):
        return [_decode(x) for x in v]
    return v


def _post_json(path, payload):
    srv = current_server()
    conn = http.client.HTTPConnection("127.0.0.1", srv.port, timeout=120)
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    conn.request("POST", path, body=body, headers={"Content-Type": "application/json", "Host": "localhost"})
    r = conn.getresponse()
    data = r.read()
    conn.close()
    return r.status, json.loads(data.decode("utf-8")) if data else None


def rpc(fn, *args, **kwargs):
    status, d = _post_json("/__test/rpc", {"fn": fn, "args": _encode(list(args)), "kwargs": _encode(kwargs)})
    if not d or not d.get("ok"):
        exc = {"ValueError": ValueError, "PyValueError": ValueError, "TypeError": TypeError}.get((d or {}).get("exc"), RuntimeError)
        raise exc(f"{fn}: {(d or {}).get('error')}\n{(d or {}).get('trace', '')}")
    return _decode(d["result"])


def rpc_get(name):
    status, d = _post_json("/__test/rpc", {"get": name})
    if not d or not d.get("ok"):
        raise AttributeError(name)
    return _decode(d["result"])


# ---------------------------------------------------------------- Flask test_client 모양의 HTTP 클라이언트

class Headers:
    def __init__(self, items):
        self._items = list(items)

    def get(self, k, default=None):
        k = k.lower()
        for name, v in self._items:
            if name.lower() == k:
                return v
        return default

    def getlist(self, k):
        return [v for name, v in self._items if name.lower() == k.lower()]

    def __getitem__(self, k):
        v = self.get(k)
        if v is None:
            raise KeyError(k)
        return v

    def __contains__(self, k):
        return self.get(k) is not None

    def items(self):
        return list(self._items)

    def keys(self):
        return [n for n, _ in self._items]


class Response:
    def __init__(self, status, headers, data):
        self.status_code = status
        self.headers = Headers(headers)
        self.data = data

    @property
    def status(self):
        return str(self.status_code)

    @property
    def content_type(self):
        return self.headers.get("Content-Type")

    @property
    def mimetype(self):
        ct = self.content_type or ""
        return ct.split(";")[0].strip().lower() or None

    @property
    def location(self):
        return self.headers.get("Location")

    @property
    def is_json(self):
        m = self.mimetype or ""
        return m == "application/json" or (m.startswith("application/") and m.endswith("+json"))

    def get_data(self, as_text=False):
        return self.data.decode("utf-8") if as_text else self.data

    @property
    def text(self):
        return self.get_data(as_text=True)

    def get_json(self, silent=False):
        if not self.is_json:
            if silent:
                return None
            return None
        try:
            return json.loads(self.data.decode("utf-8"))
        except ValueError:
            if silent:
                return None
            raise

    @property
    def json(self):
        return self.get_json()


def _multipart(fields):
    boundary = "----cgdart" + uuid.uuid4().hex
    out = io.BytesIO()
    for k, v in fields.items():
        vals = v if isinstance(v, list) else [v]
        for one in vals:
            out.write(f"--{boundary}\r\n".encode())
            if isinstance(one, tuple):
                fobj, fname = one[0], one[1]
                ctype = one[2] if len(one) > 2 else "application/octet-stream"
                content = fobj.read() if hasattr(fobj, "read") else fobj
                out.write(f'Content-Disposition: form-data; name="{k}"; filename="{fname}"\r\n'.encode())
                out.write(f"Content-Type: {ctype}\r\n\r\n".encode())
                out.write(content)
            elif hasattr(one, "read"):
                content = one.read()
                fname = os.path.basename(getattr(one, "name", "file")) or "file"
                out.write(f'Content-Disposition: form-data; name="{k}"; filename="{fname}"\r\n'.encode())
                out.write(b"Content-Type: application/octet-stream\r\n\r\n")
                out.write(content)
            else:
                out.write(f'Content-Disposition: form-data; name="{k}"\r\n\r\n'.encode())
                out.write(str(one).encode("utf-8"))
            out.write(b"\r\n")
    out.write(f"--{boundary}--\r\n".encode())
    return out.getvalue(), f"multipart/form-data; boundary={boundary}"


class TestClient:
    """werkzeug FlaskClient 와 같은 호출 모양: get/post/put/delete/open(path, json=, data=, ...)."""
    __test__ = False

    def __init__(self, server):
        self.server = server
        self.cookies = {}
        self.environ_base = {"REMOTE_ADDR": "127.0.0.1"}

    def _cookie_header(self):
        return "; ".join(f"{k}={v}" for k, v in self.cookies.items())

    def _store_cookies(self, headers):
        for name, v in headers:
            if name.lower() != "set-cookie":
                continue
            first, *attrs = v.split(";")
            ck, _, cv = first.partition("=")
            ck = ck.strip()
            delete = False
            for a in attrs:
                an, _, av = a.strip().partition("=")
                if an.lower() == "max-age" and av.strip().lstrip("-").isdigit() and int(av) <= 0:
                    delete = True
                if an.lower() == "expires" and "1970" in av:
                    delete = True
            if delete:
                self.cookies.pop(ck, None)
            else:
                self.cookies[ck] = cv.strip()

    def open(self, path, method="GET", json=None, data=None, content_type=None, headers=None, base_url=None,
             query_string=None, follow_redirects=False, **_ignored):
        parts = urlsplit(path)
        p = parts.path or "/"
        q = parts.query
        if query_string:
            extra = query_string if isinstance(query_string, str) else urlencode(query_string, doseq=True)
            q = (q + "&" + extra) if q else extra
        target = p + ("?" + q if q else "")
        target = quote(target, safe="/?&=%:@!$'()*+,;~#[]-._")   # werkzeug 처럼 비ASCII 는 퍼센트 인코딩
        host = urlsplit(base_url).netloc if base_url else "localhost"
        hdrs = {"Host": host}
        body = None
        if json is not None:
            import json as _json
            body = _json.dumps(json, ensure_ascii=False).encode("utf-8")
            hdrs["Content-Type"] = "application/json"
        elif data is not None:
            if isinstance(data, dict):
                has_file = any(isinstance(v, tuple) or hasattr(v, "read") for v in data.values())
                if has_file or (content_type or "").startswith("multipart/form-data"):
                    body, hdrs["Content-Type"] = _multipart(data)
                else:
                    body = urlencode(data, doseq=True).encode("utf-8")
                    hdrs["Content-Type"] = content_type or "application/x-www-form-urlencoded"
            else:
                body = data.encode("utf-8") if isinstance(data, str) else bytes(data)
                if content_type:
                    hdrs["Content-Type"] = content_type
        elif content_type:
            hdrs["Content-Type"] = content_type
        if body is not None:
            hdrs["Content-Length"] = str(len(body))
        elif method in ("POST", "PUT", "PATCH", "DELETE"):
            hdrs["Content-Length"] = "0"
        eb = self.environ_base
        if eb.get("REMOTE_ADDR") and eb["REMOTE_ADDR"] != "127.0.0.1":
            hdrs["X-CG-Test-Remote-Addr"] = eb["REMOTE_ADDR"]   # 테스트 훅이 켜진 서버만 받아들인다
        for k, v in eb.items():
            if k.startswith("HTTP_"):
                hdrs[k[5:].replace("_", "-").title()] = v
        if headers:
            for k, v in (headers.items() if hasattr(headers, "items") else headers):
                hdrs[k] = v
        if self.cookies:
            hdrs["Cookie"] = self._cookie_header()
        conn = http.client.HTTPConnection("127.0.0.1", self.server.port, timeout=120)
        try:
            conn.request(method, target, body=body, headers=hdrs)
            r = conn.getresponse()
            raw_headers = r.getheaders()
            content = r.read()
        finally:
            conn.close()
        self._store_cookies(raw_headers)
        raise_pending()   # Dart 가 부른 Python 콜백(monkeypatch)이 던진 예외
        resp = Response(r.status, raw_headers, content)
        if follow_redirects and resp.status_code in (301, 302, 303, 307, 308) and resp.location:
            loc = urlsplit(resp.location)
            nm = method if resp.status_code in (307, 308) else "GET"
            return self.open(loc.path + ("?" + loc.query if loc.query else ""), method=nm, follow_redirects=True)
        return resp

    def get(self, path, **kw):
        return self.open(path, method="GET", **kw)

    def post(self, path, **kw):
        return self.open(path, method="POST", **kw)

    def put(self, path, **kw):
        return self.open(path, method="PUT", **kw)

    def delete(self, path, **kw):
        return self.open(path, method="DELETE", **kw)

    def head(self, path, **kw):
        return self.open(path, method="HEAD", **kw)

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


class _Rule:
    def __init__(self, d):
        self.rule = d["rule"]
        self.methods = set(d.get("methods") or [])
        self.arguments = set(d.get("arguments") or [])


class _UrlMap:
    def iter_rules(self):
        return iter([_Rule(d) for d in rpc("app.url_rules")])


class DartApp:
    """Flask app 대역: test_client(), config, url_map(iter_rules → Dart 라우트 목록)."""

    def __init__(self, server):
        self.server = server
        self.config = {}
        self.url_map = _UrlMap()

    def test_client(self):
        return TestClient(self.server)


# ---------------------------------------------------------------- Python 콜백 (monkeypatch 된 함수를 Dart 가 부름)
# 테스트가 monkeypatch 로 바꿔 끼운 Python 함수를 Dart 구현이 그 자리에서 부르게 한다.
# Dart → POST {"name", "args"} → 이 프로세스의 작은 HTTP 서버가 등록된 함수를 실행한다.
# 함수가 던진 예외는 보관했다가, 그 요청을 보낸 TestClient.open 이 끝날 때 다시 던진다
# (Flask TESTING 모드에서 뷰 예외가 test_client 호출자에게 그대로 올라오는 것과 같은 모양).

_callbacks = {}
_pending_exc = []
_cb_server = {}


def register_callback(name, fn):
    """name 으로 Python 함수를 등록하고 Dart 가 부를 URL 을 돌려준다."""
    import threading
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
    _callbacks[name] = fn
    if "srv" not in _cb_server:
        class H(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def do_POST(self):
                n = int(self.headers.get("Content-Length") or 0)
                req = json.loads(self.rfile.read(n).decode("utf-8"))
                f = _callbacks.get(req.get("name"))
                try:
                    if f is None:
                        raise RuntimeError("no callback " + str(req.get("name")))
                    out = {"ok": True, "result": _encode(f(*req.get("args", [])))}
                except Exception as e:  # noqa: BLE001 — 테스트 쪽 예외를 그대로 전달
                    _pending_exc.append(e)
                    out = {"ok": False, "exc": type(e).__name__, "error": str(e)}
                body = json.dumps(out, ensure_ascii=False).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
        srv.daemon_threads = True
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        _cb_server["srv"] = srv
    return f"http://127.0.0.1:{_cb_server['srv'].server_address[1]}/cb"


def unregister_callback(name):
    _callbacks.pop(name, None)


def raise_pending():
    if _pending_exc:
        e = _pending_exc[0]
        _pending_exc.clear()
        raise e


class Clock:
    """conftest.Clock 과 같은 쓰임: clock.advance(초) → 서버 시계를 앞당김, clock() → 서버의 지금 시각."""

    def __init__(self, server):
        self.server = server
        self.offset = 0.0

    def _post(self, payload):
        conn = http.client.HTTPConnection("127.0.0.1", self.server.port, timeout=30)
        conn.request("POST", "/__test/clock", body=json.dumps(payload).encode(), headers={"Content-Type": "application/json"})
        d = json.loads(conn.getresponse().read().decode())
        conn.close()
        return d

    def __call__(self):
        return self._post({})["now"]

    def advance(self, sec):
        self.offset += sec
        self._post({"advance": sec})


# ---------------------------------------------------------------- 픽스처 (conftest 의 env/client/admin_client 대신)

@pytest.fixture()
def env(tmp_path, monkeypatch):
    data = tmp_path / "data"
    data.mkdir()
    monkeypatch.setenv("CG_DATA_DIR", str(data))
    srv = DartServer(data).start()
    CURRENT["server"] = srv
    from app import db, security
    db.set_db_path(str(data / "christmas.db"))
    security.reset_key_cache()
    try:
        yield DartApp(srv), Clock(srv)
    finally:
        CURRENT["server"] = None
        db.set_db_path(None)
        srv.stop()


@pytest.fixture()
def client(env):
    app, _ = env
    return app.test_client()


def admin_client(app):
    from app import db, security
    db.set_setting("admin_pw_hash", security.hash_secret("teacher123"))
    db.set_setting("admin_pw_ver", 1)
    c = app.test_client()
    r = c.post("/api/admin/login", json={"password": "teacher123"})
    assert r.get_json()["ok"]
    c.environ_base["HTTP_X_CG"] = "1"
    return c
