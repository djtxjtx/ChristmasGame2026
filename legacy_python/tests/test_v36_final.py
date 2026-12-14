"""v3.6 4항·3-5항: 최종 순위 확정, 시상 순차 공개(동점자), 시상 명단·인증서 인쇄, 최종 결과 Excel 6개 시트, 결과 백업 zip."""
import io
import secrets
import zipfile

import pytest

from conftest import admin_client
from test_api import signup


@pytest.fixture()
def fx(env, monkeypatch):
    app, clock = env
    from app import event_state
    monkeypatch.setattr(event_state, "_clock", clock)
    adm = admin_client(app)
    return app, clock, adm


def give(adm, ids, coins, stars=0):
    r = adm.post("/api/admin/awards", json={"student_ids": ids, "coins": coins, "stars": stars, "activity": "테스트",
                                            "request_key": secrets.token_hex(8)}).get_json()
    assert r["ok"], r


def make_students(app, adm):
    people = [("김가나", "초1", 50), ("이다라", "초2", 30), ("박마바", "초3", 30), ("최사아", "초2", 10), ("정자차", "초3", 5),
              ("한카타", "중1", 40), ("윤파하", "고2", 0)]
    for n, g, _ in people:
        signup(app, n, g, "5793")
    ids = {s["name"]: s["id"] for s in adm.get("/api/admin/students").get_json()["students"]}
    for n, g, c in people:
        if c:
            give(adm, [ids[n]], c, 1)
    return ids


def end_and_finalize(adm, clock):
    adm.post("/api/admin/event", json={"action": "end"})
    d = adm.get("/api/admin/dashboard").get_json()
    assert d["final"] is None                   # 보상 유예 중에는 아직 확정 안 함
    clock.advance(121)
    d = adm.get("/api/admin/dashboard").get_json()
    assert d["final"] and d["final"]["reason"] == "auto"
    return d["final"]


def test_final_ranking_frozen_until_recalc(fx):
    app, clock, adm = fx
    ids = make_students(app, adm)
    end_and_finalize(adm, clock)
    from app import db, final_results
    snap = final_results.latest()
    low = next(b for b in snap["bands"] if b["name"] == "초등 저학년")
    assert [(r["name"], r["rank"]) for r in low["rows"]][:3] == [("김가나", 1), ("이다라", 2), ("박마바", 2)]
    # 확정 후 코인 조정 → 확정 순위 그대로
    give(adm, [ids["정자차"]], 500)
    snap2 = final_results.latest()
    assert snap2["id"] == snap["id"]
    low2 = next(b for b in snap2["bands"] if b["name"] == "초등 저학년")
    assert low2["rows"][0]["name"] == "김가나"
    st = adm.get("/api/board/awards").get_json()
    assert st["ready"]
    # [행사 다시 진행] 해도 확정 순위는 그대로, 다시 종료해도 자동으로 덮어쓰지 않음
    adm.post("/api/admin/event", json={"action": "resume"})
    adm.post("/api/admin/event", json={"action": "end"})
    clock.advance(200)
    adm.get("/api/admin/dashboard")
    assert final_results.latest()["id"] == snap["id"]
    # [최종 순위 다시 계산] → 바뀜 + 변경 이력
    r = adm.post("/api/admin/final/recalc", json={}).get_json()
    assert r["ok"] and r["final"]["reason"] == "recalc"
    low3 = next(b for b in final_results.latest()["bands"] if b["name"] == "초등 저학년")
    assert low3["rows"][0]["name"] == "정자차"
    assert db.q1("SELECT COUNT(*) AS c FROM admin_log WHERE action='final_recalc'")["c"] == 1


def test_awards_sequential_reveal_with_ties(fx):
    app, clock, adm = fx
    make_students(app, adm)
    assert adm.post("/api/admin/awards/next", json={}).get_json()["ok"] is False   # 확정 전
    end_and_finalize(adm, clock)
    st = app.test_client().get("/api/board/awards").get_json()
    assert st["ready"] and st["shown"] == 0 and st["next"] == {"band": "초등 저학년", "rank": 2}
    seq = []
    for _ in range(st["total"]):
        r = adm.post("/api/admin/awards/next", json={}).get_json()
        assert r["ok"]
        last = app.test_client().get("/api/board/awards").get_json()["steps"][-1]
        seq.append((last["band"], last["rank"], [x["name"] for x in last["names"]]))
    # 초등 저학년: 50·30·30·10 → 1위, 공동 2위 2명(3위 없음, 최사아는 4위) / 중학생 1위 / 고등학생: 0코인 → 공개 없음
    low = [s for s in seq if s[0] == "초등 저학년"]
    assert [s[1] for s in low] == [2, 1]                    # 1,2,2 → 3위 없음(동점 때문에 4위로 밀림)
    assert sorted(low[0][2]) == ["박마바", "이다라"] and low[1][2] == ["김가나"]
    assert ("중학생", 1, ["한카타"]) in seq
    assert not any(s[0] == "고등학생" for s in seq)
    st = app.test_client().get("/api/board/awards").get_json()
    assert st["next"] is None and any(b["empty"] for b in st["bands"] if b["name"] == "고등학생")
    adm.post("/api/admin/awards/next", json={})              # 끝난 뒤 눌러도 그대로
    assert app.test_client().get("/api/board/awards").get_json()["shown"] == st["total"]
    adm.post("/api/admin/awards/reset", json={})
    assert app.test_client().get("/api/board/awards").get_json()["shown"] == 0


