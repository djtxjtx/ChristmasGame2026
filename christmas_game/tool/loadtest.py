"""게임 진행 API 부하 테스트 (Dart 서버용, legacy_python/tools/loadtest.py 시나리오 이식). HTTP 수준만 잰다 — 실제 Wi-Fi 무선 구간은 아님.

학생 N명이 동시에 가입 → 지도 → 홍보 → 게임 시작 → (플레이 시간 동안 상태 폴링) → 결과 제출 + 같은 결과 재전송(중복 처리 확인)
→ 상점 조회·교환 신청 → 랭킹. 관리자 대시보드도 5초마다 함께 폴링한다. 샘플 게임(g_sample)을 자유 모드로 켜고, 끝나면 모드를 되돌린다.

사용:
  python3 tool/loadtest.py --spawn                      # 임시 데이터 폴더로 Dart 서버를 직접 띄워서 시험 (권장)
  python3 tool/loadtest.py --base http://127.0.0.1:8080 --admin-pw <비번>   # 이미 떠 있는 시험용 서버(CG_DATA_DIR 분리)
"""
import argparse
import http.cookiejar
import json
import os
import random
import statistics
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request

lat, errors = [], []
lock = threading.Lock()
HANGUL = "가나다라마바사아자차카타파하"


class Client:
    def __init__(self, base):
        self.base = base
        self.op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()),
                                              urllib.request.ProxyHandler({}))

    def req(self, method, path, body=None, headers=None):
        data = json.dumps(body).encode() if body is not None else None
        r = urllib.request.Request(self.base + path, data=data, method=method)
        r.add_header("Content-Type", "application/json")
        r.add_header("X-CG", "1")
        for k, v in (headers or {}).items():
            r.add_header(k, v)
        t = time.perf_counter()
        try:
            with self.op.open(r, timeout=30) as resp:
                raw, code = resp.read(), resp.status
        except urllib.error.HTTPError as e:
            raw, code = e.read(), e.code
        except Exception as e:  # 연결 실패
            with lock:
                errors.append(f"{path}: {e}")
            return 0, {}
        with lock:
            lat.append((path.split("?")[0], time.perf_counter() - t, code))
        try:
            return code, json.loads(raw or b"{}")
        except ValueError:
            return code, {}


