"""학년대별 랭킹 (v3.4).

- 학년대(랭킹 그룹)는 난이도 단계(lv1~lv6)와 별개다. 관리자가 이름·개수·학년 연결을 바꾼다(settings.rank_groups).
  저장 형식: [{"key": "g1", "name": "초등 저학년", "grades": ["초1", "초2", "초3"]}, ...]
  한 학년은 최대 한 학년대에만 속한다. 어느 학년대에도 없는 학년(또는 '학년 확인 필요' 학생의 예전 학년)은 [전체]에만 나온다.
- 학생의 학년대는 '현재 학년'으로 매번 계산한다(관리자가 학년을 바꾸면 바로 반영).
- 랭킹 점수 = 누적 획득 코인(coins_earned, 상품 교환으로 줄지 않음). 같은 코인 = 같은 순위(1,1,3 방식).
  같은 순위 안의 표시 순서만 별 많은 순 → 먼저 가입한 순.
- 교실 대형 화면(/board) 표시 방식: settings.rank_board_mode = bands(가: 학년대 나란히) | rotate(나: 10초마다 한 학년대) | all(다: 전체)
- v4.10.5 모든 학생 랭킹(/board/all): 인원 제한 없이 모두, 별 많은 순 → 별이 같으면 랭킹 점수 순(별·점수가 모두 같으면 같은 순위).
  위 학년대 랭킹(점수 순)과 순위 기준이 다르다.
"""
import csv
import io
import json
import re
import time
from urllib.parse import quote

from flask import Response, jsonify, request

from . import db, levels, practice

DEFAULT_GROUPS = [
    {"key": "g1", "name": "초등 저학년", "grades": ["초1", "초2", "초3"]},
    {"key": "g2", "name": "초등 고학년", "grades": ["초4", "초5", "초6"]},
    {"key": "g3", "name": "중학생", "grades": ["중1", "중2", "중3"]},
    {"key": "g4", "name": "고등학생", "grades": ["고1", "고2", "고3"]},
]
BOARD_MODES = {"bands": "(가) 학년대별 나란히", "rotate": "(나) 10초마다 학년대 바꿔 보기", "all": "(다) 전체 순위"}
ROTATE_SEC = 10
BOARD_TOP_BANDS = 5
BOARD_TOP_ROTATE = 10
MAX_GROUPS = 12
NAME_MAX = 20
KEY_RE = re.compile(r"^[a-z0-9_]{1,20}$")
EXPORT_COLUMNS = ["학년대", "순위", "이름", "학년", "랭킹 점수", "별", "완료 미션 수"]
EXPORT_TITLE = "학년대별_최종_순위"
NO_BAND = "학년대 없음(전체 순위)"


def _clean_name(v):
    return "".join(ch for ch in str(v or "") if ch >= " ").strip()[:NAME_MAX]


# ---------------------------------------------------------------- 구성
def get_groups():
    """저장된 학년대(없거나 깨졌으면 기본값). 읽을 때도 학년 중복은 앞의 학년대만 인정한다."""
    saved = db.get_setting("rank_groups", None)
    if not isinstance(saved, list):
        return [dict(g, grades=list(g["grades"])) for g in DEFAULT_GROUPS]
    out, seen, keys = [], set(), set()
    for i, x in enumerate(saved):
        if not isinstance(x, dict):
            continue
        name = _clean_name(x.get("name"))
        if not name:
            continue
        key = str(x.get("key") or "")
        if not KEY_RE.match(key) or key in keys:
            key = _new_key(keys)
        keys.add(key)
        grades = []
        for g in x.get("grades") if isinstance(x.get("grades"), list) else []:
            if g in levels.ALL_GRADES and g not in seen:
                seen.add(g)
                grades.append(g)
        out.append({"key": key, "name": name, "grades": grades})
    return out


def _new_key(used):
    n = 1
    while f"g{n}" in used:
        n += 1
    return f"g{n}"


def unassigned(groups=None):
    groups = get_groups() if groups is None else groups
    used = {g for x in groups for g in x["grades"]}
    return [g for g in levels.ALL_GRADES if g not in used]


