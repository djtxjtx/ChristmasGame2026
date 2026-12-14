"""v4.3.3 공지 표시 위치 — 설정 하나(settings.notice_places)로 "어느 화면에 공지를 보여줄지" 정한다.

화면 이름을 코드 곳곳의 조건으로 넣지 않는다. 각 화면(또는 그 화면이 쓰는 API)은 '표시 위치 키' 하나만 가지고,
허용 여부는 이 모듈의 allowed(key) 한 곳에서 판단한다.
- 화면 쪽: HTML <body data-place="키"> (notice_bar.js·notify.js 가 읽음)
- 서버 쪽: 공지를 덧붙이는 API 경로 → 키(notice_feed.place_for_request)
"모든 화면에 강제 표시"(announcements.force_all=1) 공지는 이 설정과 관계없이 모든 화면에 보인다.
"""
from . import db

SETTING = "notice_places"
# (키, 관리자 화면 이름, 기본값)
PLACES = [
    ("map", "학생 미션 지도", True),
    ("play", "학생 미니게임·보드게임 화면", True),
    ("ranking", "학생 랭킹 화면", False),
    ("board_ranking", "큰 화면 랭킹판 /board", False),
    ("board_other", "큰 화면 현황판의 랭킹 외 영역", True),
    ("market", "키오스크·산타 마켓 관리 화면", False),
]
KEYS = [p[0] for p in PLACES]


def defaults():
    return {k: d for k, _, d in PLACES}


def ensure():
    """이미 설치된 DB 에도 기본값을 넣는다(없는 키만, 관리자가 바꾼 값은 그대로). 공지 내용·기록은 건드리지 않는다."""
    cur = db.get_setting(SETTING, None)
    cur = cur if isinstance(cur, dict) else {}
    changed = False
    for k, v in defaults().items():
        if k not in cur:
            cur[k] = v
            changed = True
    if changed:
        db.set_setting(SETTING, cur)


def get():
    cur = db.get_setting(SETTING, None)
    out = defaults()
    if isinstance(cur, dict):
        for k in KEYS:
            if k in cur:
                out[k] = bool(cur[k])
    return out


def allowed(key):
    if key not in KEYS:
        return True   # 표시 위치 키가 없는 화면은 예전처럼(공지 표시)
    return get()[key]


def save(values):
    if not isinstance(values, dict):
        raise ValueError("형식이 올바르지 않습니다.")
    out = get()
    for k in KEYS:
        if k in values:
            out[k] = bool(values[k])
    db.set_setting(SETTING, out)
    return out


def listing():
    g = get()
    return [{"key": k, "label": label, "on": g[k], "default": d} for k, label, d in PLACES]
