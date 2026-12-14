"""v3.8 휴대폰 한 대로 NFC 태그 등록 UI 테스트 (Chromium 휴대폰 에뮬레이션 320/375/430px).

실제 NFC Tools 로 태그에 쓰기, 실제 휴대폰으로 태그 찍기, 실제 휴대폰 브라우저의 클립보드 동작은 미검증.
'찍기'는 도우미 페이지가 /t/<코드> 로 이동하는 것으로 흉내 내고, 클립보드는 일부러 실패하게 바꿔 대체 안내를 확인한다.
"""
import json
import os
import shutil
import socket
import sqlite3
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
    for p in (8188, 8189, 8190, 8191):
        s = socket.socket()
        try:
            s.bind(("127.0.0.1", p))
            return p
        except OSError:
            continue
        finally:
            s.close()
    pytest.skip("8188~8191 포트가 모두 사용 중입니다")


@pytest.fixture(scope="module")
def server():
    port = _port()
    data = tempfile.mkdtemp(prefix="cg_ui_v38_ts_")
    proc = subprocess.Popen([sys.executable, "-m", "app.main", "--headless", "--port", str(port)], cwd=ROOT,
                            env=dict(os.environ, CG_DATA_DIR=data), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    base = f"http://127.0.0.1:{port}"
    for _ in range(80):
        try:
            urllib.request.urlopen(base + "/api/ping", timeout=1)
            break
        except Exception:
            time.sleep(0.25)
    # GAME06 은 예전 서버 주소로 기록·확인된 태그로 만든다(주소 변경 → 재기록 필요 표시 확인용)
    conn = sqlite3.connect(os.path.join(data, "christmas.db"), timeout=15)
    conn.execute("UPDATE tags SET verified_at=?, verified_host='10.9.9.9:8080', verified_by='helper' WHERE code='GAME06'", (time.time(),))
    conn.commit()
    conn.close()
    yield base
    proc.terminate()
    proc.wait(10)
    shutil.rmtree(data, ignore_errors=True)


def test_tag_setup_phone_flow(server):
    shot = os.environ.get("V38_SHOT", "")
    r = subprocess.run(["node", os.path.join(ROOT, "tests", "ui", "v38_tag_setup.js"), server, shot], cwd=ROOT,
                       capture_output=True, text=True, timeout=300)
    line = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
    assert line, r.stdout[-500:] + r.stderr[-500:]
    o = json.loads(line[-1])
    assert "fatal" not in o, o.get("fatal")
    assert not o["errors"], o["errors"]
    # 관리자: 큰 버튼 + 큰 QR
    assert o["startBtn"] == "📱 휴대폰으로 태그 등록하기" and o["qrW"] >= 250
    assert "개 중 0개 확인됨" in o["adminProg0"] and "아직 휴대폰이 연결되지 않았어요" in o["adminTokenBefore"]
    # 휴대폰: QR → /setup, 준비 카드 + 그림 카드 3장, 첫 미확인 자동 펼침
    assert o["afterBindUrl"].endswith("/setup")
    assert "NFC Tools" in o["prep"] and "Android" in o["prep"] and "iPhone" in o["prep"] and "NFC 켜기" in o["prep"]
    assert len(o["pics"]) == 3 and "[복사] 누르기" in o["pics"][0] and "붙여넣기" in o["pics"][1] and "다시 찍어 확인" in o["pics"][2]
    assert o["firstOpen"] == o["firstCodes"][0] == "JOIN"
    assert o["urlValue"].endswith("/t/JOIN") and o["urlReadonly"] is not None
    assert o["flow"] == "복사 → NFC Tools 에서 쓰기 → 레코드 추가 → URL → 붙여넣기 → 쓰기 → 태그에 대기"
    assert not o["smallTouch"] and not o["smallTouchScan"], (o["smallTouch"], o["smallTouchScan"])
    # 다른 휴대폰 거절 + 도우미 없는 /setup 안내
    assert "이미 다른 휴대폰" in o["otherPhone"] and "등록 도우미 연결이 없어요" in o["noneText"]
    # 복사 실패 → 대체 안내
    assert o["fallback"] == "주소를 길게 눌러 복사하세요"
    assert o["contOn"] == "true"
    assert o["waitTitle"] == "이제 방금 기록한 태그에 휴대폰을 대 주세요"
    # 찍기 → 확인 화면(DB 의 태그 이름 사용)
    assert o["scanUrl"].endswith("/setup?scan=JOIN")
    assert o["scanTitle"] == "✅ JOIN 태그 기록 확인! (학생 회원가입)"
    assert "2층 라운지" in o["locButtons"] and "3층 강의실" in o["locButtons"] and o["locValue"] == "2층 라운지"
    # 연속 모드: 다음 미확인 카드 자동 펼침 + 복사 막힘 → [URL 복사] 강조(안내 문구는 숨김)
    assert o["nextOpen"] == "GAME01" and o["pulse"] and o["nextFallbackHidden"]
    assert o["firstChip"] == "✅ 확인됨" and "2층 라운지" in o["firstLoc"] and o["urlAfterSave"].endswith("/setup")
    # 다른 태그
    assert o["mismatch"] == "지금 찍은 태그는 GAME03 입니다. 이 태그로 확인할까요?" and "기다리던 태그: GAME01" in o["mismatchSub"]
    assert o["game03BeforeConfirm"] is None
    assert o["confirmedTitle"] == "✅ GAME03 태그 기록 확인! (미션 태그 3 · 눈꽃 미로 탈출)"
    assert o["expectedStillUnverified"] == "미확인"
    # 재기록 필요만 보기
    assert o["filterCodes"] == ["GAME06"] and o["filterChips"] == ["⚠️ 주소 변경으로 재기록 필요"]
    # 관리자 진행률·열·경고·인쇄
    assert "중 2개 확인됨" in o["adminProg"] and "휴대폰 연결됨" in o["adminTokenAfter"]
    assert "태그 1개 재기록 필요" in o["adminRewrite"]
    assert "기록 확인됨(시각)" in o["adminHeaders"]
    assert any(c.startswith("✅ 기록 확인됨(") for c in o["adminVerifiedCells"])
    assert any("주소 변경으로 재기록 필요" in c for c in o["adminVerifiedCells"])
    assert o["dashRewrite"] == 1 and "태그 1개 재기록 필요" in o["dashWarn"]
    assert o["printTitle"] == "태그 기록 순서표" and o["printRows"] >= 5 and o["stickers"] == o["printRows"]
    # [새로 만들기] → 예전 휴대폰 연결 무효, 작은 안내 + 학생 폰처럼 동작
    assert "만료" in o["expiredNotice"] and "/login" in o["afterExpireScan"]
    # 320/375/430px 가로 넘침 없음
    for k, v in o["overflow"].items():
        assert v["sw"] <= v["W"] and not v["bad"], (k, v)
