"""Windows 무설치 묶음 zip 만들기 (exe 대신 Python 을 통째로 넣은 폴더).

GitHub Artifacts 를 받을 수 없을 때 쓰는 대체 배포본. 어느 운영체제에서든 만들 수 있다.
- Python: NuGet 공식 패키지 `python`(Windows 64비트, tkinter 없음 → 창 없이 콘솔로 실행)
- 패키지: requirements.txt 를 Windows(cp311, win_amd64) 휠로 받아 python/Lib/site-packages 에 넣음
- 실행: ChristmasGame_Start.bat 더블클릭 → 콘솔 창에서 서버 실행 + 관리자 화면을 브라우저로 엶

사용: python tools/make_portable_windows.py --out dist/ChristmasGame2026_Windows_Portable.zip
"""
import argparse
import io
import os
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PY_VER = "3.11.9"
NUGET = f"https://api.nuget.org/v3-flatcontainer/python/{PY_VER}/python.{PY_VER}.nupkg"
APP_ITEMS = ["app", "static", "games", "ChristmasGame.py"]
SKIP_DIRS = {"__pycache__", ".pytest_cache"}
# 서버에 필요 없는 표준 라이브러리 폴더(크기 줄이기)
PY_SKIP = {"Lib/test", "Lib/idlelib", "Lib/ensurepip", "Lib/lib2to3/tests", "Lib/site-packages/pip",
           "Lib/site-packages/setuptools", "Lib/site-packages/pkg_resources", "Lib/site-packages/_distutils_hack",
           "include", "libs", "Tools"}

BAT = r"""@echo off
rem Christmas Game 2026 - portable start (no install)
cd /d "%~dp0"
set PYTHONUTF8=1
set PYTHONDONTWRITEBYTECODE=1
title ChristmasGame2026 server - close this window to stop
start "" /min powershell -NoProfile -WindowStyle Hidden -Command "Start-Sleep -Seconds 5; Start-Process 'http://localhost:8080/admin'"
"%~dp0python\python.exe" "%~dp0ChristmasGame.py" --headless
echo.
echo Server stopped. Press any key to close.
pause >nul
"""

README = """크리스마스 마법 대모험 2026 — Windows 무설치 묶음 (exe 대신)

[실행]
1. 이 zip 을 마우스 오른쪽 → [압축 풀기] 로 먼저 풉니다. (zip 안에서 바로 실행하면 안 됩니다)
2. 풀린 폴더의 ChristmasGame_Start.bat 을 더블클릭합니다.
   - "Windows의 PC 보호" 파란 창이 뜨면 [추가 정보] → [실행].
   - "Windows 보안 경고(방화벽)" 가 뜨면 [개인 네트워크] 에 체크하고 [액세스 허용] — 그래야 학생 휴대폰이 접속합니다.
3. 검은 창(서버)이 열리고 몇 초 뒤 브라우저에 관리자 화면(http://localhost:8080/admin)이 열립니다.
   검은 창에 학생 접속 주소(http://IP:포트)가 나옵니다.
4. 행사 중에는 검은 창을 닫지 마세요. 창을 닫으면 서버가 꺼집니다.

[exe 판과 다른 점]
- 프로그램 창(포트·데이터 폴더 버튼이 있는 작은 창) 대신 검은 콘솔 창으로 실행됩니다. 기능은 같고, 설정은 관리자 화면에서 합니다.
- 포트를 바꿨다면 브라우저 주소의 8080 을 그 번호로 바꿔 여세요.
- 데이터(DB·사진·백업)는 exe 판과 같은 곳(%LOCALAPPDATA%\\ChristmasGame2026)에 저장되어, 두 판을 바꿔 써도 기록이 이어집니다.
"""


def copytree_filtered(src, dst):
    for r, dirs, files in os.walk(src):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        rel = os.path.relpath(r, src)
        os.makedirs(os.path.join(dst, rel), exist_ok=True)
        for f in files:
            if f.endswith(".pyc"):
                continue
            shutil.copy2(os.path.join(r, f), os.path.join(dst, rel, f))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(ROOT, "dist", "ChristmasGame2026_Windows_Portable.zip"))
    ap.add_argument("--nupkg", help="미리 받아 둔 python nupkg 경로(없으면 NuGet 에서 받음)")
    a = ap.parse_args()
    work = tempfile.mkdtemp(prefix="cgport_")
    top = os.path.join(work, "ChristmasGame2026")
    pydir = os.path.join(top, "python")
    os.makedirs(top)
    data = open(a.nupkg, "rb").read() if a.nupkg else urllib.request.urlopen(NUGET).read()
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        for n in z.namelist():
            if not n.startswith("tools/") or n.endswith("/"):
                continue
            rel = n[len("tools/"):]
            if any(rel == s or rel.startswith(s + "/") for s in PY_SKIP):
                continue
            dst = os.path.join(pydir, *rel.split("/"))
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            with z.open(n) as fsrc, open(dst, "wb") as fdst:
                shutil.copyfileobj(fsrc, fdst)
    sp = os.path.join(pydir, "Lib", "site-packages")
    os.makedirs(sp, exist_ok=True)
    # Windows 전용 의존성(click → colorama)은 리눅스에서 받을 때 빠지므로 직접 넣는다.
    subprocess.check_call([sys.executable, "-m", "pip", "install", "-q", "--no-compile", "--target", sp,
                           "--platform", "win_amd64", "--python-version", "3.11", "--implementation", "cp",
                           "--abi", "cp311", "--only-binary=:all:", "-r", os.path.join(ROOT, "requirements.txt"),
                           "colorama"])
    for item in APP_ITEMS:
        p = os.path.join(ROOT, item)
        if os.path.isdir(p):
            copytree_filtered(p, os.path.join(top, item))
        else:
            shutil.copy2(p, os.path.join(top, item))
    if os.path.isdir(os.path.join(ROOT, "docs")):
        copytree_filtered(os.path.join(ROOT, "docs"), os.path.join(top, "설명서"))
    with open(os.path.join(top, "ChristmasGame_Start.bat"), "w", newline="\r\n", encoding="ascii") as f:
        f.write(BAT)
    with open(os.path.join(top, "먼저_읽어주세요.txt"), "w", newline="\r\n", encoding="utf-8-sig") as f:
        f.write(README)
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    with zipfile.ZipFile(a.out, "w", zipfile.ZIP_DEFLATED) as z:
        for r, dirs, files in os.walk(top):
            dirs.sort()
            for f in sorted(files):
                full = os.path.join(r, f)
                z.write(full, os.path.relpath(full, work).replace(os.sep, "/"))
    shutil.rmtree(work, ignore_errors=True)
    print(a.out, os.path.getsize(a.out) // 1024, "KB")


if __name__ == "__main__":
    main()