def save_groups(items):
    """관리자 저장. 이름 1~20자·중복 금지, 학년은 한 학년대에만. 학년대 0개도 허용(전체만 표시)."""
    if not isinstance(items, list):
        raise ValueError("학년대 목록 형식이 올바르지 않습니다.")
    if len(items) > MAX_GROUPS:
        raise ValueError(f"학년대는 최대 {MAX_GROUPS}개까지 만들 수 있습니다.")
    out, seen, names, keys = [], {}, set(), set()
    for x in items:
        if not isinstance(x, dict):
            raise ValueError("학년대 목록 형식이 올바르지 않습니다.")
        name = _clean_name(x.get("name"))
        if not name:
            raise ValueError("학년대 이름을 입력하세요.")
        if name in names or name == "전체":
            raise ValueError(f"학년대 이름 '{name}' 이(가) 겹칩니다.")
        names.add(name)
        grades = []
        for g in x.get("grades") or []:
            if g not in levels.ALL_GRADES:
                raise ValueError(f"알 수 없는 학년: {g}")
            if g in seen:
                raise ValueError(f"{g} 이(가) '{seen[g]}' 와 '{name}' 두 학년대에 들어 있습니다. 한 학년은 한 학년대에만 넣을 수 있습니다.")
            if g not in grades:
                seen[g] = name
                grades.append(g)
        key = str(x.get("key") or "")
        if not KEY_RE.match(key) or key in keys:
            key = None
        out.append({"key": key, "name": name, "grades": grades})
        if key:
            keys.add(key)
    for x in out:
        if not x["key"]:
            x["key"] = _new_key(keys)
            keys.add(x["key"])
    db.set_setting("rank_groups", out)
    return out


def board_mode():
    m = db.get_setting("rank_board_mode", "bands")
    return m if m in BOARD_MODES else "bands"


def group_for_grade(grade, groups=None):
    for x in (get_groups() if groups is None else groups):
        if grade in x["grades"]:
            return x
    return None


# ---------------------------------------------------------------- 순위 계산
def _rank_in(conn, coins, grades=None):
    """coins 보다 많이 받은 학생 수 + 1 (같은 코인 = 같은 순위). grades=None 이면 전체."""
    from . import treasure   # v3.7: 랭킹 점수 식(보물 코인 포함/제외 설정)
    sql = f"SELECT COUNT(*) FROM students WHERE disabled=0{practice.real_students()} AND {treasure.score_sql()}>?"
    args = [coins]
    if grades is not None:
        if not grades:
            return 1
        sql += f" AND grade IN ({','.join('?' * len(grades))})"
        args += list(grades)
    return conn.execute(sql, args).fetchone()[0] + 1


def position(student_id, conn=None):
    """학생의 학년대 순위(학년대가 없으면 전체 순위). {group_key, group_name, rank, overall_rank}"""
    c = conn or db.connect()
    from . import treasure   # v3.7 랭킹 점수
    st = c.execute(f"SELECT grade, {treasure.score_sql()} AS coins_earned FROM students WHERE id=?", (student_id,)).fetchone()
    if not st:
        return None
    g = group_for_grade(st["grade"])
    overall = _rank_in(c, st["coins_earned"])
    if g:
        return {"group_key": g["key"], "group_name": g["name"], "rank": _rank_in(c, st["coins_earned"], g["grades"]),
                "overall_rank": overall}
    return {"group_key": None, "group_name": "전체", "rank": overall, "overall_rank": overall}


def rank_up(before, after):
    """게임 전·후 위치 비교 → 결과 화면용. 같은 학년대에서 순위가 올랐을 때만."""
    if not before or not after or before["group_key"] != after["group_key"]:
        return None
    if after["rank"] >= before["rank"]:
        return None
    return {"group": after["group_name"], "group_key": after["group_key"], "before": before["rank"],
            "after": after["rank"], "up": before["rank"] - after["rank"]}


def _students():
    from . import treasure   # v3.7: coins_earned 자리에 랭킹 점수(보물 코인 제외 설정 반영)
    sc = treasure.score_sql()
    return db.q(f"SELECT id,name,grade,{sc} AS coins_earned,stars,created_at FROM students WHERE disabled=0{practice.real_students()} "
                f"ORDER BY {sc} DESC, stars DESC, created_at ASC, id ASC")


def _ranked(rows):
    out, prev, rank = [], None, 0
    for i, r in enumerate(rows):
        if r["coins_earned"] != prev:
            rank, prev = i + 1, r["coins_earned"]
        out.append((rank, r))
    return out


def _row(rank, r, me_id=None):
    d = {"rank": rank, "name": r["name"], "grade": r["grade"], "coins": r["coins_earned"], "stars": r["stars"]}
    if me_id is not None and r["id"] == me_id:
        d["me"] = True
    return d


def standings(limit=None, me_id=None):
    """{groups:[{key,name,grades,count,rows}], all:{count,rows}, unassigned:[학년]}"""
    groups = get_groups()
    rows = _students()
    by_grade = {}
    for g in groups:
        for gr in g["grades"]:
            by_grade[gr] = g["key"]
    allr = _ranked(rows)
    out_groups = []
    for g in groups:
        mine = _ranked([r for r in rows if by_grade.get(r["grade"]) == g["key"]])
        out_groups.append({"key": g["key"], "name": g["name"], "grades": g["grades"], "count": len(mine),
                           "rows": [_row(k, r, me_id) for k, r in (mine[:limit] if limit else mine)]})
    return {"groups": out_groups,
            "all": {"count": len(allr), "rows": [_row(k, r, me_id) for k, r in (allr[:limit] if limit else allr)]},
            "unassigned": unassigned(groups)}


