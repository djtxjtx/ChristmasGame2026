"""배포 zip 생성: ChristmasGame2026_NFC_Mobile_KR.zip
특정 협찬사 로고·이름은 포함하지 않는다(데이터 폴더·업로드 파일은 넣지 않음).
--exe 를 주면 exe 를 포함하고, 없으면 소스 실행용 패키지를 만든다."""
import argparse
import os
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INCLUDE = ["app", "static", "games", "docs", "tools", "tests", "ChristmasGame.py", "ChristmasGame.spec",
           "requirements.txt", "requirements-dev.txt", "README.md", "CLAUDE.md", "DEVELOPMENT_PLAN.md", "PROGRESS.md",
           "TEST_REPORT.md", "CHANGELOG.md", "SECURITY.md", "output"]
SKIP_DIRS = {"__pycache__", ".pytest_cache", "dist", "build"}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--exe")
    ap.add_argument("--out", default=os.path.join(ROOT, "dist", "ChristmasGame2026_NFC_Mobile_KR.zip"))
    a = ap.parse_args()
    os.makedirs(os.path.dirname(a.out), exist_ok=True)
    with zipfile.ZipFile(a.out, "w", zipfile.ZIP_DEFLATED) as z:
        if a.exe:
            z.write(a.exe, "ChristmasGame2026/ChristmasGame.exe")
        for item in INCLUDE:
            p = os.path.join(ROOT, item)
            if os.path.isfile(p):
                z.write(p, "ChristmasGame2026/" + ("source/" if a.exe else "") + item)
            elif os.path.isdir(p):
                for r, dirs, files in os.walk(p):
                    dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
                    for f in files:
                        if f.endswith(".pyc"):
                            continue
                        full = os.path.join(r, f)
                        rel = os.path.relpath(full, ROOT).replace(os.sep, "/")
                        z.write(full, "ChristmasGame2026/" + ("source/" if a.exe else "") + rel)
    print(a.out, os.path.getsize(a.out) // 1024, "KB")


if __name__ == "__main__":
    main()
