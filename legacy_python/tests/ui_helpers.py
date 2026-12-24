"""UI 테스트 공통 도우미 (pytest 파일 아님): 새 데이터 폴더로 서버를 띄우고 Node+playwright 검사 스크립트를 돌린다."""
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request

import pytest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def has_playwright():
    return bool(shutil.which("node")) and subprocess.run(["node", "-e", "require('playwright')"], cwd=ROOT, capture_output=True).returncode == 0


skip_no_pw = pytest.mark.skipif(not has_playwright(), reason="Node.js + playwright 가 없어 UI 테스트를 건너뜁니다")


def free_port(lo, hi):
    for p in range(lo, hi):
        s = socket.socket()
        try:
            s.bind(("127.0.0.1", p))
            return p
        except OSError:
            continue
        finally:
            s.close()
    pytest.skip(f"{lo}~{hi} 포트가 모두 사용 중입니다")


def start_server(lo, hi, prefix, skip="v4.10.0-onsite,v4.10.1-board,v4.10.3-staff-pin,v4.10.10-darts-points"):   # 기존 화면 시험은 현장 게임을 합치기 전 구성으로
    port = free_port(lo, hi)
    data = tempfile.mkdtemp(prefix=prefix)
    proc = subprocess.Popen([sys.executable, "-m", "app.main", "--headless", "--port", str(port)], cwd=ROOT,
                            env=dict(os.environ, CG_DATA_DIR=data, CG_SKIP_MIGRATIONS=skip), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    base = f"http://127.0.0.1:{port}"
    for _ in range(80):
        try:
            urllib.request.urlopen(base + "/api/ping", timeout=1)
            break
        except Exception:
            time.sleep(0.25)
    return base, proc, data


def stop_server(proc, data):
    proc.terminate()
    proc.wait(10)
    shutil.rmtree(data, ignore_errors=True)


def run_node(script, base, timeout=400):
    r = subprocess.run(["node", os.path.join(ROOT, "tests", "ui", script), base, os.environ.get("V4_SHOT", "")],
                       cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    line = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
    assert line, r.stdout[-800:] + r.stderr[-800:]
    o = json.loads(line[-1])
    assert not o.get("fatal"), o.get("fatal")
    assert not o.get("errors"), o.get("errors")
    return o
