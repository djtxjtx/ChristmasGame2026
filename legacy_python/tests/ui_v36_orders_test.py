"""v3.6 선물 교환 일괄 승인·수령 확인 — 화면(UI) 테스트. 실제 서버 + Chromium(Node playwright).

실행: python -m pytest -q tests/ui_v36_orders_test.py   (약 30초)
필요: Node.js + require('playwright'). 없으면 건너뛴다.
※ 에뮬레이션입니다. 실제 USB 바코드·QR 스캐너(키보드 입력으로 흉내), 실제 웹캠(가짜 카메라로 켜지는지만 확인),
   실제 프린터, 실제 스마트폰은 검증하지 않습니다(미검증).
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
    for p in (8173, 8174, 8175):   # 이 기능의 수동·테스트 서버 포트 범위
        s = socket.socket()
        try:
            s.bind(("127.0.0.1", p))
            return p
        except OSError:
            continue
        finally:
            s.close()
    pytest.skip("8173~8175 포트가 모두 사용 중입니다")


@pytest.fixture(scope="module")
def server():
    port = _port()
    data = tempfile.mkdtemp(prefix="cg_v36_")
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


def test_orders_bulk_and_pickup_ui(server):
    r = subprocess.run(["node", os.path.join(UI, "v36_orders_flow.js"), server], cwd=ROOT, capture_output=True, text=True, timeout=240)
    line = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
    assert line, f"출력 없음: {r.stdout[-500:]} {r.stderr[-800:]}"
    out = json.loads(line[-1])
    assert "fatal" not in out, out.get("fatal")
    assert not out["errors"], out["errors"]
    s = out["steps"]
    # 일괄 승인: 확인 창(건수·코인·상품별 차감·남는 재고) → 먼저 신청한 순서, 실패는 대기 유지
    assert s["selN"] == "선택 5건"
    assert s["preview"]["count"] == "4" and s["preview"]["coins"] == "30"
    assert s["preview"]["rows"] == [["곰인형", "2", "2", "0"], ["사탕", "2", "10", "8"]]
    assert s["noDeductOnPreview"]
    assert s["approveResult"] == "승인 4건 / 실패 1건(재고 부족 1)"
    assert s["balances"] == [15, 15, 30]                 # 더블 클릭해도 한 번만 차감, 실패 학생은 차감 없음
    # 일괄 거절: 사유 → 학생 알림·내 선물
    assert s["rejectResult"] == "거절 1건"
    assert s["rejectReasonStudent"] == ["품절"] and s["rejectReasonNotice"] == ["품절"]
    assert s["student3Reason"] == "사유: 품절"
    # 학생 [내 선물] 320·430px: QR ≥160px, 가로 넘침 없음
    for k in ("student320", "student430"):
        v = s[k]
        assert v["approved"] == 2 and v["show"] and v["noHScroll"] and v["cardsFit"], v
        assert all(q["w"] >= 160 and q["loaded"] for q in v["qr"]), v
    assert s["codes"]["unique"]
    # 수령 처리: 항상 포커스, 번호+Enter → 조회, Enter → 완료, 입력 비움·다시 포커스
    assert s["focused"] == "pk-input"
    assert s["lookupCard"].startswith("가나다 (초1) / ")
    assert s["afterEnter"]["msg"].startswith("✅ 수령 완료: 가나다(초1)")
    assert s["afterEnter"]["value"] == "" and s["afterEnter"]["focused"] == "pk-input"
    assert s["already"].startswith("이미 받은 선물입니다(받은 시각 ")
    assert s["notFound"] == "수령 번호를 찾을 수 없습니다"
    assert s["focusAfterCheckbox"] == "pk-input"
    # 빠른 연속 스캔: 두 번호를 기다림 없이 연달아 → 둘 다 처리
    assert sum(1 for x in s["rapidLog"][:2] if x.startswith("수령 완료: 라마바(초5)")) == 2, s["rapidLog"]
    assert s["unpickedAfter"] == 0
    assert s["balancesAfterPickup"] == [15, 15]          # 수령 시 추가 차감 없음
    assert s["studentDelivered"] == ["받았어요 ✅", "받았어요 ✅"]   # 폴링으로 바뀜
    assert s["kpiUnpicked"].startswith("0")
    # 교환 신청 마감
    assert "교환 신청이 마감되었어요" in s["closedBanner"]
    assert all(t == "신청 마감" and dis for t, dis in s["closedBtns"])
    assert s["closedApi"] == "교환 신청이 마감되었어요"
    assert s["closedNoHScroll"]
    # 단독 화면(/admin/pickup) · 웹캠 스모크(가짜 카메라) · 권한 거부 메시지
    assert s["standaloneFocus"] == "pk-input" and s["standaloneNoHScroll"]
    assert "끄기" in s["webcamFake"]["btn"] and s["webcamFake"]["jsQR"] == "function"
    assert s["webcamDenied"]["msg"].startswith("카메라 권한이 거부되었습니다") and s["webcamDenied"]["focused"] == "pk-input"
    assert s["printStatus"] == 200
