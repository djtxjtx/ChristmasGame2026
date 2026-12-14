"""v3.5 관리자 명단 등록 화면(UI) 테스트 — 실제 서버 + Chromium(데스크톱).

필요: Node.js 와 Node 용 playwright. 없으면 건너뛴다.
실행: python -m pytest -q tests/ui_v35_roster_test.py
※ 브라우저 에뮬레이션입니다. 실제 휴대폰 카메라로 Wi-Fi·로그인 QR 을 찍는 것은 검증하지 않습니다.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request

import pytest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
UI = os.path.join(ROOT, "tests", "ui")
PORT = int(os.environ.get("CG_UI_ROSTER_PORT", "8168"))   # 수동 서버 포트 규칙(8167~8169)


def _has_playwright():
    if not shutil.which("node"):
        return False
    return subprocess.run(["node", "-e", "require('playwright')"], cwd=ROOT, capture_output=True).returncode == 0


pytestmark = pytest.mark.skipif(not _has_playwright(), reason="Node.js + playwright 가 없어 UI 테스트를 건너뜁니다")


@pytest.fixture(scope="module")
def server():
    data = tempfile.mkdtemp(prefix="cg_ui_roster_")
    env = dict(os.environ, CG_DATA_DIR=data)
    proc = subprocess.Popen([sys.executable, "-m", "app.main", "--headless", "--port", str(PORT)], cwd=ROOT, env=env,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    base = f"http://127.0.0.1:{PORT}"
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


def test_roster_import_preview_inline_fix_register(server):
    r = subprocess.run(["node", os.path.join(UI, "v35_roster_import.js"), server], cwd=ROOT,
                       capture_output=True, text=True, timeout=180)
    lines = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
    assert lines, r.stdout[-500:] + r.stderr[-500:]
    out = json.loads(lines[-1])
    assert "fatal" not in out, out
    assert not out["errors"], out["errors"]
    b = out["before"]
    assert b["rows"] == 5 and b["err"] == 2 and b["skip"] == 1 and b["ok"] == 2, b
    assert b["errBg"] == "rgb(253, 236, 236)" and b["badInputs"] >= 2, b       # 오류 줄 빨간색 + 오류 칸 표시
    assert out["notRegisteredYet"] is True                                     # 미리보기 단계에서는 등록 안 됨
    assert out["fixed"] is True
    assert out["after"]["err"] == 1 and out["after"]["ok"] == 3, out["after"]
    assert out["resultMsg"] == "등록 3명 / 건너뜀 1명 / 오류 1명", out["resultMsg"]
    assert any(h.endswith(".xlsx") for h in out["resultLinks"]) and any(h.endswith(".csv") for h in out["resultLinks"])
    assert out["registered"] == ["기존학생:초3", "새학생삼:중1", "새학생이:초4", "새학생일:초2"], out["registered"]
    assert out["xss"] is True
    assert out["reissueButtons"] == 4
    assert out["cards"] == 4 and out["cardPages"] == 1 and out["loginQrImgs"] == 4
    assert out["settingsSwitches"] == {"loginQr": True, "signup": True}
