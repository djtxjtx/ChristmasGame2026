"""휴대폰 화면(UI) 테스트 — 실제 서버 + Chromium 모바일 에뮬레이션.

필요: Node.js 와 Node 용 playwright(require('playwright')). 없으면 건너뛴다.
실행: python -m pytest -q tests/ui_mobile_test.py   (게임 자동 완주 포함 약 5~8분)
※ 에뮬레이션입니다. 실제 스마트폰·실제 초등학생 체험은 검증하지 않습니다.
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
    r = subprocess.run(["node", "-e", "require('playwright')"], cwd=ROOT, capture_output=True)
    return r.returncode == 0


pytestmark = pytest.mark.skipif(not _has_playwright(), reason="Node.js + playwright 가 없어 UI 테스트를 건너뜁니다")


def _free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


@pytest.fixture(scope="module")
def server():
    port = _free_port()
    data = tempfile.mkdtemp(prefix="cg_ui_")
    env = dict(os.environ, CG_DATA_DIR=data)
    proc = subprocess.Popen([sys.executable, "-m", "app.main", "--headless", "--port", str(port)], cwd=ROOT, env=env,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    base = f"http://127.0.0.1:{port}"
    for _ in range(60):
        try:
            urllib.request.urlopen(base + "/api/ping", timeout=1)
            break
        except Exception:
            time.sleep(0.25)
    yield base
    proc.terminate()
    proc.wait(10)
    shutil.rmtree(data, ignore_errors=True)


def _node(script, *args, timeout=600):
    r = subprocess.run(["node", os.path.join(UI, script), *args], cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    line = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
    assert line, f"출력 없음: {r.stdout[-500:]} {r.stderr[-500:]}"
    return json.loads(line[-1]), r.returncode


def test_intro_screens(server):
    out, _ = _node("intro_check.js", server)
    assert "fatal" not in out, out
    assert not out["errors"], out["errors"]
    games = out["games"]
    assert len([g for g in games if g["module"] != "_template"]) >= 10
    for g in games:
        assert 2 <= g["cards"] <= 4, g
        assert g["maxLen"] <= 14, g
        assert g["startVisible"] and g["noHScroll"], g          # 320×568 에서 스크롤 없이 시작 버튼
        assert g["finger"] and g["fingerAnim"] not in ("none", ""), g
        assert g["rewardOneLine"] and g["moreFolded"], g
        assert g["demoShown"] and g["demo4s"] and g["demoGone"], g   # lv1: 시작 직후 시범 4초 → 사라짐
    assert out["lv3Demo25"] is True                            # 그 외 단계: 2.5초
    assert out["listenHiddenWhenUnsupported"] is True
    assert out["listenShownWhenSupported"] is True
    assert out["adminEditReflected"] is True and out["resetOk"] is True
    assert out["join"] == {"rows": "초등6,중등3,고등3", "selects": 0, "minBtn": out["join"]["minBtn"], "over": False}
    assert out["join"]["minBtn"] >= 48


MODULES = ["catch_gifts", "memory_cards", "snow_maze", "elf_tap", "spot_diff", "santa_run",
           "typing_magic", "code_breaker", "jewel_pop", "bell_memory"]   # v3.3: GAME10 비밀 방 → 종소리 기억하기


@pytest.mark.parametrize("module", MODULES)
def test_lv1_bot_completes_with_star(server, module):
    """lv1(초1~2) 설정으로 정상 완주 → 별 2개 이상(목표 점수), 서버 결과 검증 통과, 게임별 기능 확인(checks)."""
    if not os.path.exists(os.path.join(UI, "bots", module + ".js")):
        pytest.skip("봇 없음")
    out, code = _node("run_bot.js", "--base", server, "--module", module, "--difficulty", "lv1", "--width", "320")
    assert "fatal" not in out, out
    assert out["result"] and not out["rejected"], out
    assert out["stars"] >= 2, out          # 정상 완주 = 별 2개(목표 점수)
    assert all(v is True for v in out["checks"].values()), out
    assert not out["errors"], out


@pytest.mark.parametrize("level", ["lv2", "lv3", "lv4", "lv5", "lv6"])
def test_bell_memory_levels(server, level):
    """종소리 기억하기: 각 단계 정상 완주 → 결과 검증 통과, 목표 길이 성공(별 2개 이상), 터치 무시·틀림·일시정지·소리 끔 확인."""
    out, code = _node("run_bot.js", "--base", server, "--module", "bell_memory", "--difficulty", level, "--width", "360")
    assert out["result"] and not out["rejected"] and out["stars"] >= 2, out
    assert all(v is True for v in out["checks"].values()), out


def test_bell_memory_lv6_challenge(server):
    out, code = _node("run_bot.js", "--base", server, "--module", "bell_memory", "--difficulty", "lv6", "--mode", "challenge", "--width", "360")
    assert out["result"] and not out["rejected"] and out["stars"] >= 2, out
