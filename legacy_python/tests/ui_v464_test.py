"""v4.6.4 NFC 등록 담당 휴대폰 화면 UI 자동 검사.
Chromium 에뮬레이션(320/375/430px, 글자 130%) — 실제 NFC 태그 찍기·실제 Android Chrome·iPhone Safari·소리·진동은 미검증."""
import pytest

from ui_helpers import run_node, skip_no_pw, start_server, stop_server

pytestmark = skip_no_pw


@pytest.fixture(scope="module")
def server():
    base, proc, data = start_server(8300, 8320, "cg_ui_v464_")
    yield base
    stop_server(proc, data)


def test_v464_nfc_staff_ui(server):
    o = run_node("v464.js", server, timeout=400)
    assert not o.get("fatal"), o.get("fatal")
    assert not o["errors"], o["errors"]
    c = o["checks"]
    for k, a in o["audits"].items():
        assert not a["small"], (k, a["small"][:5])
        assert not a["shortBtn"], (k, a["shortBtn"][:5])
        assert not a["btnText"], (k, a["btnText"][:5])
        assert not a["lowContrast"] and a["minRatio"] >= 7, (k, a["lowContrast"][:5])
        assert not a["banned"], (k, a["banned"])
        assert not a["overflow"], k
        assert not a["clipped"], (k, a["clipped"][:5])
    assert c["seedRole"] == "NFC 등록 담당" and c["reg"]
    assert c["progress"].startswith("확인 완료 0 /")
    assert set(c["states"]) == {"todo"} and c["next"].startswith("다음 태그:")
    assert c["urlHasT"] and c["copied"] and "복사" in c["copyMsg"] and c["pics"] == 6
    assert "찍어" in c["scanText"]
    assert c["ok"] == "✅ 확인 완료" and c["afterUrl"] == "/staff"
    assert c["nextTitle"] != c["title"] and c["progress2"]["done"] == 1
    assert "다시 써 주세요" in c["wrong"]
    assert "문제 있는 태그" in c["problems"] and c["brokenCard"] >= 0 and c["bottomProblem"].startswith("문제 태그:")
    assert any("찍어서 확인" in x for x in c["actions"]) and any("새 태그로 바꾸기" in x for x in c["actions"])
    assert "잠시 끌까요" in c["offQ"] and c["offDone"]
    assert "문제 있는 태그 1개" in c["eventTop"]
