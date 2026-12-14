"""v4.3.1~v4.3.2 관리자 코인 차감 · 되돌리기 · 코인 조정 기록 · 서버 입력 검사."""
import pytest

from conftest import admin_client


def signup(app, name, coins=60):
    c = app.test_client()
    assert c.post("/api/signup", json={"name": name, "grade": "초3", "pin": "1234"}).get_json()["ok"]
    c.environ_base["HTTP_X_CG"] = "1"
    from app import db
    sid = db.q1("SELECT id FROM students WHERE name=?", (name,))["id"]
    with db.tx() as x:   # 지급은 원장(ledger)으로 — 재계산과 맞도록
        x.execute("INSERT INTO coin_ledger(student_id,delta,kind,ref,activity,created_at) VALUES(?,?,'teacher',?,?,0)",
                  (sid, coins, f"seed:{sid}", "준비"))
        x.execute("UPDATE students SET coins_earned=coins_earned+? WHERE id=?", (coins, sid))
    c.sid = sid
    return c


def st(sid):
    from app import db
    return db.q1("SELECT coins_earned, coins_spent FROM students WHERE id=?", (sid,))


_n = [0]


def rid():
    _n[0] += 1
    return f"req{_n[0]:06d}x"


@pytest.fixture()
def ctx(env):
    app, clock = env
    adm = admin_client(app)
    return app, clock, adm


def ded(adm, sid, amount, kind="deduct", reason="규칙 위반", **kw):
    payload = {"student_id": sid, "amount": amount, "kind": kind, "reason": reason, "request_id": kw.pop("request_id", rid())}
    payload.update(kw)
    return adm.post("/api/admin/coins/deduct", json=payload).get_json()


def test_kind_balance_only_keeps_ranking(ctx):
    app, _, adm = ctx
    a = signup(app, "김하늘")
    signup(app, "이바다", 50)
    d = ded(adm, a.sid, 20)
    assert d["ok"], d
    s = st(a.sid)
    assert s["coins_earned"] == 60 and s["coins_spent"] == 20   # 잔액 40, 랭킹 점수 60 그대로
    rows = app.test_client().get("/api/ranking").get_json()["rows"]
    assert rows[0]["name"] == "김하늘" and rows[0]["coins"] == 60


def test_kind_recover_lowers_ranking_and_rank(ctx):
    app, _, adm = ctx
    a = signup(app, "김하늘")
    signup(app, "이바다", 50)
    d = ded(adm, a.sid, 20, kind="recover", reason="잘못 지급")
    assert d["ok"], d
    s = st(a.sid)
    assert s["coins_earned"] == 40 and s["coins_spent"] == 0
    rows = app.test_client().get("/api/ranking").get_json()["rows"]
    assert rows[0]["name"] == "이바다"


@pytest.mark.parametrize("bad", ["abc", -5, 2.5, "2.5", " ", "", None, 0, True, "1,000원", "-5"])
def test_server_rejects_bad_amounts(ctx, bad):
    app, _, adm = ctx
    a = signup(app, "김하늘")
    d = ded(adm, a.sid, bad)
    assert not d["ok"]
    assert st(a.sid)["coins_spent"] == 0


def test_over_balance_and_missing_reason_rejected(ctx):
    app, _, adm = ctx
    a = signup(app, "김하늘")
    d = ded(adm, a.sid, 61)
    assert not d["ok"] and d["error"] == "현재 60코인까지 차감할 수 있어요."
    d = ded(adm, a.sid, 61, kind="recover")
    assert not d["ok"]
    d = ded(adm, a.sid, 5, reason="  ")
    assert not d["ok"] and "사유" in d["error"]
    d = ded(adm, a.sid, 5, kind="")
    assert not d["ok"]
    assert ded(adm, a.sid, "17")["ok"]   # 숫자 문자열은 허용(화면이 정리해서 보냄)
    assert st(a.sid)["coins_spent"] == 17


