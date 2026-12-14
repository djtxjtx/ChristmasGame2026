"""v4.3.3 공지 표시 위치 UI 테스트 (Chromium 에뮬레이션 — 실제 큰 화면 TV·휴대폰 미검증)."""
import pytest

from ui_helpers import run_node, skip_no_pw, start_server, stop_server

pytestmark = skip_no_pw


@pytest.fixture(scope="module")
def server():
    base, proc, data = start_server(8227, 8232, "cg_ui_v433_")
    yield base
    stop_server(proc, data)


def test_notice_placement_ui(server):
    o = run_node("v433_notice_placement.js", server)
    assert o["mapBanner"] == "간식 시간이에요"
    assert o["rankBanner"] == 0 and "announce" not in o["rankToast"], o["rankToast"]
    assert o["rankTitleTop"] < 40
    assert "5분 뒤 모여요" in o["mapToast"]   # 다른 화면에서는 팝업
    assert o["boardTop"] == "" and all(n == 0 for n in o["boardFeedCounts"]), (o["boardFeedCounts"], o["boardOther"])
    assert "간식 시간이에요" in o["boardOther"]   # 현황판 랭킹 외 영역(보드게임 현황 위)에는 기본 표시
    assert o["boardTopOn"].find("간식 시간이에요") >= 0
    assert o["boardForced"].find("대피하세요") >= 0
    for k, v in o["overflow"].items():
        assert v["sw"] <= v["W"], (k, v)
    assert len(o["adminPlaces"]) == 6 and o["adminPlaces"][2].startswith("학생 랭킹 화면") and o["adminForce"]
