#!/usr/bin/env python3
"""첫 접속 전송량 보고 (원본 / gzip -9 / brotli q11).

사용:
  python size_report.py <빌드 폴더> [firstload.json ...]
firstload.json 은 firstload.js 의 출력(받은 주소 목록). 없으면 빌드 폴더의 기본 첫 접속 묶음을 계산한다.
같은 서버(/api 등)의 응답은 빌드 파일이 아니므로 제외한다.
"""
import gzip
import json
import os
import sys
import urllib.parse

try:
    import brotli
except ImportError:  # 없으면 brotli 열은 비운다
    brotli = None


def sizes(path):
    data = open(path, "rb").read()
    g = len(gzip.compress(data, 9))
    b = len(brotli.compress(data, quality=11)) if brotli else None
    return len(data), g, b


def report(build, rels, title):
    rows, tot = [], [0, 0, 0]
    for rel in rels:
        full = os.path.join(build, rel)
        if not os.path.isfile(full):
            continue
        raw, g, b = sizes(full)
        rows.append((rel, raw, g, b))
        tot[0] += raw
        tot[1] += g
        tot[2] += b or 0
    print(f"\n## {title}\n")
    print("| 파일 | 원본 | gzip | brotli |")
    print("|---|---:|---:|---:|")
    for rel, raw, g, b in rows:
        print(f"| {rel} | {raw:,} | {g:,} | {b:,} |" if b is not None else f"| {rel} | {raw:,} | {g:,} | - |")
    print(f"| **합계** | **{tot[0]:,}** | **{tot[1]:,}** ({tot[1] / 1048576:.2f} MiB) | **{tot[2]:,}** ({tot[2] / 1048576:.2f} MiB) |")
    return {"title": title, "raw": tot[0], "gzip": tot[1], "brotli": tot[2], "files": [r[0] for r in rows]}


def rels_from_urls(urls):
    out = []
    for u in urls:
        p = urllib.parse.urlsplit(u).path
        if p.startswith(("/api/", "/t/", "/l/", "/media/", "/games/")):
            continue
        rel = "index.html" if p in ("/", "") else p.lstrip("/")
        rel = urllib.parse.unquote(rel)
        if rel not in out:
            out.append(rel)
    return out


def main():
    build = sys.argv[1]
    results = []
    if len(sys.argv) > 2:
        for f in sys.argv[2:]:
            d = json.load(open(f))
            results.append(report(build, rels_from_urls(d["urls"]), "실측 첫 접속: " + os.path.basename(f)))
    else:
        base = ["index.html", "flutter_bootstrap.js", "main.dart.js", "assets/FontManifest.json",
                "assets/assets/fonts/CGKorean-Regular.otf", "assets/assets/fonts/CGKorean-Bold.otf", "assets/assets/fonts/CGLatin-Regular.otf",
                "assets/assets/emoji/emoji_index.json", "assets/assets/emoji/emoji_atlas.webp"]
        results.append(report(build, base + ["canvaskit/chromium/canvaskit.js", "canvaskit/chromium/canvaskit.wasm"], "Chromium 계열(CanvasKit chromium)"))
        results.append(report(build, base + ["canvaskit/canvaskit.js", "canvaskit/canvaskit.wasm"], "Safari·Firefox(CanvasKit 일반)"))
    print("\nJSON " + json.dumps(results, ensure_ascii=False))


if __name__ == "__main__":
    main()
