"""v4.10.3 담당 선생님 바로 로그인 QR·처음 비밀번호 화면 시험 — Chromium 흉내(실제 휴대폰 카메라는 미검증)."""
import json
import os
import subprocess

import pytest

from ui_helpers import ROOT, start_server, stop_server


@pytest.fixture(scope="module")
def server():
    srv = start_server(8620, 8639, "cg_v4103_", skip="")
    yield srv[0]
    stop_server(*srv[1:])


def _run(*args):
    r = subprocess.run(["node", os.path.join(ROOT, "tests", "ui", "v4103_staff_login.js"), *args], cwd=ROOT, capture_output=True, text=True, timeout=180)
    line = [x for x in r.stdout.splitlines() if x.startswith("{")]
    assert line, r.stdout[-500:] + r.stderr[-500:]
    o = json.loads(line[-1])
    assert not o.get("fatal"), o.get("fatal")
    assert not o["errors"], o["errors"]
    return o


def _decode(path):
    cv2 = pytest.importorskip("cv2")
    img = cv2.imread(path)
    img = cv2.copyMakeBorder(img, 40, 40, 40, 40, cv2.BORDER_CONSTANT, value=(255, 255, 255))
    for k in (1, 0.75, 1.5, 2, 0.6, 1.3):      # OpenCV 판독기는 멀쩡한 QR 도 50장에 1장쯤 놓쳐서 크기를 바꿔 다시 읽는다
        text = cv2.QRCodeDetector().detectAndDecode(cv2.resize(img, None, fx=k, fy=k))[0]
        if text:
            return text
    return ""


def test_qr_and_first_pin(server, tmp_path):
    shot = os.environ.get("V4103_SHOT") or str(tmp_path)
    o = _run(server, shot)
    assert o["rows"] == o["qrs"] > 0 and "1224" in o["note"]
    small, big = _decode(os.path.join(shot, "thumb.png")), _decode(os.path.join(shot, "big.png"))
    assert "/staff?n=" in small and "#k=" in small and "#k=" in big and small != big      # 표의 작은 QR 도 읽힘, 새 QR 은 다른 키
    o = _run(server, shot, big[big.index("/staff"):])
    assert "보드게임" in o["home"] and "#k=" not in o["url"]
    assert len(o["choose"]) > 5 and "포켓볼" in o["pool"]
    assert o["other"] and "새 QR" in o["bad"]
    assert not o["small"], o["small"]
    assert all(v <= 0 for v in o["overflow"].values()), o["overflow"]
