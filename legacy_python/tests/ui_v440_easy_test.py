"""v4.4.0 쉬운 관리 모드 UI·접근성 자동 검사 (Chromium 에뮬레이션: 1366×768·1024×768 — 실제 사용자 사용성은 미검증)."""
import pytest

from ui_helpers import run_node, skip_no_pw, start_server, stop_server

pytestmark = skip_no_pw


@pytest.fixture(scope="module")
def server():
    base, proc, data = start_server(8233, 8239, "cg_ui_v440_")
    yield base
    stop_server(proc, data)


def test_easy_admin_ui(server):
    o = run_node("v440_easy.js", server)
    c = o["checks"]
    # 접근성: 모든 화면에서 글자 20px 이상·버튼 64px 이상·대비 7:1 이상·그림만 있는 버튼 없음·금지어 없음
    for k, a in o["audits"].items():
        assert not a["small"], (k, a["small"][:5])
        assert not a["shortBtn"], (k, a["shortBtn"][:5])
        assert not a["lowContrast"] and a["minRatio"] >= 7, (k, a["lowContrast"][:5])
        assert not a["iconOnly"], (k, a["iconOnly"])
        assert not a["banned"], (k, a["banned"])
        assert not a["overflow"], k
    assert all(not v for v in c["overflow"].values()), c["overflow"]
    # 로그인
    assert c["loginFont"] >= 20 and c["loginBtnH"] >= 64
    assert c["showType"] == "text" and "가리기" in c["showText"]
    assert c["loginErr"] == "비밀번호가 맞지 않아요. 대문자/한글 입력 상태를 확인해 주세요"
    assert c["afterLoginUrl"] == "/admin/easy"
    # 처음 화면
    assert len(c["tiles"]) == 7
    for name in ("학생 찾기", "코인 주기 · 빼기", "공지 올리기", "보드게임 결과 · 줄 보기", "산타 마켓", "오늘 현황", "미션 포인트 주기"):
        assert any(name in t for t in c["tiles"]), name
    assert "지금 확인할 일" in c["todoText"]
    assert c["firstBanner"] and len(c["tourSteps"]) == 5 and all(s["skip"] for s in c["tourSteps"])
    assert c["tourClosed"] and not c["bannerAfterTour"]
    assert c["rootFont"] == "28px" and c["sizeAfterReload"] == "2"
    # 학생 찾기 → 코인 주기
    assert c["homeBtnOnSub"] and "김하늘" in c["searchCard"] and "60" in c["searchCard"]
    assert c["cardButtons"] == ["🪙 코인 주기", "➖ 코인 빼기", "🔑 비밀번호 다시 만들기", "📜 기록 보기"]
    assert "▶ 3 숫자 쓰기" in c["giveSteps"] and "5단계 중 3단계" in c["giveSteps"]
    assert c["amtMode"] == "numeric" and c["amtValue"] == "10" and c["givePreview"] == "지금 60개 → 70개"
    assert c["giveSentence"] == "김하늘 학생에게 코인 10개를 줍니다. 60개 → 70개"
    assert c["giveDone"] == "✅ 완료했어요" and c["giveBal"] == 70
    assert "되돌리기" in c["undoText"] and "까지" in c["undoText"]
    assert "되돌립니다" in c["undoAsk"] and c["undoMsg"].startswith("✅ 되돌렸어요")
    assert c["msgStays"] and c["msgClosed"] and c["balAfterUndo"] == 60
    # 코인 빼기 5단계
    assert "1 학생 고르기" in c["coinStep1"]
    assert c["kindDefault"] == "true"
    assert "쓸 수 있는 코인만 빼기 (순위는 그대로)" in c["kindTexts"][0] and "잘못 준 코인 되돌리기 (순위도 내려감)" in c["kindTexts"][1]
    assert "60개까지예요" in c["overWarn"] and c["overDisabled"]
    assert "2 주기 · 빼기" in c["backStep"] and c["draftAmount"] == "15"
    assert c["takeSentence"] == "김하늘 학생의 코인 15개를 뺍니다. 60개 → 45개 (쓸 수 있는 코인만 빼기 (순위는 그대로))"
    assert c["takeBal"] == 45 and c["homeUndo"] >= 1 and c["homeUndoExpired"] == 0
    # 비밀번호·기록
    assert "이바다 학생의 비밀번호를 새로 만듭니다" in c["pinAsk"] and len(c["newPin"]) == 4 and c["pinLogin"]
    assert c["ledgerRows"] and any("10개" in r for r in c["ledgerRows"])
    # 공지
    assert c["quickFill"] == "간식 시간이에요" and c["noticeCount"] == "14 / 60자"
    assert c["noticeDraft"] == "모두 3층으로 모여 주세요" and c["noticePreview"] == "📢 모두 3층으로 모여 주세요"
    assert c["noticeLive"] == ["모두 3층으로 모여 주세요"] and "내리기" in c["liveRow"] and c["noticeCleared"] == 0
    # 보드게임·마켓·현황
    assert c["stationCards"] >= 1 and any("경기 중" in s for s in c["stationStates"])
    assert any("결과 넣기" in t for t in c["resultBtn"]) and c["resultOpen"] >= 2
    assert "학생용 키오스크" in c["marketText"] and "선생님용 키오스크" in c["marketText"] and "상품과 가격" in c["marketText"] and "최근 결제 · 환불" in c["marketText"]
    assert len(c["statCards"]) == 6 and any("오늘 산타 출동" in t for t in c["statCards"]) and any("참가 학생" in t for t in c["statCards"]) and any("진행 중 경기" in t for t in c["statCards"])
    # 도움말·읽어 주기
    assert 1 <= c["helpPics"] <= 3 and "읽어 주는 목소리가 없어요" in c["noVoice"] and c["spoken"]
    # 전문가 모드
    assert c["expertRedirect"] == "/admin/easy" and c["expertAsk"] == "설정을 잘못 바꾸면 행사가 멈출 수 있어요. 계속할까요?"
    assert "대문자/한글" in c["expertErr"] and c["expertTab"] and c["toEasy"]
    assert c["tileOrder"] == ["students", "coins", "notice", "stations", "status", "market-", "missions"]   # ▲ 위로 + 보이기 끔
    # 인쇄
    assert c["pdfPages"] == 1 and all(n <= 3 for n in c["printBoxes"]) and "모르면 연락하세요" in c["printText"] and "2시간 동안" in c["printText"] and "30분 안에는" in c["printText"]
