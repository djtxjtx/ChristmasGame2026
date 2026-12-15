"""v4.6.4 NFC 등록 담당 (백엔드) — 지시서 6장 항목.

※ 실제 NFC 태그·실제 휴대폰으로 한 것이 아니다. 태그를 '찍은 것'은 /t/<코드> 요청을 흉내 낸 것이다(실기 미검증).
"""
import io
import os

import pytest
from PIL import Image

from conftest import admin_client
from st_helpers import S, no_secret  # noqa: F401


def sid_of(no):
    from app import db
    return db.q1("SELECT id FROM staff_members WHERE no=?", (no,))["id"]


def staff_login(S, pin, no=None):
    c = S.app.test_client()
    c.environ_base["HTTP_X_CG"] = "1"
    r = c.post("/api/staff/login", json={"pin": pin, "no": no}).get_json()
    assert r["ok"], r
    return c


@pytest.fixture()
def N(S, monkeypatch):
    from app import tag_setup
    monkeypatch.setattr(tag_setup, "_now", S.clock)
    d = S.adm.post(f"/api/admin/staff/{sid_of(8)}", json={"name": "최태그", "pin": "8642"}).get_json()
    assert d["ok"], d
    S.nfc = staff_login(S, "8642", 8)
    return S


def nfc(S, path="", **kw):
    if kw or path in ("/expect", "/written", "/place", "/broken", "/replace", "/off"):
        return S.nfc.post("/api/staff/nfc" + path, json=kw).get_json()
    return S.nfc.get("/api/staff/nfc" + path).get_json()


def tag(code):
    from app import db
    return db.q1("SELECT * FROM tags WHERE code=?", (code,))


# ================================================================ 담당자·seed
def test_eighth_row_seeded_once_and_on_existing_install(S):
    from app import db, staff
    rows = S.adm.get("/api/admin/staff").get_json()["staff"]
    r8 = [r for r in rows if r["no"] == 8][0]
    assert r8["nfc"] and r8["role"] == "NFC 등록 담당" and r8["name"] == "" and not r8["registered"] and not r8["market"] and r8["stations"] == []
    # 이미 쓰던 프로그램(v4.6.3까지): 8번째 줄이 없던 상태 → 한 번만 추가, 지우면 다시 안 만듦
    db.connect().execute("DELETE FROM staff_members WHERE seed_no=8")
    db.set_setting("v464_nfc_seeded", False)
    staff.ensure()
    assert db.q1("SELECT COUNT(*) AS c FROM staff_members WHERE nfc=1")["c"] == 1
    S.adm.post(f"/api/admin/staff/{sid_of(8)}/delete", json={})
    staff.ensure()
    assert db.q1("SELECT COUNT(*) AS c FROM staff_members WHERE nfc=1")["c"] == 0


def test_backup_before_v464(env):
    from app import db, nfc_staff
    db.set_setting("v464_backup_done", False)
    p = nfc_staff.prepare(False)
    assert p and "before_v464" in os.path.basename(p) and os.path.exists(p)
    assert nfc_staff.prepare(False) is None


def test_nfc_only_staff_keeps_old_station_pin(N):
    # NFC 등록만 맡은 담당자는 현장 게임 예전 비밀번호(이전 방식)를 바꾸지 않는다
    from app import staff
    assert not staff.staff_mode()
    t = N.app.test_client()
    t.environ_base["HTTP_X_CG"] = "1"
    assert t.post("/api/teacher/login", json={"pin": "1234"}).get_json()["ok"]


# ================================================================ 권한
def test_only_nfc_staff_can_open_nfc_screen(N):
    assert nfc(N)["ok"]
    N.adm.post(f"/api/admin/staff/{sid_of(4)}", json={"name": "박다트", "pin": "4821"})
    other = staff_login(N, "4821", 4)
    r = other.get("/api/staff/nfc")
    assert r.status_code == 403 and r.get_json()["not_mine"]
    assert other.post("/api/staff/nfc/place", json={"code": "GAME01", "location": "x"}).status_code == 403
    assert N.app.test_client().get("/api/staff/nfc").status_code == 401
    assert nfc(N)["ok"] and nfc(N)["tags"]


