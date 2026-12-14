"""E2E 도우미: Dart 서버(packages/server) 실행 파일 만들기·띄우기, 학생 웹 빌드를 배포 형태(해시 이름 + .gz/.br)로 만들기.

다른 실행기(apps/student_web/test_e2e/run_all.py, test_e2e/run_mobile.py, tool/loadtest_firstload.py)가 import 한다.
테스트 서버는 늘 임시 데이터 폴더(--data-dir)로 띄운다 → 실제 행사 DB 를 건드리지 않는다.
"""
import os
import shutil
import socket
import subprocess
import sys
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)                                   # christmas_game
SERVER_PKG = os.path.join(ROOT, "packages", "server")
CORE_PKG = os.path.join(ROOT, "packages", "core")
PROGRAM_DIR = os.path.join(SERVER_PKG, "assets")               # seed/ static/ (games 는 ../../games = packages/games)
BUILD_DIR = os.path.join(SERVER_PKG, ".dart_tool", "cg_e2e_server")
APP = os.path.join(ROOT, "apps", "student_web")
DIST = os.path.join(ROOT, "build", "e2e_dist")


def dart():
    return os.environ.get("CG_DART") or shutil.which("dart") or "/opt/flutter-sdk/flutter/bin/cache/dart-sdk/bin/dart"


def flutter():
    return shutil.which("flutter") or "/opt/flutter-sdk/flutter/bin/flutter"


def _latest_mtime(roots, exts):
    latest = 0.0
    for root in roots:
        if os.path.isfile(root):
            latest = max(latest, os.path.getmtime(root))
            continue
        for dp, _, files in os.walk(root):
            for f in files:
                if f.endswith(exts):
                    latest = max(latest, os.path.getmtime(os.path.join(dp, f)))
    return latest


def server_binary():
    """Dart 서버 AOT 실행 파일 (소스가 바뀌었을 때만 `dart build cli`)."""
    os.makedirs(os.path.dirname(BUILD_DIR), exist_ok=True)
    lock = open(BUILD_DIR + ".lock", "w")       # 여러 실행기가 동시에 빌드하지 않게
    try:
        import fcntl
        fcntl.flock(lock, fcntl.LOCK_EX)
    except ImportError:
        pass
    try:
        return _server_binary_locked()
    finally:
        lock.close()


def _server_binary_locked():
    exe = os.path.join(BUILD_DIR, "bundle", "bin", "server.exe" if os.name == "nt" else "server")
    stamp = os.path.join(BUILD_DIR, "stamp")
    src = _latest_mtime([os.path.join(SERVER_PKG, "lib"), os.path.join(SERVER_PKG, "bin"), os.path.join(CORE_PKG, "lib"),
                         os.path.join(SERVER_PKG, "pubspec.yaml"), os.path.join(ROOT, "pubspec.lock")], (".dart", ".yaml", ".lock"))
    if os.path.exists(exe) and os.path.exists(stamp) and float(open(stamp).read() or 0) >= src:
        return exe
    tmp = BUILD_DIR + ".tmp"
    shutil.rmtree(tmp, ignore_errors=True)
    r = subprocess.run([dart(), "build", "cli", "-t", "bin/server.dart", "-o", tmp], cwd=SERVER_PKG, capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit("Dart 서버 빌드 실패:\n" + r.stdout[-2000:] + r.stderr[-2000:])
    shutil.rmtree(BUILD_DIR, ignore_errors=True)
    os.replace(tmp, BUILD_DIR)
    with open(stamp, "w") as f:
        f.write(repr(src))
    return exe


def dist_of(build_dir, name):
    """Flutter 빌드 폴더 → 배포 폴더(tool/fingerprint_web.py). 빌드가 바뀌었을 때만 다시 만든다."""
    out = os.path.join(DIST, name)
    stamp = os.path.join(DIST, name + ".stamp")
    src = _latest_mtime([build_dir], ("",))
    if os.path.isdir(out) and os.path.exists(stamp) and float(open(stamp).read() or 0) >= src:
        return out
    subprocess.run([sys.executable, os.path.join(ROOT, "tool", "fingerprint_web.py"), build_dir, out], check=True)
    with open(stamp, "w") as f:
        f.write(repr(src))
    return out


def flutter_build(wasm, out_name):
    args = [flutter(), "build", "web", "--release", "--no-web-resources-cdn", "--base-href", "/", "-o", os.path.join(APP, "build", out_name)]
    if wasm:
        args.append("--wasm")
    shutil.rmtree(os.path.join(APP, "build", out_name), ignore_errors=True)  # 예전 지연 조각이 남지 않게
    subprocess.run(args, cwd=APP, check=True)


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


class DartServer:
    """Dart 서버 한 개 (임시 데이터 폴더). web_dir 이 있으면 학생 웹(Flutter)을 내려 준다."""

    def __init__(self, data_dir, web_dir=None, port=0, test_hooks=False, log_path=None, program_dir=PROGRAM_DIR):
        self.data_dir, self.web_dir, self.port = data_dir, web_dir, port
        self.test_hooks, self.program_dir = test_hooks, program_dir
        self.log_path = log_path or os.path.join(os.path.dirname(os.path.abspath(data_dir)), os.path.basename(data_dir) + "_server.log")
        self.proc = None

    def start(self, timeout=60):
        env = dict(os.environ)
        env.pop("CG_TEST_HOOKS", None)
        if self.test_hooks:
            env["CG_TEST_HOOKS"] = "1"
        args = [server_binary(), "--port", str(self.port), "--host", "127.0.0.1", "--data-dir", self.data_dir, "--program-dir", self.program_dir]
        if self.web_dir:
            args += ["--web-dir", self.web_dir]
        else:
            env["CG_STUDENT_WEB"] = "0"
        self._log = open(self.log_path, "w", encoding="utf-8")
        self.proc = subprocess.Popen(args, stdout=self._log, stderr=subprocess.STDOUT, env=env)
        end = time.time() + timeout
        while time.time() < end:
            if self.proc.poll() is not None:
                raise SystemExit("Dart 서버가 시작하지 못했습니다:\n" + open(self.log_path, encoding="utf-8").read()[-2000:])
            with open(self.log_path, encoding="utf-8") as f:
                for line in f:
                    if line.startswith("LISTENING "):
                        self.port = int(line.strip().rsplit(":", 1)[1])
                        return self
            time.sleep(0.05)
        self.stop()
        raise SystemExit("Dart 서버 시작 시간 초과")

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
        self.proc = None
        try:
            self._log.close()
        except Exception:
            pass


def wait_http(url, sec=40):
    t0 = time.time()
    while time.time() - t0 < sec:
        try:
            urllib.request.urlopen(url, timeout=1)
            return True
        except Exception:
            time.sleep(0.25)
    return False
