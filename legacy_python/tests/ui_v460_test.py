"""v4.6.0~v4.6.3 담당 선생님 휴대폰 화면(/staff) UI 자동 검사.
Chromium 에뮬레이션(320/375/430px, 글자 130%·160%, 아주 크게, 가로) — 실제 Android Chrome·iPhone Safari·키보드·소리·진동·화면 켜짐 유지는 미검증."""
import re

import pytest

from ui_helpers import run_node, skip_no_pw, start_server, stop_server

pytestmark = skip_no_pw


@pytest.fixture(scope="module")
def server():
    base, proc, data = start_server(8270, 8290, "cg_ui_v460_")
    yield base
    stop_server(proc, data)


def test_v460_staff_ui(server):
    o = run_node("v460.js", server, timeout=600)
    c = o["checks"]
    for k, a in o["audits"].items():
        assert not a["small"], (k, a["small"][:5])
        assert not a["shortBtn"], (k, a["shortBtn"][:5])
        assert not a["btnText"], (k, a["btnText"][:5])
        assert not a["lowContrast"] and a["minRatio"] >= 7, (k, a["lowContrast"][:5])
        assert not a["banned"], (k, a["banned"])
        assert not a["overflow"], k
        assert not a["clipped"], (k, a["clipped"][:5])
    assert c["reg"] == [True, True, True]
    # 로그인: QR 번호 → 이름 + 숫자판(80px 이상) → 4자리면 자동 확인, 첫 로그인 안내(그림 3장 + [다음에 할게요])
    assert c["loginTitle"] == "박다트 선생님, 비밀번호 4자리를 눌러 주세요"
    assert c["padBtnH"] >= 79.5
    assert len(c["firstGuide"]) == 3
    assert c["gameTitle"] == "🎯 다트" and c["who"] == "박다트 선생님" and c["backBtn"] == "← 처음으로"
    assert c["cookie"] == {"httpOnly": True, "persistent": True}
    assert c["wake"]["held"] or c["wake"]["noWake"]
    # 7가지 상태(v4.6.1 표) — 아래 큰 버튼 위 문장 + 버튼 글
    st = c
    S = c["states"]
    assert S["free"] == "기다리는 학생이 없어요"
    assert S["coming"] == "김하늘, 이도윤 학생이 왔어요 ▶ 경기 시작"
    assert re.match(r"^경기 중이에요 · \d+분 지났어요 🏁 경기 끝 · 결과 입력$", S["playing"])
    assert S["result_wait"] == "학생들이 기다려요 🏁 결과 입력하기" and c["blink"]
    assert S["paused"] == "지금 멈춰 있어요 ▶ 다시 열기"
    assert st["comingBtnH"] >= 87.5 and st["comingBtnW"] > 0.85
    assert st["resultQ"] == "이긴 사람을 눌러 주세요" and st["nextDisabled0"] is True and st["nextDisabled1"] is False
    assert st["nameCardH"] >= 87.5
    assert any("win" in x and "🏆 승리" in x for x in st["pickClasses"]) and any("lose" in x and "패배" in x for x in st["pickClasses"])
    assert st["backConfirm"] and st["stillPicked"] == 1
    assert "참가 안 한 학생 빼기" in st["otherItems"] and "보통" in st["otherItems"] and "아주 크게" in st["otherItems"]
    assert st["sum"] == ["🏆 승리: 김하늘 (+30)", "패배: 이도윤 (+20)"]
    assert [x[0] for x in st["step2Btns"]] == ["✅ 맞아요, 저장", "↩ 다시 고르기"] and st["step2Btns"][0][1] < st["step2Btns"][1][1]
    assert st["saveErr"].startswith("저장이 안 됐어요.") and st["saveRetry"] == "다시 저장"
    assert st["netStrip"] == "연결이 끊겼어요. 학원 Wi-Fi 를 확인해 주세요"
    assert st["saved"] == "저장했어요!" and st["netAfter"] is True
    assert st["undoBtn"] == "↩ 방금 결과 되돌리기"
    assert st["callText"] == "🎯 다트에서 불렀어요" and st["callCue"] >= 1
    assert st["fsAttr"] == "xlarge" and st["bottomVisible130"] and st["bottomVisible160"]
    assert st["helpPics"] == 3 and st["helpRead"]
    assert st["callRepeats"] == [2, 3, 3], st["callRepeats"]   # 30초마다, 최대 3번
    assert st["callGone"] and st["relogin"]
    # 여러 게임: 급한 순서 · 누르는 동안 순서 고정 · 빨간 테두리
    assert st["order1"][0] == "st_turtle"
    assert st["orderHeld"] == st["order1"]
    assert st["order2"][0] == "st_jenga" and st["waitCard"]["red"] and "학생들이 기다려요" in st["waitCard"]["text"]
    assert st["jengaQ"] == "진 사람을 눌러 주세요"
    assert "정민호:패배" in st["jengaPick"] and "최유나:🏆 승리" in st["jengaPick"]
    assert st["jengaSum"] == ["🏆 승리: 최유나 (+30)", "패배: 정민호 (+20)"]
    assert st["cleanup"] == "도구를 다시 놓아 주세요 ✅ 정리 다 했어요"
    # 산타 마켓 검색(v4.6.2)
    assert st["mFocus"] == "m-search" and st["mPlaceholder"] == "학생 이름을 입력하세요"
    assert st["mInput"]["h"] >= 71.5 and st["mInput"]["fs"] >= 25.5 and st["mNoBands"]
    assert st["mEmptyCards"] == 0
    assert st["mComp"] == ["김하늘", "김하준"] and st["mCardH"] >= 87.5
    assert all(re.match(r"^초3 · 지금 포인트 \d+$", x) for x in st["mCardText"])
    assert st["mListMax"].endswith("px")
    assert st["mNone"] == "찾는 학생이 없어요. 이름을 다시 확인해 주세요"
    # 주기·빼기(v4.6.3)
    assert st["mName"] == "박서준" and st["mNow"] == "지금 포인트 0"
    assert [x[0] for x in st["mBtns"]] == ["➕ 포인트 주기", "➖ 포인트 빼기"] and all(x[1] >= 99.5 for x in st["mBtns"])
    assert st["mQuick"] is False
    assert st["mOver"] == ["한 번에 50까지 줄 수 있어요", True]
    assert st["mArrow"] == "0 → 30" and st["mReasons"] == ["보드게임", "착한 행동", "기타"]
    assert st["mConfirm"] == ["박서준 학생에게 포인트 30을 줍니다.", "0 → 30"]
    assert st["mDone"] == "완료! 지금 포인트 30"
    assert st["mBack"] == {"v": "", "focus": "m-search"} and st["mRecent"] == ["박서준"]
    assert st["mShort"] == ["포인트가 10 부족해요", True, True]
    assert st["mConfirmTake"] == ["박서준 학생의 포인트 25를 뺍니다.", "30 → 5"]
    assert st["mDoneTake"] == "완료! 지금 포인트 5"
    assert st["mHome"] == {"v": "", "focus": "m-search"}
    assert len(st["mRecords"]) == 2 and "빼기 -25" in st["mRecords"][0] and "주기 +30 · 보드게임" in st["mRecords"][1]
    # 학생 화면: '코인' 글자가 포인트 이름으로(관리자 PC 화면·DB 는 그대로)
    assert st["meText"] == {"hasPoint": True, "hasCoin": False, "attr": "포인트"}
