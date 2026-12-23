"""v4.10.3 담당 선생님 바로 로그인 QR·처음 비밀번호."""
import json

import pytest

from conftest import admin_client
from st_helpers import Ctx, no_secret

NEW_SETUP = True   # conftest: 새 구성(데이터 파일 적용)으로 시작
MIG = "v4.10.3-staff-pin"
PIN = "1224"


@pytest.fixture()
def L(env):
    app, clock = env
    return Ctx(app, clock, admin_client(app))


def phone(L):
    c = L.app.test_client()
    c.environ_base["HTTP_X_CG"] = "1"
    return c


def login(L, **body):
    c = phone(L)
    return c, c.post("/api/staff/login", json=body)


def row(role):
    from app import db
    return db.q1("SELECT * FROM staff_members WHERE role=?", (role,))


def key(role):
    from app import staff
    return staff.login_key(row(role)["id"])


def qr_text(L, sid):
    cv2 = pytest.importorskip("cv2")
    import numpy as np
    r = L.adm.get(f"/api/admin/staff/{sid}/qr.png")
    assert r.headers["Cache-Control"] == "no-store"
    img = cv2.imdecode(np.frombuffer(r.data, np.uint8), cv2.IMREAD_COLOR)
    for k in (1, 0.75, 1.5, 2, 0.6, 1.3):      # OpenCV 판독기는 멀쩡한 QR 도 50장에 1장쯤 놓쳐서 크기를 바꿔 다시 읽는다
        text = cv2.QRCodeDetector().detectAndDecode(cv2.resize(img, None, fx=k, fy=k))[0]
        if text:
            return text
    return ""


def test_everyone_starts_with_1224_and_own_pin_is_kept(L):
    from app import bootstrap, db
    assert all(r["pin_initial"] and r["pin_hash"] for r in db.q("SELECT * FROM staff_members"))
    darts, board = row("다트 담당"), row("보드게임 담당")
    assert L.adm.post(f"/api/admin/staff/{darts['id']}", json={"pin": "7391"}).get_json()["ok"]
    with db.tx() as c:   # 데이터 파일을 적용하기 전: 다트만 비밀번호가 있음
        c.execute("UPDATE staff_members SET pin_hash=NULL, pin_initial=0 WHERE id<>?", (darts["id"],))
    done = db.get_setting("data_migrations_done")
    done.pop(MIG)
    db.set_setting("data_migrations_done", done)
    before = row("다트 담당")["pin_hash"]
    bootstrap.init_all(backup=False)
    assert row("다트 담당")["pin_hash"] == before
    assert login(L, pin=PIN, no=board["no"])[1].get_json()["ok"]
    assert not login(L, pin=PIN, no=darts["no"])[1].get_json()["ok"]
    assert login(L, pin="7391")[1].get_json()["no"] == darts["no"]


def test_shared_pin_asks_which_duty(L):
    from app import db
    _, r = login(L, pin=PIN)
    d = r.get_json()
    assert r.status_code == 409 and len(d["choose"]) == len(db.q("SELECT 1 FROM staff_members"))
    assert not r.headers.getlist("Set-Cookie") or "xmas_staff" not in str(r.headers.getlist("Set-Cookie"))
    pick = next(x for x in d["choose"] if x["name"] == "포켓볼 담당")
    c, r = login(L, pin=PIN, no=pick["no"])
    assert r.get_json()["ok"] and r.get_json()["name"] == "포켓볼 담당"      # 이름을 비워 두면 역할로
    assert [b["id"] for b in c.get("/api/manage").get_json()["boards"]] == ["st_pool"]


def test_qr_logs_in_without_name_or_pin(L):
    b = row("보드게임 담당")
    text = qr_text(L, b["id"])
    assert f"/staff?n={b['no']}#k=" in text
    c, r = login(L, key=text.split("#k=")[1])
    assert r.get_json()["ok"]
    assert c.get("/api/staff/home").get_json()["me"]["name"] == "보드게임 담당"
    assert c.get("/api/admin/staff").status_code in (401, 403)      # 관리자 권한은 아님
    for bad in ("x", "' OR 1=1 --", PIN, b["login_key"][:-1]):
        assert not login(L, key=bad)[1].get_json()["ok"]


