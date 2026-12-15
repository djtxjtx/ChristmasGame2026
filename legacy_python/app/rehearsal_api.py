"""v4.5.0 라우트: 🧪 리허설(연습 기록) · 🎅 산타 출동 타임.

공개(로그인 없음, 학생 정보 없음)
  GET  /api/practice/state      모든 화면의 🧪 띠
  GET  /api/santa/state         현황판·랭킹 보드·학생 화면의 산타 카운트다운(server_now 포함)
관리자(admin_required — 호출판·키오스크·산타 마켓 세션은 403)
  GET  /api/admin/practice                 상태 + 연습 학생 목록
  POST /api/admin/practice/start|stop      리허설 시작·끝내기(전문가 화면 전용)
  POST /api/admin/practice/students        연습 학생 만들기 {count, bands, pin}
  GET  /api/admin/practice/preview         연습 기록 지우기 미리보기
  POST /api/admin/practice/wipe            {confirm_text, password}
  POST /api/admin/practice/convert_preview {from, to, student_ids}
  POST /api/admin/practice/convert         {from, to, student_ids, confirm_text, password}
  POST /api/admin/event/start              [행사 시작] {choice, confirm_text, password}
  GET  /api/admin/santa                    설정·현재·예약·기록·오늘 통계
  POST /api/admin/santa/settings|start|extend|end|cancel
"""
from flask import jsonify, session

from . import practice, santa


def _by():
    return "쉬운 관리" if session.get("easy") else "관리자"


def register(app, helpers):
    err, body, admin_required = helpers["err"], helpers["body"], helpers["admin_required"]

    def ok(**kw):
        d = {"ok": True}
        d.update(kw)
        return jsonify(d)

    def guard(fn, *a, **k):
        try:
            return fn(*a, **k), None
        except practice.PracticeError as e:
            return None, err(str(e), e.status)
        except santa.SantaError as e:
            return None, err(str(e), e.status)

    def expert_only():
        # 리허설 켜기·지우기·바꾸기는 전문가 화면에서만(쉬운 관리 모드에는 없음)
        if session.get("easy"):
            return err("이 기능은 전문가 모드의 [행사 준비]에서만 쓸 수 있어요.", 403)
        return None

    # ------------------------------------------------ 공개
    @app.route("/api/practice/state")
    def practice_public():
        return jsonify(practice.public_state())

    @app.route("/api/santa/state")
    def santa_public():
        return jsonify(santa.public_state())

    # ------------------------------------------------ 리허설
    @app.route("/api/admin/practice")
    @admin_required
    def practice_get():
        from . import rank_groups
        return ok(state=practice.state(), students=practice.practice_students(),
                  bands=[{"key": g["key"], "name": g["name"]} for g in rank_groups.get_groups() if g["grades"]])

    @app.route("/api/admin/practice/<act>", methods=["POST"])
    @admin_required
    def practice_act(act):
        x = expert_only()
        if x:
            return x
        b = body()
        if act == "start":
            r, e = guard(practice.start, _by())
        elif act == "stop":
            r, e = guard(practice.stop, _by())
        elif act == "students":
            r, e = guard(practice.make_students, b.get("count"), b.get("bands") or None, b.get("pin"))
            if not e:
                return ok(made=r, state=practice.state(), ids=[m["id"] for m in r])
        elif act == "wipe":
            r, e = guard(practice.wipe, b.get("confirm_text"), b.get("password"), _by())
            if not e:
                return ok(summary=r, state=practice.state())
        elif act == "convert_preview":
            r, e = guard(practice.convert_preview, b.get("from"), b.get("to"), b.get("student_ids"))
            if not e:
                return ok(preview=r)
        elif act == "convert":
            r, e = guard(practice.convert, b.get("from"), b.get("to"), b.get("student_ids"), b.get("confirm_text"), b.get("password"), _by())
            if not e:
                return ok(summary=r, state=practice.state())
        else:
            return err("알 수 없는 동작입니다.", 404)
        return e or ok(state=r if isinstance(r, dict) else practice.state())

    @app.route("/api/admin/practice/preview")
    @admin_required
    def practice_preview():
        return ok(preview=practice.preview())

    @app.route("/api/admin/event/precheck")
    @admin_required
    def event_precheck():
        # v4.6.4 행사 전 점검: 확인 완료가 아닌 태그 수(그래도 시작할 수 있음)
        from . import nfc_staff
        n = nfc_staff.unverified_count()
        return ok(unverified_tags=n, message=(f"확인 안 된 태그가 {n}개 있어요" if n else ""), rehearsal=practice.rehearsing())

    @app.route("/api/admin/event/start", methods=["POST"])
    @admin_required
    def event_start():
        x = expert_only()
        if x:
            return x
        b = body()
        r, e = guard(practice.start_event, b.get("choice"), b.get("confirm_text"), b.get("password"), _by())
        if e:
            return e
        if r.get("ok"):
            from . import nfc_staff
            n = nfc_staff.unverified_count()
            if n:
                r["tag_warning"] = f"확인 안 된 태그가 {n}개 있어요"   # v4.6.4 (시작은 그대로 됨)
        return jsonify(r), (200 if r.get("ok") else 409)

    # ------------------------------------------------ 산타 출동
    @app.route("/api/admin/santa")
    @admin_required
    def santa_get():
        return ok(settings=santa.settings(), state=santa.public_state(), current=santa.current(), scheduled=santa.scheduled(),
                  history=santa.history(), today=santa.today_stats(), rehearsal=practice.rehearsing())

    @app.route("/api/admin/santa/<act>", methods=["POST"])
    @admin_required
    def santa_act(act):
        b = body()
        if act == "settings":
            x = expert_only()   # 배수 목록·대상 바꾸기는 전문가 화면에서만
            if x:
                return x
            r, e = guard(santa.save_settings, b)
            return e or ok(settings=r)
        if act == "start":
            at = b.get("at")
            tg = b.get("targets")
            if session.get("easy"):
                at, tg = None, None   # 쉬운 모드: 예약·대상 고르기 없음(기본 대상, 바로 시작)
            r, e = guard(santa.start, b.get("minutes"), b.get("mult"), tg, at, _by())
            return e or ok(run=r, state=santa.public_state())
        try:
            rid = int(b.get("id"))
        except (TypeError, ValueError):
            return err("출동 번호가 없어요.")
        fn = {"extend": santa.extend, "end": santa.end_now, "cancel": santa.cancel}.get(act)
        if not fn:
            return err("알 수 없는 동작입니다.", 404)
        r, e = guard(fn, rid, _by())
        return e or ok(state=santa.public_state())
