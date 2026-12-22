"""v4.8.1 안정화 — 오류 기록·쉬운 말 오류 화면·화면 공통 설정(viewport) 검사."""
import glob
import io
import os
import re

from conftest import admin_client

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
VIEWPORT = '<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">'


def test_every_page_has_same_viewport_without_zoom_block():
    files = glob.glob(os.path.join(ROOT, "static", "**", "*.html"), recursive=True)
    assert files
    for f in files:
        s = open(f, encoding="utf-8").read()
        if "<html" not in s:
            continue
        assert VIEWPORT in s, f
        assert "user-scalable" not in s and "maximum-scale" not in s, f


def test_admin_login_box_fits_narrow_screen():
    """아이폰 사파리 왼쪽 잘림(v4.8.1 0번): 상자 폭이 화면 안으로, 가운데 정렬은 safe center, 입력칸 글자 16px 이상."""
    s = open(os.path.join(ROOT, "static", "admin", "admin_login.html"), encoding="utf-8").read()
    assert "width:min(420px, 100% - 32px)" in s and "box-sizing:border-box" in s
    assert "justify-content:safe center" in s
    assert "min-width:0" in s
    for m in re.finditer(r"input\[type=(?:password|text)\][^{]*\{[^}]*font-size:(\d+)px", s):
        assert int(m.group(1)) >= 16
    px = open(os.path.join(ROOT, "static", "common", "pixel", "admin_pixel.css"), encoding="utf-8").read()
    assert "min(560px, 92%)" not in px


def test_pages_load_error_script_first(client):
    for url in ["/login", "/admin", "/staff", "/ranking"]:
        html = client.get(url).get_data(as_text=True)
        assert '<head><script src="/static/common/errlog.js' in html, url


def test_client_error_is_recorded_without_name_or_query(env):
    app, _ = env
    st = app.test_client()
    assert st.post("/api/signup", json={"name": "김하늘", "grade": "초1", "pin": "1111"}).get_json()["ok"]
    ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 Version/18.1 Mobile/15E148 Safari/604.1"
    # X-CG 머리글 없으면 거부
    assert st.post("/api/client-error", json={"message": "x"}).status_code == 403
    for _ in range(3):
        r = st.post("/api/client-error", json={"page": "/play/g1?token=SECRET#x", "message": "TypeError: a is undefined",
                                               "detail": "/static/x.js:1:2"}, headers={"X-CG": "1", "User-Agent": ua})
        assert r.get_json()["ok"]
    from app import errlog
    rows = errlog.recent()
    assert len(rows) == 3
    r0 = rows[0]
    assert r0["page"] == "/play/g1" and r0["device"] == "아이폰" and r0["browser"] == "사파리"
    assert r0["who"].startswith("학생 번호 ") and "김하늘" not in str(rows)
    g = errlog.groups()
    assert len(g) == 1 and g[0]["count"] == 3
    # 관리자만 볼 수 있다
    assert st.get("/api/admin/errors").status_code in (401, 403)
    adm = admin_client(app)
    d = adm.get("/api/admin/errors").get_json()
    assert d["ok"] and d["total"] == 3 and d["groups"][0]["count"] == 3
    x = adm.get("/api/admin/errors.xlsx")
    assert x.status_code == 200
    from openpyxl import load_workbook
    wb = load_workbook(io.BytesIO(x.data))
    assert wb.sheetnames == ["오류 목록", "같은 오류 묶음"]
    assert wb["오류 목록"].max_row == 4 and "김하늘" not in str([c.value for row in wb["오류 목록"] for c in row])


def test_client_error_rate_limit(env):
    app, _ = env
    c = app.test_client()
    from app import errlog
    errlog._rate.clear()
    for i in range(errlog.RATE_PER_MIN + 5):
        c.post("/api/client-error", json={"page": "/", "message": "e%d" % i}, headers={"X-CG": "1"})
    assert errlog.total() == errlog.RATE_PER_MIN
    errlog._rate.clear()


def test_friendly_404_and_500(env):
    app, _ = env

    @app.route("/__boom")
    def _boom():
        raise RuntimeError("boom detail")

    @app.route("/api/__boom")
    def _api_boom():
        raise RuntimeError("api boom")
    app.config["TESTING"] = False
    app.config["PROPAGATE_EXCEPTIONS"] = False
    c = app.test_client()
    r = c.get("/no-such-page")
    assert r.status_code == 404
    t = r.get_data(as_text=True)
    assert "찾을 수 없는 화면이에요" in t and "Not Found" not in t
    j = c.get("/api/no-such").get_json()
    assert j["ok"] is False and "찾을 수 없어요" in j["error"]
    r = c.get("/__boom")
    assert r.status_code == 500
    t = r.get_data(as_text=True)
    assert "잠시 문제가 생겼어요" in t and "boom detail" not in t and "RuntimeError" not in t and "Internal Server Error" not in t and "다시 하기" in t
    j = c.get("/api/__boom").get_json()
    assert j == {"ok": False, "error": "잠시 문제가 생겼어요. 다시 해 주세요."}
    from app import errlog
    msgs = [x["message"] for x in errlog.recent()]
    assert "RuntimeError: boom detail" in msgs and "RuntimeError: api boom" in msgs
    assert all(x["kind"] == "server" for x in errlog.recent())


def test_error_table_is_capped(env, monkeypatch):
    from app import errlog
    monkeypatch.setattr(errlog, "MAX_ROWS", 5)
    for i in range(8):
        errlog.record("js", "/", "", "", "m%d" % i)
    assert errlog.total() == 5
    assert [x["message"] for x in errlog.recent()][0] == "m7"