def student(i, base, play_sec, results):
    c = Client(base)
    name = "부하" + HANGUL[i // 14 % 14] + HANGUL[i % 14] + HANGUL[(i // 196) % 14]
    code, d = c.req("POST", "/api/signup", {"name": name, "grade": random.choice(["초2", "초5", "중1"]), "pin": "1234"})
    if code == 409 or not d.get("ok"):
        c.req("POST", "/api/login", {"name": name, "pin": "1234"})
    c.req("GET", "/api/map")
    c.req("GET", "/api/promo?slots=map_banner")
    code, s = c.req("POST", "/api/session/start", {"game_id": "g_sample"})
    if not s.get("ok"):
        results.append(("start_fail", s))
        return
    end = time.time() + play_sec
    while time.time() < end:
        time.sleep(min(5, max(0.1, end - time.time())))
        c.req("GET", "/api/me/status")
    body = {"session_id": s["session_id"], "submit_key": s["submit_key"], "result": {"score": 12, "taps": 12}}
    _, r = c.req("POST", "/api/session/submit", body)
    _, r2 = c.req("POST", "/api/session/submit", body)  # 네트워크 재전송 흉내
    results.append(("submit", r.get("ok"), (r.get("result") or {}).get("coins"), r2.get("duplicate"), r))
    _, shop = c.req("GET", "/api/shop")
    for p in shop.get("products", [])[:1]:
        c.req("POST", "/api/shop/order", {"product_id": p["id"]})
    c.req("GET", "/api/ranking")


def run(base, users, admin_pw, play_sec):
    adm = Client(base)
    _, d = adm.req("POST", "/api/admin/login", {"password": admin_pw})
    assert d.get("ok"), f"관리자 로그인 실패: {d}"
    _, st = adm.req("GET", "/api/admin/settings")
    old_mode = st["settings"]["mode"]
    adm.req("POST", "/api/admin/settings", {"mode": "free"})
    adm.req("POST", "/api/admin/games/g_sample/state", {"active": True, "confirm": True})
    results = []
    t0 = time.time()
    ths = [threading.Thread(target=student, args=(i, base, play_sec, results)) for i in range(users)]
    for t in ths:
        t.start()
        time.sleep(0.02)
    stop = [False]

    def dash():
        while not stop[0]:
            adm.req("GET", "/api/admin/dashboard")
            time.sleep(5)
    dt = threading.Thread(target=dash)
    dt.start()
    for t in ths:
        t.join()
    stop[0] = True
    dt.join()
    total = time.time() - t0
    adm.req("POST", "/api/admin/settings", {"mode": old_mode})
    ok = sum(1 for r in results if r[0] == "submit" and r[1])
    dup_ok = sum(1 for r in results if r[0] == "submit" and r[3])
    codes = {}
    for _p, _s, c in lat:
        codes[c] = codes.get(c, 0) + 1
    allv = sorted(s for _p, s, _c in lat)
    print(f"동시 사용자 {users}명, 전체 {total:.1f}초, 요청 {len(lat)}건, 연결 오류 {len(errors)}건")
    print(f"결과 제출 성공 {ok}/{users}, 재전송이 중복으로 처리됨 {dup_ok}/{users}")
    print("HTTP 상태 코드:", codes)
    if allv:
        print(f"전체 응답시간 중앙값 {statistics.median(allv)*1000:.0f}ms, 95% {allv[max(0, int(len(allv)*0.95)-1)]*1000:.0f}ms, 최대 {allv[-1]*1000:.0f}ms")
    by = {}
    for path, sec, _c in lat:
        by.setdefault(path, []).append(sec)
    for p, v in sorted(by.items()):
        v.sort()
        print(f"  {p:32s} n={len(v):4d} 중앙값 {statistics.median(v)*1000:6.0f}ms  95% {v[max(0, int(len(v)*0.95)-1)]*1000:6.0f}ms")
    fails = [r for r in results if r[0] != "submit" or not r[1]]
    if fails:
        print("실패 예:", [str(f)[:200] for f in fails[:3]])
    if errors:
        print("오류 예:", errors[:5])
    return {"users": users, "total_sec": round(total, 1), "requests": len(lat), "errors": len(errors),
            "submit_ok": ok, "dup_ok": dup_ok, "codes": codes}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base")
    ap.add_argument("--users", type=int, default=60)
    ap.add_argument("--admin-pw", default="teacher123")
    ap.add_argument("--play-sec", type=float, default=20)
    ap.add_argument("--spawn", action="store_true", help="임시 데이터 폴더로 Dart 서버를 띄워 시험")
    a = ap.parse_args()
    srv = None
    base = a.base
    if a.spawn or not base:
        sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "test_e2e"))
        import dart_server
        tmp = tempfile.mkdtemp(prefix="cg_load_")
        srv = dart_server.DartServer(os.path.join(tmp, "data"), log_path=os.path.join(tmp, "server.log"))
        srv.start()
        base = srv.base
        # 새 데이터 폴더: 로컬 접속이므로 최초 비밀번호 설정 가능
        Client(base).req("POST", "/api/admin/setup", {"password": a.admin_pw})
    try:
        out = run(base, a.users, a.admin_pw, a.play_sec)
        print("JSON " + json.dumps(out, ensure_ascii=False))
        sys.exit(0 if out["errors"] == 0 and out["submit_ok"] == a.users and out["dup_ok"] == a.users else 1)
    finally:
        if srv:
            srv.stop()


if __name__ == "__main__":
    main()
