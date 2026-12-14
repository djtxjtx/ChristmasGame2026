"""v4.1.10 선물 상점 끄기 UI 테스트 (Chromium 휴대폰 에뮬레이션 320/375/430px, 관리자 PC 1280px).

새 데이터 폴더(상점 기본 끔)로 서버를 띄운다. 실제 NFC SHOP 태그 찍기·실제 휴대폰은 미검증('찍기'는 /t/SHOP 이동).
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
    data = tempfile.mkdtemp(prefix="cg_ui_v4110_")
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


def test_shop_off_ui(server):
    r = subprocess.run(["node", os.path.join(ROOT, "tests", "ui", "v4110_shop_off.js"), server, os.environ.get("V41_SHOT", "")],
                       cwd=ROOT, capture_output=True, text=True, timeout=300)
    line = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
    assert line, r.stdout[-500:] + r.stderr[-500:]
    o = json.loads(line[-1])
    assert not o.get("fatal"), o.get("fatal")
    assert not o["errors"], o["errors"]
    assert o["defaultOff"]
    # 지도: 상점 버튼 없음 + 랭킹 버튼 전체 너비, 넘침 없음
    for w in (320, 375, 430):
        v = o["overflow"]["map_" + w.__str__()]
        assert v["flag"] == "off" and not v["shopShown"] and v["rankW"] >= v["navW"] - 2 and v["sw"] <= v["W"], (w, v)
    for k in ("me_320", "shop_320"):
        assert o["overflow"][k]["sw"] <= o["overflow"][k]["W"], k
    assert "gift" not in o["reasons"] and "tag" in o["reasons"]
    # 도움말 ko·ru·zh: 상점 문구 없음, 별과 코인 = 랭킹
    for lg in ("ko", "ru", "zh"):
        assert not o["help"][lg]["bad"] and not o["help"][lg].get("badAll"), (lg, o["help"][lg])
        assert o["help"][lg]["ranking"], lg
    # 코인 = 랭킹 점수
    assert o["meCoins"] == "🪙 60 코인 · 랭킹에 반영돼요" and o["meLabel"] == "내 코인" and o["coinChip"] == "🪙 60"
    # /shop 직접 열기·SHOP 태그 → 안내 + 미션 지도로
    assert o["shopPage"] == "지금은 선물 상점을 운영하지 않아요" and o["shopBtn"] == "/map" and o["shopAutoMap"] == "/map"
    assert o["tagPage"] == "지금은 선물 상점을 운영하지 않아요" and o["tagAutoMap"] == "/map"
    assert o["api"] == {"status": 403, "error": "상점 운영 안 함"}
    # 관리자: [교환 승인]·[상품] 메뉴 없음, 교환 대기 카드·[교환 신청 마감] 없음, 읽기 전용 보기
    assert not any("교환 승인" in x or x == "상품" for x in o["adminNav"]), o["adminNav"]
    assert "승인 대기 교환" not in o["dashText"] and not o["dashCloseBtn"]
    assert o["dataLink"] == "상점 데이터 보기(읽기 전용)" and "읽기 전용" in o["readonly"]
    # 다시 켜기 → 원래대로
    assert any("교환 승인" in x for x in o["adminNavOn"]) and "상품" in o["adminNavOn"]
    assert o["mapOn"] == "on" and o["apiOn"] == 200 and o["meOn"] == "🪙 60"