def test_nfc_staff_forbidden_actions(N):
    c = N.nfc
    # 태그가 여는 게임 바꾸기 · 태그 만들기 · 지우기 (관리자 API)
    assert c.post("/api/admin/tags/GAME01", json={"game_id": "g_memory_cards"}).status_code in (401, 403)
    assert c.post("/api/admin/tags", json={"code": "GAME99", "name": "x", "kind": "GAME"}).status_code in (401, 403)
    assert c.post("/api/admin/tags/GAME01/delete", json={}).status_code in (401, 403, 404, 405)
    assert tag("GAME01")["game_id"] == "g_catch_gifts" and tag("GAME99") is None
    # 포인트 주기·빼기, 학생 정보
    assert c.post("/api/staff/market/adjust", json={"student_id": 1, "kind": "give", "amount": 10, "request_id": "r1"}).status_code == 403
    assert c.get("/api/staff/market/search?q=김").status_code == 403
    assert c.get("/api/staff/market/student/1").status_code == 403
    # 결과 입력(현장 게임)
    assert c.get("/api/staff/station/st_darts").status_code == 403
    assert c.post("/api/staff/station/st_darts/start", json={"match_id": 1}).status_code == 403
    st = N.student()
    N.post(st, "st_darts", "join")
    N.post(N.student(), "st_darts", "join")
    mid = N.match_id("st_darts")
    r = c.post(f"/api/stations/match/{mid}/result", json={"outcomes": {}, "confirmed": True})
    assert r.status_code in (401, 403)
    # 관리자 학생 목록
    assert c.get("/api/admin/students").status_code in (401, 403)


# ================================================================ 등록
def test_list_progress_order_and_next(N):
    d = nfc(N)
    tags = d["tags"]
    assert d["progress"]["text"] == f"확인 완료 0 / {len(tags)}" and all(t["state"] == "todo" for t in tags)
    first = d["next"]
    assert first == tags[0]["code"]
    # 상태 만들기: 하나 썼음, 하나 고장, 하나 확인 완료
    a, b, cc = tags[0]["code"], tags[1]["code"], tags[2]["code"]
    nfc(N, "/written", code=a)
    nfc(N, "/broken", code=b, note="안 읽힘")
    nfc(N, "/expect", code=cc)
    N.nfc.get("/t/" + cc)
    d = nfc(N)
    order = [t["state"] for t in d["tags"]]
    assert order == sorted(order, key=["todo", "written", "broken", "done"].index)
    assert [t["state_label"] for t in d["tags"] if t["code"] in (a, b, cc)] and \
        {t["code"]: t["state_label"] for t in d["tags"]}[a] == "썼음(확인 전)"
    labels = {t["code"]: t["state_label"] for t in d["tags"]}
    assert labels[b] == "고장" and labels[cc] == "확인 완료" and labels[tags[3]["code"]] == "아직 안 함"
    assert d["progress"]["done"] == 1 and d["progress"]["text"].startswith("확인 완료 1 / ")
    assert d["next"] == tags[3]["code"]   # 아직 안 한 태그 중 첫 번째


def test_copy_address_is_tag_url(N):
    from app import netinfo
    t = [x for x in nfc(N)["tags"] if x["code"] == "GAME03"][0]
    assert t["url"] == netinfo.tag_url(tag("GAME03")) and t["url"].endswith("/t/GAME03") and "?q=" not in t["url"]
    assert t["desc"] and t["code"] == "GAME03"


def test_written_then_scan_verifies(N):
    nfc(N, "/expect", code="GAME03")
    assert nfc(N, "/written", code="GAME03")["state"] == "written"
    assert tag("GAME03")["verified_at"] is None   # 썼다고 눌러도 확인 완료가 아니다
    assert [t for t in nfc(N)["tags"] if t["code"] == "GAME03"][0]["state"] == "written"
    r = N.nfc.get("/t/GAME03")
    assert r.status_code == 302 and r.headers["Location"].endswith("/staff?scan=GAME03")
    t = tag("GAME03")
    assert t["verified_at"] and t["verified_staff"] == "최태그" and t["verified_by"] == "staff"
    d = nfc(N)
    assert d["scan"]["ok"] and d["scan"]["text"] == "✅ 확인 완료"
    assert [x for x in d["tags"] if x["code"] == "GAME03"][0]["state"] == "done"


def test_wrong_tag_scan_message(N):
    nfc(N, "/written", code="GAME03")
    N.nfc.get("/t/GAME05")
    d = nfc(N)
    assert not d["scan"]["ok"] and d["scan"]["text"] == "이 태그는 GAME05 예요. 다시 써 주세요"
    assert tag("GAME03")["verified_at"] is None and tag("GAME05")["verified_at"] is None
    assert d["expected"] == "GAME03"   # 기다리던 태그는 그대로


