"""v35 붐비지 않는 미션 안내 — 미션 지도 혼잡도 배지 UI 테스트 (실제 서버 + Chromium 모바일 에뮬레이션).

필요: Node.js + Node 용 playwright. 없으면 건너뛴다.  실행: python -m pytest -q tests/ui_v35_crowd_test.py
※ 에뮬레이션입니다. 실제 스마트폰에서 확인한 것이 아닙니다.
"""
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
UI = os.path.join(ROOT, "tests", "ui")


def _has_playwright():
    if not shutil.which("node"):
        return False
    return subprocess.run(["node", "-e", "require('playwright')"], cwd=ROOT, capture_output=True).returncode == 0


pytestmark = pytest.mark.skipif(not _has_playwright(), reason="Node.js + playwright 가 없어 UI 테스트를 건너뜁니다")


def _port():
    for p in (8171, 8172, 8170):   # 수동·병렬 작업용으로 정해진 포트 범위
        s = socket.socket()
        try:
            s.bind(("127.0.0.1", p))
            return p
        except OSError:
            continue
        finally:
            s.close()
    pytest.skip("8170~8172 포트가 모두 사용 중입니다")


@pytest.fixture(scope="module")
def server():
    port = _port()
    data = tempfile.mkdtemp(prefix="cg_ui_crowd_")
    env = dict(os.environ, CG_DATA_DIR=data)
    proc = subprocess.Popen([sys.executable, "-m", "app.main", "--headless", "--port", str(port)], cwd=ROOT, env=env,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    base = f"http://127.0.0.1:{port}"
    for _ in range(80):
        try:
            urllib.request.urlopen(base + "/api/ping", timeout=1)
            break
        except Exception:
            time.sleep(0.25)
    yield base
    proc.terminate()
    proc.wait(10)
    shutil.rmtree(data, ignore_errors=True)


def test_map_crowd_badges_fit_mobile(server):
    r = subprocess.run(["node", os.path.join(UI, "v35_crowd_map.js"), server], cwd=ROOT, capture_output=True, text=True, timeout=180)
    line = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
    assert line, f"출력 없음: {r.stdout[-500:]} {r.stderr[-500:]}"
    out = json.loads(line[-1])
    assert "fatal" not in out, out
    assert not out["errors"], out["errors"]
    assert len(out["views"]) == 3
    for v in out["views"]:
        assert v["missions"] >= 3 and v["withBadge"] == v["missions"], v
        assert {"🟢 여유", "🟡 보통", "🔴 붐빔"} <= set(v["labels"]), v
        assert v["badgesInside"] and v["gridInside"] and v["noHScroll"] and v["ellipsis"], v
        assert v["recShown"] and "한산해요" in v["recText"] and "2층 라운지" in v["recText"], v
        assert v["recommendedCards"] == 1, v
