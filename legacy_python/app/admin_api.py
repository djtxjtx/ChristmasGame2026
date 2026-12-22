"""교사용 관리자 API: 대시보드, 학생, 미니게임, NFC 태그, 상품, 교환 승인, 협찬·홍보, 네트워크, 설정."""
import csv
import html
import io
import json
import os
import re
import secrets
import time

import qrcode
from flask import Response, jsonify, redirect, request, send_file, session

from . import awards, config, duels, levels, db, games_registry, netinfo, play, promo, security, shop
from . import event_state
from . import coinadj, practice, santa   # v4.3.1 관리자 코인 차감 통계(대시보드) · v4.5.0 리허설·산타 출동
from . import tag_setup as _tag_setup   # v3.8 휴대폰 한 대로 태그 등록
from . import shopflag as _shopflag
from . import cloud as _cloud   # v4.7.0 인터넷 사이트 모드   # v4.1.10 선물 상점 켜기·끄기(한 곳에서 판단)

GAME_FIELDS_TEXT = {"name": 30, "description": 300, "howto": 300, "hint": 60, "icon_emoji": 8}
IMPACT_MSG = "이미 진행한 학생 기록과 랭킹에 영향이 있을 수 있습니다. 계속할까요?"
_login_fail = {"count": 0, "until": 0}


