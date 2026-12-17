"""v4.8.1 전체 흐름 시험(처음부터 끝까지, 리허설 모드) — 서버 API 로 한 번에 돈다.

1 관리자 로그인 → 담당자 8명 등록 → 리허설 시작
2 학생 10명 가입·로그인(초1·초4·중2·고3 포함)
3 태그로 미니게임 3개 → 별·포인트
4 보드게임 2개: 참가 → 줄 서기 → 차례 알림 → 경기 시작 → 끝났어요 → 담당자 휴대폰 결과 입력(승 30 / 패 20) → 정리 끝 → 다음 차례
5 산타 출동 2배 중 미니게임 1회
6 산타 마켓 담당: 학생 검색 → 포인트 주기 → 빼기 → 부족 안내 → 되돌리기
7 관리자 포인트 빼기
8 공지 → 학생 알림(10초 설정) → 랭킹판에는 공지 없음
9 랭킹 확인 → 리허설 끝 → 연습 기록 지우기 → 실제 데이터 그대로

화면(버튼·글자) 확인은 tests/ui_v481_mobile_audit_test.py 와 기존 UI 시험이 맡는다. 실제 휴대폰·NFC 태그는 미검증.
"""
import json
import os
import uuid

from conftest import admin_client
from test_v450_rehearsal import practice_rows, real_snapshot

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PW = "teacher123"
STAFF = {1: ("김마켓", "3030"), 2: ("이볼링", "2121"), 3: ("박원숭", "3131"), 4: ("박다트", "4821"),
         5: ("정바잡", "5151"), 6: ("한엉덩", "6161"), 7: ("최테이블", "2468"), 8: ("윤엔에프", "8181")}
GRADES = ["초1", "초2", "초3", "초4", "초5", "초6", "중1", "중2", "고1", "고3"]
NAMES = ["가하늘", "나도윤", "다서준", "라하준", "마유나", "바민호", "사지우", "아서연", "자은우", "차예린"]


def manifest(module):
    return json.load(open(os.path.join(ROOT, "games", module, "manifest.json"), encoding="utf-8"))


def safe_result(gid, settings):
    """manifest 검증 규칙(그 판의 설정으로 계산) 안에서 별 2개 기준 점수와 걸린 시간."""
    from app import db, games_registry
    mf = manifest(db.q1("SELECT module FROM games WHERE id=?", (gid,))["module"])
    v = mf["validation"]
    min_d = games_registry.resolve(v.get("min_duration_sec"), settings, 0) or 0
    max_d = games_registry.resolve(v.get("max_duration_sec"), settings, None) or 600
    max_s = games_registry.resolve(v.get("max_score"), settings, None) or 10 ** 6
    rate = games_registry.resolve(v.get("max_score_per_sec"), settings, None) or 10 ** 6
    dur = min(max(min_d + 3, 30), max_d - 1)
    want = settings.get("star2") or settings.get("star1") or 1
    score = int(min(want, max_s, rate * dur))
    result = {"score": score}
    for k, spec in (mf.get("result_schema") or {}).items():
        if k != "score" and "min" in spec:
            result.setdefault(k, spec["min"])
    return result, dur


def play_tag(c, clock, code):
    r = c.get("/t/" + code)
    assert r.status_code == 302 and "/play/" in r.headers["Location"], (code, r.status_code, r.headers.get("Location"))
    gid = r.headers["Location"].split("/play/")[1].split("?")[0]
    s = c.post("/api/session/start", json={"game_id": gid}).get_json()
    assert s["ok"], s
    result, dur = safe_result(gid, s["settings"])
    clock.advance(dur)
    d = c.post("/api/session/submit", json={"session_id": s["session_id"], "submit_key": s["submit_key"],
                                            "result": result}).get_json()
    assert d["ok"], (code, d)
    return d["result"]


def me(c):
    return c.get("/api/me/status").get_json()["me"]


def staff_login(app, no):
    c = app.test_client()
    c.environ_base["HTTP_X_CG"] = "1"
    d = c.post("/api/staff/login", json={"no": no, "pin": STAFF[no][1]}).get_json()
    assert d["ok"], d
    return c


