"""v4.8.1 모든 화면 휴대폰 자동 검사(가로 넘침·화면 밖·잘림·겹침·입력 16px·버튼 높이·'코인' 글자).
기본은 빠른 검사(안드로이드 흉내 375px·글자 100%). CG_UI_FULL=1 이면 아이폰·안드로이드 × 320/375/390/430 × 100/130% 전체(약 25분).
아이폰은 Chromium 으로 흉내 낸 것 — 실제 iPhone Safari(WebKit)·실제 휴대폰은 미검증."""
import json
import os
import subprocess

import pytest

from ui_helpers import ROOT, skip_no_pw, start_server, stop_server

pytestmark = skip_no_pw


@pytest.fixture(scope="module")
def server():
    base, proc, data = start_server(8480, 8500, "cg_ui_v481_")
    yield base
    stop_server(proc, data)


def test_v481_mobile_audit(server):
    full = os.environ.get("CG_UI_FULL") == "1"
    args = ["node", os.path.join(ROOT, "tests", "ui", "v481_mobile_audit.js"), server]
    shot = os.environ.get("V4_SHOT", "")
    if shot:
        args.append(shot)
    if not full:
        args.append("--quick")
    r = subprocess.run(args, cwd=ROOT, capture_output=True, text=True, timeout=3600 if full else 900)
    line = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
    assert line, r.stdout[-800:] + r.stderr[-800:]
    o = json.loads(line[-1])
    assert not o.get("fatal"), o.get("fatal")
    assert not o.get("errors"), o.get("errors")
    assert o["screens"] > 30
    assert not o["fails"], [(f["screen"], f["check"], f["cond"], f["detail"][:120]) for f in o["fails"][:15]]
    assert not o["consoleErrors"], o["consoleErrors"][:10]
