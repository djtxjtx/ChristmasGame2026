"""v3.6 행사 종료(선생님 버튼)·최종 순위·시상 화면 UI 테스트 (Chromium 에뮬레이션, 실제 TV·프로젝터 미검증)."""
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
    for p in (8177, 8178, 8179):
        s = socket.socket()
        try:
            s.bind(("127.0.0.1", p))
            return p
        except OSError:
            continue
        finally:
            s.close()
    pytest.skip("8177~8179 포트가 모두 사용 중입니다")


@pytest.fixture(scope="module")
def server():
    port = _port()
    data = tempfile.mkdtemp(prefix="cg_ui_v36_")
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


def test_event_end_final_and_awards(server):
    shot = os.environ.get("V36_SHOT", "")
    r = subprocess.run(["node", os.path.join(ROOT, "tests", "ui", "v36_event_awards.js"), server, shot], cwd=ROOT,
                       capture_output=True, text=True, timeout=240)
    line = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
    assert line, r.stdout[-500:] + r.stderr[-500:]
    o = json.loads(line[-1])
    assert "fatal" not in o, o.get("fatal")
    assert not o["errors"], o["errors"]
    # 남은 시간·종료 안내 없음, 상태·진행 시간만
    assert "진행 중" in o["adminText"] and "진행 시간" in o["adminText"]
    for bad in ("남은 행사 시간", "행사 타이머", "남은 시간"):
        assert bad not in o["adminText"] and bad not in o["mapText"]
    assert o["dialog"] == "행사를 종료할까요? 게임 보상이 멈추고 최종 순위가 확정됩니다"
    assert "종료됨" in o["endedText"] and "행사 다시 진행" in o["endedText"]
    assert "행사가 끝났어요! 선물 상점에서 선물을 교환하세요" in o["banner"]
    assert o["final"] and o["final"]["reason"] == "auto"
    assert "곧 시상을 시작합니다" in o["before"]
    rv = o["reveal"]
    assert "초등 저학년" in rv[0] and "2위" in rv[0] and "공동 2명" in rv[0] and "이다라" in rv[0] and "박마바" in rv[0]
    assert "1위" in rv[1] and "김가나" in rv[1]
    assert "중학생" in rv[2] and "한카타" in rv[2]
    lay = o["layout"]
    assert lay["bands"] == 4 and lay["equal"] and lay["noScroll"]
    assert any("고등학생" in t and "아직 기록이 없어요" in t for t in lay["empty"])
    assert o["anonBlocked"]
    assert "최종 순위" in o["boardTitle"] and o["boardFx"]