def test_qr_scan_by_staff_is_not_verify(N):
    nfc(N, "/expect", code="GAME03")
    r = N.nfc.get("/t/GAME03?q=1")
    assert r.status_code == 200 and "QR 로 열었어요" in r.get_data(as_text=True)
    assert tag("GAME03")["verified_at"] is None


def test_staff_scan_not_counted_as_student_visit(N):
    from app import db
    before = tag("GAME03")
    N.nfc.get("/t/GAME03")
    after = tag("GAME03")
    assert after["access_count"] == before["access_count"] and after["last_access_at"] == before["last_access_at"]
    assert after["last_nfc_at"] is None
    assert db.q1("SELECT COUNT(*) AS c FROM tag_visits WHERE tag_code='GAME03'")["c"] == 0
    st = N.student()
    st.get("/t/GAME03")
    assert tag("GAME03")["access_count"] == before["access_count"] + 1 and tag("GAME03")["last_nfc_at"]
    assert db.q1("SELECT COUNT(*) AS c FROM tag_visits WHERE tag_code='GAME03'")["c"] == 1
    assert db.q1("SELECT COUNT(*) AS c FROM tag_checks WHERE code='GAME03' AND action='verify'")["c"] == 1


def test_place_and_photo_upload(N):
    d = nfc(N)
    assert d["locations"]
    r = nfc(N, "/place", code="GAME03", location="1층 교실1")
    assert r["ok"] and tag("GAME03")["location"] == "1층 교실1"
    r = nfc(N, "/place", code="GAME03", location="<b>복도</b>\n끝")
    assert r["ok"] and "<" not in tag("GAME03")["location"] or "복도" in tag("GAME03")["location"]
    buf = io.BytesIO()
    Image.new("RGB", (40, 30), (200, 10, 10)).save(buf, "PNG")
    r = N.nfc.post("/api/staff/nfc/photo", data={"code": "GAME03", "file": (io.BytesIO(buf.getvalue()), "a.png")},
                   content_type="multipart/form-data").get_json()
    assert r["ok"] and r["photo"].startswith("/media/tags/")
    assert N.nfc.get(r["photo"]).status_code == 200
    assert N.app.test_client().get(r["photo"]).status_code == 403   # 학생·모르는 사람은 볼 수 없음
    assert N.adm.get(r["photo"]).status_code == 200
    svg = b'<svg xmlns="http://www.w3.org/2000/svg"></svg>'
    r = N.nfc.post("/api/staff/nfc/photo", data={"code": "GAME03", "file": (io.BytesIO(svg), "a.svg")}, content_type="multipart/form-data")
    assert r.status_code == 400 and "SVG" in r.get_json()["error"]
    big = b"\x89PNG" + b"0" * (5 * 1024 * 1024 + 10)
    r = N.nfc.post("/api/staff/nfc/photo", data={"code": "GAME03", "file": (io.BytesIO(big), "b.png")}, content_type="multipart/form-data")
    assert r.status_code == 400


def test_placement_note_for_floor_games(N):
    from app import db
    st = db.q1("SELECT * FROM tags WHERE kind='STATION' AND game_id='st_swing'")
    db.connect().execute("UPDATE stations SET tag_placement_note='벽이나 근처 책상에 붙이세요' WHERE id='st_swing'")
    t = [x for x in nfc(N)["tags"] if x["code"] == st["code"]][0]
    assert t["placement_note"] == "벽이나 근처 책상에 붙이세요"


def test_setup_token_is_old_way_when_nfc_staff_registered(N):
    from app import tag_setup
    r = N.adm.post("/api/admin/tag_setup/new", json={})
    assert r.status_code == 409 and r.get_json()["nfc_mode"]
    st = N.adm.get("/api/admin/tag_setup/status").get_json()
    assert st["nfc_mode"] and "/staff" in st["nfc_mode_msg"]
    # 담당자를 지우면 예전 방식이 다시 동작
    N.adm.post(f"/api/admin/staff/{sid_of(8)}", json={"clear_pin": True})
    assert N.adm.post("/api/admin/tag_setup/new", json={}).get_json()["ok"]
    tok = tag_setup.current_token_row()["token"]
    assert N.app.test_client().get("/setup/" + tok).status_code == 302


