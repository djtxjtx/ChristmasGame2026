"""v3.5 명단 일괄 등록 · 로그인 카드 · 바로 로그인 QR · 입장 안내 포스터 · 현장 회원가입 스위치 · Wi-Fi 비밀번호 비노출."""
import base64
import csv
import io
import os
import re

import pytest

from conftest import admin_client

WIFI_PW = "Xmas-Secret-Pw42"


def signup(app, name="김산타", grade="초3", pin="1234"):
    c = app.test_client()
    r = c.post("/api/signup", json={"name": name, "grade": grade, "pin": pin})
    assert r.get_json()["ok"], r.get_json()
    return c


def upload(adm, data, filename):
    return adm.post("/api/admin/roster/preview", data={"file": (io.BytesIO(data), filename)},
                    content_type="multipart/form-data").get_json()


def csv_data(rows, enc="utf-8-sig", header=True):
    out = io.StringIO()
    w = csv.writer(out)
    if header:
        w.writerow(["이름", "학년", "비밀번호(선택)"])
    for r in rows:
        w.writerow(r)
    return out.getvalue().encode(enc)


def by_name(rows):
    out = {}
    for r in rows:
        out.setdefault(r["name"], []).append(r)
    return out


def decode_qr_png(png):
    cv2 = pytest.importorskip("cv2")
    import numpy as np
    img = cv2.imdecode(np.frombuffer(png, np.uint8), cv2.IMREAD_COLOR)
    text, _pts, _ = cv2.QRCodeDetector().detectAndDecode(img)
    return text


def data_uris(html_text, cls):
    return [base64.b64decode(m) for m in re.findall(r'<img class="qr ' + cls + r'" src="data:image/png;base64,([A-Za-z0-9+/=]+)"', html_text)]


def register(adm, rows):
    d = adm.post("/api/admin/roster/register", json={"rows": rows}).get_json()
    assert d["ok"], d
    return d


def result_csv(adm, rid):
    r = adm.get(f"/api/admin/roster/result/{rid}.csv")
    assert r.status_code == 200
    text = r.data.decode("utf-8-sig")
    rows = list(csv.reader(io.StringIO(text)))
    assert rows[0] == ["이름", "학년", "비밀번호", "결과", "메모"]
    return {r[0]: r for r in rows[1:]}


def token_of(name):
    from app import db
    return db.q1("SELECT login_token FROM students WHERE name=?", (name,))["login_token"]


# ---------------------------------------------------------------- 자동 비밀번호
def test_auto_pin_never_easy():
    from app import roster
    easy = ["0000", "1111", "2222", "9999", "1234", "2345", "6789", "4321", "9876", "0123", "7890", "3210",
            "1212", "4545", "1122", "1221", "1112", "0001", "2580", "1004"]
    for p in easy:
        assert roster.is_easy_pin(p), p
    for p in ("1985", "2013", "5823", "4071"):
        assert not roster.is_easy_pin(p), p
    seen = set()
    for _ in range(5000):
        p = roster.generate_pin()
        assert re.fullmatch(r"[0-9]{4}", p) and not roster.is_easy_pin(p), p
        seen.add(p)
    assert len(seen) > 2500   # 충분히 무작위


