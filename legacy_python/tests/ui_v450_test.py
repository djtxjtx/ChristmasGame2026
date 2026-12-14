"""v4.5.0 리허설 띠·산타 출동 UI 자동 검사 (Chromium 에뮬레이션 — 실제 휴대폰·교실 TV·소리·진동은 미검증)."""
import re

import pytest

from ui_helpers import run_node, skip_no_pw, start_server, stop_server

pytestmark = skip_no_pw


@pytest.fixture(scope="module")
def server():
    base, proc, data = start_server(8240, 8260, "cg_ui_v450_")
    yield base
    stop_server(proc, data)


def test_v450_ui(server):
    o = run_node("v450.js", server, timeout=600)
    c = o["checks"]
    # 쉬운 관리 모드: 큰 [🎅 산타 출동!] → 시간 → 배수 → 확인 문장 → 진행 중 [지금 끝내기]·[연장]
    for k, a in o["audits"].items():
        assert not a["small"], (k, a["small"][:5])
        assert not a["shortBtn"], (k, a["shortBtn"][:5])
        assert not a["lowContrast"] and a["minRatio"] >= 7, (k, a["lowContrast"][:5])
        assert not a["banned"], (k, a["banned"])
        assert not a["overflow"], k
    assert "🎅 산타 출동!" in c["easyBtn"]
    assert "▶ 1 시간 고르기" in c["easyStep1"] and c["easyDefaultMin"] == "true"
    assert c["easyMults"] == ["1.5배", "2배", "3배"]
    assert c["easySentence"] == "지금부터 10분 동안 게임 코인 2배! 시작할까요?"
    assert re.match(r"^\d+분 \d\d초 남음$", c["easyLeft"]) and c["easyRunBtns"] == ["⏹ 지금 끝내기", "➕ 5분 연장"]
    # 학생: 전체 화면 알림(소리 1번 시도) → 맨 위 카운트다운 띠, 320~430px 넘침 없음
    s = c["student"]
    assert "🎅 산타 출동! 10분 동안 코인 2배!" in s["375"]["full"]["text"]
    assert s["375"]["full"]["w"] == 375 and s["375"]["full"]["h"] >= 700 and s["375"]["sound"] >= 1
    for w in ("320", "375", "430"):
        assert re.match(r"^🎅 코인 2배 · \d+:\d\d 남음$", s[w]["strip"]), s[w]
        assert s[w]["stripTop"] <= 1 and not s[w]["overflow"] and s[w]["stripFits"], (w, s[w])
    assert "1분 남았어요!" in c["warnStrip"] and c["warnBg"] == "rgb(192, 57, 43)"
    # 현황판 1920×1080
    bd = c["board"]
    assert "🎅 산타 출동! 코인 2배" in bd["big"] and re.search(r"\d+:\d\d", bd["big"]) and bd["anim"] == "sb-fly"
    assert re.match(r"^🎅 코인 2배 · \d+:\d\d 남음$", bd["strip"]) and bd["stripAboveRanking"] and not bd["overflow"] and bd["countPx"] >= 100
    assert "1분 남았어요!" in c["boardWarn"] and c["boardHidden"]
    # 리허설 띠
    for k, v in c["banner"].items():
        assert v and v["text"] == "🧪 연습 중 — 기록은 나중에 지워져요" and v["top"] == 0 and not v["overflow"], (k, v)
    assert c["bannerGoneLive"]
    # 전문가 [🧪 행사 준비]
    assert c["navHasPrep"] and "오늘 산타 출동 2번" in c["dashSanta"]
    assert c["printHref"].startswith("/admin/print/login_cards?ids=")
    assert "리허설 중이에요. 끝내고 연습 기록을 지운 뒤 시작할까요?" in c["eventWarn"]
    assert c["eventChoices"] == ["리허설 끝내고 지우기", "그냥 시작", "취소"]
    assert "연습 학생 3명" in c["wipePreview"] and "연습 기록을 지웠습니다" in c["wipeDone"] and "before_practice_reset" in c["wipeBackup"]
