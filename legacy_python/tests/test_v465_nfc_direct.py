"""v4.6.5 NFC 바로 쓰기(대기만 하면 등록) · 앱 방식 줄이기 · 여기서 쓰기 · 업체용 엑셀 (백엔드).

※ 실제 안드로이드 휴대폰·실제 NFC 태그로 쓰기/읽기를 한 것이 아니다. 바로 쓰기는 휴대폰이 '다시 읽은 주소'를 서버에 보내는
  요청을 흉내 냈고, 앱 방식의 '찍기'는 /t/<코드> 요청을 흉내 냈다(실기 미검증).
"""
import io

from openpyxl import load_workbook

from test_v464_nfc_staff import N, nfc, sid_of, staff_login, tag  # noqa: F401
from st_helpers import S  # noqa: F401


def post(S, path, **kw):
    return S.nfc.post("/api/staff/nfc" + path, json=kw).get_json()


def url_of(code):
    from app import netinfo
    return netinfo.tag_url(tag(code))


# ================================================================ 바로 쓰기: 다시 읽은 주소가 맞을 때만
def test_verify_write_only_with_matching_readback(N):
    # 틀린 주소(다른 태그·다른 서버·빈 값) → 확인 기록 없음
    for bad in (url_of("GAME05"), url_of("GAME03").replace("/t/", "/x/"), "", None, url_of("GAME03") + "x"):
        r = post(N, "/verify_write", code="GAME03", url=bad, how="write")
        assert not r["ok"] and r.get("mismatch"), bad
    assert tag("GAME03")["verified_at"] is None
    r = post(N, "/verify_write", code="GAME03", url=url_of("GAME03"), how="write")
    assert r["ok"] and r["text"] == "✅ GAME03 등록 완료" and r["state"] == "done"
    t = tag("GAME03")
    assert t["verified_at"] and t["verified_staff"] == "최태그" and t["verified_by"] == "staff"
    from app import nfc_staff
    acts = [c["action"] for c in nfc_staff.checks("GAME03")]
    assert acts[0] == "web_write" and "web_mismatch" in acts
    # 학생 방문·접속 수로 세지 않는다
    assert (t["access_count"] or 0) == 0 and t["last_nfc_at"] is None


def test_verify_same_url(N):
    r = post(N, "/verify_write", code="GAME04", url=url_of("GAME04"), how="same")
    assert r["ok"] and r["text"] == "이미 등록된 태그예요 ✅"
    from app import nfc_staff
    assert nfc_staff.checks("GAME04")[0]["action"] == "web_same"
    assert [x for x in nfc(N)["tags"] if x["code"] == "GAME04"][0]["state"] == "done"


def test_verify_write_requires_nfc_staff(N):
    from app import db
    c = N.app.test_client()
    c.environ_base["HTTP_X_CG"] = "1"
    assert c.post("/api/staff/nfc/verify_write", json={"code": "GAME03", "url": url_of("GAME03")}).status_code in (401, 403)
    # 다른 담당자(산타 마켓) → 403
    N.adm.post(f"/api/admin/staff/{sid_of(1)}", json={"name": "김마켓", "pin": "3030"})
    m = staff_login(N, "3030", 1)
    assert m.post("/api/staff/nfc/verify_write", json={"code": "GAME03", "url": url_of("GAME03")}).status_code == 403
    assert db.q1("SELECT verified_at FROM tags WHERE code='GAME03'")["verified_at"] is None


def test_verify_write_resolves_help_and_uses_planned_place(N):
    N.adm.post("/api/admin/tags/GAME03", json={"planned_location": "2층 라운지"})
    assert tag("GAME03")["planned_location"] == "2층 라운지" and not tag("GAME03")["location"]
    post(N, "/verify_write", code="GAME03", url=url_of("GAME03"))
    assert tag("GAME03")["location"] == "2층 라운지"   # 놓을 장소가 정해진 태그는 그 장소로
    # 이미 적힌 설치 장소는 바꾸지 않는다
    N.adm.post("/api/admin/tags/GAME04", json={"planned_location": "3층", "location": "복도"})
    post(N, "/verify_write", code="GAME04", url=url_of("GAME04"))
    assert tag("GAME04")["location"] == "복도"


# ================================================================ 앱 방식: [다 썼어요] 없이 찍기만 하면 확인
def test_app_mode_scan_only_verifies(N):
    nfc(N, "/expect", code="GAME03")     # 태그 화면을 열면 서버가 기다림
    r = N.nfc.get("/t/GAME03")            # 찍기(흉내)
    assert r.status_code == 302 and r.headers["Location"].endswith("/staff?scan=GAME03")
    assert tag("GAME03")["verified_at"] and tag("GAME03")["written_at"] is None
    d = nfc(N)
    assert d["scan"]["ok"] and d["next"] and d["next"] != "GAME03"   # 다음 태그(주소)가 준비됨
    nx = [x for x in d["tags"] if x["code"] == d["next"]][0]
    assert nx["url"].endswith("/t/" + d["next"])


