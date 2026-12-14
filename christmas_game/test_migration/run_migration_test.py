#!/usr/bin/env python3
"""Python 판 데이터 폴더 → Dart 서버(v4.0) 호환 시험. 사용법은 README.md.

  python3 run_migration_test.py [--work 폴더] [--skip-teacher] [--keep]

단계
  1  예전(v3.1 무렵) 데이터 폴더 → Python 서버가 시작하며 옮기기 → HTTP 로 행사 데이터 만들기 → Python 응답 저장 → Python 종료
  2  같은 폴더로 Dart 서버 시작 → 시작 백업·스키마(추가만)·행 수·로그인·PIN·관리자·JSON 응답·로고/사진·수령 번호·로그인 카드·태그 비교
  3  Dart 가 데이터를 쓴 뒤 Python 으로 되돌아가기(대체 운영) → 시작·로그인·기록 확인
  4  예전 스키마 DB 를 Dart 가 '직접' 옮기기 → 같은 DB 를 Python 이 옮긴 결과와 비교
  5  교사용 데스크톱 앱 통합 테스트(데이터 폴더 사본) — teacher_app_test.sh
  6  macOS 예전 데이터 폴더(~/.christmasgame2026) 처리 — Dart 단위 테스트(packages/server/test/legacy_data_dir_test.dart)
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_legacy  # noqa: E402
import capture  # noqa: E402
import mig_lib as m  # noqa: E402

# 응답 안에서 '지금 시각'에 따라 값이 바뀌는 키(두 서버를 다른 시각에 부르므로). 값만 지우고 키가 있는지는 비교한다.
# busy_since = 혼잡도(🔴 붐빔)가 시작된 시각 — 서버 프로세스 메모리 값(app/crowd.py)이라 재시작하면 새로 잰다.
# elapsed_sec = 행사 종료 후 지난 초(event_state.status) — 부른 시각에 따라 다름.
VOLATILE = {"updated", "now", "last_seen", "server_time", "busy_since", "elapsed_sec", "cooldown_left"}

# 의도한 차이(데이터와 무관) — 정규식으로 diff 줄을 뺀다. 각 항목은 README '알려진 차이'에 설명.
KNOWN_ALL = {
    # 게임 모듈 버전 = 프로그램 폴더 파일 지문. Python 은 legacy_python/games(game.js 포함), Dart 는 packages/games(Flutter, JS 없음).
    "/api/admin/modules": [r"^\.json\.modules\[\d+\]\.version: "],
    # 같은 이유로 ?v= 지문이 다르고, Dart 는 game.module 키를 더한다(PORTING.md 5절).
    "/api/play/g_catch_gifts/info": [r"^\.json\.game\.version: ", r"^\.json\.game\.(entry_url|style_url): \"/games/catch_gifts/game\.(js|css)\?v=",
                                     r"^\.json\.game\.module: Dart 에만 있음"],
}


def norm(x):
    return m.normalize(x, VOLATILE)


def _ctype(v):
    # Flask 의 CSV 응답은 "text/csv; charset=utf-8; charset=utf-8" (mimetype 에 charset 을 넣어 두 번 붙음) — 같은 뜻으로 본다.
    parts = []
    for x in (v or "").split(";"):
        x = x.strip()
        if x and x not in parts:
            parts.append(x)
    return "; ".join(parts)


def compare_capture(rep, stage, py, dt, known=None):
    """known: {경로: [정규식]} — 의도한 차이로 비교에서 뺄 diff 줄."""
    import re
    known = dict(KNOWN_ALL, **(known or {}))
    for cap in (py, dt):
        for v in cap["csv"].values():
            v["type"] = _ctype(v["type"])

    def keep(path, lines):
        pats = known.get(path, ())
        return [x for x in lines if not any(re.search(p, x) for p in pats)]
    ok_all = True
    for sect in ("admin", "public", "csv", "pickup"):
        for path, a in py[sect].items():
            b = dt[sect].get(path)
            d = keep(path, m.diff(norm(a), norm(b), limit=400))
            ok_all &= rep.check(stage, f"{sect} {path} 같음", not d, "; ".join(d[:6]))
    bad = []
    for name, eps in py["students"].items():
        for path, a in eps.items():
            d = keep(path, m.diff(norm(a), norm(dt["students"][name][path]), limit=400))
            if d:
                bad.append(f"{name} {path}: " + "; ".join(d[:3]))
    n = sum(len(v) for v in py["students"].values())
    ok_all &= rep.check(stage, f"학생 화면 JSON {n}개(학생 {len(py['students'])}명 × {len(capture.STUDENT_JSON)}) 같음", not bad, " | ".join(bad[:5]))
    return ok_all


def media_equal(rep, stage, py, dt):
    probs = []
    for u, a in py["media"].items():
        b = dt["media"].get(u)
        if not b or b["status"] != 200 or a["status"] != 200:
            probs.append(f"{u}: {a['status']}→{b and b['status']}")
            continue
        if a["bytes"] == b["bytes"]:
            continue
        ia, ib = m.decode_image(a["bytes"]), m.decode_image(b["bytes"])
        if ia.size != ib.size or ia.convert("RGBA").tobytes() != ib.convert("RGBA").tobytes():
            probs.append(f"{u}: 그림 다름")
        elif a["type"] != b["type"]:
            probs.append(f"{u}: Content-Type {a['type']} ≠ {b['type']}")
    return rep.check(stage, f"업로드 파일 {len(py['media'])}개(로고·상품 사진) 그대로 제공", not probs, "; ".join(probs[:5]))


def check_tokens(rep, stage, base, tokens):
    bad = []
    for name, tok in tokens.items():
        c = m.Client(base)
        r = c.get("/l/" + tok)
        if r.status_code != 302 or not r.headers.get("Location", "").endswith("/map"):
            bad.append(f"{name}: {r.status_code}")
            continue
        me = c.jget("/api/me/status")["me"]
        if me["name"] != name:
            bad.append(f"{name}: 다른 학생 {me['name']}")
    return rep.check(stage, f"로그인 카드 /l/<토큰> {len(tokens)}개 로그인", not bad, "; ".join(bad))


def backups(data):
    d = os.path.join(data, "backups")
    return sorted(f for f in os.listdir(d) if f.endswith(".db"))


def stage1(work, rep, port):
    m.log("\n== 1단계: 예전 데이터 폴더 → Python 서버 → 행사 데이터 만들기")
    data = os.path.join(work, "A", "data")
    m.make_old_data_dir(data, port)
    m.copy_data_dir(data, os.path.join(work, "old_raw"))          # 4단계용 예전 DB 원본
    srv = m.PyServer(data, os.path.join(work, "A", "python.log"), port).start()
    try:
        bk = backups(data)
        rep.check("1", "Python 시작 시 백업(시작·단계 v6·데이터 교체 v3.3 전)", any("startup" in b for b in bk)
                  and any("before_levels_v6" in b for b in bk) and any("before_v3_3" in b for b in bk), ", ".join(bk))
        facts = build_legacy.Builder(srv.base, data, rep).run()
        tokens = {r["name"]: r["login_token"] for r in m.db_rows(os.path.join(data, "christmas.db"),
                                                                 "SELECT name, login_token FROM students WHERE login_token IS NOT NULL")}
        facts["login_tokens"] = tokens
        cap = capture.capture(srv.base, facts)
        rep.check("1", f"Python: 학생 {len(cap['logins'])}명 모두 원래 PIN 으로 로그인", all(cap["logins"].values()))
        check_tokens(rep, "1", srv.base, tokens)
        # 서버를 바꿀 때 휴대폰·관리자 브라우저에 남아 있는 Python(Flask) 세션 쿠키
        sc, _ = m.student_login(srv.base, "김하늘", facts["pins"]["김하늘"])
        ac = m.admin_login(srv.base, facts["admin_password"])
        facts["_old_cookies"] = {"student": sc.s.cookies.get_dict(), "admin": ac.s.cookies.get_dict()}
    finally:
        srv.stop()
    json.dump(facts, open(os.path.join(work, "facts.json"), "w"), ensure_ascii=False, indent=1)
    txt = "".join(open(f, encoding="utf-8", errors="replace").read() for f in (os.path.join(work, "A", "python.log"),
                  os.path.join(data, "logs", "server.log")) if os.path.exists(f))
    rep.check("1", "Python 로그(출력·logs/server.log)에 오류(Traceback) 없음", "Traceback" not in txt, txt[txt.find("Traceback"):][:400])
    snap = m.db_snapshot(os.path.join(data, "christmas.db"))
    m.copy_data_dir(data, os.path.join(work, "python_final"))     # 5단계(교사용 앱)용 사본
    return facts, cap, snap


def stage2(work, rep, exe, port, facts, cap_py, snap_py):
    m.log("\n== 2단계: 같은 데이터 폴더로 Dart 서버")
    data = os.path.join(work, "A", "data")
    bk_before = set(backups(data))
    srv = m.DartServer(exe, data, os.path.join(work, "A", "dart.log"), port).start()
    try:
        new_bk = sorted(set(backups(data)) - bk_before)
        start_bk = [b for b in new_bk if b.endswith("_startup.db")]
        rep.check("2", "Dart 시작 백업 생김", len(start_bk) == 1, ", ".join(new_bk))
        if start_bk:
            sb = m.db_snapshot(os.path.join(data, "backups", start_bk[0]))
            rep.check("2", "시작 백업 = 바꾸기 전 DB(스키마·행 수 동일 → 스키마 변경 전에 백업)",
                      sb["tables"] == snap_py["tables"] and sb["indexes"] == snap_py["indexes"] and sb["counts"] == snap_py["counts"],
                      json.dumps(m.diff(snap_py, sb)[:5], ensure_ascii=False))
        snap_dt = m.db_snapshot(os.path.join(data, "christmas.db"))
        ok, probs = m.schema_only_grew(snap_py, snap_dt)
        tabs, cols, idx = m.schema_added(snap_py, snap_dt)
        rep.check("2", "스키마는 추가만(표·열·색인 삭제·변경 없음)", ok, "; ".join(probs))
        rep.check("2", "Dart 가 더한 표·열·색인", True, f"표 {tabs or '없음'} / 열 {cols or '없음'} / 색인 {idx or '없음'}")
        cnt_diff = {t: (n, snap_dt["counts"].get(t)) for t, n in snap_py["counts"].items() if snap_dt["counts"].get(t) != n}
        rep.check("2", f"행 수 그대로({len(snap_py['counts'])}개 표)", not cnt_diff, json.dumps(cnt_diff, ensure_ascii=False))
        # Python 세션 쿠키가 남은 휴대폰·관리자 화면: 오류 없이 '다시 로그인' 상태(PORTING.md 5절 — 쿠키 형식만 다름)
        oc = facts.pop("_old_cookies")
        st_old = m.Client(srv.base)
        st_old.s.cookies.update(oc["student"])
        r_st = st_old.get("/api/me/status")
        ad_old = m.Client(srv.base)
        ad_old.s.cookies.update(oc["admin"])
        r_ad = ad_old.get("/api/admin/dashboard")
        rep.check("2", "Python 세션 쿠키 → Dart: 500 없이 다시 로그인 요구(학생 401·관리자 401)",
                  r_st.status_code == 401 and r_ad.status_code == 401, f"{r_st.status_code} {r_ad.status_code}")
        # 관리자 비밀번호
        bad = m.Client(srv.base).post("/api/admin/login", {"password": "wrong-password"})
        rep.check("2", "관리자: 틀린 비밀번호 거부(401)", bad.status_code == 401)
        cap_dt = capture.capture(srv.base, facts)
        rep.check("2", "관리자: 원래 비밀번호로 로그인", True)
        fails = [n for n, okk in cap_dt["logins"].items() if not okk]
        rep.check("2", f"학생 {len(cap_dt['logins'])}명 모두 원래 PIN 으로 로그인", not fails, ", ".join(fails))
        wrong = {n: (facts["pins"][n], p) for n, p in cap_dt["pins"].items() if p != facts["pins"].get(n)}
        rep.check("2", f"관리자 PIN 보기(localhost, Fernet pin.key) {len(cap_dt['pins'])}명 = 원래 PIN", not wrong, str(wrong))
        rep.check("2", "PIN 보기 결과 Python 과 같음", cap_dt["pins"] == cap_py["pins"])
        compare_capture(rep, "2", cap_py, cap_dt)
        media_equal(rep, "2", cap_py, cap_dt)
        check_tokens(rep, "2", srv.base, facts["login_tokens"])
        # 예전(재발급 전) 카드 토큰은 계속 거부
        r = m.Client(srv.base).get("/l/" + "x" * 24)
        rep.check("2", "모르는 로그인 토큰 거부(404)", r.status_code == 404)
        # require_token 태그: 토큰 있어야 열림
        c, _ = m.student_login(srv.base, "최은별", facts["pins"]["최은별"])
        r1 = c.get("/t/GAME03")
        r2 = c.get("/t/GAME03?k=" + facts["tag_tokens"]["GAME03"])
        rep.check("2", "require_token 태그: 토큰 없으면 막힘 / Python 때 토큰으로 열림",
                  r1.status_code == 200 and "올바르지 않아요" in r1.text and r2.status_code in (200, 302), f"{r1.status_code} {r2.status_code}")
        # 3단계 준비: Dart 가 데이터를 쓴다
        adm = m.admin_login(srv.base, facts["admin_password"])
        adm.jpost("/api/admin/event", {"action": "resume"})
        nc = m.Client(srv.base)
        nc.jpost("/api/signup", {"name": "도다트", "grade": "중2", "pin": "6543"})
        nc.get("/t/GAME01")
        s = nc.jpost("/api/session/start", {"game_id": "g_catch_gifts"})
        res, need = build_legacy.plan_result("catch_gifts", s["settings"], 2)
        time.sleep(need + 0.5)
        sub = nc.jpost("/api/session/submit", {"session_id": s["session_id"], "submit_key": s["submit_key"], "result": res})
        rep.check("2", "Dart 에서 새 학생 가입·게임 보상", sub["result"]["coins"] > 0, str(sub["result"]))
        dsid = [x["id"] for x in adm.jget("/api/admin/students")["students"] if x["name"] == "도다트"][0]
        adm.jpost("/api/admin/awards", {"student_ids": [dsid, facts["student_ids"]["김하늘"]], "coins": 7, "stars": 1,
                                        "activity": "Dart 지급", "request_key": "dart-award-0001"})
        adm.jpost(f"/api/admin/students/{dsid}/login_card/reissue")
        adm.upload(f"/api/admin/promo/sponsors/{facts['sponsor_ids'][2]}/logo", "new.webp",
                   m.img_bytes("WEBP", 300, 100, (10, 10, 200), alpha=120), "image/webp")
        adm.jpost("/api/admin/password", {"old": facts["admin_password"], "new": facts["admin_password"] + "x"})
        facts["admin_password_after_dart"] = facts["admin_password"] + "x"
        adm = m.admin_login(srv.base, facts["admin_password_after_dart"])
        after = {"students": adm.jget("/api/admin/students")["students"], "promo": adm.jget("/api/admin/promo"),
                 "ranking": m.Client(srv.base).jget("/api/ranking/bands"), "pins": {}}
        for x in after["students"]:
            after["pins"][x["name"]] = adm.jget(f"/api/admin/students/{x['id']}/pin")["pin"]
        tok = m.db_rows(os.path.join(data, "christmas.db"), "SELECT login_token FROM students WHERE name='도다트'")[0]["login_token"]
        after["token"] = tok
        facts["pins"]["도다트"] = "6543"
        after["cookies"] = {"student": nc.s.cookies.get_dict(), "admin": adm.s.cookies.get_dict()}
    finally:
        srv.stop()
    log_t = open(os.path.join(work, "A", "dart.log"), encoding="utf-8", errors="replace").read()
    rep.check("2", "Dart 로그에 처리 안 된 오류 없음", not any(k in log_t for k in ("Unhandled exception", "[housekeeping]", "Traceback")),
              log_t[-500:])
    return cap_dt, after


def stage3(work, rep, port, facts, after):
    m.log("\n== 3단계: Dart 가 쓴 폴더로 Python 다시 시작(대체 운영)")
    data = os.path.join(work, "A", "data")
    srv = m.PyServer(data, os.path.join(work, "A", "python2.log"), port).start()
    try:
        adm = m.admin_login(srv.base, facts["admin_password_after_dart"])
        rep.check("3", "Python: Dart 에서 바꾼 관리자 비밀번호로 로그인", True)
        fails = [n for n, p in facts["pins"].items() if not m.student_login(srv.base, n, p)[1].json().get("ok")]
        rep.check("3", f"Python: 학생 {len(facts['pins'])}명(Dart 가입 학생 포함) 로그인", not fails, ", ".join(fails))
        st = adm.jget("/api/admin/students")["students"]
        a = {x["name"]: x for x in norm(after["students"])}
        b = {x["name"]: x for x in norm(st)}
        d = m.diff(a, b)
        rep.check("3", "Python: 학생 기록(코인·별·완료·단계) = Dart 마지막 값", not d, "; ".join(d[:5]))
        pins = {x["name"]: adm.jget(f"/api/admin/students/{x['id']}/pin")["pin"] for x in st}
        rep.check("3", "Python: PIN 보기(Dart 가 암호화한 PIN 포함)", pins == after["pins"])
        d = m.diff(norm(after["ranking"]), norm(m.Client(srv.base).jget("/api/ranking/bands")))
        rep.check("3", "Python: 학년대 랭킹(최종 확정본) = Dart", not d, "; ".join(d[:5]))
        pr = adm.jget("/api/admin/promo")
        d = m.diff(norm(after["promo"]["sponsors"]), norm(pr["sponsors"]))
        rep.check("3", "Python: 협찬 설정(Dart 에서 바꾼 로고 포함) 같음", not d, "; ".join(d[:5]))
        bad = [s["logo_s"] for s in pr["sponsors"] if s.get("logo_s") and adm.get(s["logo_s"]).status_code != 200]
        rep.check("3", "Python: Dart 가 올린 로고 파일 제공", not bad, str(bad))
        check_tokens(rep, "3", srv.base, {"도다트": after["token"]})
        c1 = m.Client(srv.base)
        c1.s.cookies.update(after["cookies"]["student"])
        c2 = m.Client(srv.base)
        c2.s.cookies.update(after["cookies"]["admin"])
        r1, r2 = c1.get("/api/me/status"), c2.get("/api/admin/dashboard")
        rep.check("3", "Dart 세션 쿠키 → Python: 500 없이 다시 로그인 요구", r1.status_code == 401 and r2.status_code == 401, f"{r1.status_code} {r2.status_code}")
    finally:
        srv.stop()
    txt = "".join(open(f, encoding="utf-8", errors="replace").read() for f in (os.path.join(work, "A", "python2.log"),
                  os.path.join(data, "logs", "server.log")) if os.path.exists(f))
    rep.check("3", "Python 로그(출력·logs/server.log)에 오류(Traceback) 없음", "Traceback" not in txt, txt[txt.find("Traceback"):][:400])


def stage4(work, rep, exe):
    m.log("\n== 4단계: 예전 스키마 DB 를 Dart 가 직접 옮기기 vs Python 이 옮기기")
    raw = os.path.join(work, "old_raw")
    raw_snap = m.db_snapshot(os.path.join(raw, "christmas.db"))
    res = {}
    port = m.free_port()   # 두 서버를 차례로 같은 포트로(태그 URL 비교)
    for kind in ("py", "dart"):
        data = os.path.join(work, "B_" + kind, "data")
        m.copy_data_dir(raw, data)
        con = __import__("sqlite3").connect(os.path.join(data, "christmas.db"))
        con.execute("UPDATE settings SET value=? WHERE key='port'", (str(port),))
        con.commit()
        con.close()
        pre = m.db_snapshot(os.path.join(data, "christmas.db"))
        srv = (m.PyServer(data, os.path.join(work, "B_" + kind, "server.log"), port) if kind == "py"
               else m.DartServer(exe, data, os.path.join(work, "B_" + kind, "server.log"), port)).start()
        try:
            anon = m.Client(srv.base)
            anon.jpost("/api/admin/setup", {"password": "teacher-old-1"})
            facts = {"admin_password": "teacher-old-1", "pins": {n: p for n, _g, p, *_ in m.OLD_STUDENTS}}
            cap = capture.capture(srv.base, facts)
        finally:
            srv.stop()
        rep.check("4", f"{'Python' if kind == 'py' else 'Dart'}: 예전 학생 {len(cap['logins'])}명 원래 PIN 로그인·PIN 보기",
                  all(cap["logins"].values()) and cap["pins"] == facts["pins"], str(cap["pins"]))
        snap = m.db_snapshot(os.path.join(data, "christmas.db"))
        bk = backups(data)
        res[kind] = {"cap": cap, "snap": snap, "pre": pre, "bk": bk, "data": data}
        label = "Python" if kind == "py" else "Dart"
        ok, probs = m.schema_only_grew(pre, snap)
        rep.check("4", f"{label}: 예전 스키마 → 추가만", ok, "; ".join(probs))
        rep.check("4", f"{label}: 백업(시작·단계 v6·데이터 교체 v3.3 전)", any(b.endswith("_startup.db") for b in bk)
                  and any("before_levels_v6" in b for b in bk) and any("before_v3_3" in b for b in bk), ", ".join(bk))
        if kind == "dart":
            sb = [b for b in bk if b.endswith("_startup.db")]
            s0 = m.db_snapshot(os.path.join(data, "backups", sb[0])) if sb else None
            rep.check("4", "Dart: 시작 백업 = 예전 원본 DB(스키마 변경 전)", s0 and s0["tables"] == raw_snap["tables"] and s0["counts"] == raw_snap["counts"])
        rows = m.db_rows(os.path.join(data, "christmas.db"), "SELECT name, grade, grade_check, coins_earned, stars FROM students ORDER BY id")
        rep.check("4", f"{label}: 예전 학생 기록 그대로 + '고등학생'·'성인' → 학년 확인 필요",
                  [(r["name"], r["grade_check"], r["coins_earned"], r["stars"]) for r in rows]
                  == [(n, 1 if g in ("고등학생", "성인") else 0, c, s) for n, g, _p, _sc, s, c in m.OLD_STUDENTS], str(rows))
        g = {r["id"]: r for r in m.db_rows(os.path.join(data, "christmas.db"), "SELECT id, active, archived, settings_json FROM games")}
        rep.check("4", f"{label}: 비밀 방 보관(삭제 아님)·GAME10 → 종소리·예전 난이도 키 → lv",
                  g["g_secret_room"]["archived"] == 1 and g["g10-bell-memory"]["active"] == 1
                  and json.loads(g["g_catch_gifts"]["settings_json"]) == {"lv1": {"time_limit": 50, "star1": 120}, "lv3": {"star1": 170},
                                                                           "lv4": {"time_limit": 45, "star3": 480}},
                  g["g_catch_gifts"]["settings_json"])
        comp = m.db_rows(os.path.join(data, "christmas.db"), "SELECT COUNT(*) AS n, SUM(coins_total) AS c FROM completions WHERE game_id='g_secret_room'")[0]
        rep.check("4", f"{label}: 보관 게임(비밀 방) 완료·코인 기록 유지", comp["n"] == 3 and comp["c"] == 60, str(comp))
    a, b = res["py"], res["dart"]
    rep.check("4", "Python·Dart 옮긴 뒤 스키마(표·열) 같음",
              {t: [c[1:] for c in v] for t, v in a["snap"]["tables"].items()} == {t: [c[1:] for c in v] for t, v in b["snap"]["tables"].items()},
              "; ".join(m.diff(a["snap"]["tables"], b["snap"]["tables"])[:5]))
    rep.check("4", "Python·Dart 옮긴 뒤 색인 같음", set(a["snap"]["indexes"]) == set(b["snap"]["indexes"]),
              f"{sorted(set(a['snap']['indexes']) ^ set(b['snap']['indexes']))}")
    rep.check("4", "Python·Dart 옮긴 뒤 행 수 같음", a["snap"]["counts"] == b["snap"]["counts"],
              str({t: (n, b["snap"]["counts"].get(t)) for t, n in a["snap"]["counts"].items() if b["snap"]["counts"].get(t) != n}))
    rep.check("4", "Python·Dart 옮긴 학생 PIN 보기 같음", a["cap"]["pins"] == b["cap"]["pins"])
    compare_capture(rep, "4", a["cap"], b["cap"], known=KNOWN_B)
    # DB 표 내용 전체 비교: 다른 것은 '옮긴 시각'·무작위 값·백업 경로뿐이어야 한다.
    allowed_cols = {("students", "last_seen"), ("games", "created_at"), ("games", "updated_at"), ("tags", "created_at"),
                    ("tags", "token"), ("sponsors", "created_at"), ("sponsors", "updated_at"), ("admin_log", "at"),
                    ("promo_history", "at")}
    allowed_settings = {"admin_pw_hash", "data_migrations_done", "levels_migrated_v6", "event_progress_start"}
    td = m.table_diffs(os.path.join(a["data"], "christmas.db"), os.path.join(b["data"], "christmas.db"))
    bad = {}
    for (t, c), ex in td.items():
        if (t, c) in allowed_cols:
            continue
        if (t, c) == ("settings", "value"):
            ex = [x for x in ex if not any(x.startswith(f"('{k}',)") for k in allowed_settings)]
        if (t, c) == ("admin_log", "detail"):
            ex = [x for x in ex if "backup=" not in x]
        if ex:
            bad[f"{t}.{c}"] = ex[:3]
    rep.check("4", "Python·Dart 가 옮긴 DB 의 모든 표 내용 같음(시각·무작위 토큰·백업 경로 제외)", not bad,
              json.dumps(bad, ensure_ascii=False)[:800])
    rep.check("4", "  (값이 다른 열 — 모두 시각/무작위/경로)", True, ", ".join(sorted(f"{t}.{c}" for t, c in td)))
    ta = {t["code"]: t["token"] for t in a["cap"]["admin"]["/api/admin/tags"]["json"]["tags"]}
    tb = {t["code"]: t["token"] for t in b["cap"]["admin"]["/api/admin/tags"]["json"]["tags"]}
    rep.check("4", "태그 토큰: 예전 태그는 그대로, 새로 생긴 태그만 각자 무작위", set(ta) == set(tb)
              and {k for k in ta if ta[k] != tb[k]} == set(ta) - {r["code"] for r in m.db_rows(os.path.join(raw, "christmas.db"), "SELECT code FROM tags")},
              str({k for k in ta if ta[k] != tb.get(k)}))


# 4단계(서로 다른 두 폴더를 각자 옮김)에서만 생기는 차이: 옮긴 시각·그 시각이 든 백업 파일 이름·폴더 경로·
# 시작 때 새로 만드는 무작위 값(기본 현실 게임 태그 REAL01 의 토큰). 백업 파일은 위에서 따로 확인한다.
KNOWN_B = {
    "/api/admin/levels": [r"^\.json\.migration\.at: ", r"^\.json\.migration\.backup: "],
    "/api/admin/settings": [r"^\.json\.data_dir: "],
    "/api/admin/tags": [r"^\.json\.tags\[\d+\]\.token: "],
}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--work", default=os.path.join(m.HERE, ".work"))
    ap.add_argument("--skip-teacher", action="store_true")
    ap.add_argument("--only", default="", help="예: 1,2,3,4 (기본 전부)")
    a = ap.parse_args()
    shutil.rmtree(a.work, ignore_errors=True)
    os.makedirs(a.work)
    rep = m.Report()
    exe = m.build_dart_server(os.path.join(a.work, "..", ".dart_build"))
    port = m.free_port()
    t0 = time.time()
    facts, cap_py, snap_py = stage1(a.work, rep, port)
    cap_dt, after = stage2(a.work, rep, exe, port, facts, cap_py, snap_py)
    json.dump(facts, open(os.path.join(a.work, "facts.json"), "w"), ensure_ascii=False, indent=1)
    stage3(a.work, rep, port, facts, after)
    stage4(a.work, rep, exe)
    # 교사용 앱 시험용 기대값(1단계 직후 사본 python_final 기준)
    exp = {"admin_password": facts["admin_password"], "pins": {k: v for k, v in facts["pins"].items() if k != "도다트"},
           "students": len(cap_py["pins"]),
           "dashboard": cap_py["admin"]["/api/admin/dashboard"]["json"],
           "sponsors": [s["name"] for s in cap_py["admin"]["/api/admin/promo"]["json"]["sponsors"]]}
    json.dump(exp, open(os.path.join(a.work, "teacher_expect.json"), "w"), ensure_ascii=False, indent=1)
    if not a.skip_teacher:
        m.log("\n== 5단계: 교사용 데스크톱 앱 통합 테스트")
        r = subprocess.run(["bash", os.path.join(m.HERE, "teacher_app_test.sh"), os.path.join(a.work, "python_final"),
                            os.path.join(a.work, "teacher_expect.json")])
        rep.check("5", "교사용 앱 통합 테스트(관리자 로그인·대시보드·학생·PIN·협찬 로고)", r.returncode == 0)
    m.log(f"\n== 결과: {len(rep.items) - len(rep.failed)}/{len(rep.items)} 통과 ({time.time() - t0:.0f}초)")
    for st, name, ok, det in rep.failed:
        m.log(f"  FAIL {st} {name}: {det}")
    json.dump([{"stage": s, "name": n, "ok": o, "detail": d} for s, n, o, d in rep.items],
              open(os.path.join(a.work, "report.json"), "w"), ensure_ascii=False, indent=1)
    return 1 if rep.failed else 0


if __name__ == "__main__":
    sys.exit(main())
