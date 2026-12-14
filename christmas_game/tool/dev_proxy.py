#!/usr/bin/env python3
"""개발용 프록시 (표준 라이브러리만).

학생 웹(Flutter 빌드 폴더)을 내려 주고, 서버가 처리하는 주소(/api, /t/, /l/, /games/, /media/ …)는
legacy Python 서버로 그대로 넘긴다. 한 출처(origin)에서 동작하므로 쿠키도 그대로 오간다.
요청·응답 본문과 쿠키는 고치지 않는다. 단, 서버가 돌려주는 '옛 HTML 화면'으로 가는 길만
v4 Dart 서버가 할 일과 똑같이 해시 화면(/#/...)으로 바꿔 준다 (apps/student_web/ROUTES.md 참고):

  - 3xx Location 이 옛 화면 경로(/map, /join, /login?next=…, /play/<id>, /shop, /setup?scan=…)면 → /#/<같은 경로>
  - /t/, /l/, /setup/<토큰> 의 안내 HTML(message.html) → 302 /#/msg?title=&body=&link=&link_text=
  - /treasure/<코드> HTML → 302 /#/treasure?state=&emoji=&title=&sub=&note=&progress=
  - 브라우저가 옛 화면 주소(/map 등)를 직접 열면 → 302 /#/<경로>
  - /board, /net-test 는 index.html 을 그대로 준다(앱이 주소를 읽어 화면을 고른다)

사용:
  python tool/dev_proxy.py --build apps/student_web/build/web --upstream http://127.0.0.1:8080 --port 8090
"""
import argparse
import html
import http.client
import http.server
import mimetypes
import os
import posixpath
import re
import socketserver
import sys
import urllib.parse

PROXY_PREFIXES = ("/api/", "/t/", "/l/", "/games/", "/media/", "/static/", "/treasure/", "/setup/",
                  "/admin", "/teacher", "/favicon.ico")
APP_PAGES = {"/", "/join", "/login", "/map", "/shop", "/ranking", "/me", "/setup", "/board", "/net-test"}
INDEX_PATHS = {"/board", "/net-test"}   # 해시 밖에서도 그대로 동작해야 하는 주소
HOP = {"connection", "keep-alive", "proxy-authenticate", "proxy-authorization", "te", "trailers",
       "transfer-encoding", "upgrade"}

mimetypes.add_type("application/wasm", ".wasm")
mimetypes.add_type("text/javascript", ".mjs")
mimetypes.add_type("font/otf", ".otf")
mimetypes.add_type("image/webp", ".webp")


def is_app_page(path):
    return path in APP_PAGES or (path.startswith("/play/") and path.count("/") == 2)


def to_hash(url, host=None):
    """옛 화면 주소면 /#/... 로 바꾼다. 아니면 그대로."""
    u = urllib.parse.urlsplit(url)
    if u.scheme and host and u.netloc != host:
        return url
    path = u.path or "/"
    q = ("?" + u.query) if u.query else ""
    if path in INDEX_PATHS:
        return path + q
    if is_app_page(path):
        return "/#" + path + q
    if u.scheme:
        return urllib.parse.urlunsplit(("", "", u.path, u.query, u.fragment))
    return url


MSG_RE = re.compile(r'<h1>(.*?)</h1><p class="muted">(.*?)</p>\s*<a class="btn btn-primary btn-block" href="(.*?)">(.*?)</a>', re.S)
TR_RE = {
    "state": re.compile(r'id="tr-card" data-state="(.*?)"', re.S),
    "emoji": re.compile(r'id="tr-emoji"[^>]*>(.*?)</div>', re.S),
    "title": re.compile(r'id="tr-title">(.*?)</h1>', re.S),
    "sub": re.compile(r'id="tr-sub">(.*?)</p>', re.S),
    "note": re.compile(r'id="tr-note">(.*?)</p>', re.S),
    "progress": re.compile(r'id="tr-progress">(.*?)</p>', re.S),
}


