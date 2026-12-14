"""휴대폰 E2E 묶음 (legacy_python/tests/ui_mobile_test.py 이식): Dart 서버 + Flutter 학생 웹(배포 형태: 해시 이름·.gz/.br).

  1) games.mjs   — 게임 자동 완주: 서버 게임 목록의 모든 모듈(+ 샘플 _template), 휴대폰 폭 320/430, 단계 lv1/lv3/lv6, 보조/도전 모드,
                   batch B 는 packages/games/<모듈>/e2e/bot.mjs, batch A 는 debug 대상 지점 누르기. 서버 검증 통과·결과 화면·일시정지.
  2) student.js  — 소개 화면(320×568 시작 버튼·그림 카드·시범), 공지/홍보/🙋 위치, 백그라운드 일시정지, 휴대폰 눕힘 안내,
                   오프라인 결과 보관·재전송, 홍보 슬롯 크기, 가로 넘침 320/375/430, 네트워크 감사
  3) ime.js      — 한국어 IME 조합 입력(가입 이름) (apps/student_web/test_e2e/ime.js)
  4) perf.js     — 첫 접속 전송 크기·다시 접속·게임별 조각 크기·CPU 4배 느림 프레임

사용: python3 test_e2e/run_mobile.py [--web build/e2e_dist/web_wasm] [--only games,student,ime,perf] [--modules a,b] [--runs first]
결과: build/e2e_mobile/results.json, 스크린샷 build/e2e_mobile/shots/
"""
import argparse
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import dart_server  # noqa: E402

ROOT = dart_server.ROOT
OUT = os.path.join(ROOT, "build", "e2e_mobile")
NODE_ENV = dict(os.environ, NODE_PATH=os.environ.get("NODE_PATH", "/opt/node-tools/node_modules"))
PW = "teacher123"
IME_MODULES = {"typing_magic", "code_breaker"}   # 휴대폰 글자판(한글 IME)으로 입력하는 게임


def node(script, *args, timeout=1800):
    t0 = time.time()
    r = subprocess.run(["node", script, *args], capture_output=True, text=True, timeout=timeout, env=NODE_ENV, cwd=HERE)
    lines = [ln for ln in r.stdout.splitlines() if ln.startswith("{")]
    try:
        d = json.loads(lines[-1])
    except (IndexError, ValueError):
        d = {"fatal": "출력 없음", "stderr": r.stderr[-2000:], "stdout": r.stdout[-1500:]}
    d["_sec"] = round(time.time() - t0, 1)
    return d


def admin(base):
    import http.cookiejar
    op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()), urllib.request.ProxyHandler({}))

    def call(method, path, body=None):
        rq = urllib.request.Request(base + path, data=json.dumps(body).encode() if body is not None else None, method=method)
        rq.add_header("Content-Type", "application/json")
        rq.add_header("X-CG", "1")
        try:
            with op.open(rq, timeout=30) as r:
                return json.loads(r.read() or b"{}")
        except urllib.error.HTTPError as e:
            return json.loads(e.read() or b"{}")
    call("POST", "/api/admin/setup", {"password": PW})
    assert call("POST", "/api/admin/login", {"password": PW}).get("ok")
    return call


def verdict_games(d):
    fails = list(d.get("failures") or [])
    if d.get("fatal"):
        fails.append("fatal: " + str(d["fatal"])[:300])
    if d.get("external"):
        fails.append(f"외부 요청 {len(d['external'])}")
    return fails