# ---------------------------------------------------------------- 업로드·검증(미리보기)
def test_upload_validation_csv_utf8_bom(env):
    app, _ = env
    adm = admin_client(app)
    signup(app, "김산타", "초3", "1234")
    data = csv_data([["김산타", "초5", "9999"],          # 이미 등록 → 건너뜀
                     ["박루돌", "초9", ""],               # 학년 오류
                     ["A", "초1", ""],                    # 이름 오류
                     ["이눈사람", "중1", "12ab"],          # 비밀번호 오류
                     ["최트리", "고2", ""],               # 정상(자동 비밀번호)
                     ["정별빛", "초등 3학년", "5823"],     # 학년 표기 정리 → 초3
                     ["한겨울", "중2", ""], ["한겨울", "중3", ""],   # 파일 안 중복
                     ["", "", ""]])                        # 빈 줄 무시
    d = upload(adm, data, "명단.csv")
    assert d["ok"], d
    rows = by_name(d["rows"])
    assert rows["김산타"][0]["status"] == "skip" and "건너뜀" in rows["김산타"][0]["message"]
    assert rows["박루돌"][0]["status"] == "error" and "grade" in rows["박루돌"][0]["errors"]
    assert rows["A"][0]["status"] == "error" and "name" in rows["A"][0]["errors"]
    assert rows["이눈사람"][0]["status"] == "error" and "pin" in rows["이눈사람"][0]["errors"]
    assert rows["최트리"][0]["status"] == "ok"
    assert rows["정별빛"][0]["status"] == "ok" and rows["정별빛"][0]["grade"] == "초3"
    assert [r["status"] for r in rows["한겨울"]] == ["error", "error"]
    assert "name" in rows["한겨울"][0]["errors"]
    assert d["summary"] == {"ok": 2, "skip": 1, "error": 5}
    # 미리보기는 등록하지 않는다
    assert len(adm.get("/api/admin/students").get_json()["students"]) == 1


def test_upload_cp949_csv_and_xlsx(env):
    app, _ = env
    adm = admin_client(app)
    d = upload(adm, csv_data([["홍길동", "중2", "0420"]], enc="cp949"), "roster.csv")
    assert d["ok"] and d["rows"][0]["name"] == "홍길동" and d["rows"][0]["status"] == "ok" and d["rows"][0]["pin"] == "0420"
    d = upload(adm, csv_data([["홍길동", "중2", ""]], enc="utf-8", header=False), "roster.csv")   # 머리글 없음 + BOM 없음
    assert d["ok"] and d["rows"][0]["grade"] == "중2"
    import openpyxl
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.append(["이름", "학년", "비밀번호(선택)"])
    ws.append(["엑셀학생", "고1", 5823])           # 숫자 칸 → "5823"
    ws.append(["엑셀둘", "초2", None])
    buf = io.BytesIO()
    wb.save(buf)
    d = upload(adm, buf.getvalue(), "roster.xlsx")
    assert d["ok"], d
    assert [(r["name"], r["grade"], r["pin"], r["status"]) for r in d["rows"]] == [("엑셀학생", "고1", "5823", "ok"), ("엑셀둘", "초2", "", "ok")]
    assert not upload(adm, b"\x89PNG....", "x.png")["ok"]
    assert not upload(adm, b"", "empty.csv")["ok"]


def test_templates_download(env):
    app, _ = env
    adm = admin_client(app)
    r = adm.get("/api/admin/roster/template.csv")
    assert r.status_code == 200 and r.data.startswith("﻿".encode()) and "이름,학년,비밀번호(선택)" in r.data.decode("utf-8-sig")
    r = adm.get("/api/admin/roster/template.xlsx")
    assert r.status_code == 200
    import openpyxl
    ws = openpyxl.load_workbook(io.BytesIO(r.data)).active
    assert [c.value for c in ws[1]] == ["이름", "학년", "비밀번호(선택)"]
    assert ws["C2"].number_format == "@"      # 비밀번호 칸은 텍스트(0으로 시작해도 유지)
    # 학생·비로그인은 접근 불가
    assert app.test_client().get("/api/admin/roster/template.csv").status_code == 401


