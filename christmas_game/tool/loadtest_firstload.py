"""첫 접속 부하 테스트: 휴대폰 N대(기본 50)가 동시에 빈 캐시로 학생 웹을 처음 여는 상황 (HTTP 수준, Wi-Fi 무선 구간 제외).

1) 실제 브라우저(Chromium, test_e2e 의 firstload.js)로 한 번 열어서 첫 화면이 받는 파일 목록을 얻는다(렌더러별로 다름).
2) 그 목록을 N개 가상 휴대폰이 동시에 받는다. 휴대폰마다 브라우저처럼 연결 6개(HTTP/1.1 keep-alive),
   Accept-Encoding: br, gzip. 휴대폰별 완료 시간과 받은 바이트, 오류를 센다.

사용:
  python3 tool/loadtest_firstload.py --spawn [--web build/e2e_dist/web_wasm] [--phones 50]
  python3 tool/loadtest_firstload.py --base http://127.0.0.1:8080
결과: 사람용 요약 + 마지막 줄 'JSON {...}'
"""
import argparse
import http.client
import json
import os
import queue
import statistics
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "test_e2e"))
FIRSTLOAD_JS = os.path.join(ROOT, "apps", "student_web", "test_e2e", "firstload.js")
NODE_PATH = "/opt/node-tools/node_modules"


def browser_urls(base, path="/join"):
    env = dict(os.environ)
    env["NODE_PATH"] = env.get("NODE_PATH", NODE_PATH)
    r = subprocess.run(["node", FIRSTLOAD_JS, base, path], capture_output=True, text=True, timeout=120, env=env)
    line = [ln for ln in r.stdout.splitlines() if ln.startswith("{")]
    if not line:
        raise SystemExit("firstload.js 실패: " + r.stderr[-1500:])
    d = json.loads(line[-1])
    paths = []
    for u in d["urls"]:
        pu = urllib.parse.urlsplit(u)
        if pu.scheme not in ("http", "https"):
            continue
        pth = pu.path + ("?" + pu.query if pu.query else "")
        if pth.startswith("/api/"):
            continue   # API 는 tool/loadtest.py 가 따로 잰다
        if pth not in paths:
            paths.append(pth)
    return paths, d.get("external", [])


def phone(host, port, paths, conns, res):
    q = queue.Queue()
    for p in paths:
        q.put(p)
    stat = {"bytes": 0, "files": 0, "errors": [], "enc": {}}
    lock = threading.Lock()

    def worker():
        c = None
        while True:
            try:
                p = q.get_nowait()
            except queue.Empty:
                break
            for attempt in (1, 2):
                try:
                    if c is None:
                        c = http.client.HTTPConnection(host, port, timeout=60)
                    c.request("GET", p, headers={"Accept-Encoding": "br, gzip", "User-Agent": "cg-loadtest"})
                    r = c.getresponse()
                    body = r.read()
                    with lock:
                        stat["files"] += 1
                        stat["bytes"] += len(body)
                        e = r.getheader("Content-Encoding") or "identity"
                        stat["enc"][e] = stat["enc"].get(e, 0) + 1
                        if r.status != 200:
                            stat["errors"].append(f"{p} {r.status}")
                    break
                except Exception as ex:   # 연결 끊김 → 한 번 다시 연결
                    if c:
                        c.close()
                    c = None
                    if attempt == 2:
                        with lock:
                            stat["errors"].append(f"{p} {type(ex).__name__}: {ex}")
        if c:
            c.close()

    t0 = time.perf_counter()
    ths = [threading.Thread(target=worker) for _ in range(conns)]
    for t in ths:
        t.start()
    for t in ths:
        t.join()
    stat["sec"] = time.perf_counter() - t0
    res.append(stat)


def run(base, phones, conns, paths):
    u = urllib.parse.urlsplit(base)
    res = []
    t0 = time.perf_counter()
    ths = [threading.Thread(target=phone, args=(u.hostname, u.port or 80, paths, conns, res)) for _ in range(phones)]
    for t in ths:
        t.start()
    for t in ths:
        t.join()
    wall = time.perf_counter() - t0
    secs = sorted(r["sec"] for r in res)
    errs = [e for r in res for e in r["errors"]]
    enc = {}
    for r in res:
        for k, v in r["enc"].items():
            enc[k] = enc.get(k, 0) + v
    total = sum(r["bytes"] for r in res)
    out = {
        "phones": phones, "conns_per_phone": conns, "files_per_phone": len(paths),
        "bytes_per_phone": res[0]["bytes"] if res else 0, "total_bytes": total,
        "wall_sec": round(wall, 2), "p50_sec": round(statistics.median(secs), 2),
        "p95_sec": round(secs[max(0, int(len(secs) * 0.95) - 1)], 2), "max_sec": round(secs[-1], 2),
        "throughput_MBps": round(total / wall / 1e6, 1), "errors": len(errs), "error_examples": errs[:5],
        "content_encoding": enc,
    }
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base")
    ap.add_argument("--spawn", action="store_true", help="임시 데이터 폴더로 Dart 서버를 띄워서 시험")
    ap.add_argument("--web", default=os.path.join(ROOT, "build", "e2e_dist", "web_wasm"), help="--spawn 때 쓸 배포 폴더")
    ap.add_argument("--phones", type=int, default=50)
    ap.add_argument("--conns", type=int, default=6)
    ap.add_argument("--path", default="/join")
    a = ap.parse_args()
    srv = None
    base = a.base
    if a.spawn or not base:
        import dart_server
        tmp = tempfile.mkdtemp(prefix="cg_fl_")
        srv = dart_server.DartServer(os.path.join(tmp, "data"), web_dir=a.web, log_path=os.path.join(tmp, "server.log")).start()
        base = srv.base
    try:
        paths, external = browser_urls(base, a.path)
        out = run(base, a.phones, a.conns, paths)
        out["external_requests"] = len(external)
        out["paths"] = paths
        print(f"휴대폰 {a.phones}대 동시 첫 접속 ({base}, 연결 {a.conns}개씩): 파일 {len(paths)}개, 한 대당 {out['bytes_per_phone']:,} B")
        print(f"  전체 {out['total_bytes']:,} B, 걸린 시간 {out['wall_sec']}초 ({out['throughput_MBps']} MB/s)")
        print(f"  휴대폰별 완료 시간 중앙값 {out['p50_sec']}초, 95% {out['p95_sec']}초, 최대 {out['max_sec']}초, 오류 {out['errors']}건")
        print(f"  압축: {out['content_encoding']}, 외부 요청 {len(external)}건")
        print("JSON " + json.dumps(out, ensure_ascii=False))
        sys.exit(0 if out["errors"] == 0 and not external else 1)
    finally:
        if srv:
            srv.stop()


if __name__ == "__main__":
    main()
