"""v4.10.8 선생님이 확인하는 미션 화면 시험 — Chromium 흉내(실제 휴대폰은 미검증)."""
import pytest

from ui_helpers import run_node, skip_no_pw, start_server, stop_server

pytestmark = skip_no_pw


@pytest.fixture(scope="module")
def out():
    base, proc, data = start_server(8660, 8679, "cg_v4108_")
    try:
        yield run_node("v4108_missions.js", base, timeout=120)
    finally:
        stop_server(proc, data)


def test_student_map(out):
    assert "산타의 요정 되기" in out["tile"] and "+300" in out["tile"] and "완료" not in out["tile"]
    assert "선생님" in out["detail"] and "포인트 300" in out["detail"] and out["goHidden"] and not out["mapWide"]
    assert "완료" in out["doneTile"] and out["freePos"]


def test_admin_gives_and_cancels(out):
    assert out["found"] == ["김하늘"] and "+300 포인트" in out["msg"]
    assert out["after"] == [0, 0, 0] and out["expertRows"] == 3
    assert not out["easyWide"] and not out["easyPhoneWide"]
