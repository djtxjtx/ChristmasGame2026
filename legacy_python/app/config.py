"""경로 및 기본 설정.

프로그램 폴더(실행 파일, 정적 파일, 게임 모듈)와 데이터 폴더(DB, 업로드 로고, 상품 사진, 백업)를 분리한다.
프로그램을 업데이트·재설치해도 데이터 폴더는 건드리지 않으므로 협찬 설정과 로고, 학생 기록이 유지된다.
"""
import os
import sys

APP_NAME = "ChristmasGame2026"
VERSION = "4.10.10"


def program_dir():
    # PyInstaller 로 묶인 경우 리소스는 _MEIPASS 에 풀린다.
    if getattr(sys, "frozen", False):
        return getattr(sys, "_MEIPASS", os.path.dirname(sys.executable))
    return os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def data_dir():
    env = os.environ.get("CG_DATA_DIR")
    if env:
        path = env
    elif os.name == "nt":
        base = os.environ.get("LOCALAPPDATA") or os.path.expanduser("~")
        path = os.path.join(base, APP_NAME)
    elif sys.platform == "darwin":
        # macOS: ~/Library/Application Support/ChristmasGame2026 (Flutter 교사 앱과 같은 위치).
        # 예전 방식(~/.christmasgame2026)에 데이터가 이미 있으면 그 폴더를 계속 쓴다(데이터 이동·삭제 없음).
        old = os.path.join(os.path.expanduser("~"), "." + APP_NAME.lower())
        if os.path.exists(os.path.join(old, "christmas.db")):
            path = old
        else:
            path = os.path.join(os.path.expanduser("~"), "Library", "Application Support", APP_NAME)
    else:
        path = os.path.join(os.path.expanduser("~"), "." + APP_NAME.lower())
    os.makedirs(path, exist_ok=True)
    for sub in ("uploads/promo", "uploads/products", "uploads/games", "backups", "logs", "export"):
        os.makedirs(os.path.join(path, sub), exist_ok=True)
    return path


PROGRAM_DIR = program_dir()
STATIC_DIR = os.path.join(PROGRAM_DIR, "static")
GAMES_DIR = os.path.join(PROGRAM_DIR, "games")
# 관리자가 추가 게임 모듈을 프로그램 폴더 밖에 둘 수 있도록 데이터 폴더의 games 도 함께 검색한다.
EXTRA_GAMES_DIRNAME = "games_extra"

DEFAULT_PORT = 8080

DIFFICULTIES = [
    ("elem_low", "초등 저학년"),
    ("elem_high", "초등 고학년"),
    ("middle", "중학생"),
]
DIFFICULTY_LABEL = dict(DIFFICULTIES)

# 학년 → 난이도 (공통 기능. 각 난이도의 구체적인 값은 게임별 설정)
GRADES = [
    ("초1", "elem_low"), ("초2", "elem_low"), ("초3", "elem_low"),
    ("초4", "elem_high"), ("초5", "elem_high"), ("초6", "elem_high"),
    ("중1", "middle"), ("중2", "middle"), ("중3", "middle"),
]
GRADE_TO_DIFF = dict(GRADES)

MAX_UPLOAD_BYTES = 5 * 1024 * 1024
