"""v4.8.3 인터넷 사이트 방식 NFC — 어느 Wi-Fi·모바일 데이터에서든 태그 확인·담당 화면이 되는지.

※ 실제 Cloud Run·실제 NFC 태그로 확인한 것이 아니다(미검증). Firebase Hosting → Cloud Run 이 Host 를 ….run.app 으로
  바꿔 넘기는 것을 흉내 냈다."""
import json

import pytest

from test_v470_cloud import PUB, STRONG, Browser, cloud_env  # noqa: F401

RUN = "christmas-game-abc123-du.a.run.app"
PUBLIC_IP = {"REMOTE_ADDR": "8.8.8.8"}


def cloud_req(c, m, path, **kw):
    """Hosting 이 넘기는 모양: Host = Cloud Run 내부 주소(waitress 가 X-Forwarded-* 를 지운 상태), 공인 IP."""
    return getattr(c, m)(path, base_url="https://" + RUN, headers={"X-CG": "1"}, environ_base=PUBLIC_IP, **kw)


@pytest.fixture()
def nfc_staff_phone(cloud_env):
    from app import db
    a = Browser(cloud_env)
    assert a.post("/api/admin/login", json={"password": STRONG}).get_json()["ok"]
    sid = db.q1("SELECT id FROM staff_members WHERE no=8")["id"]
    assert a.post(f"/api/admin/staff/{sid}", json={"name": "최태그", "pin": "8642"}).get_json()["ok"]
    c = cloud_env.test_client()
    assert cloud_req(c, "get", "/staff").status_code == 200
    assert cloud_req(c, "post", "/api/staff/login", json={"pin": "8642", "no": 8}).get_json()["ok"]
    return cloud_env, c


def tag_of(c, code):
    v = cloud_req(c, "get", "/api/staff/nfc").get_json()
    return [t for t in v["tags"] if t["code"] == code][0]


def test_scan_verifies_on_any_network(nfc_staff_phone):
    _, c = nfc_staff_phone
    r = cloud_req(c, "get", "/t/GAME03")
    assert r.status_code == 302 and "scan=GAME03" in r.headers["Location"]
    t = tag_of(c, "GAME03")
    assert t["state"] == "done" and not t["rewrite"]
    assert t["verified_host"] == PUB.split("://")[1] and t["url"] == PUB + "/t/GAME03"


def test_old_run_app_record_counts_but_old_lan_record_needs_rewrite(nfc_staff_phone):
    from app import db
    _, c = nfc_staff_phone
    with db.tx() as x:
        x.execute("UPDATE tags SET verified_at=1, verified_host=? WHERE code='GAME01'", (RUN,))
        x.execute("UPDATE tags SET verified_at=1, verified_host='192.168.0.10:8080' WHERE code='GAME02'")
    assert tag_of(c, "GAME01")["state"] == "done"
    assert tag_of(c, "GAME02")["rewrite"] and tag_of(c, "GAME02")["state"] == "todo"


def test_student_tag_open_from_public_ip(cloud_env):
    c = cloud_env.test_client()
    r = cloud_req(c, "get", "/t/GAME03")
    assert r.status_code == 302 and r.headers["Location"].startswith("/login")


def test_pin_still_required_and_locks(nfc_staff_phone):
    app, _ = nfc_staff_phone
    c = app.test_client()
    assert cloud_req(c, "get", "/api/staff/home").status_code == 401
    codes = [cloud_req(c, "post", "/api/staff/login", json={"pin": "0000", "no": 8}).status_code for _ in range(6)]
    assert codes[0] == 403 and codes[-1] == 429


def test_cloud_texts_do_not_ask_for_academy_wifi(cloud_env):
    a = Browser(cloud_env)
    a.post("/api/admin/login", json={"password": STRONG})
    a.post("/api/admin/settings", json={"wifi_ssid": "Academy_2F", "wifi_password": "pw123456"})
    assert 'data-cloud="on"' in a.get("/login").get_data(as_text=True)
    for path in ("/admin/print/tags", "/admin/print/wifi", "/admin/print/login_cards?all=1"):
        r = a.get(path)
        assert r.status_code == 200 and "학원 Wi-Fi" not in r.get_data(as_text=True) and "Academy_2F" not in r.get_data(as_text=True), path
    from app import help_i18n
    for lg in ("ko", "ru", "zh"):
        txt = json.dumps(help_i18n.resolve(lg, ["wifi_keep", "connection_lost"]), ensure_ascii=False)
        assert "학원 Wi-Fi" not in txt and "Wi-Fi школы" not in txt and "学院" not in txt


def test_local_mode_still_academy_only(env, monkeypatch):
    monkeypatch.delenv("CG_CLOUD", raising=False)
    app, _ = env
    c = app.test_client()
    assert c.get("/staff", environ_base=PUBLIC_IP).status_code == 403
    assert c.get("/staff", environ_base={"REMOTE_ADDR": "192.168.0.7"}).status_code == 200
    assert "data-cloud" not in c.get("/login").get_data(as_text=True)
    from app import help_i18n, netinfo
    assert netinfo.seen_host("192.168.0.10:8080") == "192.168.0.10:8080"
    assert "학원 Wi-Fi" in json.dumps(help_i18n.resolve("ko", ["wifi_keep"]), ensure_ascii=False)