# ---------------------------------------------------------------- 등록
def test_register_inline_fix_then_register_and_login(env):
    app, _ = env
    adm = admin_client(app)
    signup(app, "김산타", "초3", "1234")
    d = upload(adm, csv_data([["김산타", "고3", "5555"], ["박루돌", "초9", ""], ["최트리", "고2", ""], ["정별빛", "초3", "5823"]]), "a.csv")
    rows = [{"name": r["name"], "grade": r["grade"], "pin": r["pin"]} for r in d["rows"]]
    rows[1]["grade"] = "초4"                            # 빨간 줄 인라인 수정 → 다시 검사
    v = adm.post("/api/admin/roster/validate", json={"rows": rows}).get_json()
    assert v["ok"] and v["summary"] == {"ok": 3, "skip": 1, "error": 0}
    rows.append({"name": "잘못", "grade": "", "pin": ""})   # 오류 줄은 등록하지 않음
    res = register(adm, rows)
    assert res["counts"] == {"registered": 3, "skipped": 1, "errors": 1}
    assert res["message"] == "등록 3명 / 건너뜀 1명 / 오류 1명"
    assert all("pin" not in r for r in res["rows"])            # 응답에는 비밀번호 없음
    out = result_csv(adm, res["result_id"])
    assert out["정별빛"][2] == "5823" and out["정별빛"][3] == "등록"
    assert out["김산타"][3] == "건너뜀" and out["김산타"][2] == ""
    assert out["잘못"][3] == "오류"
    auto = out["박루돌"][2]
    from app import db, roster, security
    assert re.fullmatch(r"[0-9]{4}", auto) and not roster.is_easy_pin(auto)
    # 회원가입과 똑같은 저장 방식(해시 + 암호화)
    st = db.q1("SELECT * FROM students WHERE name='박루돌'")
    assert st["pin_hash"].startswith("pbkdf2$120000$") and security.check_secret(auto, st["pin_hash"])
    assert security.dec_pin(st["pin_enc"]) == auto and st["grade"] == "초4"
    assert len(st["login_token"]) >= 22
    # 이름·비밀번호 로그인
    c = app.test_client()
    assert c.post("/api/login", json={"name": "박루돌", "pin": auto}).get_json()["ok"]
    # 기존 학생은 덮어쓰지 않음(학년·비밀번호 그대로)
    k = db.q1("SELECT * FROM students WHERE name='김산타'")
    assert k["grade"] == "초3" and security.check_secret("1234", k["pin_hash"])
    # 엑셀 결과 파일
    import openpyxl
    r = adm.get(f"/api/admin/roster/result/{res['result_id']}.xlsx")
    ws = openpyxl.load_workbook(io.BytesIO(r.data)).active
    vals = {row[0]: row for row in ws.iter_rows(min_row=2, values_only=True)}
    assert vals["정별빛"][2] == "5823" and vals["정별빛"][3] == "등록"
    # 결과 파일(비밀번호 포함)은 서버 컴퓨터 전용
    adm.environ_base["REMOTE_ADDR"] = "192.168.0.50"
    assert adm.get(f"/api/admin/roster/result/{res['result_id']}.csv").status_code == 403


def test_register_is_atomic(env, monkeypatch):
    app, _ = env
    adm = admin_client(app)
    from app import roster, security
    real = security.enc_pin
    calls = {"n": 0}

    def flaky(pin):
        calls["n"] += 1
        if calls["n"] == 3:
            raise RuntimeError("disk error")
        return real(pin)
    monkeypatch.setattr(roster.security, "enc_pin", flaky)
    rows = [{"name": n, "grade": "초1", "pin": ""} for n in ("가나다", "라마바", "사아자", "차카타")]
    with pytest.raises(RuntimeError):
        adm.post("/api/admin/roster/register", json={"rows": rows})
    assert adm.get("/api/admin/students").get_json()["students"] == []   # 하나도 등록되지 않음