def test_new_qr_cuts_old_qr_and_login(L):
    b = row("보드게임 담당")
    old = key("보드게임 담당")
    c, _ = login(L, key=old)
    assert phone(L).post(f"/api/admin/staff/{b['id']}/qr_new", json={}).status_code in (401, 403)
    assert key("보드게임 담당") == old
    assert L.adm.post(f"/api/admin/staff/{b['id']}/qr_new", json={}).get_json()["ok"]
    assert c.get("/api/staff/home").status_code == 401
    assert not login(L, key=old)[1].get_json()["ok"]
    assert login(L, key=key("보드게임 담당"))[1].get_json()["ok"]


def test_key_is_only_in_the_admin_qr(L):
    k = key("보드게임 담당")
    b = row("보드게임 담당")
    no_secret(L.adm.get("/api/admin/staff").get_json(), k)
    assert "login_key" not in json.dumps(L.adm.get("/api/admin/staff").get_json())
    assert k not in L.adm.get("/admin/print/staff").get_data(as_text=True)
    no_secret(phone(L).get(f"/api/staff/hint?n={b['no']}").get_json(), k)
    assert phone(L).get(f"/api/admin/staff/{b['id']}/qr.png").status_code in (302, 401, 403)


def test_deleted_or_disabled_teacher_qr_stops(L):
    k, k2 = key("보드게임 담당"), key("포켓볼 담당")
    L.adm.post(f"/api/admin/staff/{row('보드게임 담당')['id']}", json={"active": False})
    L.adm.post(f"/api/admin/staff/{row('포켓볼 담당')['id']}/delete", json={})
    assert not login(L, key=k)[1].get_json()["ok"] and not login(L, key=k2)[1].get_json()["ok"]


def test_new_teacher_and_reset_get_first_pin(L):
    m = L.adm.post("/api/admin/staff", json={"role": "볼링 도우미", "stations": ["st_bowling"]}).get_json()["member"]
    assert m["pin_initial"] and login(L, pin=PIN, no=m["no"])[1].get_json()["ok"]
    assert not L.adm.post(f"/api/admin/staff/{m['id']}", json={"pin": "5823"}).get_json()["member"]["pin_initial"]
    assert not login(L, pin=PIN, no=m["no"])[1].get_json()["ok"]
    assert L.adm.post(f"/api/admin/staff/{m['id']}", json={"clear_pin": True}).get_json()["member"]["pin_initial"]
    assert login(L, pin=PIN, no=m["no"])[1].get_json()["ok"]


def test_first_pin_does_not_replace_old_pins(L):
    """모두 아는 처음 비밀번호가, 미리 정해 둔 산타 마켓·호출판 비밀번호를 대신하면 안 된다."""
    from app import db, market, security, staff
    with db.tx() as c:
        c.execute("UPDATE stations SET pin_hash=NULL")
    db.set_setting("station_pin_hash", None)
    db.set_setting("market_staff_pin_hash", None)
    assert staff.staff_mode() and market._check_staff_pin(db.connect(), PIN)
    db.set_setting("market_staff_pin_hash", security.hash_secret("8642"))
    assert not staff.staff_mode()
    assert market._check_staff_pin(db.connect(), "8642") and not market._check_staff_pin(db.connect(), PIN)


def test_first_pin_cannot_reset_guess_counter(L):
    L.adm.post(f"/api/admin/staff/{row('다트 담당')['id']}", json={"pin": "7391"})
    for i in range(4):
        assert login(L, pin=f"900{i}")[1].status_code == 403
    assert login(L, pin=PIN)[1].status_code == 409
    assert login(L, pin="9009")[1].get_json().get("locked")
    assert login(L, key=key("보드게임 담당"))[1].get_json()["ok"]      # QR 은 잠금과 상관없음
