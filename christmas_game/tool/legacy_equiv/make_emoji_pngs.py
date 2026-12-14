"""게임 패키지 assets/emoji/ 에 필요한 Twemoji 그림(PNG)만 만든다 (게임 그림판(CustomPainter) 안에서 쓰는 이모지).

  python3 make_emoji_pngs.py <twemoji svg 폴더> <모듈> <이모지...> [--px 128]

파일 이름: 이모지 코드 포인트(FE0F 제외)를 '-' 로 이은 16진수.png (예: 🎅 → 1f385.png).
그림 저작권: Twemoji graphics (c) Twitter, Inc and other contributors, CC BY 4.0.
"""
import io
import os
import sys

import cairosvg
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))


def key(e):
    return "-".join("%x" % ord(c) for c in e if ord(c) != 0xFE0F)


def main():
    args = sys.argv[1:]
    px = 128
    if "--px" in args:
        i = args.index("--px")
        px = int(args[i + 1])
        del args[i:i + 2]
    svg_dir, module, emojis = args[0], args[1], args[2:]
    out = os.path.join(ROOT, "packages", "games", module, "assets", "emoji")
    os.makedirs(out, exist_ok=True)
    for e in emojis:
        k = key(e)
        cands = [k, "-".join("%x" % ord(c) for c in e)]
        src = next((os.path.join(svg_dir, c + ".svg") for c in cands if os.path.exists(os.path.join(svg_dir, c + ".svg"))), None)
        if not src:
            raise SystemExit("no svg for %r (%s)" % (e, k))
        png = cairosvg.svg2png(url=src, output_width=px, output_height=px)
        im = Image.open(io.BytesIO(png)).convert("RGBA")
        im.save(os.path.join(out, k + ".png"), optimize=True)
    with open(os.path.join(out, "LICENSE.txt"), "w", encoding="utf-8") as f:
        f.write("Twemoji graphics (c) Twitter, Inc and other contributors, licensed CC BY 4.0\n"
                "https://creativecommons.org/licenses/by/4.0/  (source: @twemoji/svg)\n")
    print(module, len(emojis), "png ->", out)


if __name__ == "__main__":
    main()
