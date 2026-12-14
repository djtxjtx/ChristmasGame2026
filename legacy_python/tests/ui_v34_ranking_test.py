"""v3.4 학년대별 랭킹 화면 테스트 — 실제 서버 + Chromium 에뮬레이션 (tests/ui/v34_rank_check.js).

필요: Node.js 와 Node 용 playwright. 없으면 건너뛴다. 실행: python -m pytest -q tests/ui_v34_ranking_test.py (약 1분)
※ 에뮬레이션입니다. 실제 스마트폰·교실 TV 로는 확인하지 않았습니다.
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
DEFAULT = ["초등 저학년", "초등 고학년", "중학생", "고등학생"]
EMPTY = "아직 기록이 없어요"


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
def out():
    port = _free_port()
    data = tempfile.mkdtemp(prefix="cg_v34_")
    proc = subprocess.Popen([sys.executable, "-m", "app.main", "--headless", "--port", str(port)], cwd=ROOT,
                            env=dict(os.environ, CG_DATA_DIR=data), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    base = f"http://127.0.0.1:{port}"
    try:
        for _ in range(80):
            try:
                urllib.request.urlopen(base + "/api/ping", timeout=1)
                break
            except Exception:
                time.sleep(0.25)
        r = subprocess.run(["node", os.path.join(UI, "v34_rank_check.js"), base], cwd=ROOT, capture_output=True, text=True, timeout=300)
        line = [x for x in r.stdout.strip().splitlines() if x.startswith("{")]
        assert line, f"출력 없음: {r.stdout[-800:]} {r.stderr[-800:]}"
        d = json.loads(line[-1])
        assert "fatal" not in d, d.get("fatal")
        yield d
    finally:
        proc.terminate()
        proc.wait(10)
        shutil.rmtree(data, ignore_errors=True)


def test_no_js_errors(out):
    assert not out["errors"], out["errors"]


def test_student_tabs_mobile(out):
    for s in [x for x in out["student"] if not x.get("many")]:
        assert s["tabs"] == ["내 학년대"] + DEFAULT + ["전체"], s
        assert s["selected"] == ["내 학년대"], s
        assert s["minTabH"] >= 48 and s["noHScroll"], s
        assert "초등 저학년" in s["title"]
        names = [r for r in s["rows"]]
        assert len(names) == 3 and "도전자" in s["me"]          # 초1·초2·초3 학생만
        assert s["allRows"] == 6 and s["allSelected"] == "전체"
        assert s["emptyBand"] == EMPTY                            # 학생 없는 학년대(중학생)


def test_student_tabs_scroll_when_many(out):
    many = [x for x in out["student"] if x.get("many")]
    assert many
    for s in many:
        assert len(s["tabs"]) == 10 and s["tabs"][0] == "내 학년대" and s["tabs"][-1] == "전체"
        assert s["selected"] == ["내 학년대"]
        assert s["tabsScroll"] and s["noHScroll"] and s["minTabH"] >= 48, s


def test_map_band_rank(out):
    m = out["map"]
    assert m["label"] == "초등 저학년 순위" and m["rank"] == "3위" and m["noHScroll"], m


def test_result_rank_up(out):
    r = out["result"]
    assert r["coins"].startswith("+"), r
    assert "초등 저학년 순위가" in r["rankup"] and "계단 올랐어요!" in r["rankup"] and r["noHScroll"], r


def test_board_bands_mode(out):
    b = out["board"]["bands"]
    assert b["mode"] == "bands" and b["gridVisible"] and not b["cardVisible"]
    assert len(b["cells"]) == 4 and b["noHScroll"] and b["overflowCells"] == 0, b
    assert len({(c["w"], c["h"]) for c in b["cells"]}) == 1          # 같은 크기
    assert len({c["top"] for c in b["cells"]}) == 1                   # 4칸 한 줄
    assert b["scrollH"] <= 720, b["scrollH"]                          # 1280×720 한 화면
    mid = [c for c in b["cells"] if c["band"] == "g3"][0]
    assert EMPTY in mid["text"] and mid["rows"] == 0
    assert [c for c in b["cells"] if c["band"] == "g4"][0]["rows"] == 2
    assert b["slotAfter"]                                             # 홍보 슬롯 위치 유지(랭킹 아래)
    b6 = out["board"]["bands6"]
    assert len(b6["cells"]) == 6 and len({(c["w"], c["h"]) for c in b6["cells"]}) == 1 and b6["noHScroll"]
    assert {(c["w"], c["h"]) for c in b6["cells"]} == {(c["w"], c["h"]) for c in b["cells"]}


def test_board_rotate_mode(out):
    r1, r2, r3 = out["board"]["rotate"], out["board"]["rotate2"], out["board"]["rotate3"]
    assert r1["mode"] == "rotate" and r1["cardVisible"] and not r1["gridVisible"] and r1["noHScroll"]
    assert r1["title"].startswith("초등 저학년") and r2["title"].startswith("초등 고학년") and r3["title"].startswith("중학생")
    assert r3["empty"] == EMPTY and r3["rows"] == []
    assert r1["scrollH"] <= 720


def test_board_all_mode(out):
    a = out["board"]["all"]
    assert a["mode"] == "all" and a["cardVisible"] and len(a["rows"]) == 6 and a["noHScroll"]
    assert a["slotAfter"]


def test_admin_screens(out):
    a = out["admin"]
    assert [r[0] for r in a["dash"]["rows"]] == DEFAULT + ["전체"]
    assert a["dash"]["rows"][2][4] == EMPTY and "고등" in a["dash"]["rows"][3][4]
    assert a["dash"]["csv"] and a["dash"]["xlsx"]
    st = a["students"]
    assert st["before"] == 6 and sorted(st["g4"]) == ["고2", "고3"] and st["g3"] == 0
    s = a["settings"]
    assert s["rowsBefore"] == 4 and s["moved"] is False
    assert "중1" in s["report"]
    assert [g["name"] for g in s["groups"]] == DEFAULT + ["수험생"]
    assert s["groups"][3]["grades"] == ["고1", "고2"] and s["groups"][4]["grades"] == ["고3"]
    assert s["groups"][2]["grades"] == ["중2", "중3"] and s["board_mode"] == "rotate"
    assert a["studentTabsAfter"] == ["내 학년대"] + DEFAULT + ["수험생", "전체"]
