"""서버 부하 테스트 (HTTP 수준). 실제 Wi-Fi 무선 구간은 측정하지 않는다 — 실제 행사장 Wi-Fi 테스트는 별도로 해야 한다.

사용: python tools/loadtest.py --base http://127.0.0.1:8080 --users 60 --admin-pw 관리자비밀번호
- 학생 N명이 동시에 가입 → 지도 조회 → 게임 시작 → (플레이 시간 대기, 그동안 상태 폴링) → 결과 제출(일부는 재전송) → 상점 조회·교환 신청
- 샘플 게임(g_sample)을 자유 모드로 켜고 테스트하며, 끝나면 원래 모드로 되돌린다.
  ※ 실제 행사 DB 가 아닌 테스트용 데이터 폴더(CG_DATA_DIR)로 띄운 서버에 실행하세요.
"""
import argparse
import http.cookiejar
import json
import random
import statistics
import threading
import time
import urllib.request

lat = []
errors = []
lock = threading.Lock()


class Client:
    def __init__(self, base):
        self.base = base
        self.op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))

    def req(self, method, path, body=None, headers=None):
        data = json.dumps(body).encode() if body is not None else None
        r = urllib.request.Request(self.base + path, data=data, method=method)
        r.add_header("Content-Type", "application/json")
        for k, v in (headers or {}).items():
            r.add_header(k, v)
        t = time.perf_counter()
        try:
            with self.op.open(r, timeout=30) as resp:
                out = json.loads(resp.read() or b"{}")
                code = resp.status
        except urllib.error.HTTPError as e:
            out = json.loads(e.read() or b"{}")
            code = e.code
        except Exception as e:   # 연결 실패
            with lock:
                errors.append(f"{path}: {e}")
            return 0, {}
        with lock:
            lat.append((path.split("?")[0], time.perf_counter() - t, code))
        return code, out


HANGUL = "가나다라마바사아자차카타파하"


def student(i, base, play_sec, results):
    c = Client(base)
    name = "부하" + HANGUL[i // 14 % 14] + HANGUL[i % 14] + HANGUL[(i // 196) % 14]
    code, d = c.req("POST", "/api/signup", {"name": name, "grade": random.choice(["초2", "초5", "중1"]), "pin": "1234"})
    if code == 409:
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
    code, r = c.req("POST", "/api/session/submit", body)
    code2, r2 = c.req("POST", "/api/session/submit", body)   # 네트워크 재전송 흉내
    results.append(("submit", r.get("ok"), (r.get("result") or {}).get("coins"), r2.get("duplicate")))
    code, shop = c.req("GET", "/api/shop")
    for p in shop.get("products", [])[:1]:
        c.req("POST", "/api/shop/order", {"product_id": p["id"]})
    c.req("GET", "/api/ranking")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default="http://127.0.0.1:8080")
    ap.add_argument("--users", type=int, default=60)
    ap.add_argument("--admin-pw", required=True)
    ap.add_argument("--play-sec", type=float, default=20)
    a = ap.parse_args()
    adm = Client(a.base)
    H = {"X-CG": "1"}
    code, d = adm.req("POST", "/api/admin/login", {"password": a.admin_pw})
    assert d.get("ok"), "관리자 로그인 실패"
    _, st = adm.req("GET", "/api/admin/settings")
    old_mode = st["settings"]["mode"]
    adm.req("POST", "/api/admin/settings", {"mode": "free"}, H)
    adm.req("POST", "/api/admin/games/g_sample/state", {"active": True, "confirm": True}, H)
    results = []
    t0 = time.time()
    ths = [threading.Thread(target=student, args=(i, a.base, a.play_sec, results)) for i in range(a.users)]
    for t in ths:
        t.start()
        time.sleep(0.02)
    # 관리자 대시보드도 동시에 폴링
    stop = False

    def dash():
        while not stop:
            adm.req("GET", "/api/admin/dashboard")
            time.sleep(5)
    dt = threading.Thread(target=dash)
    dt.start()
    for t in ths:
        t.join()
    stop = True
    dt.join()
    total = time.time() - t0
    adm.req("POST", "/api/admin/settings", {"mode": old_mode}, H)
    ok = sum(1 for r in results if r[0] == "submit" and r[1])
    dup_ok = sum(1 for r in results if r[0] == "submit" and r[3])
    by = {}
    for path, sec, code in lat:
        by.setdefault(path, []).append(sec)
    print(f"동시 사용자 {a.users}명, 전체 {total:.1f}초, 요청 {len(lat)}건, 연결 오류 {len(errors)}건")
    print(f"결과 제출 성공 {ok}/{a.users}, 재전송이 중복으로 처리됨 {dup_ok}/{a.users}")
    codes = {}
    for _p, _s, c in lat:
        codes[c] = codes.get(c, 0) + 1
    print("HTTP 상태 코드:", codes)
    allv = sorted(s for _p, s, _c in lat)
    if allv:
        print(f"전체 응답시간 중앙값 {statistics.median(allv)*1000:.0f}ms, 95% {allv[int(len(allv)*0.95)-1]*1000:.0f}ms, 최대 {allv[-1]*1000:.0f}ms")
    for p, v in sorted(by.items()):
        v.sort()
        print(f"  {p:32s} n={len(v):4d} 중앙값 {statistics.median(v)*1000:6.0f}ms  95% {v[int(len(v)*0.95)-1]*1000:6.0f}ms")
    if errors:
        print("오류 예:", errors[:5])


if __name__ == "__main__":
    main()
