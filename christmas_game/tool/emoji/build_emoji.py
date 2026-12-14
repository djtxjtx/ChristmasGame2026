"""이모지 → 이미지 아틀라스 만들기 (Flutter Web 학생 화면용).

Flutter Web 은 컬러 이모지 글꼴을 싸게 쓸 수 없어서, 화면·데이터에 나오는 이모지를 그림 한 장(아틀라스)으로 만든다.

사용: python tool/emoji/build_emoji.py <twemoji svg 폴더> [--legacy ../legacy_python] [--out apps/student_web/assets/emoji]

- 수집: legacy_python/static/student, games/*, app/seed/*.json, app/*.py, 새 코드(apps/student_web/lib, packages/games/*)
  에서 찾은 이모지 + 관리자 아이콘 선택용 목록(PICKER, 크리스마스·게임·교육 아이콘).
- 키: 이모지 문자열에서 변형 선택자 U+FE0F 를 뺀 것(FE0F 있음/없음 모두 같은 그림). ZWJ·피부색·키캡 조합 그대로 지원.
- 출력: emoji_atlas.webp (가로 COLS 칸, 칸 CELL px) + emoji_index.json {"cell":96,"cols":16,"count":N,"items":{"🎅":0,...},"picker":[...]}
- 그림 저작권: Twemoji graphics © Twitter, Inc and other contributors, CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/).
  npm 묶음(@twemoji/svg)은 MIT. 앱의 '정보' 화면과 apps/student_web/LICENSES.md 에 표시한다.
"""
import argparse
import io
import json
import os
import re
import sys

import cairosvg
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))           # christmas_game/
REPO = os.path.normpath(os.path.join(ROOT, ".."))
CELL = 96
COLS = 16
FE0F = 0xFE0F

# 관리자 아이콘 선택용(게임·보물·상품 아이콘). 크리스마스·겨울·게임·교육·상점.
PICKER = """
🎄 🎅 🤶 🧑‍🎄 🦌 ⛄ ☃️ ❄️ 🌨️ 🎁 🎀 🔔 🕯️ ⭐ 🌟 ✨ 💫 🍪 🥛 🧦 🍭 🍬 🍫 🧁 🎂 🍰 🥧 🍩 🍎 🍊
🎉 🎊 🎈 🪅 🎆 🎇 🧨 🏆 🥇 🥈 🥉 🏅 🎖️ 👑 💎 💍 🪙 💰 🎯 🎲 🧩 🎮 🕹️ 🃏 🀄 🎴 ♟️ 🎳 🏓 ⚽
🏀 ⚾ 🎾 🏐 🛷 ⛸️ 🎿 🏂 🧤 🧣 🧥 🎩 🦄 🐻 🐧 🐶 🐱 🐰 🦊 🐼 🐨 🦉 🐳 🐟 🦋 🌈 ☀️ 🌙 🔥 💧
📚 📖 ✏️ 📝 🖍️ 📐 📏 🔢 🔤 🔡 🧮 🧪 🔬 🔭 🌍 🗺️ 🧭 🎨 🖌️ 🎵 🎶 🎹 🥁 🎺 🎸 🎻 🎤 🧠 💡 🔍
🔑 🗝️ 🔒 🔓 🚪 🏠 🏰 🚀 🛸 🚂 🚗 ✈️ 🎠 🎡 🎢 ⏰ ⌛ 🧸 🪀 🪁 🛍️ 🏷️ 📦 💌 📮 📱 📶 🎟️ 🎫 🖼️
""".split()


def load_twemoji(svg_dir):
    table = {}
    for fn in os.listdir(svg_dir):
        if not fn.endswith(".svg"):
            continue
        cps = tuple(int(x, 16) for x in fn[:-4].split("-"))
        key = tuple(c for c in cps if c != FE0F)
        table.setdefault(key, os.path.join(svg_dir, fn))
    return table