# ---------------------------------------------------------------- 바로 로그인 QR
def test_login_link_reissue_and_disable(env):
    app, _ = env
    adm = admin_client(app)
    register(adm, [{"name": "카드학생", "grade": "초2", "pin": "4826"}])
    tok = token_of("카드학생")
    phone = app.test_client()
    r = phone.get("/l/" + tok)
    assert r.status_code == 302 and r.headers["Location"].endswith("/map")
    me = phone.get("/api/me/status").get_json()
    assert me["ok"] and me["me"]["name"] == "카드학생"
    # 잘못된 토큰: 항상 같은 일반 안내, 로그인 안 됨
    other = app.test_client()
    for bad in ("x", "A" * 24, tok[:-1] + ("A" if tok[-1] != "A" else "B"), "<script>"):
        r = other.get("/l/" + bad)
        assert r.status_code == 404 and "로그인 카드를 확인할 수 없어요" in r.get_data(as_text=True)
    assert other.get("/api/me/status").status_code == 401
    # 다시 발급 → 예전 카드 무효 + 기존 로그인 해제
    sid = [s for s in adm.get("/api/admin/students").get_json()["students"] if s["name"] == "카드학생"][0]["id"]
    assert adm.post(f"/api/admin/students/{sid}/login_card/reissue").get_json()["ok"]
    new = token_of("카드학생")
    assert new != tok
    assert phone.get("/api/me/status").status_code == 401
    assert app.test_client().get("/l/" + tok).status_code == 404
    p2 = app.test_client()
    assert p2.get("/l/" + new).status_code == 302 and p2.get("/api/me/status").get_json()["ok"]
    # 로그인 QR 끄기 → 안내만, 로그인 안 됨
    assert adm.post("/api/admin/settings", json={"login_qr_enabled": False}).get_json()["ok"]
    assert adm.get("/api/admin/settings").get_json()["settings"]["login_qr_enabled"] is False
    p3 = app.test_client()
    r = p3.get("/l/" + new)
    assert r.status_code == 200 and "로그인 QR 을 지금은 쓸 수 없어요" in r.get_data(as_text=True)
    assert p3.get("/api/me/status").status_code == 401
    assert adm.post("/api/admin/settings", json={"login_qr_enabled": True}).get_json()["ok"]
    assert app.test_client().get("/l/" + new).status_code == 302
    # 사용 중지 학생은 카드로도 로그인 불가
    adm.post(f"/api/admin/students/{sid}", json={"disabled": True})
    assert app.test_client().get("/l/" + new).status_code == 404


def test_login_link_bruteforce_guard(env):
    app, _ = env
    from app import roster
    roster._fails.clear()
    c = app.test_client()
    for _ in range(roster.FAIL_LIMIT):
        assert c.get("/l/" + "B" * 24).status_code == 404
    assert c.get("/l/" + "B" * 24).status_code == 429
    roster._fails.clear()


# ---------------------------------------------------------------- 현장 회원가입 스위치
def test_onsite_signup_switch(env):
    app, _ = env
    adm = admin_client(app)
    c = app.test_client()
    r = c.get("/t/JOIN")
    assert r.status_code == 302 and r.headers["Location"].endswith("/join")
    assert adm.post("/api/admin/settings", json={"allow_signup": False}).get_json()["ok"]
    for url in ("/t/JOIN", "/join"):
        r = c.get(url)
        assert r.status_code == 200 and "선생님께 로그인 카드를 받으세요" in r.get_data(as_text=True), url
    d = c.post("/api/signup", json={"name": "늦은학생", "grade": "초3", "pin": "4826"}).get_json()
    assert not d["ok"] and "로그인 카드" in d["error"]
    # 명단 등록·카드 로그인은 계속 가능
    register(adm, [{"name": "명단학생", "grade": "초3", "pin": ""}])
    assert c.get("/l/" + token_of("명단학생")).status_code == 302
    assert c.get("/t/JOIN").headers["Location"].endswith("/map?joined=1")   # 로그인된 학생
    assert adm.post("/api/admin/settings", json={"allow_signup": True}).get_json()["ok"]
    assert app.test_client().get("/join").status_code == 200


# ---------------------------------------------------------------- 인쇄물
def setup_wifi(adm, ssid="학원;2F<b>", pw='p:a"ss,1' + WIFI_PW):
    assert adm.post("/api/admin/settings", json={"wifi_ssid": ssid, "wifi_password": pw, "wifi_security": "WPA"}).get_json()["ok"]


