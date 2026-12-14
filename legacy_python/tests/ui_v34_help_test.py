"""v3.4 도움말 번역(ru·zh) 휴대폰 화면 테스트 — 실제 서버 + Chromium 모바일 에뮬레이션(Node playwright).

필요: Node.js 와 Node 용 playwright(require('playwright')). 없으면 건너뛴다.
실행: python -m pytest -q tests/ui_v34_help_test.py   (약 1분)
※ 에뮬레이션입니다. 실제 스마트폰·실제 러시아어/중국어 음성·실제 학생의 이해도는 검증하지 않습니다.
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
    return subprocess.run(["node", "-e", "require('playwright')"], cwd=ROOT, capture_output=True).returncode == 0


pytestmark = pytest.mark.skipif(not _has_playwright(), reason="Node.js + playwright 가 없어 UI 테스트를 건너뜁니다")


def _free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


@pytest.fixture(scope="module")
def result():
    port = _free_port()
    data = tempfile.mkdtemp(prefix="cg_help_")
    env = dict(os.environ, CG_DATA_DIR=data)
    proc = subprocess.Popen([sys.executable, "-m", "app.main", "--headless", "--port", str(port)], cwd=ROOT, env=env,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    base = f"http://127.0.0.1:{port}"
    try:
        for _ in range(80):
            try:
                urllib.request.urlopen(base + "/api/ping", timeout=1)
                break
            except Exception:
                time.sleep(0.25)
        r = subprocess.run(["node", os.path.join(UI, "v34_help_check.js"), base], cwd=ROOT, capture_output=True, text=True, timeout=900)
        lines = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
        assert lines, f"출력 없음: {r.stdout[-800:]} {r.stderr[-800:]}"
        out = json.loads(lines[-1])
        assert "fatal" not in out, out.get("fatal")
        yield out
    finally:
        proc.terminate()
        proc.wait(10)
        shutil.rmtree(data, ignore_errors=True)


def test_no_page_errors(result):
    assert not result["errors"], result["errors"]


def test_cards_no_overflow_320_375_430(result):
    rows = result["intro"]
    assert {r["w"] for r in rows} == {320, 375, 430} and {r["lang"] for r in rows} == {"ko", "ru", "zh"}
    assert result["gameCount"] >= 10
    for r in rows:
        assert not r["docOver"] and not r["cardOver"] and not r["subOver"], r   # 가로 넘침 없음
        if r["lang"] == "ko":
            assert r["subs"] == 0, r                                           # 한국어: 번역 줄 없음
            if (r["w"], r["h"]) == (320, 568):
                assert r["startVisible"], r                                    # 320×568 한국어: 스크롤 없이 [▶ 시작하기]
        else:
            assert r["subs"] == r["cards"], r                                  # 모든 게임 카드에 번역 줄


def test_help_sheet_no_overflow(result):
    assert len(result["sheet"]) == 9
    for s in result["sheet"]:
        assert s["items"] >= 14 and not s["over"] and s["fits"] and not s["docOver"], s
        assert s["sample"]["lang"] == {"ko": "ko", "ru": "ru", "zh": "zh-CN"}[s["lang"]], s
        assert s["title"].endswith({"ko": "도움말", "ru": "도움말 · Помощь", "zh": "도움말 · 帮助"}[s["lang"]]), s


def test_three_language_switch_on_intro(result):
    sw = result["switch"]
    assert sw["ko0"] == [] and sw["ko1"] == []
    assert sw["ru"] and all(any("Ѐ" <= ch <= "ӿ" for ch in t) for t in sw["ru"])
    assert sw["zh"] and all(any("一" <= ch <= "鿿" for ch in t) for t in sw["zh"])
    assert sw["ruStored"] == "ru"
    assert all(any("가" <= ch <= "힣" for ch in t) for t in sw["koText"])   # 한국어 문구는 그대로
    assert sw["demo"]["ko"] and sw["demo"]["sub"] and any("Ѐ" <= ch <= "ӿ" for ch in sw["demo"]["sub"])


def test_no_help_button_on_game_control_screen(result):
    st = result["switch"]["stage"]
    assert st["stageShown"] and st["inStage"] == 0 and st["visibleQ"] == 0
    ps = result["switch"]["pauseSheet"]
    assert ps["first"] == "paused" and ps["lang"] == "ru" and ps["pausedStill"]


def test_device_and_account_persistence(result):
    p = result["persist"]
    assert p["joinHasSelector"] and p["joinHasQ"] and p["loginHasSelector"] and p["loginHasQ"]
    assert p["joinInputs"] == ["name", "pin"]                       # 가입 항목은 이름·학년(버튼)·비밀번호뿐
    assert any("Ѐ" <= ch <= "ӿ" for ch in p["joinSheetRu"])
    assert p["accountAfterJoin"] == "ru"                              # 가입 전 고른 언어 → 계정
    assert p["mapSheet"]["lang"] == "ru" and p["mapHasMeLink"]
    assert p["device2Local"] == "ru"                                  # 새 기기 로그인 → 계정 값 적용
    me = p["me"]
    assert me["name"] == "도움말테스트" and me["grade"] == "초3" and me["on"] == "ru" and me["logout"] and not me["over"]
    assert p["accountAfterMe"] == "zh"                                # 내 정보에서 바꾸면 계정에 저장
    assert p["device1Local"] == "ru"                                  # 기기 저장값 유지
    assert any("一" <= ch <= "鿿" for ch in p["shopSheet"])


def test_admin_edit_reflected_html_as_text_and_fallback(result):
    a = result["admin"]
    assert a["reviewNote"] and a["sideBySide"] and a["saved"] and a["cardSave"]
    assert a["editorHasTrans"] >= 4                                   # 카드마다 Русский·中文 입력칸
    assert a["cardSubs"] == ["<i>Олень</i>"] and a["cardNoHtml"]      # 번역 없는 카드는 한국어만, HTML 은 글자 그대로
    assert a["cardTexts"] == ["루돌프를 눌러요", "종을 모아요"]
    s = a["student"]
    assert s["text"].startswith("<b>Пауза</b><img") and not s["htmlEl"] and not s["xss"]
    fb = a["zhFallback"]
    assert "fallback" in fb["cls"] and fb["text"].startswith("이 미션은 가로 화면") and not fb["koDup"]
    assert a["reset"]


def test_voice_fallback_notice(result):
    v = result["voice"]
    for k, name in (("koOnlyRu", "러시아어"), ("koOnlyZh", "중국어")):
        assert v[k]["shown"], v[k]
        assert v[k]["spoken"] and v[k]["spoken"][0]["lang"] == "ko-KR", v[k]
        assert ("이 기기에는 " + name + " 음성이 없어요") in v[k]["toast"], v[k]
    assert v["withRu"]["spoken"][0]["lang"] == "ru-RU" and not v["withRu"]["toast"]
    assert any("Ѐ" <= ch <= "ӿ" for ch in v["withRu"]["spoken"][0]["text"])
    assert v["withZh"]["spoken"][0]["lang"] == "zh-CN" and any("一" <= ch <= "鿿" for ch in v["withZh"]["spoken"][0]["text"])
    assert v["koChosen"]["spoken"][0]["lang"] == "ko-KR" and not v["koChosen"]["toast"]