def verdict_student(d):
    f = []
    if d.get("fatal"):
        f.append("fatal: " + d["fatal"][:300])
    for row in d.get("intro", []):
        m = row.get("module")
        if row.get("error"):
            f.append(f"소개 {m}: {row['error']}")
            continue
        if not row.get("startVisible"):
            f.append(f"소개 {m}: 320×568 에서 [▶ 시작하기]가 스크롤 없이 안 보임 ({row.get('startTop')}~{row.get('startBottom')})")
        if not row.get("noHScroll"):
            f.append(f"소개 {m}: 가로 넘침")
        if not (2 <= (row.get("cards") or 0) <= 4):
            f.append(f"소개 {m}: 그림 카드 {row.get('cards')}장")
        if not row.get("promo"):
            f.append(f"소개 {m}: 홍보 슬롯 game_intro 없음")
        if not (row.get("demoShown") and row.get("demo4s") and row.get("demoGone")):
            f.append(f"소개 {m}: lv1 손가락 시범 4초 (shown={row.get('demoShown')} 3.1s={row.get('demo4s')} gone={row.get('demoGone')})")
        if not row.get("playOverflow"):
            f.append(f"게임 {m}: 가로 넘침")
    promo_sizes = set()
    for w, s in (d.get("plays") or {}).items():
        if s.get("fatal"):
            f.append(f"{w}px: {s['fatal'][:300]}")
            continue
        chk = [
            (s.get("signup"), "가입"),
            (s.get("introNotice"), "소개 화면 공지 띠"), (s.get("introHelp"), "소개 화면 🙋"),
            (s.get("promoIntro"), "소개 화면 홍보 슬롯"),
            (not any((s.get("countdownChrome") or {}).values()), f"카운트다운 중 공지·홍보·🙋 없음 {s.get('countdownChrome')}"),
            (not any((s.get("playChrome") or {}).values()), f"게임 중 공지·홍보·🙋 없음 {s.get('playChrome')}"),
            (s.get("bgPaused"), "백그라운드 → 일시정지"), (s.get("clockStopped"), "일시정지 중 시계 멈춤"),
            (s.get("pauseNotice"), "일시정지 화면 공지 띠"), (s.get("pauseHelp"), "일시정지 화면 🙋"),
            (not s.get("pausePromo"), "일시정지 화면 홍보 없음"),
            (s.get("phase") == "result", f"결과 화면 ({s.get('phase')})"), (s.get("serverOk"), "서버가 결과를 받음"),
            (s.get("submitCalls") == 1, f"제출 1번 ({s.get('submitCalls')})"), (s.get("pendingAfter") == 0, "보관 결과 0"),
            (s.get("resultNotice"), "결과 화면 공지 띠"), (s.get("resultHelp"), "결과 화면 🙋"), (s.get("promoResult"), "결과 화면 홍보 슬롯"),
            (s.get("recordedOnce"), f"서버 기록 1번 {s.get('progress')}"),
        ]
        for k in ("introOverflow", "playOverflow", "resultOverflow"):
            chk.append(((s.get(k) or {}).get("ok"), f"가로 넘침 없음 {k} {s.get(k)}"))
        if w == "375":
            chk += [(s.get("rotateNotice"), "눕힘 안내"), (s.get("rotatePaused"), "눕히면 게임 일시정지"), (s.get("rotateNoticeGone"), "세로로 → 안내 사라짐")]
        if w == "320":
            chk += [(s.get("offlinePending") == 1, f"오프라인: 결과 보관 1 ({s.get('offlinePending')})"),
                    (s.get("offlineStored") == 1, f"오프라인: localStorage 보관 1 ({s.get('offlineStored')})"),
                    (s.get("offlineText"), "오프라인 안내 문구")]
        for ok, label in chk:
            if not ok:
                f.append(f"{w}px: {label}")
        for k in ("promoIntro", "promoResult"):
            if s.get(k):
                promo_sizes.add((w, s[k]["h"]))
    # 같은 폭에서 game_intro·game_result 높이 같음, 폭이 달라도 높이 고정
    hs = {h for _w, h in promo_sizes}
    if len(hs) > 1:
        f.append(f"홍보 슬롯 높이가 일정하지 않음 {sorted(promo_sizes)}")
    if d.get("external"):
        f.append(f"외부 요청 {len(d['external'])}: {d['external'][:3]}")
    if d.get("csp"):
        f.append(f"CSP 위반 {len(d['csp'])}: {d['csp'][:2]}")
    if d.get("errors"):
        f.append(f"페이지 오류 {len(d['errors'])}: {d['errors'][:2]}")
    return f


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--web", default=os.path.join(dart_server.DIST, "web_wasm"))
    ap.add_argument("--web-js", default=os.path.join(dart_server.DIST, "web"), help="perf: JS 렌더러 배포 폴더(없으면 생략)")
    ap.add_argument("--only", default="games,student,ime,perf")
    ap.add_argument("--modules", default="")
    ap.add_argument("--runs", default="all")
    ap.add_argument("--no-semantics-on", dest="semantics_on", action="store_false",
                    help="접근성(semantics) 켠 상태 검사 생략 (기본: 꺼짐=실제 휴대폰 경로 전부 + 켬 상태도 한 번)")
    a = ap.parse_args()
    only = set(a.only.split(","))
    for sem in ("off", "on"):
        os.makedirs(os.path.join(OUT, "shots", "sem_" + sem), exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="cg_mobile_")
    srv = dart_server.DartServer(os.path.join(tmp, "data"), web_dir=a.web, log_path=os.path.join(OUT, "server.log")).start()
    base = srv.base
    results = {"base": base, "web": a.web}
    fails = {}
    try:
        call = admin(base)
        call("POST", "/api/admin/settings", {"mode": "free"})
        games = [g for g in call("GET", "/api/admin/games").get("games", []) if not g.get("archived")]
        call("POST", "/api/admin/games/g_sample/state", {"active": True, "confirm": True})
        mods = [m for m in (a.modules.split(",") if a.modules else sorted({g["module"] for g in games})) if m]
        if "games" in only:
            # semantics 꺼짐(실제 휴대폰 경로)으로 모든 판, 켜짐으로는 모듈마다 첫 판 + 글자판(IME) 게임은 모든 판
            plan = [("off", m, a.runs) for m in mods]
            if a.semantics_on:
                plan += [("on", m, "all" if m in IME_MODULES else "first") for m in mods]
            results["games"] = {"off": {}, "on": {}}
            for sem, m, runs_opt in plan:
                if not os.path.isfile(os.path.join(ROOT, "packages", "games", m, "manifest.json")):
                    continue
                d = node("games.mjs", "--base", base, "--module", m, "--runs", runs_opt, "--semantics", sem,
                         "--shots", os.path.join(OUT, "shots", "sem_" + sem))
                results["games"][sem][m] = d
                fl = verdict_games(d)
                runs = d.get("runs") or []
                print(f"[게임 semantics {sem:3s}] {m:14s} {'통과' if not fl else '실패'}  완주 {sum(1 for r in runs if r.get('ok'))}/{len(runs)}  {d['_sec']}s", flush=True)
                for x in fl:
                    print("    -", x, flush=True)
                if fl:
                    fails[f"games:{sem}:{m}"] = fl
        if "student" in only:
            for sem in (["off", "on"] if a.semantics_on else ["off"]):
                d = node("student.js", base, os.path.join(OUT, "shots", "sem_" + sem), f"--semantics={sem}")
                results.setdefault("student", {})[sem] = d
                fl = verdict_student(d)
                print(f"[학생 흐름 semantics {sem}] {'통과' if not fl else '실패'}  ({d['_sec']}s, 요청 {d.get('requests')}건, 외부 {len(d.get('external') or [])}건)", flush=True)
                for x in fl:
                    print("    -", x, flush=True)
                if fl:
                    fails["student:" + sem] = fl
        if "ime" in only:
            ime = os.path.join(ROOT, "apps", "student_web", "test_e2e", "ime.js")
            d = node(ime, base)
            results["ime"] = d
            ok = bool(d.get("ok"))
            print(f"[한국어 IME] {'통과' if ok else '실패'} {json.dumps(d, ensure_ascii=False)[:300]}", flush=True)
            if not ok:
                fails["ime"] = [json.dumps(d, ensure_ascii=False)[:500]]
        if "perf" in only:
            ids = [g["id"] for g in call("GET", "/api/admin/games").get("games", []) if g.get("active") and not g.get("archived")]
            results["perf"] = {"wasm": node("perf.js", base, "wasm", ",".join(ids), "--frames", "g_catch_gifts,g_snow_maze,g_santa_run")}
            if a.web_js and os.path.isdir(a.web_js):
                srv2 = dart_server.DartServer(os.path.join(tmp, "data_js"), web_dir=a.web_js).start()
                try:
                    c2 = admin(srv2.base)
                    c2("POST", "/api/admin/settings", {"mode": "free"})
                    results["perf"]["js"] = node("perf.js", srv2.base, "js", ",".join(ids), "--frames", "g_catch_gifts,g_snow_maze,g_santa_run")
                finally:
                    srv2.stop()
            for k, v in results["perf"].items():
                c = v.get("cold") or {}
                print(f"[성능 {k}] 첫 접속 {c.get('bytes', 0):,} B (압축 해제 {c.get('decoded', 0):,} B, 파일 {c.get('files')}개), "
                      f"다시 접속 {(v.get('warm') or {}).get('bytes', 0):,} B, 첫 화면 {v.get('firstInteractiveMs')}ms {v.get('fatal', '')}", flush=True)
                for g, s in (v.get("games") or {}).items():
                    fr = s.get("frames4x")
                    print(f"     {g:18s} 추가 {s['bytes']:>9,} B ({s['files']}개) 소개까지 {s['introMs']}ms"
                          + (f"  CPU4x 프레임 평균 {fr['avgMs']}ms 95% {fr['p95Ms']}ms ({fr['fps']}fps)" if fr else ""), flush=True)
    finally:
        srv.stop()
    results["failures"] = fails
    with open(os.path.join(OUT, "results.json"), "w") as f:
        json.dump(results, f, ensure_ascii=False, indent=1)
    print(f"\n결과: {'모두 통과' if not fails else '실패 ' + str(len(fails)) + '묶음'} → {os.path.join(OUT, 'results.json')}")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