# ================================================================ 태그 잠그기: 기본 끔·확인 완료만·두 번 확인
def test_lock_hidden_by_default_and_two_confirms(N):
    from app import db
    assert nfc(N)["lock_enabled"] is False
    post(N, "/verify_write", code="GAME03", url=url_of("GAME03"))
    r = N.nfc.post("/api/staff/nfc/lock", json={"code": "GAME03", "url": url_of("GAME03"), "confirm": 2})
    assert r.status_code == 403   # 설정이 꺼져 있으면 못 함
    assert N.adm.post("/api/admin/staff/settings", json={"nfc_lock_enabled": True}).get_json()["ok"]
    assert nfc(N)["lock_enabled"] is True
    assert post(N, "/lock", code="GAME03", url=url_of("GAME03"), confirm=1).get("need_confirm")   # 한 번 확인만으로는 안 됨
    assert not post(N, "/lock", code="GAME04", url=url_of("GAME04"), confirm=2)["ok"]   # 확인 완료 전 태그
    assert post(N, "/lock", code="GAME03", url=url_of("GAME05"), confirm=2).get("mismatch")
    assert tag("GAME03")["locked_at"] is None
    r = post(N, "/lock", code="GAME03", url=url_of("GAME03"), confirm=2)
    assert r["ok"] and r["locked"] and tag("GAME03")["locked_at"]
    assert db.q1("SELECT COUNT(*) AS c FROM admin_log WHERE action='tag_lock'")["c"] == 1
    t = [x for x in N.adm.get("/api/admin/tags").get_json()["tags"] if x["code"] == "GAME03"][0]
    assert t["locked"]


# ================================================================ 여기서 쓰기 · 업체용 엑셀
def test_planned_location_admin_and_here_list(N):
    for c, p in (("GAME03", "2층 라운지"), ("GAME05", "2층 라운지"), ("GAME04", "3층 복도")):
        assert N.adm.post(f"/api/admin/tags/{c}", json={"planned_location": p}).get_json()["ok"]
    d = nfc(N)
    assert "2층 라운지" in d["locations"] and "3층 복도" in d["locations"]
    here = [x["code"] for x in d["tags"] if x["planned_location"] == "2층 라운지"]
    assert sorted(here) == ["GAME03", "GAME05"]
    t = [x for x in N.adm.get("/api/admin/tags").get_json()["tags"] if x["code"] == "GAME04"][0]
    assert t["planned_location"] == "3층 복도"
    # NFC 담당은 관리자 태그 API 를 못 씀(놓을 장소 변경 포함)
    assert N.nfc.post("/api/admin/tags/GAME04", json={"planned_location": "x"}).status_code in (401, 403)
    # 길이 제한(글자는 일반 텍스트로 저장, 화면은 textContent)
    N.adm.post("/api/admin/tags/GAME04", json={"planned_location": "<b>3층</b>" + "가" * 100})
    assert len(tag("GAME04")["planned_location"]) <= 60


def test_vendor_xlsx(N):
    N.adm.post("/api/admin/tags/GAME03", json={"planned_location": "2층 라운지"})
    r = N.adm.get("/api/admin/tags/vendor.xlsx")
    assert r.status_code == 200 and "spreadsheetml" in r.headers["Content-Type"]
    ws = load_workbook(io.BytesIO(r.data)).active
    rows = [[c.value for c in row] for row in ws.iter_rows()]
    assert rows[0][:4] == ["순번", "태그 코드", "기록할 주소(URL 레코드 1개)", "태그 종류"]
    by = {r[1]: r for r in rows[1:]}
    assert by["GAME03"][2] == url_of("GAME03") and by["GAME03"][3] == "NTAG215 권장" and by["GAME03"][5] == "2층 라운지"
    assert all(not str(v or "").startswith("=") for row in rows for v in row)
    # 관리자만
    c = N.app.test_client()
    assert c.get("/api/admin/tags/vendor.xlsx").status_code in (401, 403)
    assert N.nfc.get("/api/admin/tags/vendor.xlsx").status_code in (401, 403)


def test_staff_guide_mentions_both_modes(N):
    from app import staff_api  # noqa: F401
    html = N.adm.get("/admin/print/staff_guide").get_data(as_text=True)
    assert "태그 쓰기" in html and "NFC Tools" in html and "8642" not in html
