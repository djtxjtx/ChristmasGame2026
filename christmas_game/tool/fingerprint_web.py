#!/usr/bin/env python3
"""Flutter Web 빌드 → 배포용 폴더 (내용 해시 이름 + 미리 압축). 표준 라이브러리 (+ 있으면 brotli 모듈).

Flutter 는 main.dart.js·canvaskit 처럼 늘 같은 이름으로 파일을 만들어서 브라우저가 오래 캐시하면 새 빌드를 못 받는다.
이 도구는 캐시해도 되는 파일을 **내용 해시가 들어간 이름**으로 바꾸고 참조를 고친다. 서버(packages/server
lib/src/student_web.dart)는 이름에 해시(`.<16자리 16진수>.` 또는 `.<해시>/` 폴더)가 있으면
`Cache-Control: public, max-age=31536000, immutable`, index.html 은 `no-cache` 로 준다.

  index.html                         → 그대로 (no-cache). flutter_bootstrap.js·favicon 참조만 고침
  flutter_bootstrap.js               → flutter_bootstrap.<h>.js  (buildConfig 의 main 경로 + loader config 에
                                       canvasKitBaseUrl·assetBase 를 넣음)
  main.dart.js                       → main.dart.<h>.js   (안의 지연 조각 이름 "main.dart.js_N.part.js" 를 새 이름으로)
  main.dart.js_N.part.js             → main.dart.js_N.part.<h>.js  (dart2js 는 main 스크립트 폴더 + 이 이름으로 불러온다)
  main.dart.wasm / main.dart.mjs     → main.dart.<h>.wasm / main.dart.<h>.mjs  (Wasm 빌드일 때)
  canvaskit/**                       → canvaskit.<h>/**   (폴더째, 엔진은 canvasKitBaseUrl 아래에서 찾는다)
  assets/**                          → res.<h>/assets/**  (엔진은 assetBase + "assets/<키>" 로 찾는다)
  favicon.png                        → favicon.<h>.png
  *.map, *.symbols, flutter.js(부트스트랩에 이미 들어 있음) → 배포하지 않음

그다음 압축하면 작아지는 파일마다 `<파일>.gz`(gzip -9) 와 `<파일>.br`(brotli 11, 모듈이 있을 때)을 옆에 만든다.
이미 압축된 그림(png/jpg/webp/gif)·woff2 는 압축하지 않는다. 결과 목록은 `fingerprint.json`.

사용:  python tool/fingerprint_web.py <빌드 폴더> <출력 폴더>
"""
import concurrent.futures
import gzip
import hashlib
import json
import os
import re
import shutil
import sys

try:
    import brotli  # type: ignore
except Exception:  # pragma: no cover
    brotli = None

HASH_LEN = 16
SKIP_EXT = (".map", ".symbols")
SKIP_NAMES = {"flutter.js"}
NO_COMPRESS_EXT = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".woff2", ".gz", ".br", ".zip", ".mp4", ".webm", ".mp3", ".ogg"}
MIN_COMPRESS = 512


def h(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()[:HASH_LEN]


def read(p):
    with open(p, "rb") as f:
        return f.read()


def write(p, data: bytes):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "wb") as f:
        f.write(data)


def tree_files(root):
    out = []
    for dp, _, files in os.walk(root):
        for f in files:
            full = os.path.join(dp, f)
            rel = os.path.relpath(full, root).replace(os.sep, "/")
            if rel.endswith(SKIP_EXT):
                continue
            out.append(rel)
    return sorted(out)


def tree_hash(root):
    d = hashlib.sha256()
    for rel in tree_files(root):
        d.update(rel.encode() + b"\0" + hashlib.sha256(read(os.path.join(root, rel))).digest())
    return d.hexdigest()[:HASH_LEN]


def copy_tree(src, dst):
    for rel in tree_files(src):
        write(os.path.join(dst, rel), read(os.path.join(src, rel)))


