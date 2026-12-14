"""한글 글꼴 서브셋 만들기 (Pretendard, SIL OFL 1.1).

사용: python tool/fonts/make_font_subset.py <Pretendard otf 폴더> <출력 폴더>
- 기본 글꼴(첫 로딩): KS X 1001 완성형 한글 2,350자 + KS X 1001 기호·영문·숫자·호환 자모 + ASCII
- 확장 글꼴(필요할 때만 내려받음): 나머지 현대 한글 음절(가~힣 11,172자 중 기본에 없는 글자) + 옛한글 제외
글꼴 파일 이름·글자 범위를 바꾸면 apps/student_web 의 글꼴 로더(lib/src/fonts.dart)도 함께 확인하라.
"""
import os
import sys

from fontTools import subset
from fontTools.ttLib import TTFont


def ksx1001_chars():
    base, hangul = set(), set()
    for hi in range(0xA1, 0xFF):
        for lo in range(0xA1, 0xFF):
            if 0xCA <= hi <= 0xFD:      # 한자 영역 제외
                continue
            try:
                ch = bytes([hi, lo]).decode("euc-kr")
            except UnicodeDecodeError:
                continue
            (hangul if 0xAC00 <= ord(ch) <= 0xD7A3 else base).add(ch)
    return base, hangul


def main(src, out):
    os.makedirs(out, exist_ok=True)
    base_sym, hangul2350 = ksx1001_chars()
    assert len(hangul2350) == 2350, len(hangul2350)
    ascii_ = {chr(c) for c in range(0x20, 0x7F)}
    extra = set("·…→←↑↓★☆♥♡※●○◆◇■□▲△▼▽✓✔✕✖•–—‘’“”「」『』〈〉《》【】～！？￦℃°")
    basic = ascii_ | base_sym | hangul2350 | extra | {chr(c) for c in range(0x3131, 0x318F)}
    ext = {chr(c) for c in range(0xAC00, 0xD7A4)} - hangul2350
    jobs = [("CGKorean", basic), ("CGKoreanExt", ext)]
    for weight in ("Regular", "Bold"):
        font_path = os.path.join(src, f"Pretendard-{weight}.otf")
        for family, chars in jobs:
            f = TTFont(font_path)
            opts = subset.Options()
            opts.layout_features = ["*"]
            opts.name_IDs = ["*"]
            opts.notdef_outline = True
            opts.hinting = False
            sub = subset.Subsetter(opts)
            sub.populate(text="".join(sorted(chars)))
            sub.subset(f)
            dst = os.path.join(out, f"{family}-{weight}.otf")
            f.save(dst)
            print(dst, os.path.getsize(dst), "bytes", len(chars), "chars")
    with open(os.path.join(out, "basic_chars.txt"), "w", encoding="utf-8") as fh:
        fh.write("".join(sorted(basic)))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
