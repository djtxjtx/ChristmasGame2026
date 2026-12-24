"""v4.4.0 쉬운 관리 모드: 시작 모드·로그인 이동, 전문가 모드 비밀번호 재확인, 설정, 지금 확인할 일, 오늘 현황, 인쇄, 화면 글자 검사."""
import os
import re

from conftest import admin_client

EASY_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "static", "admin", "easy")
BANNED = ["슬롯", "아카이브", "토큰", "멱등", "CSV", "시드", "마이그레이션", "API", "세션", "동기화"]


def login(app, start=True, pw="teacher123"):
    from app import db, security
    if not db.get_setting("admin_pw_hash"):
        db.set_setting("admin_pw_hash", security.hash_secret("teacher123"))
        db.set_setting("admin_pw_ver", 1)
    c = app.test_client()
    body = {"password": pw}
    if start:
        body["start"] = True
    d = c.post("/api/admin/login", json=body).get_json()
    c.environ_base["HTTP_X_CG"] = "1"
    return c, d


def test_defaults_and_start_mode_easy(env):
    app, _ = env
    c, d = login(app)
    assert d["ok"] and d["go"] == "/admin/easy"
    r = c.get("/admin/easy")
    assert r.status_code == 200 and b"easy.js" in r.data
    # 쉬운 모드로 들어온 세션은 전문가 화면을 바로 열 수 없음 → 비밀번호 확인 창으로
    r = c.get("/admin")
    assert r.status_code == 302 and r.headers["Location"].endswith("/admin/easy#expert")
    cfg = c.get("/api/admin/easy/config").get_json()
    assert cfg["start_mode"] == "easy" and cfg["logout_min"] == 120
    assert [t["key"] for t in cfg["tiles"]] == ["students", "coins", "notice", "stations", "market", "status", "missions"]
    assert all(t["visible"] for t in cfg["tiles"]) and len(cfg["quick_notices"]) == 3 and cfg["give_reasons"]


def test_start_mode_expert(env):
    app, _ = env
    adm = admin_client(app)
    assert adm.post("/api/admin/easy/config", json={"start_mode": "expert"}).get_json()["ok"]
    c, d = login(app)
    assert d["go"] == "/admin"
    assert c.get("/admin").status_code == 200


def test_wrong_password_message(env):
    app, _ = env
    login(app)
    c, d = login(app, pw="wrong")
    assert not d["ok"] and d["error"] == "비밀번호가 맞지 않아요. 대문자/한글 입력 상태를 확인해 주세요"


def test_reauth_for_expert_mode(env):
    app, _ = env
    c, _ = login(app)
    d = c.post("/api/admin/reauth", json={"password": "nope"}).get_json()
    assert not d["ok"] and "대문자/한글" in d["error"]
    assert c.get("/admin").status_code == 302
    assert c.post("/api/admin/reauth", json={"password": "teacher123"}).get_json()["ok"]
    assert c.get("/admin").status_code == 200
    from app import db
    assert db.q1("SELECT 1 FROM admin_log WHERE action='expert_mode'")
    # 로그아웃하면 표시도 사라짐
    c.post("/api/admin/logout", json={})
    assert c.get("/api/admin/easy/config").status_code in (401, 403)


def test_reauth_lock_after_5_fails(env):
    app, _ = env
    from app import easy_admin
    easy_admin._reauth_fail.update(count=0, until=0)
    c, _ = login(app)
    for _ in range(5):
        c.post("/api/admin/reauth", json={"password": "x"})
    r = c.post("/api/admin/reauth", json={"password": "teacher123"})
    assert r.status_code == 429
    easy_admin._reauth_fail.update(count=0, until=0)