def test_full_event_flow_in_rehearsal(env, monkeypatch):
    app, clock = env
    from app import db, event_state, practice
    monkeypatch.setattr(event_state, "_clock", clock)
    from app import helpreq
    monkeypatch.setattr(helpreq, "_clock", clock)

    # ---------------------------------------------------------------- 0 실제 데이터(리허설 전에 이미 있던 학생·기록)
    adm = admin_client(app)
    assert adm.post("/api/admin/settings", json={"mode": "free"}).get_json()["ok"]
    real = app.test_client()
    assert real.post("/api/signup", json={"name": "실제학생", "grade": "초3", "pin": "1111"}).get_json()["ok"]
    play_tag(real, clock, "GAME02")
    real_before = dict(db.q1("SELECT coins_earned, coins_spent, stars FROM students WHERE name='실제학생'"))
    assert real_before["coins_earned"] > 0

    # ---------------------------------------------------------------- 1 담당자 8명 → 리허설 시작
    rows = adm.get("/api/admin/staff").get_json()["staff"]
    assert len(rows) == 8
    for r in rows:
        name, pin = STAFF[r["no"]]
        d = adm.post(f"/api/admin/staff/{r['id']}", json={"name": name, "pin": pin}).get_json()
        assert d["ok"], d
    assert all(x["name"] for x in adm.get("/api/admin/staff").get_json()["staff"])
    snap = real_snapshot()
    assert adm.post("/api/admin/practice/start", json={}).get_json()["ok"]
    assert app.test_client().get("/api/practice/state").get_json()["on"] is True

    # ---------------------------------------------------------------- 2 학생 10명 가입·로그인
    kids = []
    for name, grade in zip(NAMES, GRADES):
        c = app.test_client()
        c.environ_base["HTTP_X_CG"] = "1"
        assert c.post("/api/signup", json={"name": name, "grade": grade, "pin": "2580"}).get_json()["ok"]
        c.post("/api/logout", json={})
        assert c.post("/api/login", json={"name": name, "pin": "2580"}).get_json()["ok"]
        c.name = name
        c.sid = me(c)["id"]
        kids.append(c)
    assert {"초1", "초4", "중2", "고3"} <= {me(c)["grade"] for c in kids}
    # 리허설 중에 '가입'한 계정은 실제 계정이다(연습 학생은 [연습 학생 만들기]로만). 기록(플레이·포인트 등)은 연습으로 표시된다.
    assert db.q1("SELECT COUNT(*) AS n FROM students WHERE is_practice=1")["n"] == 0

    # ---------------------------------------------------------------- 3 태그로 미니게임 3개
    k0 = kids[0]
    for code in ("GAME01", "GAME04", "GAME09"):
        res = play_tag(k0, clock, code)
        assert res["stars"] >= 1 and res["coins"] > 0, (code, res)
    m0 = me(k0)
    assert m0["stars"] >= 3 and m0["coins_earned"] > 0

    # ---------------------------------------------------------------- 4 보드게임 2개(다트·볼링)
    for sid, code, no, four in (("st_darts", "BOARD01", 4, kids[1:5]), ("st_bowling", "BOARD09", 2, kids[5:9])):
        sc = staff_login(app, no)
        a, b, q1, q2 = four
        for x in (a, b):
            assert x.post(f"/api/stations/{sid}/join", json={}).get_json()["ok"]
        t = sc.get(f"/api/staff/station/{sid}").get_json()["card"]["task"]
        assert t["state"] == "coming" and t["button"] == "▶ 경기 시작"
        assert sc.post(f"/api/staff/station/{sid}/start", json={"match_id": t["match_id"]}).get_json()["started"]
        mid = t["match_id"]
        for x in (q1, q2):   # 경기 중에 온 학생은 줄 서기
            qd = x.post(f"/api/stations/{sid}/queue", json={}).get_json()
            assert qd["ok"], qd
            assert x.get("/api/stations/me").get_json()["entry"]["status"] == "queue"
        assert a.post(f"/api/stations/{sid}/call", json={"kind": "finish"}).get_json()["ok"]   # [끝났어요]
        t = sc.get(f"/api/staff/station/{sid}").get_json()["card"]["task"]
        assert t["state"] == "result_wait"
        before = {x.sid: me(x)["coins_earned"] for x in (a, b)}
        r = sc.post(f"/api/stations/match/{mid}/result", json={"outcomes": {str(a.sid): "win", str(b.sid): "lose"}, "confirmed": True}).get_json()
        assert r["ok"] and r["saved"], r
        assert me(a)["coins_earned"] - before[a.sid] == 30 and me(b)["coins_earned"] - before[b.sid] == 20
        t = sc.get(f"/api/staff/station/{sid}").get_json()["card"]["task"]
        if t["state"] == "cleanup":
            assert sc.post(f"/api/staff/station/{sid}/cleanup_done", json={}).get_json()["ok"]
        # 다음 차례: 줄 선 학생이 불림(차례 알림)
        e1 = q1.get("/api/stations/me").get_json()
        assert e1["entry"]["status"] == "called", e1
        r = q1.get("/t/" + code)   # 도착(태그 다시 찍기)
        assert r.status_code == 302 and f"/station/{sid}" in r.headers["Location"]
        # 다음 경기 정리(다음 게임 시험이 같은 학생을 쓰도록)
        t = sc.get(f"/api/staff/station/{sid}").get_json()["card"]["task"]
        if t.get("match_id"):
            sc.post(f"/api/staff/station/{sid}/start", json={"match_id": t["match_id"]})
            m2 = t["match_id"]
            sc.post(f"/api/stations/match/{m2}/result", json={"outcomes": {str(q1.sid): "win", str(q2.sid): "lose"}, "confirmed": True})
            sc.post(f"/api/staff/station/{sid}/cleanup_done", json={})
        clock.advance(120)

    # ---------------------------------------------------------------- 5 산타 출동 2배 중 미니게임 1회
    sr = adm.post("/api/admin/santa/start", json={"minutes": 10, "mult": 2}).get_json()
    assert sr["ok"], sr
    res = play_tag(kids[5], clock, "GAME05")
    assert res["santa"]["bonus"] == res["santa"]["base"] > 0 and res["coins"] == 2 * res["santa"]["base"]
    assert adm.post("/api/admin/santa/end", json={"id": sr["run"]["id"]}).get_json()["ok"]

    # ---------------------------------------------------------------- 6 산타 마켓 담당
    mc = staff_login(app, 1)
    target = kids[6]
    found = mc.get("/api/staff/market/search?q=" + target.name[:2]).get_json()["students"]
    assert [x["name"] for x in found] == [target.name]
    def adjust(kind, amount):
        return mc.post("/api/staff/market/adjust", json={"kind": kind, "student_id": target.sid, "amount": amount,
                                                          "request_id": uuid.uuid4().hex}).get_json()
    g = adjust("give", 30)
    assert g["ok"] and g["after"] == g["before"] + 30
    t1 = adjust("take", 10)
    assert t1["ok"] and t1["after"] == g["after"] - 10
    short = adjust("take", t1["after"] + 5)
    assert not short["ok"] and short["insufficient"] and short["error"] == "포인트가 5 부족해요"
    u = mc.post("/api/staff/market/undo", json={"id": t1["id"]}).get_json()
    assert u["ok"], u
    bal = mc.get(f"/api/staff/market/student/{target.sid}").get_json()
    assert bal["student"]["coins"] == g["after"]

    # ---------------------------------------------------------------- 7 관리자 포인트 빼기
    before = me(target)
    d = adm.post("/api/admin/coins/deduct", json={"student_id": target.sid, "amount": 5, "kind": "deduct", "reason": "규칙 위반",
                                                   "request_id": "flow" + uuid.uuid4().hex[:10]}).get_json()
    assert d["ok"], d
    after = me(target)
    assert after["coins_available"] == before["coins_available"] - 5 and after["coins_earned"] == before["coins_earned"]

    # ---------------------------------------------------------------- 8 공지 → 학생 알림 10초 → 랭킹판에는 없음
    assert db.get_setting("notice_toast_sec", 10) == 10
    a = adm.post("/api/admin/announce", json={"text": "간식 시간이에요", "target": "all", "duration": 0}).get_json()
    assert a["ok"], a
    m = kids[0].get("/api/map").get_json()
    assert (m.get("xnotice") or {}).get("announce", {}).get("text") == "간식 시간이에요"
    pub = app.test_client()
    assert pub.get("/api/ranking?board=1").get_json()["xnotice"]["board"] == []
    assert pub.get("/api/ranking/bands?board=1").get_json()["xnotice"]["board"] == []

    # ---------------------------------------------------------------- 9 랭킹 → 리허설 끝 → 연습 기록 지우기 → 실제 데이터 그대로
    rk = kids[0].get("/api/ranking").get_json()["rows"]
    pts = {x["name"]: x["coins"] for x in rk}
    assert pts["실제학생"] == 0 and pts[k0.name] > 0   # 리허설 중 랭킹 = 연습 기록만(실제 학생의 실제 포인트는 안 보임)
    assert adm.post("/api/admin/practice/stop", json={}).get_json()["ok"]
    assert practice_rows() > 0
    w = adm.post("/api/admin/practice/wipe", json={"confirm_text": "연습 기록 지우기", "password": PW}).get_json()
    assert w["ok"], w
    assert practice_rows() == 0
    assert db.q1("SELECT COUNT(*) AS n FROM students WHERE is_practice=1")["n"] == 0
    assert real_snapshot() == snap   # 실제 기록 표(연습 표시 0)는 한 줄도 안 바뀜
    # 리허설 중 가입한 10명: 계정은 남고(자동 삭제 금지) 연습 기록은 모두 지워져 0
    for c in kids:
        assert dict(db.q1("SELECT coins_earned, coins_spent, stars FROM students WHERE id=?", (c.sid,))) == {"coins_earned": 0, "coins_spent": 0, "stars": 0}
    assert dict(db.q1("SELECT coins_earned, coins_spent, stars FROM students WHERE name='실제학생'")) == real_before
    assert real.get("/api/ranking").get_json()["rows"][0]["name"] == "실제학생"
    # 담당자 8명(설정)은 그대로
    assert len([x for x in adm.get("/api/admin/staff").get_json()["staff"] if x["name"]]) == 8
    assert practice.rehearsing() is False