def everyone(rows=None):
    """v4.10.5 모든 학생 랭킹: 별 → 랭킹 점수 순. rows 를 주면(최종 확정본) 그 기록으로만 순위를 매긴다."""
    if rows is None:
        rows = [_row(0, r) for r in _students()]
    rows = sorted(rows, key=lambda r: (-r["stars"], -r["coins"]))   # 완전 동점은 원래 순서(먼저 가입한 순) 유지
    out, prev, rank = [], None, 0
    for i, r in enumerate(rows):
        key = (r["stars"], r["coins"])
        if key != prev:
            rank, prev = i + 1, key
        out.append({"rank": rank, "name": r["name"], "grade": r["grade"], "coins": r["coins"], "stars": r["stars"]})
    return out


def _done_counts():
    ids = [r["id"] for r in db.q("SELECT id FROM games WHERE active=1 AND archived=0")]
    done = {}
    if ids:
        for r in db.q(f"SELECT student_id, COUNT(*) AS c FROM completions WHERE completed=1 AND game_id IN ({','.join('?' * len(ids))}) "
                      "GROUP BY student_id", ids):
            done[r["student_id"]] = r["c"]
    return done, len(ids)


def stats():
    """관리자 대시보드: 학년대별 참가 인원·평균 완료 미션(현재 활성 미션 기준)·1위."""
    groups = get_groups()
    rows = _students()
    done, total = _done_counts()
    out = []
    for g in groups + [{"key": None, "name": "전체", "grades": None}]:
        mine = [r for r in rows if g["grades"] is None or r["grade"] in g["grades"]]
        ranked = _ranked(mine)
        firsts = [r["name"] for k, r in ranked if k == 1 and r["coins_earned"] > 0]
        out.append({"key": g["key"], "name": g["name"], "grades": g["grades"], "count": len(mine),
                    "avg_done": round(sum(done.get(r["id"], 0) for r in mine) / len(mine), 1) if mine else 0,
                    "mission_total": total, "first": firsts[0] if firsts else None,
                    "first_coins": ranked[0][1]["coins_earned"] if firsts else None,
                    "first_ties": max(0, len(firsts) - 1)})
    return out


def export_rows():
    groups = get_groups()
    rows = _students()
    done, _ = _done_counts()
    out = []
    for g in groups:
        for k, r in _ranked([r for r in rows if r["grade"] in g["grades"]]):
            out.append([g["name"], k, r["name"], r["grade"], r["coins_earned"], r["stars"], done.get(r["id"], 0)])
    used = {gr for g in groups for gr in g["grades"]}
    for k, r in _ranked(rows):
        if r["grade"] not in used:
            out.append([NO_BAND, k, r["name"], r["grade"], r["coins_earned"], r["stars"], done.get(r["id"], 0)])
    return out


def export_csv():
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(EXPORT_COLUMNS)
    for row in export_rows():
        w.writerow([_csv_safe(v) for v in row])
    return "﻿" + buf.getvalue()


def _csv_safe(v):
    # 엑셀 수식 실행 방지: = + - @ 로 시작하는 글자 값 앞에 ' 를 붙인다
    if isinstance(v, str) and v[:1] in ("=", "+", "-", "@"):
        return "'" + v
    return v


def export_xlsx():
    from openpyxl import Workbook
    from openpyxl.styles import Font
    wb = Workbook()
    ws = wb.active
    ws.title = "학년대별 최종 순위"
    ws.append(EXPORT_COLUMNS)
    for c in ws[1]:
        c.font = Font(bold=True)
    for row in export_rows():
        ws.append([_csv_safe(v) for v in row])
    for col, wdt in zip("ABCDEFG", (22, 7, 16, 8, 11, 7, 12)):
        ws.column_dimensions[col].width = wdt
    ws.freeze_panes = "A2"
    buf = io.BytesIO()
    wb.save(buf)
    return buf.getvalue()


def _disposition(ext):
    return f"attachment; filename=rank_by_band.{ext}; filename*=UTF-8''{quote(EXPORT_TITLE)}.{ext}"


