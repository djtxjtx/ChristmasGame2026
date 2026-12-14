"""v4.5.0 리허설 모드·연습 기록 (이 파일은 v4.3.1 에서 먼저 만든 최소 도우미, v4.5.0 에서 확장)."""
from . import db


def rehearsing():
    return bool(db.get_setting("rehearsal_on", False))


def and_real(alias=""):
    """통계·기록 목록에서 연습 기록을 뺄 때 SQL 에 덧붙일 조건(리허설 중이면 연습 기록만)."""
    return ""
