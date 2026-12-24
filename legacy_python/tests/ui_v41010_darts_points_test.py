"""v4.10.10 다트 승리 포인트 직접 넣기 화면 시험 — Chromium 흉내(실제 휴대폰은 미검증)."""
import json
import os
import subprocess

import pytest

from ui_helpers import ROOT, start_server, stop_server


@pytest.fixture(scope="module")
def server():
    srv = start_server(8660, 8679, "cg_v41010_", skip="")
    yield srv[0]
    stop_server(*srv[1:])


def test_darts_points(server, tmp_path):
    r = subprocess.run(["node", os.path.join(ROOT, "tests", "ui", "v41010_darts_points.js"), server, os.environ.get("V41010_SHOT") or str(tmp_path)],
                       cwd=ROOT, capture_output=True, text=True, timeout=180)
    line = [x for x in r.stdout.splitlines() if x.startswith("{")]
    assert line, r.stdout[-500:] + r.stderr[-500:]
    o = json.loads(line[-1])
    assert not o.get("fatal"), o.get("fatal")
    assert not o["errors"], o["errors"]
    assert o["first"] == "60"
    assert "500까지 숫자로" in o["tooMuch"][0] and o["tooMuch"][1]
    assert o["kept"] == ["450", True]
    assert "+450" in o["saved"] and o["editValue"] == "450" and o["fixed"]
    assert all(v <= 0 for v in o["overflow"].values()), o["overflow"]