# ---------------------------------------------------------------- 라우트
def register(app, helpers):
    err, body, admin_required = helpers["err"], helpers["body"], helpers["admin_required"]
    current_student = helpers["current_student"]

    @app.route("/api/ranking/bands")
    def api_ranking_bands():
        board = request.args.get("board") == "1"
        st = None if board else current_student()
        if not board and not db.get_setting("show_ranking_to_students", True):
            return err("랭킹이 공개되지 않았어요.", 403)
        n = int(db.get_setting("ranking_size", 20) or 20)
        mode = board_mode()
        final = False
        if board:
            limit = BOARD_TOP_BANDS if mode == "bands" else BOARD_TOP_ROTATE if mode == "rotate" else max(n, 30)
            data = standings(limit=limit)
            # v3.6: [행사 종료] 후 최종 순위가 확정되면 대형 화면은 확정 순위(이후 코인 조정과 무관)를 보여준다
            from . import event_state, final_results
            if event_state.is_ended():
                snap = final_results.maybe_finalize()
                if snap:
                    final = True
                    cut = lambda rows: [{"rank": r["rank"], "name": r["name"], "grade": r["grade"], "coins": r["coins"],
                                         "stars": r["stars"]} for r in rows[:limit]]
                    data = {"groups": [{"key": b["key"], "name": b["name"], "grades": b["grades"], "count": len(b["rows"]),
                                        "rows": cut(b["rows"])} for b in snap["bands"]],
                            "all": {"count": len(snap["all"]), "rows": cut(snap["all"])}}
        else:
            data = standings(limit=n, me_id=st["id"] if st else None)
        me = None
        if st:
            p = position(st["id"])
            from . import treasure   # v3.7 랭킹 점수
            me = {"name": st["name"], "coins": treasure.score_of(st), "group_key": p["group_key"],
                  "group_name": p["group_name"], "rank": p["rank"], "overall_rank": p["overall_rank"]}
        return jsonify({"ok": True, "board": board, "mode": mode, "mode_label": BOARD_MODES[mode], "rotate_sec": ROTATE_SEC,
                        "groups": data["groups"], "all": data["all"], "total": data["all"]["count"], "me": me,
                        "event_name": db.get_setting("event_name", ""), "final": final,
                        "updated": time.time()})

    @app.route("/api/board/everyone")
    def api_board_everyone():
        from . import event_state, final_results
        snap = final_results.maybe_finalize() if event_state.is_ended() else None   # 행사 종료 후에는 확정된 기록으로
        rows = everyone(snap["all"] if snap else None)
        return jsonify({"ok": True, "rows": rows, "total": len(rows), "final": bool(snap),
                        "event_name": db.get_setting("event_name", ""), "updated": time.time()})

    @app.route("/api/admin/rank_groups")
    @admin_required
    def admin_rank_groups():
        groups = get_groups()
        return jsonify({"ok": True, "groups": groups, "unassigned": unassigned(groups), "grades": levels.ALL_GRADES,
                        "grade_groups": [{"name": n, "grades": gs} for n, gs in levels.GRADE_GROUPS],
                        "board_mode": board_mode(), "board_modes": [{"key": k, "name": v} for k, v in BOARD_MODES.items()]})

    @app.route("/api/admin/rank_groups", methods=["POST"])
    @admin_required
    def admin_rank_groups_save():
        b = body()
        msg = []
        if "board_mode" in b:
            if b["board_mode"] not in BOARD_MODES:
                return err("교실 화면 표시 방식이 올바르지 않습니다.")
            db.set_setting("rank_board_mode", b["board_mode"])
            msg.append("교실 화면 표시 방식을 저장했습니다.")
        if "groups" in b:
            try:
                groups = save_groups(b["groups"])
            except ValueError as e:
                return err(str(e))
            db.log_admin("rank_groups", json.dumps(groups, ensure_ascii=False))
            left = unassigned(groups)
            msg.append("랭킹 학년대를 저장했습니다. 학생 순위에 바로 반영됩니다."
                       + (" 어느 학년대에도 없는 학년(전체 순위에만 표시): " + ", ".join(left) if left else ""))
        groups = get_groups()
        return jsonify({"ok": True, "groups": groups, "unassigned": unassigned(groups), "board_mode": board_mode(),
                        "message": " ".join(msg) or "변경 사항이 없습니다."})

    @app.route("/api/admin/rank_groups/stats")
    @admin_required
    def admin_rank_groups_stats():
        return jsonify({"ok": True, "bands": stats(), "board_mode": board_mode(), "board_mode_label": BOARD_MODES[board_mode()]})

    @app.route("/api/admin/rank_groups/export.csv")
    @admin_required
    def admin_rank_export_csv():
        return Response(export_csv().encode("utf-8"), mimetype="text/csv; charset=utf-8",
                        headers={"Content-Disposition": _disposition("csv")})

    @app.route("/api/admin/rank_groups/export.xlsx")
    @admin_required
    def admin_rank_export_xlsx():
        return Response(export_xlsx(), mimetype="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                        headers={"Content-Disposition": _disposition("xlsx")})
