"""v3.7 전체 공지 띠 · 🙋 선생님 도와주세요 UI 테스트 (Chromium 에뮬레이션, 320px 휴대폰 + 관리자 PC + 교실 화면).
실제 휴대폰 진동(navigator.vibrate)과 관리자 알림음 소리는 헤드리스에서 확인할 수 없어 '미검증'."""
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
    for p in (8180, 8181, 8182, 8183):
        s = socket.socket()
        try:
            s.bind(("127.0.0.1", p))
            return p
        except OSError:
            continue
        finally:
            s.close()
    pytest.skip("8180~8183 포트가 모두 사용 중입니다")


@pytest.fixture(scope="module")
def server():
    port = _port()
    data = tempfile.mkdtemp(prefix="cg_ui_v37_")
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


def test_notice_banner_and_help_request(server):
    shot = os.environ.get("V37_SHOT", "")
    r = subprocess.run(["node", os.path.join(ROOT, "tests", "ui", "v37_notice_help.js"), server, shot], cwd=ROOT,
                       capture_output=True, text=True, timeout=300)
    line = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
    assert line, r.stdout[-500:] + r.stderr[-500:]
    o = json.loads(line[-1])
    assert "fatal" not in o, o.get("fatal")
    assert not o["errors"], o["errors"]
    c = o["checks"]
    html = '<b>굵게</b><img src=x onerror="window.__xss=1">3층으로!'
    a3 = '<i>게임 중</i> 새 공지'
    # 지도 띠: HTML 은 글자로, 중요 공지 진동 시도(실제 진동은 미검증), 320px 넘침 없음
    mb = c["mapBanner"]
    assert mb["text"] == html and mb["tags"] == 0 and not mb["xss"] and mb["important"] and mb["noOverflow"]
    assert mb["vibrated"] == str(c["a1"])
    # ✕ 닫기 → 유지, 새 공지는 다시 보임
    assert c["closedHidden"] and c["closedAfterReload"]
    assert c["newShown"].startswith("가가가")
    m = c["map320"]
    assert m["noOverflow"] and m["bannerRight"] <= m["w"] and m["helpBtn"] and m["helpH"] >= 48
    for p, v in c["pages"].items():
        # v4.3.3: 학생 랭킹 화면은 기본으로 공지 띠를 그리지 않는다
        assert (v["shown"] != (p == "/ranking")) and v["noOverflow"], p
    assert c["pages"]["/shop"]["help"] and not c["pages"]["/ranking"]["help"]
    # 도와주세요 시트: 5개 큰 버튼 + 러시아어 번역 줄, 320px 넘침 없음
    s = c["sheet"]
    assert s["reasons"] == ["tag", "game", "login", "gift", "other"]
    assert "태그가 안 돼요" in s["texts"][0] and "Метка не работает" in s["texts"][0]
    assert "로그인·비밀번호" in s["texts"][2] and s["minH"] >= 48 and s["noOverflow"] and s["right"] <= s["w"]
    # 게임: 소개 띠 → 조작 화면에는 띠·버튼 없음 → 일시정지·결과 화면에 게임 중 온 공지
    assert c["introBanner"] and c["introHelp"]
    assert c["stageVisible"] == 0 and c["stageInside"] == 0 and c["stageVisibleAfterResume"] == 0
    assert c["stageVibrated"] != str(c["a1"] + 2)   # 조작 중에는 진동 안 함(요청도 없음)
    assert c["pause"]["banner"] == a3 and c["pause"]["help"] and c["pause"]["noOverflow"]
    assert c["result"]["banner"] == a3 and c["result"]["help"] and c["result"]["noOverflow"]
    assert "선생님께 알렸어요. 지금 있는 곳에서 기다려 주세요" in c["sent"]["status"] and c["sent"]["sheetGone"] and c["sent"]["noOverflow"]
    # 관리자: 맨 위 도움 요청(이름·이유·마지막 태그 위치·화면), 배지, 새 요청 알림음 호출, 공지 입력 유지
    a = c["admin"]
    assert a["firstIsHelp"] and "김도움" in a["row"] and "태그가 안 돼요" in a["row"] and "2층 복도 끝" in a["row"] and "게임 결과" in a["row"]
    assert a["badge"] == "🙋1" and a["annPanel"] and a["annInBox"]
    assert a["quick"][0] == "5분 뒤 시상합니다. 3층으로 모여 주세요" and len(a["quick"]) == 3
    assert "전체" in a["targets"][0] and any("초등 저학년" in t for t in a["targets"])
    assert c["annCounter"] == "남은 글자 52 / 60" and c["annKept"] == "입력 중인 공지"
    assert c["beeps"] >= 1 and c["badge2"] == "🙋2"
    # [가는 중] → 학생 화면
    assert "선생님이 오고 있어요 🏃" in c["going"]["text"] and "Учитель идёт" in c["going"]["text"] and c["going"]["noOverflow"]
    assert c["muteText"] == "🔇 알림음 꺼짐" and c["muteStored"] == "1"
    assert c["firstName"] == "김도움" and "해결된 요청 기록 (1건)" in c["history"] and "김도움" in c["history"]
    st = c["studentTab"]
    assert st["search"] == "이친구" and st["reset"] and all("이친구" in x for x in st["rows"] if x)
    assert "5분 뒤 시상합니다. 3층으로 모여 주세요" in c["adminLive"]
    t = c["teacher"]
    assert t["shown"] and "도움 요청 1건" in t["text"] and "이친구" in t["text"] and "로그인·비밀번호" in t["text"] and t["noOverflow"]
    # 교실 화면: 크게, HTML 은 글자로, 시상 화면에도, [공지 내리기] 반영
    bd = c["board"]
    assert "5분 뒤 시상합니다. 3층으로 모여 주세요" in bd["items"] and a3 in bd["items"]
    assert bd["font"] >= 28 and bd["tags"] == 0 and not bd["xss"]
    assert "5분 뒤 시상합니다. 3층으로 모여 주세요" in c["awards"]["items"] and c["awards"]["noScroll"]
    assert c["boardCleared"]
    assert c["rankingBoard"] == 0   # v4.3.3 랭킹판 기본: 공지 표시 안 함
