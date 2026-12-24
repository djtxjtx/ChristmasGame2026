"""v4.1 ~ v4.1.8 현장 보드게임 UI 테스트 (Chromium 휴대폰 에뮬레이션 320/375/430px, 관리자 PC 1280px).

실제 휴대폰 두 대 이상에서 소리·진동·시간 맞춤, 실제 NFC 태그 찍기, 아이폰 무음 스위치·화면 꺼짐·백그라운드 지연은 미검증.
'태그 찍기'는 /t/<코드> 이동, 시계 어긋남은 Date.now 를 5초 앞당기는 스크립트, 소리는 재생 시점 기록(window.__xsCueLog)으로 확인한다.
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
    data = tempfile.mkdtemp(prefix="cg_ui_v41_")
    proc = subprocess.Popen([sys.executable, "-m", "app.main", "--headless", "--port", str(port)], cwd=ROOT,
                            env=dict(os.environ, CG_DATA_DIR=data, CG_SKIP_MIGRATIONS="v4.10.0-onsite,v4.10.1-board,v4.10.3-staff-pin,v4.10.10-darts-points"), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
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


def test_station_ui_flow(server):
    r = subprocess.run(["node", os.path.join(ROOT, "tests", "ui", "v41_stations.js"), server, os.environ.get("V41_SHOT", "")],
                       cwd=ROOT, capture_output=True, text=True, timeout=420)
    line = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
    assert line, r.stdout[-500:] + r.stderr[-500:]
    o = json.loads(line[-1])
    assert not o.get("fatal"), o.get("fatal")
    assert not o["errors"], o["errors"]
    # 학생 화면: 정보·그림 카드·보상, 안전 안내는 비어 있으면 숨김
    assert o["freeTitle"] == "🎯 다트" and o["freeState"] == "🟢 비어 있음" and o["cards"] >= 3 and "+60코인" in o["rewards"]
    assert o["spaceHiddenDarts"] is True
    # 참가 → 실시간 이름 목록 → 시작 → 끝났어요 → 진행 단계, 다른 참가자도 결과 입력 대기
    assert o["gatherNamesA"]
    assert "② 선생님 부름" in o["stepsA"] and "결과 입력 대기" in o["stateB"]
    # 관리자: 모든 화면 위 호출 띠, 탭, 설정 창(항목 묶음), 대시보드 요약
    assert "끝났어요" in o["strip"] and "선생님 호출 1건" in o["strip"]
    assert o["adminPanels"] == 10 and "선생님 호출판" in o["adminTab"]
    assert o["settingsLegends"][:6] == ["기본", "인원·보상", "줄 서기·시간", "결과 입력", "공간·안전·안내", "경기 타이머"] and o["settingsHasCleanup"]
    # 호출판: 숫자판 로그인 → 호출 → 확인(학생 화면 '오는 중') → 결과 입력 → 확인 화면 → 저장 → 학생 결과
    assert "끝났어요" in o["callsList"] and "③ 선생님 오는 중" in o["ackOnStudent"]
    assert o["question"] == "점수가 가장 높은 사람은?" and "— 저장할까요?" in o["confirm"]
    assert "🏆 승리!" in o["resultA"] and "+60코인" in o["resultA"] and "+20코인" in o["resultB"]
    # 학생 휴대폰에서 선생님 4자리(키보드 입력칸 없음) → 패자 고르기 → 저장, 정리 중 표시
    assert o["pinInputs"] == 0 and "비밀번호가 맞지 않아요" in o["wrongPin"] and o["jengaQ"] == "탑을 무너뜨린 사람은?"
    assert "승리" in o["resultC"] and "다음엔" in o["resultD"] and "정리 중" in o["cleanup"]
    # 지도: 보드게임 존·추천, 줄 서기 띠, 차례 알림(전체 화면)
    assert o["zoneItems"] == 10 and "지금 바로 할 수 있는 보드게임" in o["zone"]
    assert "줄 1번째" in o["bar"] and o["saveStick"] and "차례예요" in o["alert"]
    # 타이머: 기기 시계 5초 어긋나도 표시 차이 0.3초 이내, 새로고침 후 이어짐, 카운트다운 화면 안, 소리 순서
    assert abs(o["skewOffsetMs"] + 5000) < 400
    assert o["countNum"] in ("3", "2") and o["countFits"]
    assert max(o["syncDiffs"]) <= 0.3 and o["afterReloadDiff"] <= 0.3 and 20 < o["afterReloadRemain"] < 35
    assert [c["cue"] for c in o["cueLog1"]] == ["3", "2", "1", "start", "30s", "left5", "left4", "left3", "left2", "left1", "end"]
    assert all(c["wanted"] for c in o["cueLog1"])     # 시작 버튼 누른 기기
    assert o["cueLog2"] == []                         # 다른 참가자 휴대폰은 소리 안 냄(모두 재생 옵션 꺼짐)
    assert "시간 종료" in o["timerEndText"] and o["autoCall"] == ["timer"]
    assert "엉덩이 털기" in o["board"] and "타이머 종료" in o["boardCall"]
    # 관리자 결과 입력(개수 도우미: 남은 공 적은 쪽 승리)
    assert o["countRows"] == 2 and o["countOutcomes"] == ["승리", "패배"]
    # 소리를 낼 수 없는 휴대폰 → 화면 안내, 다시 하기 버튼, 관리자 타이머 강제 종료
    assert "소리가 꺼져 있어요" in o["soundOff"] and "다시 하기" in o["redoBtn"]
    assert o["adminTimerStop"] and "선생님 종료" in o["stoppedText"]
    # 320/375/430px 가로 넘침 없음, 터치 48px
    for k, v in o["overflow"].items():
        assert v["sw"] <= v["W"] and not v["bad"], (k, v)
    assert not o["smallTouch"], o["smallTouch"]
