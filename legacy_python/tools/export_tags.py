"""NFC 태그 URL 목록과 태그별 QR코드 PNG 를 파일로 만든다.
행사장 서버 주소가 정해진 뒤 실행하세요(관리자 화면의 "URL 목록 CSV"/"QR 저장"과 같은 내용).
  python tools/export_tags.py --base http://192.168.0.10:8080 --out output
--base 를 생략하면 현재 서버 설정(검색된 IP·포트)을 사용한다."""
import argparse
import csv
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import qrcode  # noqa: E402

from app import bootstrap, db, netinfo  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base")
    ap.add_argument("--out", default="output")
    a = ap.parse_args()
    bootstrap.init_all(backup=False)
    base = (a.base or netinfo.base_url()).rstrip("/")
    os.makedirs(os.path.join(a.out, "qr"), exist_ok=True)
    games = {g["id"]: g for g in db.q("SELECT * FROM games")}
    path = os.path.join(a.out, "NFC_태그_URL_목록.csv")
    with open(path, "w", newline="", encoding="utf-8-sig") as f:
        w = csv.writer(f)
        w.writerow(["태그 코드", "태그 이름", "종류", "연결된 게임(현재)", "설치 장소", "활성", "NFC 기록용 URL", "QR 파일"])
        for t in db.q("SELECT * FROM tags ORDER BY code"):
            url = netinfo.tag_url(t, base)
            qr_file = f"qr/QR_{t['code']}.png"
            qrcode.make(url, error_correction=qrcode.constants.ERROR_CORRECT_M, box_size=10, border=4).save(os.path.join(a.out, qr_file))
            g = games.get(t["game_id"])
            w.writerow([t["code"], t["name"], t["kind"], g["name"] if g else "", t["location"], "예" if t["active"] else "아니오", url, qr_file])
    print("기준 주소:", base)
    print("생성:", path, "및", os.path.join(a.out, "qr"))


if __name__ == "__main__":
    main()
