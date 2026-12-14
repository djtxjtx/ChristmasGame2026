@echo off
REM ChristmasGame.exe 와 배포 zip 만들기 (Windows 10/11, Python 3.11 이상 필요)
cd /d %~dp0\..
python -m pip install -r requirements-dev.txt || goto :err
python -m pytest -q tests/test_api.py || goto :err
pyinstaller --noconfirm ChristmasGame.spec || goto :err
python tools\package.py --exe dist\ChristmasGame.exe || goto :err
echo.
echo 완료: dist\ChristmasGame.exe, dist\ChristmasGame2026_NFC_Mobile_KR.zip
goto :eof
:err
echo 빌드 실패
exit /b 1
