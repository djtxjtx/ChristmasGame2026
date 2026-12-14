#!/usr/bin/env python3
"""학생 웹 E2E 전체 실행기.

1) (선택) Flutter Web 빌드: JS(--no-web-resources-cdn) + Wasm(--wasm, build/web_wasm)
2) 서버 (기본 --server dart): v4 Dart 서버(packages/server)를 임시 데이터 폴더로 띄우고, 빌드를 배포 형태
   (tool/fingerprint_web.py: 해시 이름 + .gz/.br)로 만들어 --web-dir 로 내려 준다 (JS 빌드, Wasm 빌드 각각 서버 1개).
   --server python: legacy Python 서버 + tool/dev_proxy.py (예전 방식)
4) Node Playwright 검사 실행: flow.js(320/375/430) · ime.js · pages.js · setup.js · renderer.js · firstload.js
5) size_report.py 로 첫 접속 전송량(gzip/brotli) 계산, 판정 요약 출력. 실패가 있으면 종료 코드 1.

사용 (christmas_game/apps/student_web 에서):
  python test_e2e/run_all.py              # 빌드 포함
  python test_e2e/run_all.py --skip-build # 이미 빌드된 build/web, build/web_wasm 사용
  python test_e2e/run_all.py --no-wasm    # Wasm 빌드·렌더러 비교 생략
필요: Flutter SDK(PATH 또는 /opt/flutter-sdk/flutter/bin), Node.js + playwright(Chromium), Python 3.
"""
import argparse
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
APP = os.path.dirname(HERE)
ROOT = os.path.abspath(os.path.join(APP, "..", ".."))          # christmas_game
REPO = os.path.dirname(ROOT)                                    # ChristmasGame2026
LEGACY = os.path.join(REPO, "legacy_python")
sys.path.insert(0, os.path.join(ROOT, "test_e2e"))
import dart_server  # noqa: E402


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


def wait_http(url, sec=40):
    t0 = time.time()
    while time.time() - t0 < sec:
        try:
            urllib.request.urlopen(url, timeout=1)
            return True
        except Exception:
            time.sleep(0.25)
    return False


def flutter():
    exe = shutil.which("flutter")
    return exe or "/opt/flutter-sdk/flutter/bin/flutter"


def build(wasm):
    base = [flutter(), "build", "web", "--release", "--no-web-resources-cdn", "--base-href", "/"]
    subprocess.run(base, cwd=APP, check=True)
    if wasm:
        subprocess.run(base + ["--wasm", "-o", os.path.join(APP, "build", "web_wasm")], cwd=APP, check=True)


def node(script, *args, timeout=600):
    r = subprocess.run(["node", os.path.join(HERE, script), *map(str, args)], cwd=HERE, capture_output=True, text=True, timeout=timeout)
    lines = [x for x in r.stdout.strip().splitlines() if x.startswith("{") or x.startswith("[")]
    if not lines:
        return {"fatal": "no output: " + (r.stdout[-400:] + r.stderr[-400:])}
    return json.loads(lines[-1])


class Checker:
    def __init__(self):
        self.rows = []

    def __call__(self, name, ok, detail=""):
        self.rows.append((name, bool(ok), detail))

    @property
    def failed(self):
        return [r for r in self.rows if not r[1]]