def test_login_cards_print(env):
    app, _ = env
    adm = admin_client(app)
    from app import db, netinfo
    db.set_setting("event_name", "<b>성탄</b> 행사")
    names = ["가온", "나래", "다솜", "라온", "마루", "바다", "사랑", "아라", "자람", "차오"]
    register(adm, [{"name": n + "이", "grade": "초" + str(i % 6 + 1), "pin": "" if i % 2 else str(4826 + i)} for i, n in enumerate(names)])
    signup(app, "현장가입", "중1", "7351")               # 토큰 없는 학생 → 인쇄 시 생성
    # Wi-Fi 없음: 로그인 QR 만
    page = adm.get("/admin/print/login_cards?ids=all").get_data(as_text=True)
    assert page.count('<section class="page">') == 2 and page.count('class="lc"') == 11
    first = page.split('<section class="page">')[1]
    assert first.count('class="lc"') == 8
    assert "wifi-qr" not in page and page.count('class="qr login-qr"') == 11
    assert "&lt;b&gt;성탄&lt;/b&gt;" in page and "<b>성탄</b>" not in page
    # Wi-Fi 설정 후 → 카드에 Wi-Fi QR + 단계 그림
    setup_wifi(adm)
    ids = [s["id"] for s in adm.get("/api/admin/students").get_json()["students"]]
    page = adm.get("/admin/print/login_cards?ids=" + ",".join(map(str, ids[:3]))).get_data(as_text=True)
    assert page.count('class="lc"') == 3 and page.count('class="qr wifi-qr"') == 3 and page.count('class="qr login-qr"') == 3
    assert "1. Wi-Fi QR 찍기" in page and "2. 로그인 QR 찍기" in page
    assert "가온이" in page and "초1" in page and "4826" in page
    assert "학원;2F&lt;b&gt;" in page and "학원;2F<b>" not in page
    # QR 해독: 로그인 QR = /l/<토큰>, Wi-Fi QR = 이스케이프된 WIFI: 문자열
    logins = data_uris(page, "login-qr")
    assert decode_qr_png(logins[0]) == netinfo.base_url() + "/l/" + token_of("가온이")
    wifis = data_uris(page, "wifi-qr")
    assert decode_qr_png(wifis[0]) == 'WIFI:T:WPA;S:학원\\;2F<b>;P:p\\:a\\"ss\\,1' + WIFI_PW + ';;'
    assert token_of("현장가입")   # 인쇄하면서 토큰이 생김
    # 서버 컴퓨터 전용, 관리자 전용
    assert app.test_client().get("/admin/print/login_cards?ids=all").status_code == 302
    adm.environ_base["REMOTE_ADDR"] = "192.168.0.50"
    assert adm.get("/admin/print/login_cards?ids=all").status_code == 403


def test_login_card_promo_follows_print_slot(env):
    app, _ = env
    adm = admin_client(app)
    from app import db, roster
    register(adm, [{"name": "홍보확인", "grade": "초1", "pin": ""}])
    db.set_setting("promo_default_mode", "celebrate")
    db.set_setting("celebrate_text", "축하<문구>")
    with db.tx() as c:
        c.execute("UPDATE promo_slots SET enabled=1 WHERE key='print_card'")
    slot = __import__("app.promo", fromlist=["x"]).resolve_slots(["print_card"], variant="p", count_stats=False)["print_card"]
    page = adm.get("/admin/print/login_cards?ids=all").get_data(as_text=True)
    if slot.get("mode") != "hidden":
        assert 'class="promo"' in page and "축하<문구>" not in page
    with db.tx() as c:
        c.execute("UPDATE promo_slots SET enabled=0 WHERE key='print_card'")
    page = adm.get("/admin/print/login_cards?ids=all").get_data(as_text=True)
    assert 'class="promo"' not in page
    assert roster.CARDS_PER_PAGE == 8


