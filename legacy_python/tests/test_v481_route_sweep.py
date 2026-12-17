"""v4.8.1 모든 서버 주소에 이상한 값을 넣어도 500(서버 오류)이 나지 않는지.
GET: 주소 칸에 1·글자·큰 수·'..%2F'. POST/PUT/DELETE: 빈 요청·{}·형식이 틀린 값·목록·깨진 JSON.
지우기·초기화·비밀번호 바꾸기·백업 되돌리기 같은 위험한 주소는 뺀다."""
from conftest import admin_client

SKIP = ("/api/admin/logout", "/api/admin/password", "/api/admin/practice/wipe", "/api/admin/restore", "/api/admin/reset")
BODIES = [None, {}, {"id": "x", "name": 5, "pin": [], "amount": "abc", "ids": "1"}, [1, 2], "notjson",
          {"id": 999999, "student_id": 999999, "amount": -5, "name": "", "pin": "1"}]


def _fill(rule, val):
    url = rule.rule
    for a in rule.arguments:
        for conv in ("int:", "path:", "string:", ""):
            url = url.replace("<%s%s>" % (conv, a), val)
    return url


def test_no_500_on_odd_input(env):
    app, _ = env
    app.config["PROPAGATE_EXCEPTIONS"] = False
    app.config["TESTING"] = False
    roles = {"admin": admin_client(app), "anon": app.test_client()}
    bad = []
    for name, c in roles.items():
        for r in app.url_map.iter_rules():
            if r.rule.startswith("/static"):
                continue
            if "GET" in r.methods:
                for val in ("1", "zzz", "999999", "..%2F"):
                    resp = c.get(_fill(r, val), headers={"X-CG": "1"})
                    if resp.status_code >= 500:
                        bad.append((name, "GET", _fill(r, val), resp.status_code))
                    if not r.arguments:
                        break
            m = [x for x in ("POST", "PUT", "DELETE") if x in r.methods]
            if not m or any(r.rule.startswith(s) for s in SKIP):
                continue
            url = _fill(r, "1")
            for b in BODIES:
                if b is None:
                    resp = c.open(url, method=m[0], headers={"X-CG": "1"})
                elif b == "notjson":
                    resp = c.open(url, method=m[0], data="{oops", headers={"X-CG": "1", "Content-Type": "application/json"})
                else:
                    resp = c.open(url, method=m[0], json=b, headers={"X-CG": "1"})
                if resp.status_code >= 500:
                    bad.append((name, m[0], url, str(b)[:30], resp.status_code))
    from app import admin_api
    admin_api._login_fail.update(count=0, until=0)   # 이 시험이 일부러 틀린 로그인을 보내 생긴 잠금을 다음 시험 전에 푼다
    assert not bad, bad[:20]


def test_bad_input_is_400_and_recorded(env, client):
    app, _ = env
    app.config["PROPAGATE_EXCEPTIONS"] = False
    app.config["TESTING"] = False
    r = client.post("/api/signup", json={"name": 5, "pin": [], "grade": {}}, headers={"X-CG": "1"})
    assert r.status_code in (400, 403), r.status_code
    if r.status_code == 400:
        assert "확인" in r.get_json()["error"]
    c = admin_client(app)
    r = c.get("/api/admin/staff/999999/qr.png")
    assert r.status_code == 404
