"""v3.7 숨은 보물 태그 UI 테스트 (Chromium 휴대폰 에뮬레이션 320px — 실제 NFC 태그·실제 스마트폰은 미검증)."""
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


def _has_playwright():
    return bool(shutil.which("node")) and subprocess.run(["node", "-e", "require('playwright')"], cwd=ROOT, capture_output=True).returncode == 0


pytestmark = pytest.mark.skipif(not _has_playwright(), reason="Node.js + playwright 가 없어 UI 테스트를 건너뜁니다")


def _port():
    for p in (8184, 8185, 8186, 8187):
        s = socket.socket()
        try:
            s.bind(("127.0.0.1", p))
            return p
        except OSError:
            continue
        finally:
            s.close()
    pytest.skip("8184~8187 포트가 모두 사용 중입니다")


@pytest.fixture(scope="module")
def server():
    port = _port()
    data = tempfile.mkdtemp(prefix="cg_ui_v37_tr_")
    proc = subprocess.Popen([sys.executable, "-m", "app.main", "--headless", "--port", str(port)], cwd=ROOT,
                            env=dict(os.environ, CG_DATA_DIR=data), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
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


def test_treasure_flow_320(server):
    shot = os.environ.get("V37_SHOT", "")
    r = subprocess.run(["node", os.path.join(ROOT, "tests", "ui", "v37_treasure_flow.js"), server, shot], cwd=ROOT,
                       capture_output=True, text=True, timeout=240)
    line = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
    assert line, r.stdout[-500:] + r.stderr[-500:]
    o = json.loads(line[-1])
    assert "fatal" not in o, o.get("fatal")
    assert not o["errors"], o["errors"]
    # 로그인 안 된 상태 → 로그인 → 같은 보물 흐름으로 복귀
    assert "/login?next=/t/GIFT01" in o["loginUrl"]
    assert o["afterLoginUrl"].endswith("/treasure/GIFT01?new=1")
    assert o["title"].startswith("🎉 숨은 보물 '") and o["title"].endswith("찾았어요! +20코인")
    assert o["progress"] == "찾은 보물 1/2"
    # 320px 가로 넘침 없음 (긴 이름 30자·발견 문구 40자)
    for k in ("celebrateOverflow", "againOverflow", "mapOverflow"):
        assert o[k]["sw"] <= o[k]["W"] and not o[k]["bad"], (k, o[k])
    assert o["againTitle"] == "이미 찾은 보물이에요"
    assert "+0코인" not in o["zeroTitle"] and "코인" not in o["zeroTitle"] and "별 사탕" in o["zeroTitle"]
    assert o["mapCount"] == "찾은 보물 2/2" and "트리 아래" in o["mapBox"]
    assert o["coins"] == 20
    assert "발견 인원" in o["dash"] and "별 사탕" in o["dash"]
    assert "보물 코인을 랭킹 점수에 포함" in o["adminPanel"] and o["rankChecked"]
