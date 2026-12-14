"""파생 글꼴 이름 바꾸기 (SIL OFL 1.1 예약 글꼴 이름 준수).

Pretendard 는 "Reserved Font Name Pretendard" 로 배포된다. 글자를 잘라 낸 파생 글꼴은 수정본이므로
글꼴 안의 이름(name 표, CFF 이름)에 "Pretendard" 를 쓰면 안 된다. 저작권 문구(name ID 0)와
라이선스 문구(ID 13·14)는 그대로 둔다.
사용: python tool/fonts/rename_font.py <글꼴 파일> <새 가족 이름>   (예: CGKorean)
"""
import os
import sys

from fontTools.ttLib import TTFont

KEEP = {0, 7, 8, 9, 11, 12, 13, 14}   # 저작권·상표 고지·제작사·디자이너·URL·라이선스 (글꼴 이름이 아님)


def rename(path, family):
    f = TTFont(path)
    style = "Bold" if "Bold" in os.path.basename(path) else "Regular"
    ps = f"{family}-{style}"
    values = {1: family, 2: style, 3: f"{ps};derived-from-OFL-font", 4: f"{family} {style}",
              6: ps, 16: family, 17: style}
    name = f["name"]
    for rec in list(name.names):
        if rec.nameID in KEEP:
            continue
        if rec.nameID in values:
            rec.string = values[rec.nameID]
        elif "retendard" in str(rec):
            name.removeNames(nameID=rec.nameID)
    if "CFF " in f:
        cff = f["CFF "].cff
        top = cff[cff.fontNames[0]]
        cff.fontNames = [ps]
        for k, v in (("FullName", f"{family} {style}"), ("FamilyName", family)):
            if hasattr(top, k):
                setattr(top, k, v)
        if hasattr(top, "Notice") and top.Notice and "retendard" in top.Notice:
            pass   # 저작권 고지는 유지
    f.save(path)
    left = [(r.nameID, str(r)) for r in f["name"].names if "retendard" in str(r) and r.nameID not in KEEP]
    assert not left, left


if __name__ == "__main__":
    rename(sys.argv[1], sys.argv[2])