def test_idempotent_and_ledger_audit(ctx):
    app, _, adm = ctx
    a = signup(app, "김하늘")
    key = rid()
    assert ded(adm, a.sid, 20, request_id=key)["ok"]
    d2 = ded(adm, a.sid, 20, request_id=key)
    assert d2["ok"] and d2["duplicate"]
    assert st(a.sid)["coins_spent"] == 20
    from app import db
    rows = db.q("SELECT * FROM coin_ledger WHERE kind='deduct'")
    assert len(rows) == 1 and rows[0]["delta"] == -20 and rows[0]["memo"] == "관리자 차감(-20) · 규칙 위반"
    log = db.q("SELECT * FROM admin_log WHERE action='coin_deduct'")
    assert len(log) == 1 and '"amount": 20' in log[0]["detail"] and "규칙 위반" in log[0]["detail"] and "김하늘" in log[0]["detail"]
    led = adm.get(f"/api/admin/students/{a.sid}/ledger").get_json()["ledger"]
    assert led[0]["what"].startswith("관리자 차감") and led[0]["coins"] == -20
    me = a.get("/api/me/ledger").get_json()["ledger"]
    assert me[0]["coins"] == -20


def test_bulk_preview_partial_skip_and_summary(ctx):
    app, _, adm = ctx
    a, b, c = signup(app, "가학생", 60), signup(app, "나학생", 10), signup(app, "다학생", 30)
    items = [{"student_id": a.sid, "amount": 20}, {"student_id": b.sid, "amount": 20}, {"student_id": c.sid, "amount": 25}]
    p = adm.post("/api/admin/coins/deduct/preview", json={"items": items}).get_json()["rows"]
    assert [(r["balance"], r["after"], r["short"]) for r in p] == [(60, 40, False), (10, 0, True), (30, 5, False)]
    # 건너뛰기
    d = adm.post("/api/admin/coins/deduct", json={"items": items, "kind": "deduct", "reason": "규칙 위반", "request_id": rid(),
                                                   "shortage": "skip"}).get_json()
    assert d["ok"] and d["message"] == "성공 2명 / 건너뜀 1명"
    assert st(b.sid)["coins_spent"] == 0
    # 가능한 만큼만
    d = adm.post("/api/admin/coins/deduct", json={"items": [{"student_id": b.sid, "amount": 20}], "kind": "recover", "reason": "잘못 지급",
                                                   "request_id": rid(), "shortage": "partial"}).get_json()
    assert d["ok"] and d["message"] == "성공 1명 / 건너뜀 0명" and d["done"][0]["amount"] == 10 and d["done"][0]["partial"]
    assert st(b.sid)["coins_earned"] == 0
    # 학생별 개별 금액(v4.3.2) + 개별 검사
    p = adm.post("/api/admin/coins/deduct/preview", json={"items": [{"student_id": a.sid, "amount": 7}, {"student_id": c.sid, "amount": "x"}]}).get_json()["rows"]
    assert p[0]["after"] == 33 and p[1]["error"]
    d = adm.post("/api/admin/coins/deduct", json={"items": [{"student_id": a.sid, "amount": 7}, {"student_id": c.sid, "amount": 2.5}],
                                                   "kind": "deduct", "reason": "기타", "request_id": rid(), "shortage": "skip"}).get_json()
    assert not d["ok"]   # 잘못된 금액이 하나라도 있으면 전체 거부(아무것도 차감 안 됨)
    assert st(a.sid)["coins_spent"] == 20


def test_student_notice_on_off_and_reason(ctx):
    app, _, adm = ctx
    a = signup(app, "김하늘")
    assert ded(adm, a.sid, 20)["ok"]
    items = a.get("/api/notices").get_json()["items"]
    assert items[0]["text"] == "🪙 코인 20개가 차감됐어요 (사유: 규칙 위반) · 남은 코인 40"
    assert ded(adm, a.sid, 5, show_reason=False)["ok"]
    items = a.get("/api/notices").get_json()["items"]
    assert items[0]["text"] == "🪙 코인 5개가 차감됐어요 · 남은 코인 35"
    assert ded(adm, a.sid, 5, notify=False)["ok"]
    items = a.get("/api/notices").get_json()["items"]
    assert len([i for i in items if i["kind"] == "deduct"]) == 2