def test_config_save_validation_and_log(env):
    app, _ = env
    adm = admin_client(app)
    tiles = [{"key": k, "visible": k != "market"} for k in ["status", "coins", "students", "notice", "stations", "market"]]
    d = adm.post("/api/admin/easy/config", json={"tiles": tiles, "quick_notices": ["  간식  ", "", "모여요"], "logout_min": 60,
                                                  "contact_name": "박선생<b>", "contact_phone": "010-1234-5678"}).get_json()
    assert d["ok"]
    assert [t["key"] for t in d["tiles"]][:2] == ["status", "coins"]
    assert {t["key"]: t["visible"] for t in d["tiles"]}["market"] is False
    assert d["quick_notices"] == ["간식", "모여요"] and d["logout_min"] == 60 and d["contact_name"] == "박선생<b>"
    for bad in ({"tiles": [{"key": "status", "visible": False}]}, {"logout_min": 5}, {"logout_min": "abc"}, {"start_mode": "x"}):
        dd = adm.post("/api/admin/easy/config", json=bad).get_json()
        assert not dd["ok"] and dd["error"], bad
    from app import db
    assert db.q1("SELECT 1 FROM admin_log WHERE action='easy_config'")
    # 인쇄: 담당자 이름은 글자로(HTML 해석 없음)
    r = adm.get("/admin/easy/print")
    assert r.status_code == 200
    t = r.data.decode()
    assert "박선생&lt;b&gt;" in t and "010-1234-5678" in t and "1시간 동안" in t


def test_permissions(env):
    app, _ = env
    c = app.test_client()
    c.environ_base["HTTP_X_CG"] = "1"
    assert c.get("/admin/easy").status_code == 302
    for u in ("/api/admin/easy/config", "/api/admin/easy/todo", "/api/admin/easy/status"):
        assert c.get(u).status_code in (401, 403)
    assert c.post("/api/admin/reauth", json={"password": "teacher123"}).status_code in (401, 403)


def test_todo_and_status(env):
    app, _ = env
    adm = admin_client(app)
    s = app.test_client()
    assert s.post("/api/signup", json={"name": "김하늘", "grade": "초3", "pin": "1234"}).get_json()["ok"]
    from app import db
    sid = db.q1("SELECT id FROM students WHERE name='김하늘'")["id"]
    d = adm.post("/api/admin/awards", json={"student_ids": [sid], "coins": 10, "stars": 0, "activity": "칭찬", "request_key": "easytest01"}).get_json()
    assert d["ok"] and str(sid) in d["ledger_ids"]
    st = adm.get("/api/admin/easy/status").get_json()
    assert st["ok"] and st["students"] == 1 and st["coins_given"] == 10 and st["matches_live"] == 0
    td = adm.get("/api/admin/easy/todo").get_json()
    assert td["ok"] and isinstance(td["items"], list) and len(td["items"]) <= 3


def _visible_texts():
    """쉬운 모드 화면 파일에서 사람이 보게 되는 글자(따옴표 안 문자열·HTML 글자)를 모은다."""
    out = []
    for name in ("easy.html", "easy.js", "print.html"):
        with open(os.path.join(EASY_DIR, name), encoding="utf-8") as f:
            src = f.read()
        if name.endswith(".js"):
            src = "\n".join(line for line in src.splitlines() if not line.strip().startswith(("/*", "*", "//")))
            out += re.findall(r"'([^'\\]*(?:\\.[^'\\]*)*)'", src)
        else:
            src = re.sub(r"<style.*?</style>|<script.*?</script>", "", src, flags=re.S)
            out += re.findall(r">([^<]+)<", src)
    return [t for t in out if re.search(r"[가-힣]", t)]


def test_banned_words_not_in_easy_screens():
    texts = _visible_texts()
    assert len(texts) > 50
    for t in texts:
        for w in BANNED:
            assert w not in t, (w, t)


def test_no_innerhtml_and_no_external_urls():
    for name in ("easy.html", "easy.js", "easy.css", "print.html"):
        with open(os.path.join(EASY_DIR, name), encoding="utf-8") as f:
            src = f.read()
        assert "innerHTML" not in src and "http://" not in src and "https://" not in src, name