def check_flow(c, w, d):
    s = d.get("steps", {})
    c(f"[{w}] 흐름 끝까지 실행", not d.get("fatal"), d.get("fatal", "")[:200])
    c(f"[{w}] 페이지 오류 없음", not d.get("errors"), d.get("errors"))
    c(f"[{w}] 외부 요청 0", not d.get("external"), d.get("external"))
    bad = {k: v.get("bad") for k, v in d.get("overflow", {}).items() if not v.get("ok")}
    c(f"[{w}] 가로 넘침 없음 ({len(d.get('overflow', {}))}개 화면)", not bad, bad)
    c(f"[{w}] 가입 → 지도", "/#/map" in str(s.get("signup")))
    c(f"[{w}] 잘못된 비밀번호 문구", "맞지 않아요" in str(s.get("loginWrongPin")), s.get("loginWrongPin"))
    c(f"[{w}] 로그인", s.get("login") is True)
    c(f"[{w}] 태그 주소 → 미션 소개", "/#/play/" in str(s.get("tagToPlay")), s.get("tagToPlay"))
    c(f"[{w}] 지도 미션 타일", str(s.get("mapTile", "")).startswith("mission "))
    c(f"[{w}] 보물 태그 → 보물 화면", "treasure new" in str((s.get("treasure") or {}).get("label")))
    c(f"[{w}] 상점 신청(예약)", "pending" in str(s.get("orderPending")))
    c(f"[{w}] 승인 후 수령 번호·QR", bool(s.get("pickupQr")), s.get("pickupQr"))
    c(f"[{w}] 랭킹 학년대 탭·순위", len(s.get("rankingTabs") or []) >= 2 and (s.get("rankingRows") or 0) > 0)
    c(f"[{w}] 도움말 언어 계정 저장(ru)", s.get("helpLangAccount") == "ru", s.get("helpLangAccount"))
    h = s.get("helpDomRu") or {}
    c(f"[{w}] 러시아어 도움말 = DOM textContent", h.get("cyr", 0) > 0 and h.get("lang") == "ru", h)
    c(f"[{w}] 공지 띠 표시", s.get("noticeMap") is True)
    c(f"[{w}] 공지 글자 DOM 그대로(⅔)", bool(s.get("noticeDomText")), s.get("noticeDomText"))
    ef = s.get("extFont") or {}
    c(f"[{w}] 확장 한글 글꼴은 필요할 때만", ef.get("before") == 0 and len(ef.get("after") or []) > 0, ef)
    c(f"[{w}] 선생님 도와주세요 요청", str(s.get("helpRequest", "")).startswith("help-status") and s.get("helpRequestAdmin") is True)
    c(f"[{w}] 소개 화면 공지 띠 / 게임 중 숨김", s.get("noticeIntro") is True and s.get("noticeDuringPlay") is False)
    c(f"[{w}] 게임 중 홍보 없음", s.get("promoDuringPlay") is False)
    c(f"[{w}] 게임 중 도와주세요 없음", s.get("helpDuringPlay") is False)
    promo = d.get("promo") or {}
    hs = {k: v and v.get("h") for k, v in promo.items()}
    c(f"[{w}] 홍보 슬롯 고정 크기·화면 안", promo and all(v and v["right"] <= w for v in promo.values()) and len(set(hs.values())) == 1, hs)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--skip-build", action="store_true")
    ap.add_argument("--no-wasm", action="store_true")
    ap.add_argument("--shots", default="")
    ap.add_argument("--server", choices=["dart", "python"], default="dart")
    ap.add_argument("--out", default=os.path.join(APP, "build", "e2e_results.json"))
    a = ap.parse_args()

    if not a.skip_build:
        build(not a.no_wasm)
    procs = []
    data = tempfile.mkdtemp(prefix="cg_student_web_e2e_")
    results = {}
    c = Checker()
    try:
        js_build, wasm_build = os.path.join(APP, "build", "web"), os.path.join(APP, "build", "web_wasm")
        size_build, size_build_wasm = js_build, wasm_build
        wasm_base = ""
        if a.server == "dart":
            # v4 Dart 서버가 배포 형태(해시 이름 + 미리 압축) 빌드를 직접 내려 준다
            js_dist = dart_server.dist_of(js_build, "web")
            srv = dart_server.DartServer(os.path.join(data, "js"), web_dir=js_dist).start()
            procs.append(srv.proc)
            base = srv.base
            size_build = js_dist
            if not a.no_wasm and os.path.isdir(wasm_build):
                wasm_dist = dart_server.dist_of(wasm_build, "web_wasm")
                srv2 = dart_server.DartServer(os.path.join(data, "wasm"), web_dir=wasm_dist).start()
                procs.append(srv2.proc)
                wasm_base = srv2.base
                size_build_wasm = wasm_dist
        else:
            sp = free_port()
            procs.append(subprocess.Popen([sys.executable, "-m", "app.main", "--headless", "--port", str(sp)], cwd=LEGACY,
                                          env=dict(os.environ, CG_DATA_DIR=data), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
            if not wait_http(f"http://127.0.0.1:{sp}/api/ping"):
                raise SystemExit("legacy 서버가 뜨지 않았어요")
            pj = free_port()
            proxy = os.path.join(ROOT, "tool", "dev_proxy.py")
            procs.append(subprocess.Popen([sys.executable, proxy, "--build", js_build,
                                           "--upstream", f"http://127.0.0.1:{sp}", "--port", str(pj), "--quiet"], stdout=subprocess.DEVNULL))
            base = f"http://127.0.0.1:{pj}"
            if not a.no_wasm and os.path.isdir(wasm_build):
                pw = free_port()
                procs.append(subprocess.Popen([sys.executable, proxy, "--build", wasm_build,
                                               "--upstream", f"http://127.0.0.1:{sp}", "--port", str(pw), "--quiet"], stdout=subprocess.DEVNULL))
                wasm_base = f"http://127.0.0.1:{pw}"
        wait_http(base + "/")
        print(f"서버: {a.server} ({base}{', wasm ' + wasm_base if wasm_base else ''})", flush=True)

        for w in (320, 375, 430):
            t0 = time.time()
            d = node("flow.js", base, w, a.shots)
            d["sec"] = round(time.time() - t0, 1)
            results[f"flow_{w}"] = d
            check_flow(c, w, d)

        d = node("ime.js", base)
        results["ime"] = d
        c("한글 IME 조합(CDP imeSetComposition/insertText)", d.get("ok") is True, d.get("checks"))

        d = node("pages.js", base)
        results["pages"] = d
        k = d.get("checks", {})
        c("/board 해시 밖 주소", (k.get("board") or {}).get("mode", "") .startswith("board-mode"), k.get("board"))
        c("/board?mode=awards 시상 화면", (k.get("awards") or {}).get("shown") is True)
        c("/net-test 해시 밖 주소", "서버 연결 성공" in str((k.get("netTest") or {}).get("result")), k.get("netTest"))
        c("없는 태그 → 안내 화면(/#/msg)", "/#/msg" in str((k.get("unknownTag") or {}).get("url")))
        c("잘못된 로그인 QR → 안내 화면", "/#/msg" in str(k.get("badLoginLink")))
        c("/setup 도우미 없음 화면", k.get("setupNoHelper") is True)
        c("정보 화면 라이선스(Pretendard OFL·Twemoji CC BY 4.0)", (k.get("about") or {}).get("pretendard") and (k.get("about") or {}).get("twemoji"))
        c("옛 화면 주소(/ranking) → /#/ranking", k.get("legacyPath") == "/#/ranking", k.get("legacyPath"))
        c("서비스 워커·PWA manifest 없음", k.get("serviceWorkers") == 0 and k.get("manifestLink") is False, k.get("serviceWorkers"))
        vp = str(k.get("viewport"))
        c("확대 허용(viewport 에 user-scalable=no 없음, maximum-scale>1)", "user-scalable=no" not in vp and "maximum-scale=1.0" not in vp and "maximum-scale=1," not in vp, vp)
        # 헤드리스 Chromium 은 CDP 핀치 흉내로 일반 HTML 도 확대되지 않아(scale 1) 실제 확대는 판정하지 않는다 → 미검증
        c("핀치 확대를 막지 않음(body touch-action 에 pinch-zoom)", "pinch-zoom" in str(k.get("touchAction")) or k.get("touchAction") in ("auto", "manipulation"),
          f"touch-action={k.get('touchAction')} (CDP 핀치 흉내 scale={k.get('pinchScale')}, 실제 확대 미검증)")
        c("기타 화면 외부 요청 0 · 오류 없음", not d.get("external") and not d.get("errors") and not d.get("fatal"), d.get("fatal") or d.get("errors"))

        d = node("setup.js", base)
        results["setup"] = d
        k = d.get("checks", {})
        c("태그 등록 도우미 흐름", not d.get("fatal") and k.get("scanOk") and (k.get("saved") or {}).get("location") == "2층 복도" and k.get("ended"),
          d.get("fatal") or k)
        c("도우미 주소 = 진짜 DOM <input readonly>", (k.get("domUrlInput") or {}).get("readOnly") is True)

        fl = node("firstload.js", base, "/join")
        results["firstload_js"] = fl
        c("첫 접속 외부 요청 0 (JS 빌드)", not fl.get("external"), fl.get("external"))
        paths = [os.path.join(tempfile.gettempdir(), "cg_fl_js.json")]
        json.dump(fl, open(paths[0], "w"))
        rep = subprocess.run([sys.executable, os.path.join(HERE, "size_report.py"), size_build, paths[0]],
                             capture_output=True, text=True).stdout
        size = json.loads(rep.split("JSON ", 1)[1])
        results["size_js"] = size
        print(rep.split("JSON ", 1)[0])
        c("첫 접속 gzip ≤ 5MB (JS 빌드, Chromium)", size[0]["gzip"] <= 5 * 1024 * 1024, f"{size[0]['gzip']:,} B")
        rep2 = subprocess.run([sys.executable, os.path.join(HERE, "size_report.py"), os.path.join(APP, "build", "web")],
                              capture_output=True, text=True).stdout
        print(rep2.split("JSON ", 1)[0])
        results["size_js_estimate"] = json.loads(rep2.split("JSON ", 1)[1])

        if wasm_base:
            flw = node("firstload.js", wasm_base, "/join")
            results["firstload_wasm"] = flw
            p2 = os.path.join(tempfile.gettempdir(), "cg_fl_wasm.json")
            json.dump(flw, open(p2, "w"))
            rep3 = subprocess.run([sys.executable, os.path.join(HERE, "size_report.py"), size_build_wasm, p2],
                                  capture_output=True, text=True).stdout
            print(rep3.split("JSON ", 1)[0])
            results["size_wasm"] = json.loads(rep3.split("JSON ", 1)[1])
            rr = node("renderer.js", base, wasm_base)
            results["renderer"] = rr
            print("\n## 렌더러\n")
            print("| 경우 | WasmGC | 받은 코드 | 엔진 | 첫 화면 | 외부 요청 |")
            print("|---|---|---|---|---|---|")
            for r in rr if isinstance(rr, list) else []:
                print(f"| {r['variant']} | {'있음' if r['wasmGC'] else '없음'} | {r['main']} | {r['engine']} | {'✅' if r['shown'] else '❌'} {r['firstScreenMs']}ms | {r['external']} |")
            nogc = [r for r in rr if isinstance(rr, list) and "흉내" in r["variant"]] if isinstance(rr, list) else []
            c("WasmGC 없으면 JS + CanvasKit 로 대체", nogc and nogc[0]["main"].startswith("main.dart.js") and nogc[0]["shown"], nogc)
            rows_ = rr if isinstance(rr, list) else []
            c("모든 렌더러 경우 화면 표시 · CSP 위반 0 · 외부 요청 0", rows_ and all(r["shown"] and not r.get("csp") and not r["external"] for r in rows_),
              [(r["variant"], r["shown"], r.get("csp"), r["external"]) for r in rows_])
    finally:
        for p in procs:
            p.terminate()
        for p in procs:
            try:
                p.wait(10)
            except Exception:
                p.kill()
        shutil.rmtree(data, ignore_errors=True)

    os.makedirs(os.path.dirname(a.out), exist_ok=True)
    json.dump({"checks": [{"name": n, "ok": o, "detail": str(dt)[:500]} for n, o, dt in c.rows], "results": results},
              open(a.out, "w"), ensure_ascii=False, indent=1)
    print("\n## 판정\n")
    for n, o, dt in c.rows:
        print(f"{'PASS' if o else 'FAIL'}  {n}" + ("" if o else f"   — {str(dt)[:300]}"))
    print(f"\n{len(c.rows) - len(c.failed)}/{len(c.rows)} 통과  (자세한 결과: {a.out})")
    sys.exit(1 if c.failed else 0)


if __name__ == "__main__":
    main()
