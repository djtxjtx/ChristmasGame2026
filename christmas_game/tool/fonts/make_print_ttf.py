"""교사용 데스크톱 PDF 인쇄용 글꼴 만들기: CGKorean/CGKoreanExt (CFF .otf) → TrueType(glyf) .ttf.

사용: python tool/fonts/make_print_ttf.py
- 입력: apps/student_web/assets/fonts/CGKorean-{Regular,Bold}.otf, apps/student_web/assets/fonts_ext/CGKoreanExt-{Regular,Bold}.otf
- 출력: apps/teacher_desktop/assets/fonts/print/*.ttf (+ Pretendard-LICENSE.txt 복사)
- 왜: Dart `pdf` 패키지는 TrueType 윤곽(glyf 표)만 읽는다. Pretendard 서브셋은 CFF 윤곽이라 그대로는 글자가 비어 보인다.
  곡선을 2차 곡선으로 바꿀 뿐(cu2qu, 오차 1 unit) 글자 모양·이름(CGKorean, CGKoreanExt)·글자 범위는 같다.
- 원본: Pretendard (SIL Open Font License 1.1). 파생 글꼴이므로 예약 이름 "Pretendard" 를 쓰지 않는다.
"""
import os
import shutil
import sys

from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont, newTable

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
SRC = [
    ("apps/student_web/assets/fonts/CGKorean-Regular.otf", "CGKorean-Regular.ttf"),
    ("apps/student_web/assets/fonts/CGKorean-Bold.otf", "CGKorean-Bold.ttf"),
    ("apps/student_web/assets/fonts_ext/CGKoreanExt-Regular.otf", "CGKoreanExt-Regular.ttf"),
    ("apps/student_web/assets/fonts_ext/CGKoreanExt-Bold.otf", "CGKoreanExt-Bold.ttf"),
]
OUT = os.path.join(ROOT, "apps/teacher_desktop/assets/fonts/print")


def rename(font, family, weight):
    """글꼴 안의 이름을 CGKorean* 으로 (OFL 예약 글꼴 이름 "Pretendard" 를 파생 글꼴에 쓰지 않는다). 저작권(0)·라이선스(13/14)는 그대로."""
    ps = f"{family}-{weight}"
    values = {1: family, 2: weight, 3: f"{ps};ChristmasGame2026-print", 4: f"{family} {weight}", 6: ps, 16: family, 17: weight}
    name = font["name"]
    name.names = [n for n in name.names if n.nameID not in values]
    for nid, v in values.items():
        name.setName(v, nid, 3, 1, 0x409)
        name.setName(v, nid, 1, 0, 0)


def otf_to_ttf(src, dst, max_err=1.0):
    font = TTFont(src)
    base = os.path.basename(dst)[:-4]
    family, weight = base.split("-")
    rename(font, family, weight)
    if "CFF " not in font:
        raise SystemExit(f"{src}: CFF 글꼴이 아닙니다")
    order = font.getGlyphOrder()
    gs = font.getGlyphSet()
    glyphs = {}
    for name in order:
        pen = TTGlyphPen(gs)
        gs[name].draw(Cu2QuPen(pen, max_err, reverse_direction=True))
        glyphs[name] = pen.glyph()
    font["loca"] = newTable("loca")
    glyf = font["glyf"] = newTable("glyf")
    glyf.glyphOrder = order
    glyf.glyphs = glyphs
    del font["CFF "]
    if "VORG" in font:
        del font["VORG"]
    font["maxp"] = newTable("maxp")
    m = font["maxp"]
    m.tableVersion = 0x00010000
    for k in ("maxZones", "maxTwilightPoints", "maxStorage", "maxFunctionDefs", "maxInstructionDefs",
              "maxStackElements", "maxSizeOfInstructions", "maxComponentElements"):
        setattr(m, k, 0)
    m.maxZones = 1
    m.maxComponentDepth = 0
    post = font["post"]
    post.formatType = 2.0
    post.extraNames = []
    post.mapping = {}
    post.glyphOrder = order
    font["head"].indexToLocFormat = 0
    font["head"].glyphDataFormat = 0
    font.sfntVersion = "\x00\x01\x00\x00"
    font.recalcBBoxes = True
    font.save(dst)


def main():
    os.makedirs(OUT, exist_ok=True)
    for rel, name in SRC:
        dst = os.path.join(OUT, name)
        otf_to_ttf(os.path.join(ROOT, rel), dst)
        print(dst, os.path.getsize(dst), "bytes")
    shutil.copy(os.path.join(ROOT, "apps/student_web/assets/fonts/Pretendard-LICENSE.txt"), OUT)


if __name__ == "__main__":
    sys.exit(main())