def _compress_one(p):
    """(원래 크기, .gz 만듦, .br 만듦)"""
    ext = os.path.splitext(p)[1].lower()
    data = read(p)
    if ext in NO_COMPRESS_EXT or len(data) < MIN_COMPRESS:
        return len(data), 0, 0
    did_gz = did_br = 0
    gz = gzip.compress(data, compresslevel=9, mtime=0)
    if len(gz) < len(data) * 0.95:
        write(p + ".gz", gz)
        did_gz = 1
    if brotli is not None:
        br = brotli.compress(data, quality=11)
        if len(br) < len(data) * 0.95:
            write(p + ".br", br)
            did_br = 1
    return len(data), did_gz, did_br


def fingerprint(build, out):
    build = os.path.abspath(build)
    out = os.path.abspath(out)
    if os.path.exists(out):
        shutil.rmtree(out)
    os.makedirs(out)
    mapping = {}

    # 1) 지연 조각 (dart2js)
    part_re = re.compile(r"main\.dart\.js_(\d+)\.part\.js")
    parts = {}
    stale = []
    for f in os.listdir(build):
        if part_re.fullmatch(f):
            data = read(os.path.join(build, f))
            parts[f] = (f[: -len(".js")] + "." + h(data) + ".js", data)

    # 2) main.dart.js (조각 이름 바꾼 뒤 해시)
    builds_paths = {}
    mj = os.path.join(build, "main.dart.js")
    if os.path.exists(mj):
        text = read(mj).decode("utf-8")
        # 예전 빌드에서 남은 조각(flutter build 는 출력 폴더를 비우지 않는다)은 main.dart.js 가 부르지 않으니 빼고,
        # main.dart.js 가 부르는데 파일이 없는 조각은 오류.
        stale = sorted(p for p in parts if p not in text)  # noqa: F841 (아래 handled 에서 씀)
        if stale:
            print(f"  (예전 빌드에서 남은 조각 {len(stale)}개 제외: {stale[:5]})")
            for p in stale:
                del parts[p]
        absent = sorted({m.group(0) for m in part_re.finditer(text)} - set(parts))
        if absent:
            raise SystemExit(f"main.dart.js 가 부르는 지연 조각 파일이 없습니다: {absent[:3]}")
        if parts and not part_re.search(text):
            raise SystemExit("main.dart.js 에 지연 조각 이름이 없습니다 (dart2js 형식이 바뀌었나요?)")
        for f, (new, pdata) in parts.items():
            write(os.path.join(out, new), pdata)
            mapping[f] = new
        text = part_re.sub(lambda m: parts[m.group(0)][0], text)
        data = text.encode("utf-8")
        new = "main.dart." + h(data) + ".js"
        write(os.path.join(out, new), data)
        mapping["main.dart.js"] = builds_paths["mainJsPath"] = new

    # 3) Wasm 빌드
    for name, key, ext in (("main.dart.wasm", "mainWasmPath", ".wasm"), ("main.dart.mjs", "jsSupportRuntimePath", ".mjs")):
        p = os.path.join(build, name)
        if os.path.exists(p):
            data = read(p)
            new = "main.dart." + h(data) + ext
            write(os.path.join(out, new), data)
            mapping[name] = builds_paths[key] = new

    # 4) canvaskit/ → canvaskit.<h>/ , assets/ → res.<h>/assets/
    ck_dir = ""
    if os.path.isdir(os.path.join(build, "canvaskit")):
        ck_dir = "canvaskit." + tree_hash(os.path.join(build, "canvaskit"))
        copy_tree(os.path.join(build, "canvaskit"), os.path.join(out, ck_dir))
        mapping["canvaskit/"] = ck_dir + "/"
    res_dir = ""
    if os.path.isdir(os.path.join(build, "assets")):
        res_dir = "res." + tree_hash(os.path.join(build, "assets"))
        copy_tree(os.path.join(build, "assets"), os.path.join(out, res_dir, "assets"))
        mapping["assets/"] = res_dir + "/assets/"

    # 5) flutter_bootstrap.js
    bs = read(os.path.join(build, "flutter_bootstrap.js")).decode("utf-8")
    m = re.search(r"_flutter\.buildConfig = (\{.*?\});\n", bs)
    if not m:
        raise SystemExit("flutter_bootstrap.js 에서 _flutter.buildConfig 를 찾지 못했습니다")
    cfg = json.loads(m.group(1))
    for b in cfg.get("builds", []):
        for k in ("mainJsPath", "mainWasmPath", "jsSupportRuntimePath"):
            if k in b and k in builds_paths:
                b[k] = builds_paths[k]
        if b.get("compileTarget") == "dart2js" and "mainJsPath" not in b and "mainJsPath" in builds_paths:
            b["mainJsPath"] = builds_paths["mainJsPath"]
    bs = bs[: m.start(1)] + json.dumps(cfg, separators=(",", ":")) + bs[m.end(1):]
    inject = []
    if ck_dir:
        inject.append(f'canvasKitBaseUrl: "{ck_dir}/"')
    if res_dir:
        inject.append(f'assetBase: "{res_dir}/"')
    if inject:
        n = bs.count("config: {")
        if n != 1:
            raise SystemExit(f"flutter_bootstrap.js 의 loader.load({{config: {{ … }}}}) 가 1개여야 합니다 (찾은 수 {n})")
        bs = bs.replace("config: {", "config: {\n    " + ",\n    ".join(inject) + ",  // tool/fingerprint_web.py", 1)
    data = bs.encode("utf-8")
    bs_name = "flutter_bootstrap." + h(data) + ".js"
    write(os.path.join(out, bs_name), data)
    mapping["flutter_bootstrap.js"] = bs_name

    # 6) favicon + index.html
    idx = read(os.path.join(build, "index.html")).decode("utf-8")
    fav = os.path.join(build, "favicon.png")
    if os.path.exists(fav):
        data = read(fav)
        fav_name = "favicon." + h(data) + ".png"
        write(os.path.join(out, fav_name), data)
        mapping["favicon.png"] = fav_name
        idx = idx.replace('href="favicon.png"', f'href="{fav_name}"')
    if 'src="flutter_bootstrap.js"' not in idx:
        raise SystemExit('index.html 에 src="flutter_bootstrap.js" 가 없습니다')
    idx = idx.replace('src="flutter_bootstrap.js"', f'src="{bs_name}"')
    write(os.path.join(out, "index.html"), idx.encode("utf-8"))

    # 7) 나머지(이름 그대로, 짧은 캐시): version.json, flutter_service_worker.js 등
    handled = set(parts) | set(stale) | {"main.dart.js", "main.dart.wasm", "main.dart.mjs", "flutter_bootstrap.js", "favicon.png", "index.html"}
    for rel in tree_files(build):
        top = rel.split("/")[0]
        if top in ("canvaskit", "assets") or rel in handled or rel in SKIP_NAMES:
            continue
        write(os.path.join(out, rel), read(os.path.join(build, rel)))

    # 8) 미리 압축 (파일마다 병렬)
    stats = {"files": 0, "raw": 0, "gz": 0, "br": 0}
    files = [os.path.join(out, rel) for rel in tree_files(out)]
    with concurrent.futures.ProcessPoolExecutor() as ex:
        for size, did_gz, did_br in ex.map(_compress_one, files):
            stats["files"] += 1
            stats["raw"] += size
            stats["gz"] += did_gz
            stats["br"] += did_br
    manifest = {"mapping": mapping, "stats": stats, "brotli": brotli is not None}
    write(os.path.join(out, "fingerprint.json"), json.dumps(manifest, ensure_ascii=False, indent=1).encode("utf-8"))
    return manifest


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(64)
    m = fingerprint(sys.argv[1], sys.argv[2])
    s = m["stats"]
    print(f"fingerprint: {len(m['mapping'])}개 이름 바꿈, 파일 {s['files']}개 {s['raw']:,} B, .gz {s['gz']}개, .br {s['br']}개"
          + ("" if m["brotli"] else " (brotli 모듈 없음 → .br 생략)"))


if __name__ == "__main__":
    main()
