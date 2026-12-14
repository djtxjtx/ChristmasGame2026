"""학생 웹(apps/student_web) 글꼴 묶음 만들기.

사용: python tool/fonts/build_student_fonts.py <Pretendard static otf 폴더> [Pretendard LICENSE.txt]

1) make_font_subset.py 로 CGKorean(기본, 앱과 함께 첫 로딩) / CGKoreanExt(필요할 때만) 를 만든다.
2) CGLatin-Regular.otf: ASCII 만 담은 아주 작은 글꼴. pubspec 에서 'Roboto' 가족으로 등록해
   Flutter 엔진이 Roboto 를 fonts.gstatic.com 에서 받으려 하지 않게 한다(엔진은 'Roboto' 가족이 없으면 내려받는다).
3) 실제 글꼴 cmap 에서 글자 범위를 읽어 lib/src/text/font_coverage.g.dart 를 만든다
   (기본 글꼴이 가진 글자 / 확장 글꼴이 가진 글자). 화면 글자 검사에 쓴다.
4) 라이선스(SIL OFL 1.1)를 assets/fonts/ 옆에 복사한다.
"""
import os
import shutil
import subprocess
import sys

from fontTools import subset
from fontTools.ttLib import TTFont

HERE = os.path.dirname(os.path.abspath(__file__))
APP = os.path.normpath(os.path.join(HERE, "..", "..", "apps", "student_web"))


def ranges(cps):
    cps = sorted(cps)
    out = []
    for c in cps:
        if out and out[-1][1] == c - 1:
            out[-1][1] = c
        else:
            out.append([c, c])
    return out


def cmap_of(path):
    f = TTFont(path)
    return {cp for cp in f.getBestCmap().keys() if cp >= 0x20}


def main(src, lic=None):
    tmp = os.path.join(APP, "build", "fonttmp")
    os.makedirs(tmp, exist_ok=True)
    subprocess.check_call([sys.executable, os.path.join(HERE, "make_font_subset.py"), src, tmp])
    basic_dir = os.path.join(APP, "assets", "fonts")
    ext_dir = os.path.join(APP, "assets", "fonts_ext")
    os.makedirs(basic_dir, exist_ok=True)
    os.makedirs(ext_dir, exist_ok=True)
    for w in ("Regular", "Bold"):
        shutil.copy(os.path.join(tmp, f"CGKorean-{w}.otf"), basic_dir)
        shutil.copy(os.path.join(tmp, f"CGKoreanExt-{w}.otf"), ext_dir)
    # 작은 ASCII 글꼴 (Roboto 대체)
    f = TTFont(os.path.join(src, "Pretendard-Regular.otf"))
    opts = subset.Options()
    opts.layout_features = ["kern"]
    opts.hinting = False
    opts.notdef_outline = True
    sub = subset.Subsetter(opts)
    sub.populate(text="".join(chr(c) for c in range(0x20, 0x7F)))
    sub.subset(f)
    f.save(os.path.join(basic_dir, "CGLatin-Regular.otf"))
    # SIL OFL 예약 글꼴 이름: 파생 글꼴 안의 이름을 모두 바꾼다 (rename_font.py)
    sys.path.insert(0, HERE)
    from rename_font import rename
    for w in ("Regular", "Bold"):
        rename(os.path.join(basic_dir, f"CGKorean-{w}.otf"), "CGKorean")
        rename(os.path.join(ext_dir, f"CGKoreanExt-{w}.otf"), "CGKoreanExt")
    rename(os.path.join(basic_dir, "CGLatin-Regular.otf"), "CGLatin")
    if lic:
        shutil.copy(lic, os.path.join(basic_dir, "Pretendard-LICENSE.txt"))
        shutil.copy(lic, os.path.join(ext_dir, "Pretendard-LICENSE.txt"))

    basic = cmap_of(os.path.join(basic_dir, "CGKorean-Regular.otf")) & cmap_of(os.path.join(basic_dir, "CGKorean-Bold.otf"))
    ext = cmap_of(os.path.join(ext_dir, "CGKoreanExt-Regular.otf")) & cmap_of(os.path.join(ext_dir, "CGKoreanExt-Bold.otf"))
    ext -= basic
    want = set()
    with open(os.path.join(tmp, "basic_chars.txt"), encoding="utf-8") as fh:
        want = {ord(c) for c in fh.read()}
    missing = sorted(want - basic)
    dart = os.path.join(APP, "lib", "src", "text", "font_coverage.g.dart")
    os.makedirs(os.path.dirname(dart), exist_ok=True)

    def lst(rs):
        return ",\n".join(f"  0x{a:04X}, 0x{b:04X}" for a, b in rs)

    with open(dart, "w", encoding="utf-8") as fh:
        fh.write("// 자동 생성: tool/fonts/build_student_fonts.py — 직접 고치지 마세요.\n")
        fh.write("// CGKorean(기본) / CGKoreanExt(확장) 글꼴이 실제로 가진 글자 범위 [시작, 끝] 쌍.\n\n")
        fh.write(f"// 기본 글꼴 {len(basic)}자, 확장 글꼴 {len(ext)}자. 목록에는 있었지만 Pretendard 에 없는 글자 {len(missing)}자.\n")
        fh.write("const List<int> kBasicRanges = <int>[\n" + lst(ranges(basic)) + ",\n];\n\n")
        fh.write("const List<int> kExtRanges = <int>[\n" + lst(ranges(ext)) + ",\n];\n")
    print("basic", len(basic), "ext", len(ext), "missing-from-font", len(missing))
    print("missing sample:", "".join(chr(c) for c in missing[:80]))
    shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
