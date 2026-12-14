"""v4.1.9 학생 알림 상자 UI 테스트 (Chromium 휴대폰 에뮬레이션 320/375/430px).

실제 휴대폰 스피커 소리·진동·무음 모드, 실제 노치(safe-area) 화면은 미검증.
소리는 소리 신호 기록(window.__xtSoundLog), 노치는 CSS 규칙에 safe-area-inset-top 이 있는지로만 확인한다.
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


def _has_playwright():
    return bool(shutil.which("node")) and subprocess.run(["node", "-e", "require('playwright')"], cwd=ROOT, capture_output=True).returncode == 0


pytestmark = pytest.mark.skipif(not _has_playwright(), reason="Node.js + playwright 가 없어 UI 테스트를 건너뜁니다")


def _port():
    for p in range(8189, 8200):
        s = socket.socket()
        try:
            s.bind(("127.0.0.1", p))
            return p
        except OSError:
            continue
        finally:
            s.close()
    pytest.skip("8189~8199 포트가 모두 사용 중입니다")


@pytest.fixture(scope="module")
def server():
    port = _port()
    data = tempfile.mkdtemp(prefix="cg_ui_v419_")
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


def test_notify_ui(server):
    r = subprocess.run(["node", os.path.join(ROOT, "tests", "ui", "v419_notify.js"), server, os.environ.get("V41_SHOT", "")],
                       cwd=ROOT, capture_output=True, text=True, timeout=300)
    line = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
    assert line, r.stdout[-500:] + r.stderr[-500:]
    o = json.loads(line[-1])
    assert not o.get("fatal"), o.get("fatal")
    assert not o["errors"], o["errors"]
    # 위 고정·노치 아래·내용 밀지 않음, 320~430px 넘침 없음
    assert o["stackFixed"] == "fixed" and o["safeAreaRule"] and o["topDuring"] == o["topBefore"]
    for k, v in o["overflow"].items():
        assert v["sw"] <= v["W"], (k, v)
        if "toastRight" in v:
            assert v["toastRight"] <= v["W"] and v["toastLeft"] >= 0, (k, v)
    # 기본 10초 뒤 사라짐, 소리는 처음 나타날 때 1번, 주기 조회·새로고침으로 다시 안 뜨고 안 울림
    assert 9500 <= o["goneAfterMs"] <= 11500, o["goneAfterMs"]
    assert o["soundsAfterFirst"] == 1 and o["firstSound"]["reason"] in ("ding", "blocked") and o["soundsAfterPolls"] == 1
    assert o["afterReload"] == 0
    # 누르고 있으면 멈춤, ✕·위로 밀기·본문 누르기(관련 화면으로)
    assert o["heldVisible"] and o["releasedGone"] and o["xClosed"] and o["swipeClosed"]
    assert o["tapUrl"] == "/me" and o["tapNotReshown"] and o["meToggle"]
    # 5개 동시 → 2개 + "+3", 순서대로, 소리는 묶음당 1번
    assert o["five"]["visible"] == ["묶음1", "묶음2"] and o["five"]["more"] == "+3" and not o["five"]["moreHidden"]
    assert o["fiveOrder"] == ["묶음1", "묶음2", "묶음3", "묶음4", "묶음5"]
    assert o["fiveSounds"] == 1 and o["fiveSoundsAfterQueue"] == 1
    # 알림함(최신 순) + 빨간 배지 → 열면 0
    assert o["badge"] == "10" and o["boxItems"][0].find("묶음5") >= 0 and len(o["boxItems"]) == 10 and o["badgeAfter"] == ""
    # 소리 끄기: 이 휴대폰 / 관리자 전체
    assert o["localOff"]["reason"] == "off_local" and not o["localOff"]["played"]
    assert o["adminOff"]["reason"] == "off_admin" and not o["adminOff"]["played"]
    # 고정 공지는 사라지지 않음(알림 상자 아님), 시간 공지는 알림 상자
    assert o["pinnedStill"] and o["pinnedNoToast"] and o["timedToast"] and o["noOverflowEnd"]
