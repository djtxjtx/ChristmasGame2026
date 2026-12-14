"""PDF 인쇄물 확인 (test/print_test.dart 가 만든 build/print_test/*.pdf).

사용: cd apps/teacher_desktop && flutter test test/print_test.dart && python3 tool/verify_print_pdfs.py
필요: poppler-utils (pdftoppm, pdfinfo, pdffonts), python3 opencv (cv2)

- 용지: pdfinfo 의 Page size 가 A4(595x842pt) / A5(420x595pt) 인지
- 글꼴: pdffonts 로 CGKorean(+ 확장 글자가 있으면 CGKoreanExt)이 PDF 안에 들어 있는지(emb=yes)
- 글자: pdftotext 결과에 대체 글자 '□' 나 빈 글자가 없는지 (기대 한글 문구가 그대로 뽑히는지)
- QR: 모든 쪽을 300dpi 로 그림 → OpenCV QRCodeDetector 로 모두 읽어 json 의 기대 QR 글과 **정확히 같은 집합**인지
- 첫 쪽 그림을 screenshots/print_<이름>.png 로 저장
"""
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

import cv2

HERE = os.path.dirname(os.path.abspath(__file__))
APP = os.path.dirname(HERE)
OUT = os.path.join(APP, "build", "print_test")
SHOTS = os.path.join(APP, "screenshots")
SIZES = {"A4": (595, 842), "A5": (420, 595)}
MUST_TEXT = {
    "tag_cards": ["눈꽃 미로 탈출", "선물 상점", "황금 종 뷁", "보물 태그", "2026 크리스마스 마법 대모험", "학원 WiFi", "예시 협찬(테스트)"],
    "join_card": ["회원가입", "Wi-Fi QR 먼저 찍기"],
    "login_cards": ["김산타", "박똠방", "최햏님", "장뷁뷁", "비밀번호", "5800", "로그인 QR 찍기"],
    "entrance_poster": ["이렇게 시작해요!", "연결 유지", "pw;1234", "게임 시작 QR 찍기"],
    "awards_list": ["시상 명단", "초등 저학년", "아직 기록이 없어요", "동점자"],
    "certificates": ["미션 완주 인증서", "장뷁뷁", "받은 별", "2026년 12월 24일"],
    "tag_order_sheet": ["태그 기록 순서표", "(재기록", "번호 스티커", "GAME11"],
    "number_stickers": ["번호 스티커", "GAME05"],
    "unpicked_list": ["미수령 선물 목록 (2건)", "산타 양말 세트", "90317"],
    "treasure_list": ["황금 종 뷁", "숨은 보물!"],
}
NO_QR_TEXT = {"treasure_list": ["/t/TR01"]}  # 보물(기본 NFC 전용)은 URL·QR 이 없어야 함


def run(*args):
    return subprocess.run(args, check=True, capture_output=True, text=True).stdout


def decode_all(png):
    img = cv2.imread(png)
    found = set()
    det = cv2.QRCodeDetector()
    ok, texts, pts, _ = det.detectAndDecodeMulti(img)
    if ok:
        found.update(t for t in texts if t)
    # 작게 나눠서도 한 번 더 (한 쪽에 QR 이 많을 때 다중 검출이 놓치는 것 보완)
    h, w = img.shape[:2]
    for rows, cols in ((2, 2), (4, 2), (6, 3)):
        for r in range(rows):
            for c in range(cols):
                y0, y1 = max(0, int(h * r / rows) - 60), min(h, int(h * (r + 1) / rows) + 60)
                x0, x1 = max(0, int(w * c / cols) - 60), min(w, int(w * (c + 1) / cols) + 60)
                tile = img[y0:y1, x0:x1]
                ok, texts, _, _ = det.detectAndDecodeMulti(tile)
                if ok:
                    found.update(t for t in texts if t)
                t, _, _ = det.detectAndDecode(tile)
                if t:
                    found.add(t)
    return found


def main():
    pdfs = sorted(glob.glob(os.path.join(OUT, "*.pdf")))
    if not pdfs:
        print("build/print_test 에 PDF 가 없습니다. 먼저 flutter test test/print_test.dart")
        return 2
    os.makedirs(SHOTS, exist_ok=True)
    fails = 0
    for pdf in pdfs:
        name = os.path.splitext(os.path.basename(pdf))[0]
        meta = json.load(open(pdf[:-4] + ".json", encoding="utf-8"))
        problems = []
        info = run("pdfinfo", pdf)
        pages = int(re.search(r"Pages:\s+(\d+)", info).group(1))
        w, h = SIZES[meta["format"]]
        for i in range(1, pages + 1):
            pi = run("pdfinfo", "-f", str(i), "-l", str(i), pdf)
            m = re.search(r"Page\s+%d size:\s+([\d.]+) x ([\d.]+)" % i, pi)
            pw_, ph = float(m.group(1)), float(m.group(2))
            if abs(pw_ - w) > 1 or abs(ph - h) > 1:
                problems.append(f"쪽 {i} 크기 {pw_}x{ph} ≠ {meta['format']}")
        if pages != meta["pages"]:
            problems.append(f"쪽 수 {pages} ≠ {meta['pages']}")
        fonts = run("pdffonts", pdf)
        if "CGKorean" not in fonts:
            problems.append("CGKorean 글꼴이 들어 있지 않음")
        for line in fonts.splitlines()[2:]:
            if "CGKorean" in line and " yes " not in line:
                problems.append("글꼴이 PDF 에 포함(emb)되지 않음: " + line)
        text = run("pdftotext", "-layout", pdf, "-")
        squashed = re.sub(r"\s+", "", text)
        for s in MUST_TEXT.get(name, []):
            if re.sub(r"\s+", "", s) not in squashed:
                problems.append(f"글자 없음: {s!r}")
        if "□" in text or "�" in text:
            problems.append("대체 글자(□/�)가 있음")
        for s in NO_QR_TEXT.get(name, []):
            if s in text:
                problems.append(f"있으면 안 되는 글: {s}")
        tmp = tempfile.mkdtemp()
        try:
            run("pdftoppm", "-r", "300", "-png", pdf, os.path.join(tmp, "p"))
            found = set()
            pngs = sorted(glob.glob(os.path.join(tmp, "p-*.png")))
            for png in pngs:
                found |= decode_all(png)
            want = set(meta["qr"])
            if found != want:
                problems.append(f"QR 불일치: 못 읽음 {sorted(want - found)} / 예상 밖 {sorted(found - want)}")
            # 미리보기 그림 (150dpi 첫 쪽)
            run("pdftoppm", "-r", "110", "-png", "-f", "1", "-l", "1", "-singlefile", pdf, os.path.join(tmp, "shot"))
            shutil.copy(os.path.join(tmp, "shot.png"), os.path.join(SHOTS, f"print_{name}.png"))
        finally:
            shutil.rmtree(tmp, ignore_errors=True)
        status = "OK " if not problems else "FAIL"
        print(f"{status} {name:16s} {meta['format']} {pages}쪽 QR {len(found)}/{len(meta['qr'])}")
        for p in problems:
            print("     -", p)
        fails += bool(problems)
    print("모두 통과" if not fails else f"{fails}개 실패")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
