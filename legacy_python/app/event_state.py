"""행사 진행 상태 (v3.6 수정: 시간 제한 없음 — 선생님이 [행사 종료]를 누를 때만 종료).

- 상태는 '진행 중'(running) / '종료됨'(ended) 두 가지.
- 처음 설치하면 '진행 중'. 종료 상태는 서버를 다시 켜도 유지한다
  (정전·자동 재시작 때문에 끝난 행사가 다시 열려 보상이 지급되는 일을 막기 위함).
- 예전 설정 event_minutes / event_start_at 은 지우지 않고 사용만 중단한다.
- 시간이 아무리 지나도 자동으로 종료·보상 중지·신청 마감이 일어나지 않는다.

설정 키
  event_status          "running" | "ended"
  event_ended_at        종료 버튼을 누른 시각(epoch) 또는 None
  event_progress_start  진행 시작 시각(참고용 경과 시간 표시)
  event_grace_sec       종료 전에 시작한 게임의 보상 유예(초, 기본 120)
  shop_closed           [교환 신청 마감] 버튼으로만 True
"""
import time

from . import db

DEFAULTS = {
    "event_status": "running",
    "event_ended_at": None,
    "event_progress_start": None,
    "event_grace_sec": 120,
    "shop_closed": False,
}

ENDED_MSG = "행사가 끝났어요! 선물 상점에서 선물을 교환하세요"
SHOP_CLOSED_MSG = "교환 신청이 마감되었어요"


def ended_msg():
    """학생에게 보일 행사 종료 안내(v4.1.10: 상점 켬/끔에 따라 seed/shop_texts.json 의 event_ended)."""
    from . import shopflag
    return shopflag.text("event_ended") or ENDED_MSG

_clock = time.time   # 테스트에서 바꿔 끼울 수 있음


def now():
    return _clock()


def ensure_defaults():
    for k, v in DEFAULTS.items():
        if db.get_setting(k, "__missing__") == "__missing__":
            db.set_setting(k, v)
    if not db.get_setting("event_progress_start"):
        db.set_setting("event_progress_start", now())


def is_ended():
    return db.get_setting("event_status", "running") == "ended"


def ended_at():
    return db.get_setting("event_ended_at") if is_ended() else None


def grace_sec():
    try:
        return max(0, min(3600, int(db.get_setting("event_grace_sec", 120) or 0)))
    except (TypeError, ValueError):
        return 120


def can_start_game():
    return not is_ended()


def reward_allowed(session_started_at, at=None):
    """종료 전에 시작한 게임은 종료 후 유예 시간 안에 제출하면 보상을 인정한다."""
    if not is_ended():
        return True
    end = ended_at() or 0
    at = now() if at is None else at
    return session_started_at < end and at <= end + grace_sec()


def grace_over(at=None):
    if not is_ended():
        return False
    at = now() if at is None else at
    return at > (ended_at() or 0) + grace_sec()


def shop_open():
    return not bool(db.get_setting("shop_closed", False))


def end_event():
    if is_ended():
        return False
    with db.tx() as c:
        db.set_setting("event_status", "ended", c)
        db.set_setting("event_ended_at", now(), c)
        db.log_admin("event_end", "행사 종료", c)
    return True


def resume_event():
    """[행사 다시 진행] — 종료 취소, 게임 보상 재개. 확정 순위는 건드리지 않는다."""
    if not is_ended():
        return False
    with db.tx() as c:
        db.set_setting("event_status", "running", c)
        db.set_setting("event_ended_at", None, c)
        db.log_admin("event_resume", "행사 다시 진행", c)
    return True


def set_shop_closed(closed):
    with db.tx() as c:
        db.set_setting("shop_closed", bool(closed), c)
        db.log_admin("shop_close" if closed else "shop_reopen", "교환 신청 마감" if closed else "교환 신청 다시 받기", c)


def status():
    start = db.get_setting("event_progress_start")
    t = now()
    return {
        "status": "ended" if is_ended() else "running",
        "status_label": "종료됨" if is_ended() else "진행 중",
        "ended_at": ended_at(),
        "elapsed_sec": int(t - start) if start else None,   # 참고용, 아무것도 자동으로 멈추지 않음
        "grace_sec": grace_sec(),
        "grace_over": grace_over(),
        "shop_open": shop_open(),
    }


def public_status():
    """학생 화면용 (시간·남은 시간 정보 없음)."""
    return {"ended": is_ended(), "shop_open": shop_open(),
            "ended_msg": ended_msg() if is_ended() else "", "shop_closed_msg": "" if shop_open() else SHOP_CLOSED_MSG}