def test_nfc_staff_card_and_guide_print_no_pin(N):
    html = N.adm.get(f"/admin/print/staff?ids={sid_of(8)}").get_data(as_text=True)
    assert "최태그" in html and "NFC 등록" in html and "8642" not in html and "/staff?n=8" in html
    g = N.adm.get(f"/admin/print/staff_guide?ids={sid_of(8)}").get_data(as_text=True)
    assert "NFC 등록 담당 선생님 안내" in g and "8642" not in g
    no_secret(nfc(N), "8642")


# ================================================================ 행사 중
def start_event(N):
    from app import db
    db.set_setting("event_started_at", N.clock())


def test_student_tag_help_goes_only_to_nfc_staff(N):
    st = N.student()
    st.get("/t/GAME03")
    r = st.post("/api/help_request", json={"reason": "tag", "screen": "intro"}).get_json()
    assert r["ok"]
    d = nfc(N)
    p = [x for x in d["problems"] if x["kind"] == "help"][0]
    assert p["code"] == "GAME03" and p["text"] == "🔔 GAME03 태그가 안 된대요" and p["alert"]
    home = N.nfc.get("/api/staff/home").get_json()
    assert home["nfc"]["problems"][0]["key"] == p["key"]
    # 관리자·호출판의 '열린 도움 요청'에는 나오지 않는다
    assert N.adm.get("/api/admin/helpreq").get_json()["open_count"] == 0
    from app import stations
    assert not [x for x in stations.call_list("*") if x.get("type") == "help"]
    # 다른 이유(게임이 안 돼요)는 예전처럼 관리자에게
    st2 = N.student()
    st2.post("/api/help_request", json={"reason": "game", "screen": "intro"})
    assert N.adm.get("/api/admin/helpreq").get_json()["open_count"] == 1
    # 찍어서 확인하면 문제 해제 + 도움 요청 해결
    nfc(N, "/expect", code="GAME03")
    N.nfc.get("/t/GAME03")
    d = nfc(N)
    assert not [x for x in d["problems"] if x["kind"] == "help"]
    from app import db
    assert db.q1("SELECT status FROM help_requests WHERE reason='tag'")["status"] == "resolved"


def test_tag_help_without_nfc_staff_goes_to_admin(S):
    st = S.student()
    st.post("/api/help_request", json={"reason": "tag", "screen": "map"})
    assert S.adm.get("/api/admin/helpreq").get_json()["open_count"] == 1


def test_stale_game_tag_warning_only_during_event(N):
    from app import db
    nfc(N, "/expect", code="GAME03")
    N.nfc.get("/t/GAME03")
    N.clock.advance(31 * 60)
    assert not [p for p in nfc(N)["problems"] if p["kind"] == "stale"]   # 행사 전에는 없음
    start_event(N)
    N.clock.advance(29 * 60)
    assert not [p for p in nfc(N)["problems"] if p["kind"] == "stale"]
    N.clock.advance(2 * 60)
    st = [p for p in nfc(N)["problems"] if p["kind"] == "stale"]
    codes = {p["code"] for p in st}
    assert "GAME03" in codes and all(c.startswith(("GAME", "BOARD")) for c in codes)
    assert "JOIN" not in codes
    p3 = [p for p in st if p["code"] == "GAME03"][0]
    assert p3["text"].startswith("🔔 GAME03 태그를 ") and "분 동안 아무도 안 찍었어요" in p3["text"] and p3["alert"]
    # 학생이 찍으면(NFC) 사라짐, QR 로 연 것은 세지 않음
    s = N.student()
    s.get("/t/GAME04?q=1")
    assert "GAME04" in {p["code"] for p in nfc(N)["problems"] if p["kind"] == "stale"}
    s.get("/t/GAME03")
    assert "GAME03" not in {p["code"] for p in nfc(N)["problems"] if p["kind"] == "stale"}
    # 찍어서 확인해도 사라짐
    nfc(N, "/expect", code="GAME04")
    N.nfc.get("/t/GAME04")
    assert "GAME04" not in {p["code"] for p in nfc(N)["problems"] if p["kind"] == "stale"}
    # 시간 설정(관리자)
    assert N.adm.post("/api/admin/staff/settings", json={"tag_stale_min": 60}).get_json()["settings"]["tag_stale_min"] == 60
    assert db.get_setting("tag_stale_min") == 60


