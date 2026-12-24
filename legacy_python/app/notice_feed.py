"""v3.7 공지·도움 요청 상태를 '이미 있는' 주기 조회 응답에 덧붙인다(학생 화면에 새 요청·새 주기 조회를 만들지 않음).

학생(로그인) 응답: 지도(/api/map 15초), 상점(/api/shop 10초), 랭킹(/api/ranking/bands 10초), 내 정보(/api/me/status),
  게임 소개(/api/play/<id>/info), 일시정지·계속하기(/api/session/pause·resume), 결과 제출(/api/session/submit)
  → JSON 에 "xnotice": {"announce": {...}|null, "help": {...}|null}
교실 대형 화면(/api/ranking/bands?board=1 5초, /api/ranking?board=1, /api/board/awards 2초, /api/board/everyone 5초)
  → "xnotice": {"board": [공지...]}
게임 조작 화면(#screen-stage)에서는 요청 자체가 없으므로 공지가 끼어들지 않는다(일시정지 화면·결과 화면에서 보임).
"""
import json
import re

from flask import request

from . import announce, helpreq, placement

STUDENT_PATHS = {"/api/map", "/api/shop", "/api/me/status", "/api/ranking/bands",
                 "/api/session/pause", "/api/session/resume", "/api/session/submit"}
PLAY_INFO_RE = re.compile(r"^/api/play/[^/]+/info$")
BOARD_PATHS = {"/api/ranking/bands", "/api/ranking", "/api/board/awards", "/api/board/stations", "/api/board/everyone"}
# v4.3.3 공지 표시 위치: API 경로 → 표시 위치 키(app/placement.py). 화면 이름 조건을 여기 한 곳에만 둔다.
BOARD_PLACE = {"/api/ranking/bands": "board_ranking", "/api/ranking": "board_ranking",
               "/api/board/awards": "board_other", "/api/board/stations": "board_other",
               "/api/board/everyone": "board_ranking"}
STUDENT_PLACE = {"/api/ranking/bands": "ranking"}


def _kind():
    p = request.path
    board = request.args.get("board") == "1" or p in ("/api/board/awards", "/api/board/stations", "/api/board/everyone")
    if board and p in BOARD_PATHS:
        return "board"
    if p in STUDENT_PATHS or PLAY_INFO_RE.match(p):
        if request.args.get("preview") == "1":
            return None
        return "student"
    return None


def place_for_request(kind):
    p = request.path
    if kind == "board":
        return BOARD_PLACE.get(p, "board_other")
    if PLAY_INFO_RE.match(p) or p.startswith("/api/session/"):
        return "play"
    return STUDENT_PLACE.get(p, "map")


def board_notices(place):
    """큰 화면: 랭킹판 맨 위(zone top) / 랭킹 외 영역(zone other). 꺼진 곳은 강제 표시 공지만 조회한다."""
    if place == "board_ranking":
        return {"board": announce.for_board(forced_only=not placement.allowed("board_ranking")), "zone": "top", "place": place}
    if placement.allowed("board_ranking") and request.path == "/api/board/stations":
        return {"board": [], "zone": "other", "place": place}   # 랭킹판 맨 위에 이미 모두 보임(겹치지 않게)
    on = placement.allowed(place)
    rows = announce.for_board(forced_only=not on)
    if request.path == "/api/board/stations":
        rows = [a for a in rows if not a.get("force_all")]   # 강제 공지는 랭킹판 맨 위에 보임
    return {"board": rows, "zone": "other", "place": place}


def register(app, helpers):
    current_student = helpers["current_student"]

    @app.after_request
    def xnotice(resp):
        try:
            if resp.status_code != 200 or not resp.is_json or not request.path.startswith("/api/"):
                return resp
            kind = _kind()
            if not kind:
                return resp
            place = place_for_request(kind)
            if kind == "board":
                extra = board_notices(place)
            else:
                st = current_student()
                if not st:
                    return resp
                rows = None if placement.allowed(place) else announce.live(forced_only=True)
                extra = {"announce": announce.for_student(st, rows), "help": helpreq.for_student(st), "place": place}
            data = resp.get_json(silent=True)
            if not isinstance(data, dict):
                return resp
            data["xnotice"] = extra
            resp.set_data(json.dumps(data, ensure_ascii=False))
        except Exception:   # 덧붙이기 실패가 원래 응답을 망치지 않게
            return resp
        return resp

    announce.register(app, helpers)
    helpreq.register(app, helpers)