def register_admin(app, helpers):
    page, err, body = helpers["page"], helpers["err"], helpers["body"]
    admin_required, is_admin = helpers["admin_required"], helpers["is_admin"]
    remote_is_local = helpers["remote_is_local"]
    sensitive_view_ok = helpers["sensitive_view_ok"]   # v4.7.0
    ADMIN_DIR = helpers["ADMIN_DIR"]

    def ok(**kw):
        d = {"ok": True}
        d.update(kw)
        return jsonify(d)

    def upload_file(field="file"):
        f = request.files.get(field)
        if not f:
            return None, None
        data = f.read(config.MAX_UPLOAD_BYTES + 1)
        return data, f.filename or ""

    # ------------------------------------------------ 로그인
    @app.route("/admin")
    def admin_page():
        if not db.get_setting("admin_pw_hash"):
            if _cloud.is_cloud():   # v4.7.0 인터넷 사이트: 첫 설정은 비밀 값(ADMIN_INITIAL_PASSWORD)으로만
                return page("admin_login.html", folder=ADMIN_DIR, mode="cloud_setup")
            if not remote_is_local():
                return page("admin_login.html", folder=ADMIN_DIR, mode="remote_setup")
            return page("admin_login.html", folder=ADMIN_DIR, mode="setup")
        if not is_admin():
            return page("admin_login.html", folder=ADMIN_DIR, mode="login")
        if session.get("easy") and not session.get("expert_ok"):
            return redirect("/admin/easy#expert")   # v4.4.0 쉬운 관리 모드로 들어온 세션: 전문가 모드는 비밀번호 한 번 더
        return page("admin.html", folder=ADMIN_DIR)

    @app.route("/api/admin/setup", methods=["POST"])
    def admin_setup():
        if db.get_setting("admin_pw_hash"):
            return err("이미 설정되었습니다.")
        if _cloud.is_cloud():
            return err("인터넷 사이트에서는 첫 관리자 비밀번호를 화면에서 정할 수 없습니다. 배포 설정의 ADMIN_INITIAL_PASSWORD 로 정해집니다.", 403)
        if not remote_is_local():
            return err("최초 관리자 비밀번호는 서버 컴퓨터에서만 설정할 수 있습니다.", 403)
        pw = str(body().get("password") or "")
        if len(pw) < 6:
            return err("관리자 비밀번호는 6자 이상으로 정해 주세요.")
        db.set_setting("admin_pw_hash", security.hash_secret(pw))
        db.set_setting("admin_pw_ver", 1)
        session["admin"] = True
        session["apv"] = 1
        return ok()

    @app.route("/api/admin/login", methods=["POST"])
    def admin_login():
        now = time.time()
        cloud_on = _cloud.is_cloud()
        ip = request.remote_addr or "-"
        if cloud_on:   # v4.7.0 인터넷 사이트: 접속 주소별 5번 → 15분 잠금 + 전체 속도 제한
            wait = _cloud.admin_limiter.blocked(ip)
            if wait:
                return err(f"로그인 시도가 너무 많습니다. {max(1, wait // 60)}분 후 다시 시도하세요.", 429)
        elif _login_fail["until"] > now:
            return err("로그인 시도가 너무 많습니다. 1분 후 다시 시도하세요.", 429)
        pw = str(body().get("password") or "")
        if not security.check_secret(pw, db.get_setting("admin_pw_hash") or ""):
            if cloud_on:
                _cloud.admin_limiter.fail(ip)
                db.log_admin("admin_login_fail", ip)
            else:
                _login_fail["count"] += 1
                if _login_fail["count"] >= 5:
                    _login_fail.update(count=0, until=now + 60)
            return err("비밀번호가 맞지 않아요. 대문자/한글 입력 상태를 확인해 주세요", 401)
        if cloud_on:
            _cloud.admin_limiter.ok(ip)
        _login_fail["count"] = 0
        session.permanent = True
        session["admin"] = True
        session["apv"] = db.get_setting("admin_pw_ver", 0)
        # v4.4.0 시작 모드: 로그인 화면에서 들어오면(start) 설정대로 쉬운/전문가 모드. 그 밖의 로그인은 예전처럼 전문가 화면.
        go = "/admin"
        if body().get("start"):
            easy = db.get_setting("admin_start_mode", "easy") != "expert"
            session["easy"] = easy
            session["expert_ok"] = not easy
            go = "/admin/easy" if easy else "/admin"
        else:
            session.pop("easy", None)
        return ok(go=go)

    @app.route("/api/admin/logout", methods=["POST"])
    def admin_logout():
        session.pop("admin", None)
        session.pop("easy", None)
        session.pop("expert_ok", None)
        return ok()

    @app.route("/api/admin/password", methods=["POST"])
    @admin_required
    def admin_password():
        b = body()
        if not security.check_secret(str(b.get("old") or ""), db.get_setting("admin_pw_hash") or ""):
            return err("현재 비밀번호가 맞지 않습니다.")
        new = str(b.get("new") or "")
        if len(new) < 6:
            return err("새 비밀번호는 6자 이상이어야 합니다.")
        if _cloud.is_cloud() and _cloud.password_problem(new):   # v4.7.0 인터넷 사이트: 강한 비밀번호
            return err(_cloud.password_problem(new))
        ver = int(db.get_setting("admin_pw_ver", 0) or 0) + 1
        db.set_setting("admin_pw_hash", security.hash_secret(new))
        db.set_setting("admin_pw_ver", ver)
        session["apv"] = ver
        return ok(message="비밀번호를 바꿨습니다. 다른 기기의 관리자 로그인은 해제됩니다.")

    # ------------------------------------------------ 대시보드
    @app.route("/api/admin/dashboard")
    @admin_required
    def dashboard():
        now = time.time()
        play.expire_idle_sessions()
        all_games = db.q("SELECT * FROM games WHERE archived=0 ORDER BY sort_order")
        total_students = db.q1(f"SELECT COUNT(*) AS c FROM students WHERE 1=1{practice.real_students()}")["c"]
        online = db.q1(f"SELECT COUNT(*) AS c FROM students WHERE last_seen>?{practice.real_students()}", (now - 120,))["c"]
        tag_access = {}
        for t in db.q("SELECT game_id, SUM(access_count) AS a FROM tags WHERE kind='GAME' GROUP BY game_id"):
            tag_access[t["game_id"]] = t["a"] or 0
        rows = []
        rs_in = f" AND student_id IN (SELECT id FROM students WHERE 1=1{practice.real_students()})"   # v4.5.0 연습 학생 제외
        for g in all_games:
            prog_n = db.q1("SELECT COUNT(DISTINCT student_id) AS c FROM play_sessions WHERE game_id=? AND preview=0 "
                           f"AND status IN ('active','paused') AND last_seen>?{practice.and_real()}", (g["id"], now - 180))["c"]
            done_n = db.q1(f"SELECT COUNT(*) AS c FROM completions WHERE game_id=? AND completed=1{rs_in}", (g["id"],))["c"]
            visitors = db.q1(f"SELECT COUNT(DISTINCT student_id) AS c FROM tag_visits WHERE game_id=?{practice.and_real()}", (g["id"],))["c"]
            avg = db.q1(f"SELECT AVG(active_sec) AS a FROM play_sessions WHERE game_id=? AND preview=0 AND status='completed'{practice.and_real()}", (g["id"],))["a"]
            rows.append({"id": g["id"], "name": g["name"], "active": bool(g["active"]), "paused": bool(g["paused"]),
                         "max_concurrent": g["max_concurrent"], "tag_access": tag_access.get(g["id"], 0),
                         "visitors": visitors, "playing": prog_n, "completed": done_n,
                         "avg_sec": round(avg) if avg else None})
        active_ids = play.mission_ids()   # v4.1: '미션 수에 포함' 현장 보드게임 포함
        done_total = 0
        if active_ids:
            done_total = db.q1(f"SELECT COUNT(*) AS c FROM completions WHERE completed=1{rs_in} AND game_id IN ({','.join('?' * len(active_ids))})",
                               active_ids)["c"]
        denom = total_students * len(active_ids)
        sponsors = promo.visible_sponsors(now)
        slot_summary = []
        for s in db.q("SELECT * FROM promo_slots ORDER BY sort_order"):
            n = sum(1 for sp in sponsors if s["key"] in json.loads(sp["slots_json"] or "[]"))
            slot_summary.append({"key": s["key"], "label": s["label"], "enabled": bool(s["enabled"]), "sponsors": n,
                                 "shop_hidden": s["key"] in _shopflag.hidden_promo_slots()})   # v4.1.10 상점 끔: 상점 전용 슬롯 표시 안 함
        shop_on = _shopflag.enabled()
        tags = [{"code": t["code"], "name": t["name"], "access": t["access_count"], "last": t["last_access_at"], "active": bool(t["active"]),
                 "shop_off": t["kind"] == "SHOP" and not shop_on}   # v4.1.10 상점 끔 → SHOP 태그 '꺼짐'
                for t in db.q("SELECT * FROM tags ORDER BY code")]
        from . import crowd   # 미션별 혼잡도(색·인원) + 5분 넘게 붐빔 경고
        crowd_warnings, crowd_th = crowd.dashboard_info(rows)
        from . import treasure   # v3.7 숨은 보물별 발견 인원·남은 선착순(미션 수·완료율과 별개)
        return ok(
            treasures=treasure.dashboard_rows(), treasure_in_ranking=treasure.in_ranking(),
            tag_setup=_tag_setup.progress(),   # v3.8 태그 기록 확인 진행률·재기록 필요 수 (app/tag_setup.py)
            crowd_warnings=crowd_warnings, crowd_thresholds=crowd_th,
            online=online, total_students=total_students, games=rows, tags=tags,
            mission_total=len(active_ids), completion_rate=round(100 * done_total / denom) if denom else 0,
            all_complete_students=_all_complete_count(active_ids),
            notices=[n for n in (db.get_setting("admin_notices", []) or []) if _shopflag.enabled() or not _shopflag.is_shop_notice(n)],
            shop_enabled=_shopflag.enabled(),   # v4.1.10: 끔이면 교환 대기 카드·[교환 신청 마감]·상점 경고 숨김, 미수령만 표시
            pending_orders=db.q1("SELECT COUNT(*) AS c FROM orders WHERE status='pending'")["c"],
            unpicked_orders=db.q1("SELECT COUNT(*) AS c FROM orders WHERE status='approved'")["c"],   # v3.6 승인됨·미수령(수령 시 차감 없음)
            unpicked_alert=_unpicked_alert(),
            event=event_state.status(), final=_final_meta(),
            deduct_today=coinadj.today_stats(),
            staff_warnings=_staff_warnings(),   # v4.6.0 "👩‍🏫 … 담당자 없음" · 담당 선생님 비밀번호 5회 오류
            market_points_today=_market_points_today(),
            nfc_tags=_nfc_summary(),   # v4.6.4 "태그 확인 완료 N / 전체" · "문제 태그 N개"   # v4.6.3 "오늘 산타 마켓: 주기 N건 +합계 / 빼기 N건 -합계"
            santa_today=santa.today_stats(), rehearsal=practice.state(),   # v4.5.0 "오늘 산타 출동 N번 · 보너스 M코인", 리허설 상태   # v4.3.1 "오늘 관리자 차감 N건 · 합계 M코인"
            mode=db.get_setting("mode", "tour"), mode_label=helpers["mode_label"](db.get_setting("mode", "tour")),
            promo={"active_sponsors": len(sponsors), "global_off": bool(db.get_setting("promo_global_off", False)),
                   "default_mode": promo.DEFAULT_MODES.get(db.get_setting("promo_default_mode", "hidden")),
                   "slots": slot_summary},
        )

    def _staff_warnings():
        from . import stations as _st
        return [w for w in _st.warnings() if w["kind"] == "nostaff" or (w["kind"] == "pin" and "담당 선생님" in w["text"])]

    def _nfc_summary():
        from . import nfc_staff
        return nfc_staff.summary()

    def _market_points_today():
        from . import market as _mk
        return _mk.today_points()

    def _unpicked_alert():   # v3.6: 행사가 끝났는데 아직 안 받은 선물이 있으면 대시보드에서 강조
        from . import event_state
        return event_state.is_ended() and db.q1("SELECT COUNT(*) AS c FROM orders WHERE status='approved'")["c"] > 0

    def _final_meta():
        from . import final_results
        final_results.maybe_finalize()   # 종료 + 보상 유예 끝이면 최종 순위 1회 확정
        return final_results.meta()

    def _all_complete_count(ids):
        if not ids:
            return 0
        return db.q1(
            f"SELECT COUNT(*) AS c FROM (SELECT student_id FROM completions WHERE completed=1 AND game_id IN ({','.join('?' * len(ids))}) "
            f"AND student_id IN (SELECT id FROM students WHERE 1=1{practice.real_students()}) "
            "GROUP BY student_id HAVING COUNT(*)=?)", ids + [len(ids)])["c"]

    @app.route("/api/admin/notices/dismiss", methods=["POST"])
    @admin_required
    def notice_dismiss():
        nid = str(body().get("id") or "")
        db.set_setting("admin_notices", [n for n in (db.get_setting("admin_notices", []) or []) if n.get("id") != nid])
        return ok()

    @app.route("/api/admin/event", methods=["POST"])
    @admin_required
    def event_control():
        """v3.6: 시간 제한 없음. 선생님이 직접 [행사 종료]·[행사 다시 진행]·[교환 신청 마감]을 누른다."""
        b = body()
        act = b.get("action")
        if act == "end":
            event_state.end_event()
        elif act == "resume":
            event_state.resume_event()
        elif act == "close_shop":
            event_state.set_shop_closed(True)
        elif act == "open_shop":
            event_state.set_shop_closed(False)
        elif act == "grace":
            try:
                sec = int(b.get("grace_sec"))
            except (TypeError, ValueError):
                return err("유예 시간을 숫자로 입력하세요.")
            if not 0 <= sec <= 3600:
                return err("유예 시간은 0~3600초입니다.")
            db.set_setting("event_grace_sec", sec)
        else:
            return err("알 수 없는 동작입니다.")
        return ok(event=event_state.status())

    # ------------------------------------------------ 학생
    @app.route("/api/admin/students")
    @admin_required
    def students():
        ids = [g["id"] for g in play.active_games()]
        done = {}
        if ids:
            for r in db.q(f"SELECT student_id, COUNT(*) AS c FROM completions WHERE completed=1 AND game_id IN ({','.join('?' * len(ids))}) GROUP BY student_id", ids):
                done[r["student_id"]] = r["c"]
        out = []
        for s in db.q(f"SELECT * FROM students WHERE 1=1{practice.real_students()} ORDER BY created_at"):   # v4.5.0 연습 학생은 리허설 중에만
            res = db.q1("SELECT COALESCE(SUM(qty*price_each),0) AS r FROM orders WHERE student_id=? AND status='pending'", (s["id"],))["r"]
            games_done = [r["game_id"] for r in db.q("SELECT game_id FROM completions WHERE student_id=? AND completed=1", (s["id"],))]
            out.append({"id": s["id"], "name": s["name"], "grade": s["grade"], "grade_check": bool(s["grade_check"]), "level": levels.level_for_student(s), "level_name": levels.level_names().get(levels.level_for_student(s), ""), "coins_earned": s["coins_earned"],
                        "coins_spent": s["coins_spent"], "coins_reserved": res,
                        "coins_balance": s["coins_earned"] - s["coins_spent"], "stars": s["stars"],
                        "done": done.get(s["id"], 0), "total": len(ids), "done_games": games_done,
                        "disabled": bool(s["disabled"]), "locked": s["locked_until"] > time.time(),
                        "last_seen": s["last_seen"], "created_at": s["created_at"]})
        return ok(students=out, can_view_pin=sensitive_view_ok(), grades=levels.ALL_GRADES,
                  grade_groups=[{"name": n, "grades": gs} for n, gs in levels.GRADE_GROUPS])

    @app.route("/api/admin/levels")
    @admin_required
    def levels_get():
        return ok(levels=levels.get_levels(), grade_groups=[{"name": n, "grades": gs} for n, gs in levels.GRADE_GROUPS],
                  migration=db.get_setting("levels_migrated_v6"))

    @app.route("/api/admin/levels", methods=["POST"])
    @admin_required
    def levels_set():
        try:
            items = levels.save_levels(body().get("levels"))
        except ValueError as e:
            return err(str(e))
        db.log_admin("levels", json.dumps(items, ensure_ascii=False))
        return ok(levels=items, message="단계 구성을 저장했습니다. 학생 단계는 다음 게임부터 바뀝니다(이미 받은 별·코인은 그대로).")

    @app.route("/api/admin/students/<int:sid>/pin")
    @admin_required
    def student_pin(sid):
        if not sensitive_view_ok():
            return err("학생 비밀번호 확인은 보안을 위해 서버 컴퓨터(localhost)에서만 가능합니다. 재설정은 어디서나 가능합니다.", 403)
        s = db.q1("SELECT pin_enc FROM students WHERE id=?", (sid,))
        if not s:
            return err("학생을 찾을 수 없습니다.", 404)
        pin = security.dec_pin(s["pin_enc"])
        db.log_admin("view_pin", str(sid))
        return ok(pin=pin) if pin else err("이 학생의 비밀번호는 확인할 수 없습니다. 재설정해 주세요.")

    # ------------------------------------------------ 선생님 직접 지급 (현실 게임·활동)
    @app.route("/api/admin/activities")
    @admin_required
    def activities_get():
        return ok(activities=awards.get_activities())

    @app.route("/api/admin/activities", methods=["POST"])
    @admin_required
    def activities_set():
        try:
            items = awards.save_activities(body().get("activities"))
        except ValueError as e:
            return err(str(e))
        return ok(activities=items, message="현실 활동 목록을 저장했습니다.")

    @app.route("/api/admin/awards", methods=["POST"])
    @admin_required
    def awards_give():
        b = body()
        try:
            done, errors = awards.award(b.get("student_ids"), int(b.get("coins") or 0), int(b.get("stars") or 0),
                                        b.get("activity"), b.get("memo"), str(b.get("request_key") or ""))
        except (TypeError, ValueError) as e:
            return err(str(e) or "값이 올바르지 않습니다.")
        if not done:
            return err(" / ".join(errors) or "지급하지 못했습니다.")
        msg = f"{len(done)}명에게 지급했습니다."
        if errors:
            msg += " 제외: " + " / ".join(errors)
        key = str(b.get("request_key") or "")
        lids = {r["student_id"]: r["id"] for r in db.q("SELECT id, student_id FROM coin_ledger WHERE ref LIKE ?", (f"award:{key}:%",))}
        return ok(message=msg, done=done, errors=errors, ledger_ids=lids)   # v4.4.0 쉬운 모드 [되돌리기]용(지급 취소 = 기존 cancel)

    @app.route("/api/admin/awards")
    @admin_required
    def awards_history():
        sid = request.args.get("student_id")
        return ok(history=awards.history(int(sid) if sid and sid.isdigit() else None))

    @app.route("/api/admin/awards/<int:lid>/cancel", methods=["POST"])
    @admin_required
    def awards_cancel(lid):
        res, msg = awards.cancel(lid)
        return ok(message=msg) if res else err(msg)

    # ------------------------------------------------ 두 학생 코인 대결
    @app.route("/api/admin/duels")
    @admin_required
    def duels_list():
        return ok(duels=duels.recent(), settings=duels.settings())

    @app.route("/api/admin/duels", methods=["POST"])
    @admin_required
    def duels_open():
        b = body()
        try:
            did = duels.open_duel(b.get("a_id"), b.get("b_id"), b.get("bet"), b.get("mode"), str(b.get("request_key") or ""))
        except (TypeError, ValueError) as e:
            return err(str(e) or "값이 올바르지 않습니다.")
        return ok(duel=duels.get(did))

    @app.route("/api/admin/duels/<int:did>/settle", methods=["POST"])
    @admin_required
    def duels_settle(did):
        b = body()
        try:
            a_sc = int(b["a_score"]) if b.get("a_score") is not None else None
            b_sc = int(b["b_score"]) if b.get("b_score") is not None else None
            duels.settle(did, b.get("winner"), a_sc, b_sc)
        except (TypeError, ValueError) as e:
            return err(str(e) or "값이 올바르지 않습니다.")
        return ok(duel=duels.get(did))

    @app.route("/api/admin/duels/<int:did>/cancel", methods=["POST"])
    @admin_required
    def duels_cancel(did):
        return ok(message="대결을 취소했습니다. 건 코인은 돌려줍니다.") if duels.cancel(did) else err("취소할 수 없는 대결입니다.")

    @app.route("/api/admin/students/<int:sid>/ledger")
    @admin_required
    def student_ledger(sid):
        return ok(ledger=awards.student_ledger(sid))

    @app.route("/api/admin/students/<int:sid>/delete", methods=["POST"])
    @admin_required
    def student_delete(sid):
        """학생 계정 삭제. 실수 방지를 위해 학생 이름을 그대로 입력해야 하며, 삭제 직전 DB 를 자동 백업한다.
        해당 학생의 게임 기록·별·코인·태그 방문·교환 신청도 함께 삭제된다(승인 대기 예약은 자동 해제).
        이미 승인되어 차감된 상품 재고는 되돌리지 않는다(선물은 이미 나갔으므로)."""
        s = db.q1("SELECT * FROM students WHERE id=?", (sid,))
        if not s:
            return err("학생을 찾을 수 없습니다.", 404)
        if str(body().get("confirm_name") or "").strip() != s["name"]:
            return err("확인용 이름이 일치하지 않아 삭제하지 않았습니다.")
        backup = db.backup_db("before_delete_student")
        with db.tx() as c:
            for table in ("completions", "tag_visits", "play_sessions", "coin_ledger", "orders"):
                c.execute(f"DELETE FROM {table} WHERE student_id=?", (sid,))
            c.execute("DELETE FROM students WHERE id=?", (sid,))
            db.log_admin("delete_student", f"{sid}:{s['name']} backup={backup}", c)
        return ok(message=f"'{s['name']}' 학생 계정을 삭제했습니다. (삭제 전 백업: {os.path.basename(backup) if backup else '실패'})")

    @app.route("/api/admin/students/<int:sid>", methods=["POST"])
    @admin_required
    def student_update(sid):
        b = body()
        s = db.q1("SELECT * FROM students WHERE id=?", (sid,))
        if not s:
            return err("학생을 찾을 수 없습니다.", 404)
        with db.tx() as c:
            if "pin" in b:
                pin = str(b["pin"]).strip()
                if not security.valid_pin(pin):
                    return err("비밀번호는 숫자 4~8자리여야 합니다.")
                c.execute("UPDATE students SET pin_hash=?, pin_enc=?, fail_count=0, locked_until=0, session_ver=session_ver+1 WHERE id=?",
                          (security.hash_secret(pin), security.enc_pin(pin), sid))
                db.log_admin("reset_pin", str(sid), c)
            if "grade" in b:
                if b["grade"] not in levels.ALL_GRADES:
                    return err("학년은 초1~초6, 중1~중3, 고1~고3 중에서 골라 주세요.")
                c.execute("UPDATE students SET grade=?, grade_check=0 WHERE id=?", (b["grade"], sid))   # 학년 확인 완료
            if "disabled" in b:
                c.execute("UPDATE students SET disabled=? WHERE id=?", (1 if b["disabled"] else 0, sid))
            if b.get("unlock"):
                c.execute("UPDATE students SET fail_count=0, locked_until=0 WHERE id=?", (sid,))
        return ok()

    # ------------------------------------------------ 미니게임
    def module_info(m):
        man = m["manifest"]
        return {"module": m["name"], "title": man.get("title", m["name"]), "valid": m["valid"], "errors": m["errors"],
                "orientation": man.get("orientation", "portrait"), "settings_schema": man.get("settings_schema", {}),
                "default_settings": man.get("default_settings", {}), "description": man.get("description", ""),
                "howto": man.get("howto", ""), "icon_emoji": man.get("icon_emoji", ""),
                "default_rewards": man.get("default_rewards", {}), "validation": man.get("validation"),
                "version": m["version"]}

    @app.route("/api/admin/modules")
    @admin_required
    def modules():
        mods = games_registry.load_modules(force=True)
        return ok(modules=[module_info(m) for m in mods.values()])

    def game_json(g, tbg):
        mod = games_registry.get_module(g["module"])
        played = db.q1("SELECT COUNT(*) AS c FROM play_sessions WHERE game_id=? AND preview=0 AND status='completed'", (g["id"],))["c"]
        return {
            "id": g["id"], "module": g["module"], "name": g["name"], "description": g["description"], "howto": g["howto"],
            "hint": g["hint"], "icon_emoji": g["icon_emoji"], "icon_url": f"/media/games/{g['icon_file']}" if g["icon_file"] else None,
            "map_image_url": f"/media/games/{g['map_image_file']}" if g["map_image_file"] else None,
            "orientation": (mod["manifest"].get("orientation") if mod else g["orientation"]),
            "settings": json.loads(g["settings_json"] or "{}"),
            "effective_settings": {d: games_registry.effective_settings(mod["manifest"], json.loads(g["settings_json"] or "{}"), d)
                                   for d in levels.LEVEL_KEYS} if mod else {},
            "coins_by_stars": json.loads(g["coins_by_stars_json"] or "[0,0,0,0]"), "reward_limit": g["reward_limit"],
            "stop_at_limit": bool(g["stop_at_limit"]),
            "min_stars_complete": g["min_stars_complete"], "active": bool(g["active"]), "archived": bool(g["archived"]),
            "paused": bool(g["paused"]), "max_concurrent": g["max_concurrent"], "sort_order": g["sort_order"],
            "map_x": g["map_x"], "map_y": g["map_y"], "module_valid": bool(mod and mod["valid"]),
            "module_errors": (mod["errors"] if mod else ["게임 모듈 폴더를 찾을 수 없습니다"]),
            "tags": [t["code"] for t in tbg.get(g["id"], [])], "records": played,
            "howto_cards": games_registry.effective_cards(mod["manifest"], g["howto_cards_json"]) if mod else [],
            "howto_cards_custom": bool(g["howto_cards_json"]),
            "howto_cards_default": games_registry.default_cards(mod["manifest"]) if mod else [],
            "has_custom_settings": (g["settings_json"] or "{}").strip() not in ("", "{}"),
        }

    @app.route("/api/admin/games")
    @admin_required
    def games_list():
        tbg = play.tags_by_game()
        return ok(games=[game_json(g, tbg) for g in db.q("SELECT * FROM games ORDER BY archived, sort_order, created_at")],
                  difficulties=[{"key": x["key"], "label": x["key"].upper() + " " + x["name"]} for x in levels.get_levels()],
                  has_records=play.has_student_records())

    @app.route("/api/admin/games", methods=["POST"])
    @admin_required
    def game_create():
        b = body()
        mod = games_registry.get_module(str(b.get("module") or ""))
        if not mod:
            return err("게임 모듈을 선택해 주세요.")
        gid = str(b.get("id") or "").strip().lower() or ("g_" + secrets.token_hex(3))
        if not re.match(r"^[a-z0-9_\-]{2,40}$", gid):
            return err("게임 ID 는 영문 소문자·숫자·_·- 2~40자입니다.")
        if db.q1("SELECT 1 FROM games WHERE id=?", (gid,)):
            return err("이미 있는 게임 ID 입니다. (게임 ID 는 한 번 정하면 바꾸지 않습니다)")
        man = mod["manifest"]
        name = promo.clean_text(b.get("name") or man.get("title", ""), "name") or gid
        rw = man.get("default_rewards", {})
        now = time.time()
        mx = db.q1("SELECT COALESCE(MAX(sort_order),0) AS m FROM games")["m"]
        with db.tx() as c:
            c.execute("INSERT INTO games(id,module,name,description,howto,icon_emoji,orientation,coins_by_stars_json,reward_limit,"
                      "min_stars_complete,active,sort_order,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,0,?,?,?)",
                      (gid, mod["name"], name, man.get("description", ""), man.get("howto", ""), man.get("icon_emoji", "🎄"),
                       man.get("orientation", "portrait"), json.dumps(rw.get("coins_by_stars", [0, 10, 20, 30])),
                       int(rw.get("reward_limit", 1)), int(rw.get("min_stars_complete", 1)), mx + 10, now, now))
            db.log_admin("game_create", gid, c)
        return ok(id=gid, message="게임을 추가했습니다. 설정을 확인한 뒤 활성화하세요(기본 비활성).")

    @app.route("/api/admin/games/<gid>", methods=["POST"])
    @admin_required
    def game_update(gid):
        g = db.q1("SELECT * FROM games WHERE id=?", (gid,))
        if not g:
            return err("게임을 찾을 수 없습니다.", 404)
        b = body()
        sets, impact = {}, False
        for f, lim in GAME_FIELDS_TEXT.items():
            if f in b:
                v = promo.clean_text(b[f], "long_text" if f in ("description", "howto") else "name")[:lim]
                if f == "name" and not v:
                    return err("표시 이름을 입력해 주세요.")
                sets[f] = v
        module = g["module"]
        if "module" in b and b["module"] != g["module"]:
            mod = games_registry.get_module(str(b["module"]))
            if not mod:
                return err("게임 모듈을 찾을 수 없습니다.")
            if g["active"] and not mod["valid"]:
                return err("결과 검증 규칙이 없거나 설정이 올바르지 않은 모듈로는 교체할 수 없습니다: " + "; ".join(mod["errors"]))
            sets["module"] = mod["name"]
            sets["orientation"] = mod["manifest"].get("orientation", "portrait")
            sets["settings_json"] = "{}"   # 모듈이 바뀌면 이전 모듈의 난이도 값은 쓰지 않는다
            module = mod["name"]
            impact = True
        if "settings" in b and "module" not in sets:
            mod = games_registry.get_module(module)
            if not mod:
                return err("게임 모듈을 찾을 수 없습니다.")
            clean, errs = games_registry.clean_settings_input(mod["manifest"], b["settings"])
            if errs:
                return err(" / ".join(errs))
            sets["settings_json"] = json.dumps(clean, ensure_ascii=False)
            def _nz(d):
                return {k: v for k, v in (d or {}).items() if v}
            if _nz(clean) != _nz(json.loads(g["settings_json"] or "{}")):
                impact = True
        if "coins_by_stars" in b:
            try:
                cb = [max(0, min(100000, int(x))) for x in b["coins_by_stars"]][:4]
            except (TypeError, ValueError):
                return err("코인 보상 값이 올바르지 않습니다.")
            while len(cb) < 4:
                cb.append(cb[-1] if cb else 0)
            cb[0] = 0
            sets["coins_by_stars_json"] = json.dumps(cb)
            if cb != json.loads(g["coins_by_stars_json"] or "[]"):
                impact = True
        for f, lo, hi in (("reward_limit", 0, 1000), ("min_stars_complete", 0, 3), ("max_concurrent", 0, 500), ("sort_order", -100000, 100000)):
            if f in b:
                try:
                    sets[f] = max(lo, min(hi, int(b[f])))
                except (TypeError, ValueError):
                    return err("숫자 값이 올바르지 않습니다.")
                if f in ("reward_limit", "min_stars_complete") and sets[f] != g[f]:
                    impact = True
        for f in ("map_x", "map_y"):
            if f in b:
                v = b[f]
                sets[f] = None if v in (None, "") else max(0.0, min(100.0, float(v)))
        if "howto_cards" in b:
            if b["howto_cards"] is None:
                sets["howto_cards_json"] = None          # [기본값으로]
            else:
                cards, cerrs = games_registry.clean_cards(b["howto_cards"])
                if cerrs:
                    return err(" / ".join(cerrs))
                sets["howto_cards_json"] = json.dumps(cards, ensure_ascii=False)
        if "paused" in b:
            sets["paused"] = 1 if b["paused"] else 0
        if "stop_at_limit" in b:
            sets["stop_at_limit"] = 1 if b["stop_at_limit"] else 0
        if impact and play.has_student_records() and not b.get("confirm"):
            return jsonify({"ok": False, "need_confirm": True, "message": IMPACT_MSG})
        if not sets:
            return ok()
        sets["updated_at"] = time.time()
        with db.tx() as c:
            c.execute(f"UPDATE games SET {','.join(k + '=?' for k in sets)} WHERE id=?", list(sets.values()) + [gid])
            db.log_admin("game_update", f"{gid}: {','.join(sets)}", c)
        return ok()

    @app.route("/api/admin/games/<gid>/state", methods=["POST"])
    @admin_required
    def game_state(gid):
        g = db.q1("SELECT * FROM games WHERE id=?", (gid,))
        if not g:
            return err("게임을 찾을 수 없습니다.", 404)
        b = body()
        sets = {}
        if "active" in b:
            if b["active"]:
                mod = games_registry.get_module(g["module"])
                if not mod or not mod["valid"]:
                    return err("결과 검증 규칙이 없거나 모듈 설정이 올바르지 않아 활성화할 수 없습니다: " +
                               "; ".join(mod["errors"] if mod else ["모듈 없음"]))
                if g["archived"]:
                    return err("보관된 게임은 먼저 보관 해제하세요.")
            sets["active"] = 1 if b["active"] else 0
        if "archived" in b:
            sets["archived"] = 1 if b["archived"] else 0
            if b["archived"]:
                sets["active"] = 0
        if ("active" in sets and sets["active"] != g["active"]) or ("archived" in sets and sets["archived"] != g["archived"]):
            if play.has_student_records() and not b.get("confirm"):
                return jsonify({"ok": False, "need_confirm": True,
                                "message": IMPACT_MSG + " (이미 받은 별·코인·완료 기록은 그대로 유지되며, 미션 수와 진행률은 활성 게임 기준으로 다시 계산됩니다.)"})
        if sets:
            sets["updated_at"] = time.time()
            with db.tx() as c:
                c.execute(f"UPDATE games SET {','.join(k + '=?' for k in sets)} WHERE id=?", list(sets.values()) + [gid])
                db.log_admin("game_state", f"{gid}: {sets}", c)
        return ok()

    @app.route("/api/admin/games/<gid>/image/<kind>", methods=["POST"])
    @admin_required
    def game_image(gid, kind):
        if kind not in ("icon", "map"):
            return err("잘못된 요청입니다.")
        if not db.q1("SELECT 1 FROM games WHERE id=?", (gid,)):
            return err("게임을 찾을 수 없습니다.", 404)
        if request.form.get("remove") == "1":
            key = None
        else:
            data, name = upload_file()
            if data is None:
                return err("파일을 선택해 주세요.")
            try:
                key, _w, _h = promo.process_image(data, name, os.path.join(config.data_dir(), "uploads", "games"),
                                                  {"s": (256, 256), "p": (800, 800)})
            except promo.UploadError as e:
                return err(str(e))
        col = "icon_file" if kind == "icon" else "map_image_file"
        with db.tx() as c:
            c.execute(f"UPDATE games SET {col}=?, updated_at=? WHERE id=?", ((key + "_s.webp") if key else None, time.time(), gid))
        return ok()

    def _reset_settings(ids, b):
        """관리자가 바꿔 둔 난이도 값을 지우고 게임 모듈의 (새) 기본값을 쓰게 한다. 이미 받은 별·코인·랭킹은 그대로."""
        if play.has_student_records() and not b.get("confirm"):
            return jsonify({"ok": False, "need_confirm": True, "message": IMPACT_MSG +
                            " (이미 받은 별·코인·랭킹 점수는 바뀌지 않고, 앞으로 하는 게임부터 새 난이도가 적용됩니다.)"})
        with db.tx() as c:
            for gid in ids:
                c.execute("UPDATE games SET settings_json='{}', updated_at=? WHERE id=?", (time.time(), gid))
            db.log_admin("reset_settings", ",".join(ids), c)
        return ok(message=f"{len(ids)}개 게임에 새 기본 난이도를 적용했습니다.")

    @app.route("/api/admin/games/<gid>/reset_settings", methods=["POST"])
    @admin_required
    def game_reset_settings(gid):
        if not db.q1("SELECT 1 FROM games WHERE id=?", (gid,)):
            return err("게임을 찾을 수 없습니다.", 404)
        return _reset_settings([gid], body())

    @app.route("/api/admin/games/reset_all_settings", methods=["POST"])
    @admin_required
    def games_reset_all_settings():
        ids = [r["id"] for r in db.q("SELECT id FROM games WHERE archived=0")]
        return _reset_settings(ids, body())

    @app.route("/api/admin/games/order", methods=["POST"])
    @admin_required
    def games_order():
        ids = body().get("ids") or []
        with db.tx() as c:
            for i, gid in enumerate(ids):
                c.execute("UPDATE games SET sort_order=? WHERE id=?", ((i + 1) * 10, str(gid)))
        return ok()

    # ------------------------------------------------ NFC 태그
    def tag_json(t, base, games):
        if t["kind"] == "REAL":
            a = awards.activity_by_id(t["game_id"]) if t["game_id"] else None
            gname, gactive = (a["name"] if a else None), bool(a and a.get("play_sec"))
        elif t["kind"] == "STATION":   # v4.1 현장 보드게임
            sr = db.q1("SELECT name, emoji, active, archived FROM stations WHERE id=?", (t["game_id"],)) if t["game_id"] else None
            gname, gactive = ((sr["emoji"] + " " + sr["name"]) if sr else None), bool(sr and sr["active"] and not sr["archived"])
        else:
            g = games.get(t["game_id"])
            gname, gactive = (g["name"] if g else None), bool(g and g["active"] and not g["archived"])
        return {"code": t["code"], "name": t["name"], "kind": t["kind"], "game_id": t["game_id"],
                "game_name": gname, "game_active": gactive,
                "location": t["location"], "hint": t["hint"], "active": bool(t["active"]), "token": t["token"],
                "require_token": bool(t["require_token"]), "url": netinfo.tag_url(t, base),
                "access_count": t["access_count"], "last_access_at": t["last_access_at"], "verified_at": t["verified_at"],
                "verified_host": t["verified_host"], "setup_status": _tag_setup.status_of(t),   # v3.8 기록 확인·재기록 필요 (app/tag_setup.py)
                "shop_off": t["kind"] == "SHOP" and not _shopflag.enabled(),   # v4.1.10 상점 끔 → SHOP 태그 '꺼짐'(삭제 안 함)
                "completed": db.q1("SELECT COUNT(*) AS c FROM completions WHERE game_id=? AND completed=1", (t["game_id"],))["c"] if t["game_id"] else None,
                "visitors": db.q1("SELECT COUNT(DISTINCT student_id) AS c FROM tag_visits WHERE tag_code=?", (t["code"],))["c"],
                **_nfc_cols(t)}

    def _nfc_cols(t):   # v4.6.4 NFC 등록 담당: 확인 상태·확인한 담당자·사진·마지막으로 찍힌 시각(NFC)
        from . import nfc_staff
        s = nfc_staff.state_of(t)
        return {"nfc_state": s, "nfc_state_label": nfc_staff.STATE_LABEL[s], "verified_staff": t["verified_staff"] or "",
                "photo": nfc_staff.photo_url(t["photo"]), "last_nfc_at": t["last_nfc_at"], "nfc_off": bool(t["nfc_off"]),
                "broken_note": t["broken_note"] or "", "qr_url": netinfo.qr_url(t),
                "planned_location": t["planned_location"] or "", "locked": bool(t["locked_at"])}

    @app.route("/api/admin/tags")
    @admin_required
    def tags_list():
        base = netinfo.base_url()
        games = {g["id"]: g for g in db.q("SELECT * FROM games")}
        return ok(tags=[tag_json(t, base, games) for t in db.q("SELECT * FROM tags ORDER BY kind<>'JOIN', kind='SHOP', code")],
                  base_url=base, qr_enabled=bool(db.get_setting("qr_enabled", True)),
                  token_in_url=bool(db.get_setting("tag_token_in_url", False)),
                  activities=[{"id": a["id"], "name": a["name"], "timer": bool(a.get("play_sec"))} for a in awards.get_activities()])

    @app.route("/api/admin/tags", methods=["POST"])
    @admin_required
    def tag_create():
        b = body()
        code = str(b.get("code") or "").strip().upper()
        if not re.match(r"^[A-Z0-9_\-]{1,24}$", code):
            return err("태그 관리 코드는 영문 대문자·숫자·_·- 1~24자입니다 (예: GAME11).")
        if db.q1("SELECT 1 FROM tags WHERE code=?", (code,)):
            return err("이미 있는 태그 코드입니다.")
        kind = b.get("kind") if b.get("kind") in ("JOIN", "GAME", "SHOP", "REAL") else "GAME"
        gid = b.get("game_id") or None
        if kind == "REAL":
            if not gid or not awards.activity_by_id(gid):
                return err("연결할 현실 게임을 골라 주세요.")
        elif gid and not db.q1("SELECT 1 FROM games WHERE id=?", (gid,)):
            return err("연결할 게임을 찾을 수 없습니다.")
        with db.tx() as c:
            c.execute("INSERT INTO tags(code,name,kind,game_id,location,hint,active,token,created_at) VALUES(?,?,?,?,?,?,1,?,?)",
                      (code, promo.clean_text(b.get("name") or code, "name"), kind, gid if kind in ("GAME", "REAL") else None,
                       promo.clean_text(b.get("location"), "academy_text"), promo.clean_text(b.get("hint"), "academy_text"),
                       secrets.token_urlsafe(6), time.time()))
        return ok()

    @app.route("/api/admin/tags/new", methods=["POST"])
    @admin_required
    def tag_new_cards():
        """관리자 휴대폰에서 '새 카드 만들기': 미지정(NEW) 태그 코드를 만들고 카드에 쓸 URL 을 돌려준다."""
        try:
            n = max(1, min(30, int(body().get("count") or 1)))
        except (TypeError, ValueError):
            n = 1
        alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"   # 헷갈리는 O/0, I/1 제외
        base = netinfo.base_url()
        made = []
        with db.tx() as c:
            for _ in range(n):
                for _try in range(50):
                    code = "C" + "".join(secrets.choice(alphabet) for _ in range(4))
                    if not c.execute("SELECT 1 FROM tags WHERE code=?", (code,)).fetchone():
                        break
                c.execute("INSERT INTO tags(code,name,kind,active,token,created_at) VALUES(?,?, 'NEW', 1, ?, ?)",
                          (code, "새 카드 " + code, secrets.token_urlsafe(6), time.time()))
                made.append(code)
            db.log_admin("tag_new_cards", ",".join(made), c)
        rows = db.q(f"SELECT * FROM tags WHERE code IN ({','.join('?' * len(made))})", made)
        return ok(cards=[{"code": t["code"], "url": netinfo.tag_url(t, base)} for t in rows])

    @app.route("/api/admin/tags/<code>", methods=["POST"])
    @admin_required
    def tag_update(code):
        t = db.q1("SELECT * FROM tags WHERE code=?", (code,))
        if not t:
            return err("태그를 찾을 수 없습니다.", 404)
        b = body()
        sets = {}
        if "name" in b:
            sets["name"] = promo.clean_text(b["name"], "name") or code
        for f in ("location", "hint", "planned_location"):   # v4.6.5 planned_location = 놓을 장소(미리) — [📍 여기서 쓰기]
            if f in b:
                sets[f] = promo.clean_text(b[f], "academy_text")
                if f == "planned_location":
                    sets[f] = sets[f][:60]
        if "active" in b:
            sets["active"] = 1 if b["active"] else 0
        if "require_token" in b:
            sets["require_token"] = 1 if b["require_token"] else 0
        if "game_id" in b and t["kind"] == "GAME":
            gid = b["game_id"] or None
            if gid and not db.q1("SELECT 1 FROM games WHERE id=?", (gid,)):
                return err("연결할 게임을 찾을 수 없습니다.")
            if gid != t["game_id"] and play.has_student_records() and not b.get("confirm"):
                return jsonify({"ok": False, "need_confirm": True, "message": IMPACT_MSG})
            sets["game_id"] = gid
        if "kind" in b and b["kind"] != t["kind"]:
            # 미지정 카드 등에 기능 지정(종류 변경). 게임/현실 게임은 연결 대상이 필요하다.
            nk = b["kind"]
            if nk not in ("GAME", "REAL", "JOIN", "SHOP", "STATION"):
                return err("태그 종류가 올바르지 않습니다.")
            if nk == "STATION" and (not b.get("game_id") or not db.q1("SELECT 1 FROM stations WHERE id=?", (b.get("game_id"),))):
                return err("연결할 현장 게임을 골라 주세요.")
            gid = b.get("game_id") or None
            if nk == "GAME" and (not gid or not db.q1("SELECT 1 FROM games WHERE id=?", (gid,))):
                return err("연결할 미니게임을 골라 주세요.")
            if nk == "REAL" and (not gid or not awards.activity_by_id(gid)):
                return err("연결할 현실 게임을 골라 주세요.")
            if t["kind"] != "NEW" and play.has_student_records() and not b.get("confirm"):
                return jsonify({"ok": False, "need_confirm": True, "message": "이미 사용 중인 태그의 종류를 바꿉니다. " + IMPACT_MSG})
            sets["kind"] = nk
            sets["game_id"] = gid if nk in ("GAME", "REAL", "STATION") else None
            if b.get("name") in (None, "") and (t["name"] or "").startswith("새 카드"):
                if nk == "GAME":
                    sets["name"] = db.q1("SELECT name FROM games WHERE id=?", (gid,))["name"]
                elif nk == "REAL":
                    sets["name"] = awards.activity_by_id(gid)["name"]
                elif nk == "STATION":
                    sets["name"] = db.q1("SELECT name FROM stations WHERE id=?", (gid,))["name"]
                else:
                    sets["name"] = {"JOIN": "학생 회원가입", "SHOP": "산타의 선물 상점"}[nk]
            b = {k: v for k, v in b.items() if k != "game_id"}
        if "game_id" in b and t["kind"] == "STATION":
            if not b["game_id"] or not db.q1("SELECT 1 FROM stations WHERE id=?", (b["game_id"],)):
                return err("연결할 현장 게임을 골라 주세요.")
            sets["game_id"] = b["game_id"]
        if "game_id" in b and t["kind"] == "REAL":
            if not b["game_id"] or not awards.activity_by_id(b["game_id"]):
                return err("연결할 현실 게임을 골라 주세요.")
            sets["game_id"] = b["game_id"]
        if b.get("regen_token"):
            sets["token"] = secrets.token_urlsafe(6)
        if sets:
            with db.tx() as c:
                c.execute(f"UPDATE tags SET {','.join(k + '=?' for k in sets)} WHERE code=?", list(sets.values()) + [code])
                db.log_admin("tag_update", f"{code}: {sets}", c)
        return ok()

    @app.route("/api/admin/tags/<code>/qr.png")
    @admin_required
    def tag_qr(code):
        t = db.q1("SELECT * FROM tags WHERE code=?", (code,))
        if not t:
            return err("태그를 찾을 수 없습니다.", 404)
        img = qrcode.make(netinfo.qr_url(t), error_correction=qrcode.constants.ERROR_CORRECT_M, box_size=10, border=4)   # v4.6.4 ?q=1
        buf = io.BytesIO()
        img.save(buf, "PNG")
        buf.seek(0)
        dl = request.args.get("download") == "1"
        return send_file(buf, mimetype="image/png", as_attachment=dl, download_name=f"QR_{code}.png", max_age=0)

    def wifi_qr_text():
        """Wi-Fi 자동 연결 QR 문자열 (WIFI:T:WPA;S:이름;P:비밀번호;;) — 삼성·아이폰 기본 카메라가 인식."""
        def esc(v):
            return "".join("\\" + ch if ch in '\\;,:"' else ch for ch in v)
        ssid = db.get_setting("wifi_ssid", "") or ""
        if not ssid:
            return None
        sec = db.get_setting("wifi_security", "WPA") or "WPA"
        pw = db.get_setting("wifi_password", "") or ""
        txt = f"WIFI:T:{sec};S:{esc(ssid)};"
        if sec != "nopass":
            txt += f"P:{esc(pw)};"
        if db.get_setting("wifi_hidden", False):
            txt += "H:true;"
        return txt + ";"

    @app.route("/api/admin/wifi_qr.png")
    @admin_required
    def wifi_qr():
        txt = wifi_qr_text()
        if not txt:
            return err("관리자 > 네트워크·설정에서 학원 Wi-Fi 이름을 먼저 입력해 주세요.", 404)
        img = qrcode.make(txt, error_correction=qrcode.constants.ERROR_CORRECT_M, box_size=10, border=4)
        buf = io.BytesIO()
        img.save(buf, "PNG")
        buf.seek(0)
        return send_file(buf, mimetype="image/png", max_age=0)

    @app.route("/api/admin/wifi_info")
    @admin_required
    def wifi_info():
        return ok(ssid=db.get_setting("wifi_ssid", ""), password=db.get_setting("wifi_password", ""),
                  security=db.get_setting("wifi_security", "WPA"), has_qr=bool(wifi_qr_text()))

    @app.route("/api/admin/join_qr.png")
    @admin_required
    def join_qr():
        img = qrcode.make(netinfo.base_url() + "/t/JOIN", error_correction=qrcode.constants.ERROR_CORRECT_M, box_size=10, border=4)
        buf = io.BytesIO()
        img.save(buf, "PNG")
        buf.seek(0)
        return send_file(buf, mimetype="image/png", max_age=0)

    @app.route("/admin/print/wifi")
    def print_wifi():
        """v3.5 입장 안내 포스터(A4): ① Wi-Fi QR ② 게임 시작 QR/NFC ③ 연결 유지 (app/roster.py)."""
        if not is_admin():
            return redirect("/admin")
        if not _cloud.is_cloud() and not (db.get_setting("wifi_ssid", "") or ""):
            return Response("<meta charset=utf-8><p style='font:16px sans-serif;padding:20px'>관리자 > 네트워크·설정에서 학원 Wi-Fi 이름·비밀번호를 먼저 입력한 뒤 다시 열어 주세요.</p>", mimetype="text/html")
        from . import roster
        return Response(roster.entrance_poster_html(), mimetype="text/html", headers={"Cache-Control": "no-store"})

    @app.route("/api/admin/teacher_qr.png")
    @admin_required
    def teacher_qr():
        img = qrcode.make(netinfo.base_url() + "/teacher", error_correction=qrcode.constants.ERROR_CORRECT_M, box_size=8, border=3)
        buf = io.BytesIO()
        img.save(buf, "PNG")
        buf.seek(0)
        return send_file(buf, mimetype="image/png", max_age=0)

    @app.route("/api/admin/tags/urls.csv")
    @admin_required
    def tag_urls_csv():
        base = netinfo.base_url()
        games = {g["id"]: g for g in db.q("SELECT * FROM games")}
        out = io.StringIO()
        w = csv.writer(out)
        w.writerow(["태그 코드", "태그 이름", "종류", "연결된 게임", "설치 장소", "활성", "NFC 기록용 URL", "보물"])   # v3.7 보물 열(마지막)
        for t in db.q("SELECT * FROM tags ORDER BY code"):
            g = games.get(t["game_id"])
            w.writerow([t["code"], t["name"], t["kind"], g["name"] if g else "", t["location"], "예" if t["active"] else "아니오",
                        netinfo.tag_url(t, base), "보물" if t["kind"] == "TREASURE" else ""])
        return Response("﻿" + out.getvalue(), mimetype="text/csv; charset=utf-8",
                        headers={"Content-Disposition": "attachment; filename=nfc_tag_urls.csv"})

    @app.route("/admin/print/tags")
    def print_tags():
        if not is_admin():
            return redirect("/admin")
        codes = [c for c in (request.args.get("codes") or "").split(",") if c]
        rows = db.q("SELECT * FROM tags WHERE active=1 ORDER BY code") if not codes else \
            db.q(f"SELECT * FROM tags WHERE code IN ({','.join('?' * len(codes))}) ORDER BY code", codes)
        from . import shopflag   # v4.1.10: 상점 끔이면 SHOP 태그는 인쇄 목록에서 뺌(태그는 그대로)
        if not shopflag.enabled():
            rows = [t for t in rows if t["kind"] != "SHOP"]
        games = {g["id"]: g for g in db.q("SELECT * FROM games")}
        qr_on = bool(db.get_setting("qr_enabled", True))
        style = request.args.get("style", "card")
        # 인쇄 시점의 최신 홍보 설정을 불러와 채운다(인쇄물 템플릿에 협찬 정보 고정 없음)
        slot = promo.resolve_slots(["print_card"], variant="p", count_stats=True)["print_card"]
        ev = promo.event_info("p")
        e = html.escape
        promo_html = ""
        if slot.get("mode") != "hidden":
            parts = []
            for it in slot.get("items", []):
                inner = ""
                if it.get("logo"):
                    inner += f'<img src="{e(it["logo"])}" alt="{e(it.get("alt") or "")}">'
                if it.get("show_name") and it.get("name"):
                    inner += f'<span class="pn">{e(it["name"])}</span>'
                if it.get("text"):
                    inner += f'<span class="pt">{e(it["text"])}</span>'
                parts.append(f'<div class="pi">{inner}</div>')
            label = '<span class="pl">협찬</span>' if slot.get("mode") == "sponsors" else ""
            promo_html = f'<div class="promo">{label}{"".join(parts)}</div>'
        ssid = "" if _cloud.is_cloud() else (db.get_setting("wifi_ssid", "") or "")   # v4.8.3 인터넷 사이트: 학원 Wi-Fi 안내 없음
        wifi_line = f'<p class="wifi">📶 먼저 학원 Wi-Fi「{e(ssid)}」에 연결하세요 (모바일 데이터 X)</p>' if ssid else ""
        # v3.5: 회원가입(JOIN) 안내 카드에는 Wi-Fi QR 도 함께 (관리자 인쇄물 전용)
        join_wifi = ('<div class="jw"><img class="qr" src="/api/admin/wifi_qr.png" alt="Wi-Fi QR">'
                     '<p class="wifi">① Wi-Fi QR 먼저 찍기 → ② NFC 또는 아래 QR</p></div>') if ssid else ""
        hosts = ""
        for logo_k, text_k in (("host_logo", "host_text"), ("organizer_logo", "organizer_text")):
            if ev.get(logo_k) or ev.get(text_k):
                img = f'<img src="{e(ev[logo_k])}" alt="">' if ev.get(logo_k) else ""
                hosts += f'<span class="host">{img}{e(ev.get(text_k) or "")}</span>'
        cards = []
        base = netinfo.base_url()
        if request.args.get("kind") in ("treasure", "normal"):   # v3.7: 보물 태그만 / 보물 제외
            rows = [t for t in rows if (t["kind"] == "TREASURE") == (request.args.get("kind") == "treasure")]
        for t in sorted(rows, key=lambda t: t["kind"] == "TREASURE"):   # v3.7: 보물 카드는 뒤쪽에 따로
            g = games.get(t["game_id"])
            title = g["name"] if (t["kind"] == "GAME" and g) else t["name"]
            if t["kind"] == "REAL":
                a = awards.activity_by_id(t["game_id"]) if t["game_id"] else None
                title = "현실 게임: " + (a["name"] if a else t["name"])
            if t["kind"] == "STATION":   # v4.1 현장 보드게임 태그(테이블 안내 카드는 /admin/print/stations)
                sr = db.q1("SELECT name, emoji FROM stations WHERE id=?", (t["game_id"],)) if t["game_id"] else None
                title = "현장 보드게임: " + ((sr["emoji"] + " " + sr["name"]) if sr else t["name"])
            sub = {"JOIN": "여기에 스마트폰을 대고 회원가입하세요", "SHOP": "여기에 스마트폰을 대면 선물 상점이 열려요",
                   "REAL": "선생님 휴대폰으로 찍으면 게임이 시작돼요",
                   "STATION": "태그를 찍고 참가 → 끝나면 선생님께 결과 입력", "NEW": "(미지정 카드 — 관리자 화면에서 게임을 지정하세요)"}.get(
                t["kind"], "여기에 스마트폰을 대면 미션이 시작돼요")
            qr = f'<img class="qr" src="/api/admin/tags/{e(t["code"])}/qr.png" alt="QR">' if qr_on else ""
            qr_note = "NFC가 안 되면 QR코드를 카메라로 찍어 주세요" if qr_on else ""
            tr_badge, url_on = "", True
            if t["kind"] == "TREASURE":   # v3.7 숨은 보물: 기본 NFC 전용(QR·URL 없음), 보물별 'QR 포함' 선택
                from . import treasure
                title, sub, tqr, tr_badge = treasure.print_parts(t, qr_on)
                qr, qr_note, url_on = (qr, qr_note, True) if tqr else ("", "", False)
            cards.append(f"""<section class="card{' treasure' if tr_badge else ''}">{f'<div class="tb">{e(tr_badge)}</div>' if tr_badge else ''}
  <div class="ev">{e(ev.get('event_name') or '')}</div>
  <h2>{e(title)}</h2><p class="sub">{e(sub)}</p>
  {join_wifi if t["kind"] == "JOIN" else ""}<div class="nfc">📱 NFC</div>{qr}<p class="qn">{e(qr_note)}</p>
  {wifi_line}<p class="meta">태그 {e(t['code'])}{(' · ' + e(t['location'])) if t['location'] else ''}</p>
  {f'<p class="url">{e(netinfo.tag_url(t, base))}</p>' if url_on else ''}
  <div class="hosts">{hosts}</div>{promo_html}
</section>""")
        doc = f"""<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>NFC 태그 안내 카드 인쇄</title>
<style>
@page {{ size: A4; margin: 10mm; }}
body {{ font-family: 'Malgun Gothic','Apple SD Gothic Neo',sans-serif; margin:0; color:#222; }}
.bar {{ padding:10px; background:#eee; }} @media print {{ .bar {{ display:none; }} }}
.grid {{ display:grid; grid-template-columns: repeat({1 if style == 'large' else 2}, 1fr); gap:8mm; padding:4mm; }}
.card {{ border:2px dashed #b22; border-radius:10px; padding:6mm; text-align:center; break-inside:avoid; page-break-inside:avoid; }}
.ev {{ font-size:12pt; color:#b22; font-weight:bold; min-height:1em; }}
h2 {{ margin:2mm 0; font-size:18pt; }} .sub {{ margin:0 0 2mm; }}
.nfc {{ font-size:14pt; font-weight:bold; color:#0a5; }}
.qr {{ width:42mm; height:42mm; image-rendering:pixelated; margin:2mm auto; display:block; background:#fff; }}
.qn,.meta {{ font-size:9pt; color:#555; margin:1mm 0; }} .wifi {{ font-size:9.5pt; font-weight:bold; color:#0a5; margin:1mm 0; }} .url {{ font-size:7.5pt; color:#777; word-break:break-all; margin:1mm 0; }}
.hosts {{ display:flex; gap:4mm; justify-content:center; flex-wrap:wrap; font-size:9pt; }}
.host img {{ max-height:10mm; max-width:30mm; object-fit:contain; vertical-align:middle; margin-right:2mm; }}
.promo {{ margin-top:3mm; padding-top:2mm; border-top:1px solid #ddd; display:flex; gap:4mm; justify-content:center; align-items:center; flex-wrap:wrap; height:16mm; overflow:hidden; }}
.pl {{ font-size:7pt; color:#999; border:1px solid #ccc; border-radius:3px; padding:0 1mm; }}
.pi {{ display:flex; align-items:center; gap:2mm; max-width:45mm; overflow:hidden; }}
.pi img {{ max-height:12mm; max-width:40mm; object-fit:contain; }} .pn {{ font-weight:bold; font-size:9pt; }} .pt {{ font-size:8pt; color:#555; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; }}
.card.treasure {{ border-color:#c90; }} .tb {{ display:inline-block; font-size:9pt; font-weight:bold; color:#7a5300; background:#fff3c4; border-radius:3mm; padding:0 2mm; }}
</style></head><body>
<div class="bar"><button onclick="print()">인쇄하기</button> · 협찬·홍보 내용은 지금 저장된 설정으로 채워졌습니다. 설정이 바뀌면 이 페이지를 다시 열어 인쇄하세요.
 · <a href="?style=card">2열 카드</a> · <a href="?style=large">크게</a> · <a href="?kind=treasure">보물 태그만</a> · <a href="?kind=normal">보물 제외</a></div>
<div class="grid">{''.join(cards) or '<p>인쇄할 활성 태그가 없습니다.</p>'}</div></body></html>"""
        return Response(doc, mimetype="text/html")

    # ------------------------------------------------ 상품
    def product_json(p, conn):
        sp = db.q1("SELECT name, active, archived FROM sponsors WHERE id=?", (p["sponsor_id"],)) if p["sponsor_id"] else None
        return {"id": p["id"], "name": p["name"], "description": p["description"], "price": p["price"], "stock": p["stock"],
                "reserved": shop.reserved_stock(conn, p["id"]), "per_student_limit": p["per_student_limit"],
                "active": bool(p["active"]), "sponsor_id": p["sponsor_id"], "sponsor_name": sp["name"] if sp else None,
                "sponsor_visible": bool(sp and sp["active"] and not sp["archived"]), "show_sponsor": bool(p["show_sponsor"]),
                "sort_order": p["sort_order"],
                "image": f"/media/products/{p['image_file']}_s.webp" if p["image_file"] else None,
                "approved": db.q1("SELECT COALESCE(SUM(qty),0) AS c FROM orders WHERE product_id=? AND status IN ('approved','delivered')", (p["id"],))["c"]}

    @app.route("/api/admin/products")
    @admin_required
    def products():
        conn = db.connect()
        return ok(products=[product_json(p, conn) for p in db.q("SELECT * FROM products ORDER BY sort_order, id")],
                  sponsors=[{"id": s["id"], "name": s["name"], "active": bool(s["active"]), "archived": bool(s["archived"])}
                            for s in db.q("SELECT * FROM sponsors ORDER BY archived, sort_order, id")])

    def product_fields(b):
        out = {}
        if "name" in b:
            out["name"] = promo.clean_text(b["name"], "name")
            if not out["name"]:
                raise ValueError("상품명을 입력해 주세요.")
        if "description" in b:
            out["description"] = promo.clean_text(b["description"], "long_text")
        for f, lo, hi in (("price", 0, 1000000), ("stock", 0, 100000), ("per_student_limit", 0, 1000), ("sort_order", -100000, 100000)):
            if f in b and b[f] not in ("", None):
                out[f] = max(lo, min(hi, int(b[f])))
        for f in ("active", "show_sponsor"):
            if f in b:
                out[f] = 1 if b[f] in (True, 1, "1", "true", "on") else 0
        if "sponsor_id" in b:
            sid = b["sponsor_id"]
            out["sponsor_id"] = int(sid) if sid not in (None, "", "0", 0) else None
        return out

    @app.route("/api/admin/products", methods=["POST"])
    @admin_required
    def product_create():
        b = request.form.to_dict() if request.files or request.form else body()
        try:
            f = product_fields(b)
        except (ValueError, TypeError) as e:
            return err(str(e) if str(e) else "값이 올바르지 않습니다.")
        if "name" not in f or "price" not in f:
            return err("상품명과 교환 가격을 입력해 주세요.")
        key = None
        data, name = upload_file()
        if data:
            try:
                key, _w, _h = promo.process_image(data, name, os.path.join(config.data_dir(), "uploads", "products"))
            except promo.UploadError as e:
                return err(str(e))
        f.setdefault("stock", 0)
        f.setdefault("per_student_limit", 1)
        f["image_file"] = key
        f["created_at"] = time.time()
        with db.tx() as c:
            c.execute(f"INSERT INTO products({','.join(f)}) VALUES({','.join('?' * len(f))})", list(f.values()))
        return ok()

    @app.route("/api/admin/products/<int:pid>", methods=["POST"])
    @admin_required
    def product_update(pid):
        if not db.q1("SELECT 1 FROM products WHERE id=?", (pid,)):
            return err("상품을 찾을 수 없습니다.", 404)
        b = request.form.to_dict() if request.files or request.form else body()
        try:
            f = product_fields(b)
        except (ValueError, TypeError) as e:
            return err(str(e) if str(e) else "값이 올바르지 않습니다.")
        data, name = upload_file()
        if data:
            try:
                key, _w, _h = promo.process_image(data, name, os.path.join(config.data_dir(), "uploads", "products"))
            except promo.UploadError as e:
                return err(str(e))
            f["image_file"] = key
        if b.get("remove_image") in ("1", True):
            f["image_file"] = None
        if f:
            with db.tx() as c:
                c.execute(f"UPDATE products SET {','.join(k + '=?' for k in f)} WHERE id=?", list(f.values()) + [pid])
        return ok()

    # ------------------------------------------------ 교환 신청
    @app.route("/api/admin/orders")
    @admin_required
    def orders():
        status = request.args.get("status") or ""
        sql = ("SELECT o.*, s.name AS student, s.grade, s.coins_earned, s.coins_spent, p.name AS product, p.stock "
               "FROM orders o JOIN students s ON s.id=o.student_id JOIN products p ON p.id=o.product_id")
        args = []
        if status:
            sql += " WHERE o.status=?"
            args.append(status)
        sql += " ORDER BY o.status<>'pending', o.id DESC LIMIT 500"
        return ok(orders=[dict(r) for r in db.q(sql, args)])

    @app.route("/api/admin/orders/<int:oid>/<action>", methods=["POST"])
    @admin_required
    def order_action(oid, action):
        if action == "approve":
            res, msg = shop.approve(oid)
        elif action == "reject":
            res, msg = shop.reject(oid, body().get("reason") or "")
        elif action == "deliver":
            res, msg = shop.deliver(oid)
        else:
            return err("잘못된 요청입니다.")
        return ok(message=msg) if res else err(msg)

    # ------------------------------------------------ 협찬·홍보
    def sponsor_json(s):
        return {"id": s["id"], "name": s["name"], "memo": s["memo"], "logo_s": promo.logo_url(s["logo_key"], "s"),
                "logo_p": promo.logo_url(s["logo_key"], "p"), "logo_w": s["logo_w"], "logo_h": s["logo_h"],
                "alt_text": s["alt_text"], "short_text": s["short_text"], "long_text": s["long_text"],
                "show_name": bool(s["show_name"]), "tier_id": s["tier_id"], "slots": json.loads(s["slots_json"] or "[]"),
                "sort_order": s["sort_order"], "active": bool(s["active"]), "archived": bool(s["archived"]),
                "start_at": s["start_at"], "end_at": s["end_at"], "website": s["website"], "is_sample": bool(s["is_sample"]),
                "visible_now": promo._visible_now(s, time.time()),
                "products": [{"id": p["id"], "name": p["name"]} for p in db.q("SELECT id,name FROM products WHERE sponsor_id=?", (s["id"],))]}

    @app.route("/api/admin/promo")
    @admin_required
    def promo_all():
        st = db.all_settings()
        settings = {k: st.get(k) for k in promo.PROMO_SETTING_KEYS}
        for k in ("host_logo_key", "organizer_logo_key", "academy_logo_key"):
            settings[k.replace("_key", "_url")] = promo.logo_url(st.get(k), "s")
        return ok(
            sponsors=[sponsor_json(s) for s in db.q("SELECT * FROM sponsors ORDER BY archived, sort_order, id")],
            tiers=[dict(t) for t in db.q("SELECT * FROM sponsor_tiers ORDER BY archived, sort_order")],
            slots=[dict(s) for s in db.q("SELECT * FROM promo_slots ORDER BY sort_order")],
            settings=settings, default_modes=promo.DEFAULT_MODES, limits=promo.LIMITS,
            products=[{"id": p["id"], "name": p["name"], "sponsor_id": p["sponsor_id"]} for p in db.q("SELECT id,name,sponsor_id FROM products ORDER BY id")],
        )

    def sponsor_fields(b):
        f = {}
        for k in ("name", "memo", "alt_text", "short_text", "long_text", "website"):
            if k in b:
                f[k] = promo.clean_text(b[k], k)
        if "website" in f and f["website"] and not re.match(r"^https?://", f["website"]):
            f["website"] = ""
        if "show_name" in b:
            f["show_name"] = 1 if b["show_name"] else 0
        if "active" in b:
            f["active"] = 1 if b["active"] else 0
        if "tier_id" in b:
            f["tier_id"] = int(b["tier_id"]) if b["tier_id"] not in (None, "", 0, "0") else None
        if "slots" in b:
            valid = {r["key"] for r in db.q("SELECT key FROM promo_slots")}
            f["slots_json"] = json.dumps([s for s in (b["slots"] or []) if s in valid])
        if "sort_order" in b:
            f["sort_order"] = int(b["sort_order"])
        for k in ("start_at", "end_at"):
            if k in b:
                f[k] = float(b[k]) if b[k] not in (None, "") else None
        return f

    def set_product_links(sid, product_ids):
        if product_ids is None:
            return
        ids = [int(x) for x in product_ids if str(x).isdigit()]
        with db.tx() as c:
            c.execute("UPDATE products SET sponsor_id=NULL WHERE sponsor_id=?" + (f" AND id NOT IN ({','.join('?' * len(ids))})" if ids else ""),
                      [sid] + ids)
            for pid in ids:
                c.execute("UPDATE products SET sponsor_id=? WHERE id=?", (sid, pid))

    @app.route("/api/admin/promo/sponsors", methods=["POST"])
    @admin_required
    def sponsor_create():
        b = body()
        try:
            f = sponsor_fields(b)
        except (TypeError, ValueError):
            return err("입력 값이 올바르지 않습니다.")
        if not f.get("name"):
            return err("협찬사 이름을 입력해 주세요.")
        now = time.time()
        f.setdefault("active", 0)
        f.setdefault("sort_order", (db.q1("SELECT COALESCE(MAX(sort_order),0) AS m FROM sponsors")["m"] or 0) + 10)
        f["created_at"] = f["updated_at"] = now
        with db.tx() as c:
            cur = c.execute(f"INSERT INTO sponsors({','.join(f)}) VALUES({','.join('?' * len(f))})", list(f.values()))
            sid = cur.lastrowid
        set_product_links(sid, b.get("product_ids"))
        promo.record_history(f"협찬사 추가: {f['name']}")
        return ok(id=sid)

    @app.route("/api/admin/promo/sponsors/<int:sid>", methods=["POST"])
    @admin_required
    def sponsor_update(sid):
        s = db.q1("SELECT * FROM sponsors WHERE id=?", (sid,))
        if not s:
            return err("협찬사를 찾을 수 없습니다.", 404)
        b = body()
        try:
            f = sponsor_fields(b)
        except (TypeError, ValueError):
            return err("입력 값이 올바르지 않습니다.")
        if "name" in f and not f["name"]:
            return err("협찬사 이름을 입력해 주세요.")
        if "archived" in b:
            f["archived"] = 1 if b["archived"] else 0
            if b["archived"]:
                f["active"] = 0
        if b.get("remove_logo"):
            f["logo_key"] = None
        if f:
            f["updated_at"] = time.time()
            with db.tx() as c:
                c.execute(f"UPDATE sponsors SET {','.join(k + '=?' for k in f)} WHERE id=?", list(f.values()) + [sid])
        set_product_links(sid, b.get("product_ids"))
        changed = ", ".join(k for k in f if k != "updated_at")
        promo.record_history(f"협찬사 수정: {s['name']} ({changed or '상품 연결'})")
        return ok()

    @app.route("/api/admin/promo/sponsors/<int:sid>/duplicate", methods=["POST"])
    @admin_required
    def sponsor_dup(sid):
        s = db.q1("SELECT * FROM sponsors WHERE id=?", (sid,))
        if not s:
            return err("협찬사를 찾을 수 없습니다.", 404)
        cols = [c for c in promo.SPONSOR_COLS]
        vals = dict(s)
        vals["name"] = (s["name"] + " (복사본)")[:promo.LIMITS["name"]]
        vals["active"] = 0
        vals["archived"] = 0
        vals["is_sample"] = 0
        now = time.time()
        with db.tx() as c:
            cur = c.execute(f"INSERT INTO sponsors({','.join(cols)},created_at,updated_at) VALUES({','.join('?' * len(cols))},?,?)",
                            [vals[k] for k in cols] + [now, now])
        promo.record_history(f"협찬사 복제: {s['name']}")
        return ok(id=cur.lastrowid)

    @app.route("/api/admin/promo/sponsors/<int:sid>/logo", methods=["POST"])
    @admin_required
    def sponsor_logo(sid):
        s = db.q1("SELECT * FROM sponsors WHERE id=?", (sid,))
        if not s:
            return err("협찬사를 찾을 수 없습니다.", 404)
        data, name = upload_file()
        if data is None:
            return err("파일을 선택해 주세요.")
        try:
            key, w, h = promo.process_image(data, name)
        except promo.UploadError as e:
            return err(str(e))
        with db.tx() as c:
            c.execute("UPDATE sponsors SET logo_key=?, logo_w=?, logo_h=?, updated_at=? WHERE id=?", (key, w, h, time.time(), sid))
        promo.record_history(f"로고 교체: {s['name']}")
        return ok(logo=promo.logo_url(key))

    @app.route("/api/admin/promo/sponsors/order", methods=["POST"])
    @admin_required
    def sponsor_order():
        ids = body().get("ids") or []
        with db.tx() as c:
            for i, sid in enumerate(ids):
                c.execute("UPDATE sponsors SET sort_order=? WHERE id=?", ((i + 1) * 10, int(sid)))
        promo.record_history("협찬사 노출 순서 변경")
        return ok()

    @app.route("/api/admin/promo/tiers", methods=["POST"])
    @admin_required
    def tiers_save():
        b = body()
        with db.tx() as c:
            for i, t in enumerate(b.get("tiers") or []):
                name = promo.clean_text(t.get("name"), "tier")
                if not name:
                    continue
                if t.get("id"):
                    c.execute("UPDATE sponsor_tiers SET name=?, sort_order=?, archived=? WHERE id=?",
                              (name, i, 1 if t.get("archived") else 0, int(t["id"])))
                else:
                    c.execute("INSERT INTO sponsor_tiers(name,sort_order) VALUES(?,?)", (name, i))
        promo.record_history("협찬 등급 수정")
        return ok()

    @app.route("/api/admin/promo/slots/<key>", methods=["POST"])
    @admin_required
    def slot_save(key):
        if not db.q1("SELECT 1 FROM promo_slots WHERE key=?", (key,)):
            return err("슬롯을 찾을 수 없습니다.", 404)
        b = body()
        f = {}
        if "enabled" in b:
            f["enabled"] = 1 if b["enabled"] else 0
        for k, lo, hi in (("max_items", 1, 20), ("per_page", 1, 6), ("rotate_sec", 0, 120)):
            if k in b:
                f[k] = max(lo, min(hi, int(b[k])))
        if f:
            with db.tx() as c:
                c.execute(f"UPDATE promo_slots SET {','.join(k + '=?' for k in f)} WHERE key=?", list(f.values()) + [key])
            promo.record_history(f"노출 위치 설정 변경: {key}")
        return ok()

    @app.route("/api/admin/promo/settings", methods=["POST"])
    @admin_required
    def promo_settings():
        b = body()
        with db.tx() as c:
            for k in promo.PROMO_SETTING_KEYS:
                if k not in b or k.endswith("_logo_key"):
                    continue
                if k == "promo_default_mode":
                    if b[k] in promo.DEFAULT_MODES:
                        db.set_setting(k, b[k], c)
                elif k in ("promo_global_off", "promo_stats_enabled", "promo_links_enabled"):
                    db.set_setting(k, bool(b[k]), c)
                else:
                    db.set_setting(k, promo.clean_text(b[k], k), c)
        promo.record_history("행사·기본 표시 설정 변경" if "promo_global_off" not in b else
                             ("전체 홍보 일괄 끄기" if b.get("promo_global_off") else "전체 홍보 다시 켜기"))
        return ok()

    @app.route("/api/admin/promo/settings/logo/<which>", methods=["POST"])
    @admin_required
    def promo_settings_logo(which):
        if which not in ("host", "organizer", "academy"):
            return err("잘못된 요청입니다.")
        if request.form.get("remove") == "1":
            db.set_setting(f"{which}_logo_key", None)
        else:
            data, name = upload_file()
            if data is None:
                return err("파일을 선택해 주세요.")
            try:
                key, _w, _h = promo.process_image(data, name)
            except promo.UploadError as e:
                return err(str(e))
            db.set_setting(f"{which}_logo_key", key)
        promo.record_history(f"{ {'host': '주최', 'organizer': '주관·후원', 'academy': '학원'}[which] } 로고 변경")
        return ok()

    @app.route("/api/admin/promo/preview")
    @admin_required
    def promo_preview():
        keys = [r["key"] for r in db.q("SELECT key FROM promo_slots ORDER BY sort_order")]
        return ok(slots=promo.resolve_slots(keys, count_stats=False), event=promo.event_info())

    @app.route("/api/admin/promo/history")
    @admin_required
    def promo_history():
        return ok(history=[{"id": r["id"], "at": r["at"], "summary": r["summary"]}
                           for r in db.q("SELECT id,at,summary FROM promo_history ORDER BY id DESC LIMIT 100")])

    @app.route("/api/admin/promo/history/<int:hid>/restore", methods=["POST"])
    @admin_required
    def promo_restore(hid):
        h = db.q1("SELECT * FROM promo_history WHERE id=?", (hid,))
        if not h:
            return err("이력을 찾을 수 없습니다.", 404)
        promo.record_history("되돌리기 전 자동 저장")
        promo.apply_snapshot(json.loads(h["snapshot_json"]), mode="restore")
        promo.record_history(f"이전 설정으로 되돌리기 (#{hid})")
        return ok()

    @app.route("/api/admin/promo/export.zip")
    @admin_required
    def promo_export():
        data = promo.export_zip()
        return send_file(io.BytesIO(data), mimetype="application/zip", as_attachment=True,
                         download_name=time.strftime("promo_settings_%Y%m%d_%H%M.zip"))

    @app.route("/api/admin/promo/import", methods=["POST"])
    @admin_required
    def promo_import():
        f = request.files.get("file")
        if not f:
            return err("zip 파일을 선택해 주세요.")
        try:
            n = promo.import_zip(f.read(60 * 1024 * 1024 + 1))
        except promo.UploadError as e:
            return err(str(e))
        except (ValueError, KeyError):
            return err("가져오기 파일 형식이 올바르지 않습니다.")
        return ok(message=f"협찬사 {n}곳의 설정을 가져왔습니다. 기존 협찬사는 삭제하지 않고 보관 처리했습니다.")

    @app.route("/api/admin/promo/stats")
    @admin_required
    def promo_stats():
        names = {r["id"]: r["name"] for r in db.q("SELECT id,name FROM sponsors")}
        labels = {r["key"]: r["label"] for r in db.q("SELECT key,label FROM promo_slots")}
        rows = db.q("SELECT slot, sponsor_id, SUM(count) AS n FROM promo_stats GROUP BY slot, sponsor_id ORDER BY n DESC")
        return ok(stats=[{"slot": labels.get(r["slot"], r["slot"]), "sponsor": names.get(r["sponsor_id"], "기본 표시") if r["sponsor_id"] else "기본 표시",
                          "count": r["n"]} for r in rows])

    @app.route("/api/admin/promo/stats.csv")
    @admin_required
    def promo_stats_csv():
        return Response(promo.stats_csv(), mimetype="text/csv; charset=utf-8",
                        headers={"Content-Disposition": "attachment; filename=promo_exposure_stats.csv"})

    # ------------------------------------------------ 설정·네트워크
    SETTING_KEYS = {"level_down_coin_pct": int, "level_up_coin_pct": int, "allow_level_shift": bool, "wifi_ssid": str, "wifi_password": str, "wifi_security": str, "wifi_hidden": bool, "duel_enabled": bool, "duel_max_bet": int, "duel_tap_seconds": int, "mode": str, "qr_enabled": bool, "tag_token_in_url": bool, "event_minutes": int, "all_complete_bonus": int,
                    "max_pause_sec": int, "allow_signup": bool, "login_qr_enabled": bool,"show_ranking_to_students": bool, "ranking_size": int,
                    "port": int, "host_ip_override": str,
                    "crowd_free_max": int, "crowd_busy_min": int,   # 혼잡도 기준(app/crowd.py)
                    "notice_toast_sec": int, "notice_sound": bool,   # v4.1.9 학생 알림 상자 표시 시간(3~30초)·알림 소리
                    "privacy_notice": str}   # v4.7.0 학생 시작 화면 개인정보 안내(문구는 관리자 설정, 코드에 고정 안 함)   # v4.1.9 학생 알림 상자 표시 시간(3~30초)·알림 소리

    @app.route("/api/admin/settings")
    @admin_required
    def settings_get():
        st = db.all_settings()
        return ok(settings={k: st.get(k) for k in SETTING_KEYS}, data_dir=config.data_dir(), version=config.VERSION)

    @app.route("/api/admin/settings", methods=["POST"])
    @admin_required
    def settings_set():
        b = body()
        with db.tx() as c:
            for k, typ in SETTING_KEYS.items():
                if k not in b:
                    continue
                v = b[k]
                try:
                    v = typ(v) if typ is not bool else bool(v)
                except (TypeError, ValueError):
                    return err(f"{k} 값이 올바르지 않습니다.")
                if k == "wifi_security" and v not in ("WPA", "WEP", "nopass"):
                    return err("Wi-Fi 보안 방식이 올바르지 않습니다.")
                if k in ("wifi_ssid", "wifi_password"):
                    v = "".join(ch for ch in v if ch >= " ")[:63]
                if k == "mode" and v not in ("free", "tour", "ordered"):
                    return err("운영 모드 값이 올바르지 않습니다.")
                if k == "port" and not (1 <= v <= 65535):
                    return err("포트는 1~65535 사이여야 합니다.")
                if k == "host_ip_override":
                    v = v.strip()
                    if v and not re.match(r"^[0-9.]{7,15}$|^[A-Za-z0-9.\-]{1,63}$", v):
                        return err("서버 주소 형식이 올바르지 않습니다.")
                if typ is int and k != "port":
                    v = max(0, min(100000, v))
                if k == "privacy_notice":
                    v = promo.clean_text(v, "long_text")[:300]
                if k == "notice_toast_sec":
                    v = max(3, min(30, v))
                db.set_setting(k, v, c)
            db.log_admin("settings", ",".join(k for k in b if k in SETTING_KEYS), c)
        msg = "저장했습니다."
        if "port" in b:
            msg += " 포트 변경은 서버를 다시 시작해야 적용되며, NFC 태그에 기록된 URL도 바뀌므로 태그를 다시 기록해야 합니다."
        return ok(message=msg)

    @app.route("/api/admin/network")
    @admin_required
    def network():
        port = int(db.get_setting("port", 8080))
        return ok(candidates=netinfo.lan_ipv4_candidates(), selected=netinfo.server_ip(), port=port,
                  base_url=netinfo.base_url(), override=db.get_setting("host_ip_override", ""),
                  request_host=request.host)

    @app.route("/api/admin/backup", methods=["POST"])
    @admin_required
    def backup_now():
        p = db.backup_db("manual")
        return ok(message=f"백업했습니다: {p}") if p else err("백업에 실패했습니다.")