def test_entrance_poster_and_join_card(env):
    app, _ = env
    adm = admin_client(app)
    from app import netinfo
    assert "Wi-Fi 이름·비밀번호를 먼저" in adm.get("/admin/print/wifi").get_data(as_text=True)
    setup_wifi(adm)
    page = adm.get("/admin/print/wifi").get_data(as_text=True)
    assert "입장 안내 포스터" in page and "모바일 데이터" in page
    for s in ('class="step s1"', 'class="step s2"', 'class="step s3"', "Wi-Fi QR 찍기", "게임 시작 QR", "연결 유지", "인터넷 없음"):
        assert s in page, s
    assert "학원;2F&lt;b&gt;" in page and "학원;2F<b>" not in page
    qrs = re.findall(r'<img class="qr" src="data:image/png;base64,([A-Za-z0-9+/=]+)"', page)
    assert len(qrs) == 2
    assert decode_qr_png(base64.b64decode(qrs[0])).startswith("WIFI:T:WPA;S:학원\\;2F<b>;")
    assert decode_qr_png(base64.b64decode(qrs[1])) == netinfo.base_url() + "/t/JOIN"
    # 현장 회원가입 끔 → 2단계는 로그인 카드 안내(가입 QR 없음)
    adm.post("/api/admin/settings", json={"allow_signup": False})
    page = adm.get("/admin/print/wifi").get_data(as_text=True)
    assert len(re.findall(r'<img class="qr"', page)) == 1 and "로그인 카드" in page
    # 회원가입(JOIN) 안내 카드에 Wi-Fi QR
    tags = adm.get("/admin/print/tags?codes=JOIN").get_data(as_text=True)
    assert 'class="jw"' in tags and "/api/admin/wifi_qr.png" in tags
    assert app.test_client().get("/admin/print/wifi").status_code == 302


# ---------------------------------------------------------------- Wi-Fi 비밀번호는 학생 화면·API 에 없음
def test_student_surfaces_never_contain_wifi_password(env):
    app, _ = env
    adm = admin_client(app)
    setup_wifi(adm, ssid="AcademyWiFi", pw=WIFI_PW)
    adm.post("/api/admin/settings", json={"mode": "free"})
    register(adm, [{"name": "누설검사", "grade": "초3", "pin": "4826"}])
    tok = token_of("누설검사")
    st = app.test_client()
    assert st.get("/l/" + tok).status_code == 302
    anon = app.test_client()
    from app import config, db
    game = db.q1("SELECT id FROM games WHERE active=1 AND archived=0 ORDER BY sort_order LIMIT 1")
    tag = db.q1("SELECT code FROM tags WHERE kind='GAME' LIMIT 1")
    slots = ",".join(r["key"] for r in db.q("SELECT key FROM promo_slots"))
    samples = {"code": [tag["code"] if tag else "JOIN", "JOIN", "SHOP"], "game_id": [game["id"] if game else "g_sample"],
               "token": [tok]}
    urls = set()
    for rule in app.url_map.iter_rules():
        p = rule.rule
        if "GET" not in rule.methods or p.startswith("/api/admin") or p.startswith("/admin") or p.startswith("/static") \
                or p.startswith("/media") or p.startswith("/games/"):
            continue
        if not rule.arguments:
            urls.add(p)
            continue
        if not rule.arguments <= set(samples):
            continue
        for arg in rule.arguments:
            for v in samples[arg]:
                urls.add(re.sub(r"<(?:[a-z]+:)?" + arg + ">", v, p))
    urls.add("/api/promo?slots=" + slots)
    urls.add("/api/ranking?board=1")
    for root, _dirs, files in os.walk(os.path.join(config.STATIC_DIR, "student")):
        for f in files:
            urls.add("/static/" + os.path.relpath(os.path.join(root, f), config.STATIC_DIR).replace(os.sep, "/"))
    assert len(urls) > 20
    assert any(u.startswith("/api/map") for u in urls) and "/api/config" in urls
    checked = 0
    for u in sorted(urls):
        for cl in (st, anon):
            r = cl.get(u)
            body = r.get_data()
            assert WIFI_PW.encode() not in body, (u, r.status_code)
            checked += 1
    assert checked > 40
    # Wi-Fi QR·정보·인쇄는 관리자 전용
    for u in ("/api/admin/wifi_qr.png", "/api/admin/wifi_info", "/api/admin/roster/status"):
        assert st.get(u).status_code == 401, u
    for u in ("/admin/print/wifi", "/admin/print/login_cards?ids=all", "/admin/print/tags"):
        r = st.get(u)
        assert r.status_code == 302 and WIFI_PW.encode() not in r.get_data(), u