def html_to_route(text):
    if 'id="tr-card"' in text:
        q = {}
        for k, rx in TR_RE.items():
            m = rx.search(text)
            q[k] = html.unescape(m.group(1)).strip() if m else ""
        return "/#/treasure?" + urllib.parse.urlencode(q, quote_via=urllib.parse.quote)
    m = MSG_RE.search(text)
    if m:
        title, body, link, lt = (html.unescape(x).strip() for x in m.groups())
        q = {"title": title, "body": body, "link": to_hash(link).replace("/#", "", 1) if link.startswith("/") else "/map",
             "link_text": lt}
        return "/#/msg?" + urllib.parse.urlencode(q, quote_via=urllib.parse.quote)
    return None


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    build = "."
    upstream = ("127.0.0.1", 8080)
    quiet = False

    def log_message(self, fmt, *args):
        if not self.quiet:
            sys.stderr.write("[proxy] %s %s\n" % (self.address_string(), fmt % args))

    # ---------------------------------------------------------------- 분기
    def handle_any(self):
        path = urllib.parse.urlsplit(self.path).path
        if path.startswith(PROXY_PREFIXES) and not (path == "/setup" or path.startswith("/setup?")):
            return self.proxy(path)
        if path in INDEX_PATHS:
            return self.serve_file("/index.html")
        if is_app_page(path) and path != "/":
            q = urllib.parse.urlsplit(self.path).query
            return self.redirect("/#" + path + (("?" + q) if q else ""))
        if self.command not in ("GET", "HEAD"):
            return self.proxy(path)
        return self.serve_file(path)

    do_GET = do_HEAD = do_POST = do_PUT = do_DELETE = do_PATCH = handle_any

    def redirect(self, loc, code=302):
        self.send_response(code)
        self.send_header("Location", loc)
        self.send_header("Content-Length", "0")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()

    # ---------------------------------------------------------------- 정적 파일
    def serve_file(self, path):
        if path in ("", "/"):
            path = "/index.html"
        rel = posixpath.normpath(urllib.parse.unquote(path)).lstrip("/")
        full = os.path.join(self.build, *rel.split("/"))
        if not os.path.abspath(full).startswith(os.path.abspath(self.build)) or not os.path.isfile(full):
            body = b"not found"
            self.send_response(404)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)
            return
        ctype = mimetypes.guess_type(full)[0] or "application/octet-stream"
        with open(full, "rb") as f:
            data = f.read()
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-cache" if rel in ("index.html", "flutter_bootstrap.js", "version.json") else "max-age=3600")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(data)

    # ---------------------------------------------------------------- 프록시
    def proxy(self, path):
        n = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(n) if n else None
        hdrs = {k: v for k, v in self.headers.items() if k.lower() not in HOP and k.lower() != "accept-encoding"}
        hdrs["X-Forwarded-For"] = self.client_address[0]
        try:
            conn = http.client.HTTPConnection(*self.upstream, timeout=30)
            conn.request(self.command, self.path, body=body, headers=hdrs)
            r = conn.getresponse()
            data = r.read()
        except OSError as e:
            msg = ("upstream error: %s" % e).encode()
            self.send_response(502)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(msg)))
            self.end_headers()
            self.wfile.write(msg)
            return
        status, headers = r.status, r.getheaders()
        host = self.headers.get("Host")
        page_like = path.startswith(("/t/", "/l/", "/treasure/", "/setup/"))
        new_loc = None
        if 300 <= status < 400:
            loc = r.getheader("Location") or "/"
            new_loc = to_hash(loc, host)
        elif page_like and self.command == "GET" and "text/html" in (r.getheader("Content-Type") or ""):
            route = html_to_route(data.decode("utf-8", "replace"))
            if route:
                status, new_loc = 302, route
        if new_loc is not None:
            self.send_response(status if 300 <= status < 400 else 302)
            for k, v in headers:
                if k.lower() in ("set-cookie",):
                    self.send_header(k, v)
            self.send_header("Location", new_loc)
            self.send_header("Content-Length", "0")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            return
        self.send_response(status)
        for k, v in headers:
            if k.lower() in HOP or k.lower() == "content-length":
                continue
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(data)


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--build", default=os.path.join(os.path.dirname(__file__), "..", "apps", "student_web", "build", "web"))
    ap.add_argument("--upstream", default="http://127.0.0.1:8080")
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=8090)
    ap.add_argument("--quiet", action="store_true")
    a = ap.parse_args()
    u = urllib.parse.urlsplit(a.upstream)
    Handler.build = os.path.abspath(a.build)
    Handler.upstream = (u.hostname, u.port or 80)
    Handler.quiet = a.quiet
    srv = Server((a.host, a.port), Handler)
    print("dev proxy http://%s:%d  (build=%s, upstream=%s)" % (a.host, a.port, Handler.build, a.upstream), flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
