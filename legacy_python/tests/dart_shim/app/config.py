"""config 대역: legacy config.py 를 그대로 실행. GAMES_DIR 은 legacy_python/games (템플릿에 game.js 가 있음)."""
import os

from ._legacy import LEGACY_APP, exec_legacy

exec_legacy("config", globals())
PROGRAM_DIR = os.path.dirname(LEGACY_APP)
STATIC_DIR = os.path.join(PROGRAM_DIR, "static")
GAMES_DIR = os.path.join(PROGRAM_DIR, "games")