def test_undo_within_30min_once_and_restores_ranking(ctx):
    app, clock, adm = ctx
    a = signup(app, "김하늘")
    d = ded(adm, a.sid, 20, kind="recover", reason="잘못 지급")
    lid = d["done"][0]["ledger_id"]
    assert st(a.sid)["coins_earned"] == 40
    r = adm.post(f"/api/admin/coins/deduct/{lid}/undo", json={}).get_json()
    assert r["ok"], r
    assert st(a.sid)["coins_earned"] == 60
    r = adm.post(f"/api/admin/coins/deduct/{lid}/undo", json={}).get_json()
    assert not r["ok"] and "이미" in r["error"]
    from app import db
    assert db.q1("SELECT COUNT(*) AS n FROM coin_ledger WHERE kind='recover_undo'")["n"] == 1
    assert db.q1("SELECT COUNT(*) AS n FROM admin_log WHERE action='coin_deduct_undo'")["n"] == 1
    # 잔액만 차감 되돌리기: coins_spent 복구
    d = ded(adm, a.sid, 10)
    lid2 = d["done"][0]["ledger_id"]
    assert adm.post(f"/api/admin/coins/deduct/{lid2}/undo", json={}).get_json()["ok"]
    assert st(a.sid)["coins_spent"] == 0
    # 30분 지나면 불가
    d = ded(adm, a.sid, 10)
    lid3 = d["done"][0]["ledger_id"]
    clock.advance(1801)
    r = adm.post(f"/api/admin/coins/deduct/{lid3}/undo", json={}).get_json()
    assert not r["ok"] and "30분" in r["error"]


def test_adjustments_list_search_csv_and_dashboard(ctx):
    app, _, adm = ctx
    a, b = signup(app, "김하늘"), signup(app, "이바다")
    ded(adm, a.sid, 20)
    ded(adm, b.sid, 5, kind="recover", reason="잘못 지급")
    d = adm.get("/api/admin/coins/adjustments?q=하늘").get_json()
    assert d["ok"] and all(r["name"] == "김하늘" for r in d["rows"]) and any(r["kind"] == "deduct" for r in d["rows"])
    d = adm.get("/api/admin/coins/adjustments?kind=recover").get_json()
    assert [r["name"] for r in d["rows"]] == ["이바다"]
    r = adm.get("/api/admin/coins/adjustments.csv")
    assert r.status_code == 200 and "김하늘" in r.get_data(as_text=True) and "잔액만 차감" in r.get_data(as_text=True)
    dash = adm.get("/api/admin/dashboard").get_json()
    assert dash["deduct_today"] == {"count": 2, "sum": 25}


def test_quick_reasons_setting(ctx):
    app, _, adm = ctx
    d = adm.get("/api/admin/coins/deduct/config").get_json()
    assert d["reasons"] == ["잘못 지급", "규칙 위반", "직접 상품 지급", "기타"]
    d = adm.post("/api/admin/coins/deduct/reasons", json={"reasons": ["떠들기", "<b>x</b>"]}).get_json()
    assert d["ok"] and d["reasons"] == ["떠들기", "<b>x</b>"]


def test_permission_403_outside_admin(ctx):
    app, _, adm = ctx
    a = signup(app, "김하늘")
    payload = {"student_id": a.sid, "amount": 5, "kind": "deduct", "reason": "기타", "request_id": rid()}
    # 학생
    assert a.post("/api/admin/coins/deduct", json=payload).status_code in (401, 403)
    # 키오스크·마켓 관리 화면·선생님 호출판 쿠키(관리자 로그인 없음) → 403
    for ck in ("xmas_kiosk", "xmas_market", "xmas_teacher"):
        c = app.test_client()
        c.set_cookie(ck, "x")
        r = c.post("/api/admin/coins/deduct", json=payload, headers={"X-CG": "1"})
        assert r.status_code == 403, ck
    # 관리자 로그인이 있어도 산타 마켓 관리 화면·키오스크·호출판에서 온 요청이면 403
    for ref in ("/santa-market", "/kiosk", "/teacher"):
        r = adm.post("/api/admin/coins/deduct", json=payload, headers={"Referer": "http://127.0.0.1:8080" + ref})
        assert r.status_code == 403, ref
    assert st(a.sid)["coins_spent"] == 0
    r = adm.post("/api/admin/coins/deduct", json=payload, headers={"Referer": "http://127.0.0.1:8080/admin"})
    assert r.status_code == 200 and r.get_json()["ok"]