def scan_text(text, table, maxlen):
    found = []
    cps = [ord(c) for c in text]
    i, n = 0, len(cps)
    while i < n:
        hit = None
        # 가장 긴 조합부터 (FE0F 는 건너뛰며 비교)
        j, seq, best_j = i, [], None
        while j < n and len(seq) < maxlen:
            if cps[j] != FE0F:
                seq.append(cps[j])
                if tuple(seq) in table:
                    hit, best_j = tuple(seq), j
            j += 1
        if hit and not (len(hit) == 1 and hit[0] < 0x80):
            found.append(hit)
            i = best_j + 1
        else:
            i += 1
    return found


SCAN_EXT = (".html", ".js", ".css", ".json", ".py", ".dart", ".md")


def collect(paths, table, maxlen):
    out = []
    for base in paths:
        if not os.path.exists(base):
            continue
        files = [base] if os.path.isfile(base) else [os.path.join(d, f) for d, _, fs in os.walk(base) for f in fs]
        for p in sorted(files):
            if not p.endswith(SCAN_EXT) or "/build/" in p or "/.dart_tool/" in p or p.endswith(".g.dart"):
                continue
            try:
                with open(p, encoding="utf-8") as fh:
                    t = fh.read()
            except (UnicodeDecodeError, OSError):
                continue
            # 소스 안의 \\uXXXX 표기도 펼쳐서 본다
            t2 = re.sub(r"\\u\{?([0-9a-fA-F]{4,5})\}?", lambda m: chr(int(m.group(1), 16)), t)
            for seq in scan_text(t2, table, maxlen):
                if seq not in out:
                    out.append(seq)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("svg_dir")
    ap.add_argument("--legacy", default=os.path.join(REPO, "legacy_python"))
    ap.add_argument("--out", default=os.path.join(ROOT, "apps", "student_web", "assets", "emoji"))
    ap.add_argument("--format", default="webp", choices=["webp", "png"])
    a = ap.parse_args()
    table = load_twemoji(a.svg_dir)
    maxlen = max(len(k) for k in table)
    L = a.legacy
    sources = [os.path.join(L, "static", "student"), os.path.join(L, "games"), os.path.join(L, "app", "seed"),
               *[os.path.join(L, "app", f) for f in sorted(os.listdir(os.path.join(L, "app"))) if f.endswith(".py")],
               os.path.join(ROOT, "apps", "student_web", "lib"), os.path.join(ROOT, "packages", "games")]
    legacy_found = collect(sources, table, maxlen)
    picker = []
    for e in PICKER:
        k = tuple(ord(c) for c in e if ord(c) != FE0F)
        if k not in table:
            print("picker emoji not in twemoji:", e, file=sys.stderr)
            continue
        picker.append(k)
    keys = list(legacy_found)
    for k in picker:
        if k not in keys:
            keys.append(k)
    rows = (len(keys) + COLS - 1) // COLS
    atlas = Image.new("RGBA", (COLS * CELL, rows * CELL), (0, 0, 0, 0))
    items = {}
    pad = 4
    for idx, k in enumerate(keys):
        png = cairosvg.svg2png(url=table[k], output_width=CELL - 2 * pad, output_height=CELL - 2 * pad)
        im = Image.open(io.BytesIO(png)).convert("RGBA")
        atlas.paste(im, ((idx % COLS) * CELL + pad, (idx // COLS) * CELL + pad), im)
        items["".join(chr(c) for c in k)] = idx
    os.makedirs(a.out, exist_ok=True)
    name = "emoji_atlas." + a.format
    path = os.path.join(a.out, name)
    if a.format == "webp":
        atlas.save(path, "WEBP", quality=75, method=6, alpha_quality=80)
    else:
        atlas.save(path, "PNG", optimize=True)
    idx = {"cell": CELL, "cols": COLS, "rows": rows, "count": len(keys), "image": name,
           "attribution": "Twemoji graphics (c) Twitter, Inc and other contributors, CC BY 4.0",
           "items": items, "picker": ["".join(chr(c) for c in k) for k in picker]}
    with open(os.path.join(a.out, "emoji_index.json"), "w", encoding="utf-8") as fh:
        json.dump(idx, fh, ensure_ascii=False, separators=(",", ":"))
    print(f"legacy/app emoji {len(legacy_found)}, picker {len(picker)}, total {len(keys)} → {path} {os.path.getsize(path)} bytes")


if __name__ == "__main__":
    main()
