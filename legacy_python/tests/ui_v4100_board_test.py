"""v4.10.0 관리자 화면(/manage) 화면 시험 — Chromium 휴대폰 흉내(실제 휴대폰·NFC 태그는 미검증)."""
import json
import os
import subprocess

import pytest

from ui_helpers import ROOT, start_server, stop_server


@pytest.fixture(scope="module")
def server():
    srv = start_server(8600, 8619, "cg_v4100_", skip="")
    yield srv[0]
    stop_server(*srv[1:])


def test_manage_screen(server):
    r = subprocess.run(["node", os.path.join(ROOT, "tests", "ui", "v4100_board.js"), server, os.environ.get("V4100_SHOT", "")],
                       cwd=ROOT, capture_output=True, text=True, timeout=180)
    line = [x for x in r.stdout.splitlines() if x.startswith("{")]
    assert line, r.stdout[-500:] + r.stderr[-500:]
    o = json.loads(line[-1])
    assert not o.get("fatal"), o.get("fatal")
    assert not o["errors"], o["errors"]
    assert "학생가" in o["playing"] and "학생나" in o["playing"] and "학생다" not in o["playing"]
    assert "학생다 · 짝을 기다려요" in o["page"]
    assert o["disabledBefore"] is True and o["opposite"] == "true" and o["kept"] == 2
    one = lambda s: " ".join(s.split())
    assert "학생가 🏆 승리 +240" in one(o["saved"]) and "학생나 패배 +80" in one(o["saved"])
    assert "학생가 패배 +80" in one(o["fixed"]) and "학생나 🏆 승리 +240" in one(o["fixed"])
    assert "학생가 실패 +20" in one(o["solo"])
    assert "게임 시작하기" in o["timerNone"]
    assert "학생다 🏆 승리 +120" in one(o["swing"]) and "학생나 패배 +40" in one(o["swing"])
    assert all(v <= 0 for v in o["overflow"].values()), o["overflow"]
    assert not o["small"], o["small"]