def test_award_print_and_certificates(fx):
    app, clock, adm = fx
    ids = make_students(app, adm)
    adm.post("/api/admin/settings", json={"event_name": "<b>성탄</b> 행사"})
    end_and_finalize(adm, clock)
    t = adm.get("/admin/print/awards").get_data(as_text=True)
    for s in ("초등 저학년", "김가나", "이다라", "박마바", "동점자", "아직 기록이 없어요", "size:A4"):
        assert s in t, s
    assert app.test_client().get("/admin/print/awards").status_code == 401
    c = adm.get("/admin/print/certificates?ids=%d,%d" % (ids["김가나"], ids["한카타"])).get_data(as_text=True)
    assert c.count('class="cert"') == 2 and "size:A5" in c and "김가나" in c and "미션 완주 인증서" in c
    allc = adm.get("/admin/print/certificates").get_data(as_text=True)
    assert allc.count('class="cert"') == 7
    band = adm.get("/admin/print/certificates?band=g1").get_data(as_text=True)
    assert band.count('class="cert"') == 5
    assert adm.post("/api/admin/final/certificate", json={"certificate_title": "<i>멋진 도전상</i>"}).get_json()["ok"]
    c2 = adm.get("/admin/print/certificates?ids=%d" % ids["김가나"]).get_data(as_text=True)
    assert "&lt;i&gt;멋진 도전상&lt;/i&gt;" in c2 and "<i>멋진" not in c2


def test_excel_six_sheets_without_secrets(fx):
    app, clock, adm = fx
    ids = make_students(app, adm)
    end_and_finalize(adm, clock)
    from openpyxl import load_workbook
    from app import db
    r = adm.get("/api/admin/final/export.xlsx")
    assert r.status_code == 200
    wb = load_workbook(io.BytesIO(r.data))
    assert wb.sheetnames == ["학년대별 순위", "전체 순위", "학생별 상세", "게임별 통계", "상품 교환 내역", "협찬 노출 통계"]
    rows = list(wb["학년대별 순위"].values)
    assert rows[0][:7] == ("학년대", "순위", "이름", "학년", "랭킹 점수", "별", "완료 미션 수")
    assert ("초등 저학년", 1, "김가나", "초1", 50, 1, 0) == rows[1][:7]
    assert list(wb["전체 순위"].values)[1][:4] == (1, "김가나", "초1", 50)
    cells = {str(v) for ws in wb.worksheets for row in ws.values for v in row if v is not None}
    secrets_ = set()
    for s in db.q("SELECT * FROM students"):
        for k in s.keys():
            if k in ("pin_hash", "pin_enc", "login_token", "pin", "password"):
                if s[k]:
                    secrets_.add(str(s[k]))
    secrets_.add("5793")
    assert not (cells & secrets_)
    assert not any(any(x in c for x in secrets_ if len(x) > 6) for c in cells)
    assert adm.get("/api/admin/final/export.xlsx").status_code == 200
    assert app.test_client().get("/api/admin/final/export.xlsx").status_code == 401


def test_result_backup_zip(fx):
    app, clock, adm = fx
    make_students(app, adm)
    end_and_finalize(adm, clock)
    r = adm.get("/api/admin/final/backup.zip")
    assert r.status_code == 200
    z = zipfile.ZipFile(io.BytesIO(r.data))
    names = z.namelist()
    assert any(n.endswith(".db") for n in names) and any(n.endswith(".xlsx") for n in names) and any(n.endswith(".html") for n in names)
    import sqlite3, tempfile, os
    with tempfile.TemporaryDirectory() as td:
        p = z.extract([n for n in names if n.endswith(".db")][0], td)
        con = sqlite3.connect(p)
        assert con.execute("SELECT COUNT(*) FROM students").fetchone()[0] == 7
        con.close()
    assert app.test_client().get("/api/admin/final/backup.zip").status_code == 401
