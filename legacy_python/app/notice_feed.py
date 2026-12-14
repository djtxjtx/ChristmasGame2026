"""v3.7 공지·도움 요청 상태를 '이미 있는' 주기 조회 응답에 덧붙인다(학생 화면에 새 요청·새 주기 조회를 만들지 않음).

학생(로그인) 응답: 지도(/api/map 15초), 상점(/api/shop 10초), 랭킹(/api/ranking/bands 10초), 내 정보(/api/me/status),
  게임 소개(/api/play/<id>/info), 일시정지·계속하기(/api/session/pause·resume), 결과 제출(/api/session/submit)
  → JSON 에 "xnotice": {"announce": {...}|null, "help": {...}|null}
교실 대형 화면(/api/ranking/bands?board=1 5초, /api/ranking?board=1, /api/board/awards 2초)
  → "xnotice": {"board": [공지...]}
게임 조작 화면(#screen-stage)에서는 요청 자체가 없으므로 공지가 끼어들지 않는다(일시정지 화면·결과 화면에서 보임).
"""
import json
import re

from flask import request

from . import announce, helpreq

STUDENT_PATHS = {"/api/map", "/api/shop", "/api/me/status", "/api/ranking/bands",
                 "/api/session/pause", "/api/session/resume", "/api/session/submit"}
PLAY_INFO_RE = re.compile(r"^/api/play/[^/]+/info$")
BOARD_PATHS = {"/api/ranking/bands", "/api/ranking", "/api/board/awards"}


def _kind():
    p = request.path
    board = request.args.get("board") == "1" or p == "/api/board/awards"
    if board and p in BOARD_PATHS:
        return "board"
    if p in STUDENT_PATHS or PLAY_INFO_RE.match(p):
        if request.args.get("preview") == "1":
            return None
        return "student"
    return None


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
            if kind == "board":
                extra = {"board": announce.for_board()}
            else:
                st = current_student()
                if not st:
                    return resp
                extra = {"announce": announce.for_student(st), "help": helpreq.for_student(st)}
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
