"""v4.10.6 태그를 찍으면 바로 짝 화면 시험 — Chromium 흉내(실제 NFC 태그·아이폰은 미검증)."""
import json
import os
import subprocess

import pytest

from ui_helpers import ROOT, start_server, stop_server


@pytest.fixture(scope="module")
def server():
    srv = start_server(8640, 8659, "cg_v4106_", skip="")
    yield srv[0]
    stop_server(*srv[1:])


def test_scan_match(server, tmp_path):
    r = subprocess.run(["node", os.path.join(ROOT, "tests", "ui", "v4106_scan_match.js"), server, os.environ.get("V4106_SHOT") or str(tmp_path)],
                       cwd=ROOT, capture_output=True, text=True, timeout=180)
    line = [x for x in r.stdout.splitlines() if x.startswith("{")]
    assert line, r.stdout[-500:] + r.stderr[-500:]
    o = json.loads(line[-1])
    assert not o.get("fatal"), o.get("fatal")
    assert not o["errors"], o["errors"]
    assert "/station/st_swing" in o["signup"]
    assert "알림을 꼭 눌러요" in o["guide"] and "참가하기" not in o["guide"]
    assert "학생가" in o["pair"] and "학생나" in o["pair"]
    assert "학생다" in o["next"] and "학생라" in o["next"]
    assert all(v <= 0 for v in o["overflow"].values()), o["overflow"]