def test_replace_with_new_tag(N):
    nfc(N, "/expect", code="GAME03")
    N.nfc.get("/t/GAME03")
    assert tag("GAME03")["verified_at"]
    nfc(N, "/broken", code="GAME03", note="젖음")
    assert "GAME03" in {p["code"] for p in nfc(N)["problems"] if p["kind"] == "broken"}
    r = nfc(N, "/replace", code="GAME03")
    assert r["ok"] and r["state"] == "todo"
    t = tag("GAME03")
    assert t["verified_at"] is None and t["broken_at"] is None and t["replaced_at"]
    d = nfc(N)
    assert [x for x in d["tags"] if x["code"] == "GAME03"][0]["state"] == "todo" and d["expected"] == "GAME03"
    assert "GAME03" in {p["code"] for p in d["problems"] if p["kind"] == "redo"}
    # 같은 코드를 새 태그에 쓰고 찍으면 확인 완료
    N.nfc.get("/t/GAME03")
    t = tag("GAME03")
    assert t["verified_at"] and t["replaced_at"] is None
    from app import db
    assert db.q1("SELECT COUNT(*) AS c FROM admin_log WHERE action='tag_replace'")["c"] == 1


def test_pause_tag_student_message_and_qr_still_works(N):
    r = nfc(N, "/off", code="GAME03", off=True)
    assert not r["ok"] and r["need_confirm"]   # 확인 후에만
    assert nfc(N, "/off", code="GAME03", off=True, confirm=True)["nfc_off"]
    st = N.student()
    html = st.get("/t/GAME03").get_data(as_text=True)
    assert "이 태그는 점검 중이에요" in html and "근처 QR 을 찍어 주세요" in html
    r = st.get("/t/GAME03?q=1")
    assert r.status_code == 302 and "/play/" in r.headers["Location"]
    # 로그인 안 한 학생: QR → 로그인 → 다시 같은 QR 주소(q=1 유지)
    r = N.app.test_client().get("/t/GAME03?q=1")
    assert r.status_code == 302 and "next=/t/GAME03?q=1" in r.headers["Location"]
    # 인쇄용 QR 이미지에는 ?q=1 이 들어 있다
    from app import netinfo
    import cv2
    import numpy as np
    png = N.adm.get("/api/admin/tags/GAME03/qr.png").data
    txt, _, _ = cv2.QRCodeDetector().detectAndDecode(cv2.imdecode(np.frombuffer(png, np.uint8), cv2.IMREAD_COLOR))
    assert txt == netinfo.tag_url(tag("GAME03")) + "?q=1"
    from app import db
    assert db.q1("SELECT COUNT(*) AS c FROM admin_log WHERE action='tag_nfc_off'")["c"] == 1
    assert nfc(N, "/off", code="GAME03", off=False, confirm=True)["nfc_off"] is False
    assert st.get("/t/GAME03").status_code == 302


def test_home_alert_list_and_problem_count(N):
    start_event(N)
    nfc(N, "/broken", code="GAME02")
    h = N.nfc.get("/api/staff/home").get_json()
    assert h["me"]["nfc"] and h["nfc"]["problem_count"] >= 1
    d = nfc(N)
    assert d["event"] and d["problem_count"] >= 1


# ================================================================ 관리자
def test_admin_tags_table_and_dashboard(N):
    nfc(N, "/expect", code="GAME03")
    N.nfc.get("/t/GAME03")
    nfc(N, "/place", code="GAME03", location="복도")
    s = N.student()
    s.get("/t/GAME01")
    tags = {t["code"]: t for t in N.adm.get("/api/admin/tags").get_json()["tags"]}
    g3 = tags["GAME03"]
    assert g3["nfc_state"] == "done" and g3["nfc_state_label"] == "확인 완료" and g3["verified_staff"] == "최태그"
    assert g3["verified_at"] and g3["location"] == "복도" and "photo" in g3
    assert tags["GAME01"]["last_nfc_at"] and tags["GAME01"]["nfc_state_label"] == "아직 안 함"
    dash = N.adm.get("/api/admin/dashboard").get_json()
    n = dash["nfc_tags"]
    assert n["text"] == f"태그 확인 완료 1 / {n['total']}" and n["problems_text"] == f"문제 태그 {n['problems']}개"


def test_event_start_warns_unverified_tags(N):
    from app import nfc_staff
    n = nfc_staff.unverified_count()
    d = N.adm.get("/api/admin/event/precheck").get_json()
    assert d["unverified_tags"] == n and d["message"] == f"확인 안 된 태그가 {n}개 있어요"
    r = N.adm.post("/api/admin/event/start", json={}).get_json()   # 그래도 시작할 수 있다
    assert r["ok"] and r["tag_warning"] == f"확인 안 된 태그가 {n}개 있어요"
    from app import practice
    assert practice.event_started()
