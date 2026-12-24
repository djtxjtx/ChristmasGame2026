"""v4.2.0~v4.2.2 산타 마켓 UI 테스트 (Chromium 에뮬레이션: 키오스크 1024×768·768×1024, 관리 화면 1024·320~430, 학생 휴대폰, 관리자 PC).

음성은 가짜 speechSynthesis(초기화 스크립트)로 읽은 문장·순서만 확인한다. 실제 태블릿·스피커·TTS 목소리·화면 고정·사용법 제한은 미검증.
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
    for p in range(8200, 8216):
        s = socket.socket()
        try:
            s.bind(("127.0.0.1", p))
            return p
        except OSError:
            continue
        finally:
            s.close()
    pytest.skip("8200~8215 포트가 모두 사용 중입니다")


@pytest.fixture(scope="module")
def server():
    port = _port()
    data = tempfile.mkdtemp(prefix="cg_ui_v420_")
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


def test_market_ui(server):
    r = subprocess.run(["node", os.path.join(ROOT, "tests", "ui", "v420_market.js"), server, os.environ.get("V42_SHOT", "")],
                       cwd=ROOT, capture_output=True, text=True, timeout=400)
    line = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
    assert line, r.stdout[-500:] + r.stderr[-500:]
    o = json.loads(line[-1])
    assert not o.get("fatal"), o.get("fatal")
    assert not o["errors"], o["errors"]
    for k, v in o["overflow"].items():
        assert v["sw"] <= v["W"], (k, v)
    k = o["kiosk"]
    # 연결·권한
    assert k["pairShown"] and k["title"] == "🎅 산타 마켓" and k["startText"] == "주문 시작하기" and k["startRu"] == "Начать заказ"
    assert k["adminApi"] == 403 and k["staffApi"] == 403 and k["afterRevoke"] == 401
    # 학년대 → 이름(코인 안 보임) → 화면 키보드·초성
    assert k["bands"][1] == "초3~4" and k["names"] == ["김하늘", "김하람"] and not k["namesHaveCoins"]
    assert k["kbText1"] == "김하" and k["names1"] == ["김하늘", "김하람"]
    assert k["kbText2"] == "김한" and k["names2"] == ["김하늘"] and k["namesCho"] == ["김하늘", "김하람"]
    # 비밀번호 → 메뉴 → 장바구니(1인 제한·품절·알레르기) → 결제
    assert k["wrongPin"] == "비밀번호가 맞지 않아요" and k["who"] == "김하늘 · 🪙 60 코인"
    assert "soldout" in k["soldOutCard"] and k["allergy"] == "알레르기: 밀, 우유" and k["kitkatPlusDisabled"]
    assert k["sum"] == "🪙 35" and k["left"] == "🪙 25"
    assert k["confirm"].startswith("초코과자 2개와 Kitkat 1개 · 🪙 35")
    assert k["orderNo"] == "A001" and k["sentence"] == "김하늘 학생이 초코과자 2개와 Kitkat을 주문했어요"
    assert k["coinsAfter"]["coins_spent"] == 35 and k["coinsAfter"]["coins_earned"] == 60   # 랭킹(획득 코인)은 그대로
    assert 900 <= k["backAfterMs"] <= 12500   # 안내 끝나고 1초(테스트 설정) 뒤 처음으로, 최대 시간 안
    assert k["idleQ"] == "계속할까요?" and k["idleReset"]
    # v4.10.4 [처음으로] 버튼: 다섯 화면 모두, 와이파이가 느려도 바로, 늦게 온 답이 앞 학생 메뉴를 열지 않음
    assert k["home"] == {"id": True, "band": True, "names": True, "pin": True, "menu": True}
    assert k["homeCleared"] == {"who": None, "auth": "", "cart": 0, "id": ""}
    assert k["homeSlowNow"] == "start" and k["homeSlowLater"] == {"screen": "id", "auth": ""}
    assert k["shortPressNoMenu"] and k["ended"]
    assert k["portrait"]["cartBelow"]
    v = o["voice"]
    assert v["kioskSpeak"] == [{"text": "김하늘 학생이 초코과자 2개와 킷캣을 주문했어요", "voice": "Test Korean"}]
    assert v["kioskLog"][:5] == ["prime", "queued", "ding", "speak", "end"]
    assert v["warnHiddenKo"] and "Test Korean (ko-KR)" in v["voiceOptions"]
    assert v["test"] == [{"text": "김산타 학생이 초코과자를 주문했어요", "rate": 0.8}]
    assert v["queue"]["log"] == ["speak:첫째 안내", "end:첫째 안내", "speak:둘째 안내", "end:둘째 안내", "speak:셋째 안내", "end:셋째 안내"]
    assert v["queue"]["done"] == ["첫째 안내:spoken", "둘째 안내:spoken", "셋째 안내:spoken"]
    assert v["fallback"]["r"] == "fallback" and "fallback:no_korean_voice" in v["fallback"]["log"] and v["fallback"]["spoke"] == 0
    assert "ding" in v["fallback"]["log"]
    assert v["fallbackWarn"] == "이 기기에 한국어 음성이 없어요. 운영 설명서를 확인하세요"
    assert v["staffSpeak"] == ["김하람 학생이 5코인을 결제했어요"]
    s = o["santa"]
    assert s["wrongPin"].startswith("비밀번호가 맞지 않아요") and s["adminApi"] == 403 and s["adminAward"] == 403
    assert s["search"] == ["박서준 (초5)🪙 5"] and s["who"] == "박서준 (초5) · 🪙 5"
    assert s["previewBad"] == {"text": "코인이 5개 부족해요", "cls": "sm-preview bad"} and s["payEnabled"]
    assert s["confirm"] == "박서준 · 10코인 결제할까요?" and s["shortTitle"] == "🎮 코인이 5개 부족해요!"
    assert s["search2"] == ["김하늘 (초3)🪙 25", "김하람 (초4)🪙 30"] and s["searchBand"] == []
    assert s["who2"] == "김하늘 (초3) · 🪙 25" and s["amountFromMenu"] == "5" and s["memo"] == "사탕" and s["amountPlus"] == "10"
    assert s["previewOk"] == {"text": "결제 후 남는 코인 20", "cls": "sm-preview ok"}
    assert s["done"] == "✅ 결제 완료! 남은 코인 20" and s["backToStep1"] == "1" and s["qCleared"] == ""
    assert s["recent"][0].startswith("[직원]#S001") and s["recent"][1].startswith("[키오스크]#A001")
    assert s["recentCancel"] == s["recent"] and s["refundPad"] == 0
    assert "환불" in s["recentAfter"][0] and "완료" not in s["recentAfter"][0]
    assert s["soldBtn"] == "다시 판매" and s["resaleBtn"] == "품절" and s["voiceDefault"] is False
    for w in (320, 375, 430):
        assert s["keys_%d" % w] >= 48
    st = o["student"]
    assert st["note"] == "🪙 코인은 🎅 산타 마켓에서 쓸 수 있어요"
    assert st["orders"][0].startswith("#S001") and st["orders"][0].endswith("환불") and st["orders"][1].endswith("완료")
    assert st["tagPath"] == "/market" and st["where"] == "🧾 카운터에서 주문하세요" and st["coins"] == "🪙 25" and st["hasBuyButton"] == 0
    a = o["admin"]
    assert a["pin"] and a["settings"] and "🎅 산타 마켓" in a["nav"]
    assert a["dash"][0] == "2오늘 결제" and a["dash"][1] == "40오늘 사용 코인" and a["dash"][2] == "1오늘 코인 부족"
    assert a["name"] == "🎅 산타 마켓" and a["itemsAfter"] == a["items"] + 1 and len(a["pairCode"]) == 6 and a["qr"]
    assert any("[키오스크]" in x for x in a["orders"]) and any("[직원]" in x for x in a["orders"])
    assert "1환불" in a["stats"] and "1코인 부족 기록" in a["stats"]
