"""v4.10.5 모든 학생 랭킹(/board/all) 화면 시험 — Chromium 흉내(실제 TV·프로젝터는 미검증)."""
import glob
import os
import sqlite3
import time

import pytest

from ui_helpers import run_node, skip_no_pw, start_server, stop_server

pytestmark = skip_no_pw
COUNT = 130


@pytest.fixture(scope="module")
def out():
    base, proc, data = start_server(8640, 8659, "cg_v4105_")
    try:
        con = sqlite3.connect(glob.glob(os.path.join(data, "*.db"))[0], timeout=10)
        grades = ["초1", "초3", "초6", "중2", "고1"]
        con.executemany("INSERT INTO students(name,grade,pin_hash,coins_earned,stars,created_at) VALUES(?,?,?,?,?,?)",
                        [(f"테스트학생{i}", grades[i % 5], "x", (i * 37) % 900, (i * 7) % 31, time.time() + i) for i in range(COUNT)])
        con.commit()
        con.close()
        yield run_node("v4105_board_all.js", base, timeout=120)
    finally:
        stop_server(proc, data)


def test_every_student_is_shown_on_big_screens(out):
    for size in ("1920x1080", "1280x720", "1180x820"):
        s = out[size]
        assert s["pages"] >= 2 and len(set(s["names"])) == COUNT == len(s["names"]), (size, s["pages"], len(s["names"]))
        assert s["fits"] and s["clipped"] == 0, (size, s)


def test_auto_turns_page(out):
    assert out["auto"][0] != out["auto"][1]


def test_bands_beside_everyone(out):   # v4.10.7 한 화면에 두 랭킹
    for size in ("1920x1080", "1280x720", "1180x820"):
        s = out[size]
        assert s["bands"] == [5, 5, 5, 5] and s["bandsVisible"] and s["bandClipped"] == 0, (size, s["bands"], s["bandClipped"])
        assert "별이 많은 순, 별이 같으면" in s["sub"] and "포인트가 많은 순" in s["sub"], s["sub"]


def test_phone_and_tablet_scroll_all(out):
    for size in ("820x1180", "375x740"):
        s = out[size]
        assert len(s["names"]) == COUNT and s["pages"] == 1 and s["noHScroll"] and s["clipped"] == 0, size
        assert s["bands"] == [5, 5, 5, 5] and s["bandClipped"] == 0, size


def test_admin_buttons(out):
    assert out["expert"] == ["/board", "/board/all"]
    assert out["easy"] == "/board/all"
