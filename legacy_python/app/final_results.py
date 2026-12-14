"""v3.6 최종 순위 확정 · 시상 화면 · 시상 명단 · 최종 결과 Excel · 완주 인증서 · 행사 결과 백업 zip.

- 최종 순위는 [행사 종료] 후 보상 유예가 끝난 시점에 한 번 저장(final_snapshots)한다.
  이후 코인을 조정해도 확정 순위는 바뀌지 않고, [최종 순위 다시 계산]을 누를 때만 다시 확정(admin_log 기록).
- 시상 공개 순서: 학년대마다 3위 → 2위 → 1위 (같은 코인 = 같은 순위, 동점자는 함께 공개).
  랭킹 점수(누적 획득 코인)가 0 인 학생은 시상 대상에서 뺀다.
- 내보내기에는 학생 개인정보 중 이름·학년만 넣는다(비밀번호·로그인 토큰·PIN 절대 없음).
- 인쇄물 문구는 행사 기본 정보(event_info)와 설정(certificate_*)에서 오며, 협찬 로고는 print_card 슬롯 설정을 따른다.
"""
import html
import io
import json
import os
import sqlite3
import tempfile
import time
import zipfile
from urllib.parse import quote

from flask import Response, request

from . import db, event_state, practice, promo, rank_groups

SCHEMA = """
CREATE TABLE IF NOT EXISTS final_snapshots (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  at REAL NOT NULL,
  reason TEXT NOT NULL,            -- auto | recalc
  end_at REAL,
  data_json TEXT NOT NULL
);
"""

CERT_DEFAULTS = {
    "certificate_title": "미션 완주 인증서",
    "certificate_text": "위 어린이는 행사의 미션에 끝까지 도전하여 이 인증서를 드립니다.",
    "certificate_date": "",          # 비우면 인쇄하는 날짜
}
CERT_LIMITS = {"certificate_title": 30, "certificate_text": 120, "certificate_date": 30}
AWARD_TOP = 3


def ensure_schema():
    conn = db.connect()
    conn.executescript(SCHEMA)
    for k, v in CERT_DEFAULTS.items():
        if db.get_setting(k, "__missing__") == "__missing__":
            db.set_setting(k, v)


# ---------------------------------------------------------------- 스냅숏

def _done_map():
    ids = [r["id"] for r in db.q("SELECT id FROM games WHERE active=1 AND archived=0")]
    done = {}
    if ids:
        for r in db.q(f"SELECT student_id, COUNT(*) AS c FROM completions WHERE completed=1 AND game_id IN ({','.join('?' * len(ids))}) "
                      "GROUP BY student_id", ids):
            done[r["student_id"]] = r["c"]
    return done, len(ids)


def _rank(rows):
    out, prev, rank = [], None, 0
    for i, r in enumerate(rows):
        if r["coins"] != prev:
            rank, prev = i + 1, r["coins"]
        out.append(dict(r, rank=rank))
    return out


def compute():
    """지금 기록으로 순위표를 만든다 (이름·학년·코인·별·완료 미션 수만)."""
    done, total = _done_map()
    from . import treasure   # v3.7: 랭킹 점수 식(보물 코인 포함/제외 설정 — 계산 시점 설정으로 확정)
    sc = treasure.score_sql()
    rows = [{"id": r["id"], "name": r["name"], "grade": r["grade"], "coins": r["coins_earned"], "stars": r["stars"],
             "done": done.get(r["id"], 0)}
            for r in db.q(f"SELECT id,name,grade,{sc} AS coins_earned,stars,created_at FROM students WHERE disabled=0{practice.real_students()} "
                          f"ORDER BY {sc} DESC, stars DESC, created_at ASC, id ASC")]
    groups = rank_groups.get_groups()
    bands = []
    for g in groups:
        bands.append({"key": g["key"], "name": g["name"], "grades": list(g["grades"]),
                      "rows": _rank([r for r in rows if r["grade"] in g["grades"]])})
    used = {gr for g in groups for gr in g["grades"]}
    return {"bands": bands, "all": _rank(rows), "no_band": [r for r in _rank(rows) if r["grade"] not in used],
            "mission_total": total}


def latest():
    r = db.q1("SELECT * FROM final_snapshots ORDER BY id DESC LIMIT 1")
    if not r:
        return None
    d = json.loads(r["data_json"])
    d.update({"id": r["id"], "at": r["at"], "reason": r["reason"], "end_at": r["end_at"]})
    return d


def _save(reason):
    data = compute()
    with db.tx() as c:
        c.execute("INSERT INTO final_snapshots(at,reason,end_at,data_json) VALUES(?,?,?,?)",
                  (event_state.now(), reason, event_state.ended_at(), json.dumps(data, ensure_ascii=False)))
        if reason == "recalc":
            db.log_admin("final_recalc", "최종 순위 다시 계산", c)
        else:
            db.log_admin("final_auto", "행사 종료 후 보상 유예가 끝나 최종 순위 확정", c)
        db.set_setting("awards_step", 0, c)
    return latest()


def maybe_finalize():
    """행사 종료 + 보상 유예 끝 + 아직 확정 순위가 없으면 한 번 확정한다. 이미 있으면 그대로 둔다."""
    if not event_state.is_ended() or not event_state.grace_over():
        return latest()
    snap = latest()
    if snap:
        return snap
    return _save("auto")


def recalc():
    return _save("recalc")


def meta():
    s = latest()
    if not s:
        return None
    return {"id": s["id"], "at": s["at"], "reason": s["reason"]}


def current_or_live():
    s = maybe_finalize()
    return (s, True) if s else (compute(), False)


# ---------------------------------------------------------------- 시상 공개 순서

def award_steps(snap):
    """[{band, rank, names:[{name,grade,coins}]}] — 학년대마다 3위 → 2위 → 1위."""
    steps = []
    for b in snap["bands"]:
        winners = [r for r in b["rows"] if r["rank"] <= AWARD_TOP and r["coins"] > 0]
        for rk in sorted({r["rank"] for r in winners}, reverse=True):
            steps.append({"band": b["name"], "band_key": b["key"], "rank": rk,
                          "names": [{"name": r["name"], "grade": r["grade"], "coins": r["coins"], "stars": r["stars"]}
                                    for r in winners if r["rank"] == rk]})
    return steps


def awards_state():
    snap = latest()
    if not snap:
        return {"ready": False, "message": "최종 순위가 아직 확정되지 않았어요"}
    steps = award_steps(snap)
    n = max(0, min(len(steps), int(db.get_setting("awards_step", 0) or 0)))
    bands = [{"key": b["key"], "name": b["name"], "empty": not any(r["coins"] > 0 for r in b["rows"])} for b in snap["bands"]]
    return {"ready": True, "total": len(steps), "shown": n, "steps": steps[:n], "bands": bands,
            "next": ({"band": steps[n]["band"], "rank": steps[n]["rank"]} if n < len(steps) else None),
            "event_name": db.get_setting("event_name", "")}


def awards_next():
    snap = latest()
    if not snap:
        return None
    total = len(award_steps(snap))
    with db.tx() as c:
        n = int(db.get_setting("awards_step", 0) or 0)
        n = min(total, n + 1)
        db.set_setting("awards_step", n, c)
    return n


# ---------------------------------------------------------------- 인쇄 공통

def _e(v):
    return html.escape(str(v if v is not None else ""))


def _promo_html():
    slot = promo.resolve_slots(["print_card"], variant="p", count_stats=True)["print_card"]
    if slot.get("mode") == "hidden":
        return ""
    parts = []
    for it in slot.get("items", []):
        inner = ""
        if it.get("logo"):
            inner += f'<img src="{_e(it["logo"])}" alt="{_e(it.get("alt") or "")}">'
        if it.get("show_name") and it.get("name"):
            inner += f'<span class="pn">{_e(it["name"])}</span>'
        if it.get("text"):
            inner += f'<span class="pt">{_e(it["text"])}</span>'
        parts.append(f'<div class="pi">{inner}</div>')
    label = '<span class="pl">협찬</span>' if slot.get("mode") == "sponsors" else ""
    return f'<div class="promo">{label}{"".join(parts)}</div>'


def _hosts_html(ev):
    out = ""
    for logo_k, text_k in (("host_logo", "host_text"), ("organizer_logo", "organizer_text"), ("academy_logo", "academy_name")):
        if ev.get(logo_k) or ev.get(text_k):
            img = f'<img src="{_e(ev[logo_k])}" alt="">' if ev.get(logo_k) else ""
            out += f'<span class="host">{img}{_e(ev.get(text_k) or "")}</span>'
    return out


PRINT_CSS = """
*{box-sizing:border-box} body{font-family:'Malgun Gothic','Apple SD Gothic Neo',sans-serif;margin:0;color:#222}
.noprint{padding:10px;background:#fff8d6;border-bottom:1px solid #e5d48a}
@media print{.noprint{display:none}}
.promo{display:flex;flex-wrap:wrap;gap:8px;align-items:center;justify-content:center;margin-top:6mm}
.promo .pl{font-size:10px;color:#666;border:1px solid #bbb;border-radius:6px;padding:0 4px}
.promo .pi{display:flex;align-items:center;gap:4px}.promo img{max-height:12mm;max-width:30mm;object-fit:contain}
.promo .pn,.promo .pt{font-size:11px}
.host{display:inline-flex;align-items:center;gap:4px;margin:0 6px;font-size:12px}.host img{max-height:10mm;max-width:25mm}
"""


def awards_print_html(snap, live):
    ev = promo.event_info("p")
    blocks = []
    for b in snap["bands"]:
        winners = [r for r in b["rows"] if r["rank"] <= AWARD_TOP and r["coins"] > 0]
        if winners:
            trs = "".join(f'<tr><td class="rk">{r["rank"]}위</td><td>{_e(r["name"])}</td><td>{_e(r["grade"])}</td>'
                          f'<td class="n">{r["coins"]}</td><td class="n">{r["stars"]}</td><td class="n">{r["done"]}</td></tr>' for r in winners)
            ties = len(winners) > len({r["rank"] for r in winners})
            body = (f'<table><thead><tr><th>순위</th><th>이름</th><th>학년</th><th>랭킹 점수</th><th>별</th><th>완료 미션</th></tr></thead>'
                    f'<tbody>{trs}</tbody></table>' + ('<p class="tie">※ 같은 점수는 같은 순위(동점자 포함)</p>' if ties else ""))
        else:
            body = '<p class="empty">아직 기록이 없어요</p>'
        blocks.append(f'<section><h2>{_e(b["name"])}</h2>{body}</section>')
    note = "" if not live else '<p class="warn">⚠ 최종 순위가 아직 확정되지 않아 지금 기록으로 만든 명단입니다.</p>'
    at = time.strftime("%Y-%m-%d %H:%M", time.localtime(snap.get("at") or time.time()))
    return f"""<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>시상 명단</title><style>{PRINT_CSS}
@page{{size:A4;margin:10mm}} .sheet{{padding:6mm}} h1{{text-align:center;margin:0 0 2mm;font-size:22px}}
.sub{{text-align:center;color:#555;margin:0 0 4mm;font-size:12px}} .warn{{color:#b00;text-align:center;font-weight:bold}}
.grid{{display:grid;grid-template-columns:1fr 1fr;gap:4mm}} section{{border:1px solid #ccc;border-radius:3mm;padding:3mm;break-inside:avoid}}
h2{{font-size:16px;margin:0 0 2mm}} table{{width:100%;border-collapse:collapse;font-size:12px}}
th,td{{border-bottom:1px solid #e3e3e3;padding:1.2mm 1mm;text-align:left}} td.n{{text-align:right}} td.rk{{font-weight:bold;white-space:nowrap}}
.tie{{font-size:10px;color:#666;margin:1mm 0 0}} .empty{{color:#888}} .hosts{{text-align:center;margin-top:4mm}}
</style></head><body><div class="noprint">A4 한 장으로 인쇄됩니다 (Ctrl+P). <button onclick="print()">인쇄</button></div>
<div class="sheet"><h1>🏆 {_e(ev.get("event_name") or "")} 시상 명단</h1><p class="sub">학년대별 1~3위 · 확정 {at}</p>{note}
<div class="grid">{"".join(blocks)}</div><div class="hosts">{_hosts_html(ev)}</div>{_promo_html()}</div></body></html>"""


def certificates_html(rows, total_missions):
    ev = promo.event_info("p")
    st = db.all_settings()
    title = st.get("certificate_title") or CERT_DEFAULTS["certificate_title"]
    text = st.get("certificate_text") or ""
    date = st.get("certificate_date") or time.strftime("%Y년 %m월 %d일").replace(" 0", " ")
    hosts = _hosts_html(ev)
    promo_h = _promo_html()
    pages = []
    for r in rows:
        pages.append(f"""<div class="cert"><div class="frame">
<p class="ev">{_e(ev.get("event_name") or "")}</p><h1>{_e(title)}</h1>
<p class="who"><b>{_e(r["name"])}</b> <span>({_e(r["grade"])})</span></p>
<p class="txt">{_e(text)}</p>
<div class="nums"><div><b>{r["done"]}</b><span>완료 미션{(" / " + str(total_missions)) if total_missions else ""}</span></div>
<div><b>⭐ {r["stars"]}</b><span>받은 별</span></div></div>
<p class="date">{_e(date)}</p><div class="hosts">{hosts}</div>{promo_h}</div></div>""")
    if not pages:
        pages.append('<p style="padding:20px">인쇄할 학생이 없습니다.</p>')
    return f"""<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>미션 완주 인증서</title><style>{PRINT_CSS}
@page{{size:A5;margin:0}} .cert{{width:148mm;height:210mm;padding:8mm;page-break-after:always;break-after:page}}
.frame{{height:100%;border:3mm double #c0392b;border-radius:4mm;padding:10mm 8mm;text-align:center;display:flex;flex-direction:column;justify-content:space-between}}
.ev{{font-size:14px;color:#2e7d32;margin:0;font-weight:bold}} h1{{font-size:30px;margin:2mm 0;color:#c0392b}}
.who{{font-size:26px;margin:4mm 0}} .who span{{font-size:16px;color:#555}} .txt{{font-size:14px;line-height:1.6;margin:0 4mm;word-break:keep-all}}
.nums{{display:flex;justify-content:center;gap:12mm}} .nums div{{display:flex;flex-direction:column}} .nums b{{font-size:26px}} .nums span{{font-size:12px;color:#555}}
.date{{font-size:14px;margin:0}} .hosts{{min-height:6mm}}
@media screen{{body{{background:#ddd}} .cert{{background:#fff;margin:8px auto;box-shadow:0 0 6px #999}}}}
</style></head><body><div class="noprint">A5 용지로 {len(rows)}장 인쇄됩니다 (Ctrl+P, 용지 크기 A5). <button onclick="print()">인쇄</button></div>
{"".join(pages)}</body></html>"""


# ---------------------------------------------------------------- Excel (6개 시트)

def _safe(v):
    if isinstance(v, str) and v[:1] in ("=", "+", "-", "@"):
        return "'" + v
    return v


def _fmt_t(t):
    return time.strftime("%Y-%m-%d %H:%M", time.localtime(t)) if t else ""


def export_xlsx():
    from openpyxl import Workbook
    from openpyxl.styles import Font
    snap, fixed = current_or_live()
    wb = Workbook()

    def sheet(title, header, rows, widths=None, first=False):
        ws = wb.active if first else wb.create_sheet()
        ws.title = title
        ws.append(header)
        for c in ws[1]:
            c.font = Font(bold=True)
        for r in rows:
            ws.append([_safe(v) for v in r])
        ws.freeze_panes = "A2"
        for i, w in enumerate(widths or []):
            ws.column_dimensions[chr(65 + i)].width = w
        return ws

    note = "확정 순위" if fixed else "확정 전(지금 기록 기준)"
    # ① 학년대별 순위
    r1 = []
    for b in snap["bands"]:
        for r in b["rows"]:
            r1.append([b["name"], r["rank"], r["name"], r["grade"], r["coins"], r["stars"], r["done"]])
    for r in snap.get("no_band", []):
        r1.append([rank_groups.NO_BAND, r["rank"], r["name"], r["grade"], r["coins"], r["stars"], r["done"]])
    sheet("학년대별 순위", ["학년대", "순위", "이름", "학년", "랭킹 점수", "별", "완료 미션 수"], r1, [20, 7, 14, 7, 11, 7, 12], first=True)
    # ② 전체 순위
    sheet("전체 순위", ["순위", "이름", "학년", "랭킹 점수", "별", "완료 미션 수"],
          [[r["rank"], r["name"], r["grade"], r["coins"], r["stars"], r["done"]] for r in snap["all"]], [7, 14, 7, 11, 7, 12])
    # ③ 학생별 상세 (미션별 별·점수·완료 여부)
    games = {g["id"]: g for g in db.q("SELECT id,name,active,archived,sort_order FROM games")}
    gorder = sorted(games.values(), key=lambda g: (g["archived"], g["sort_order"], g["name"]))
    comps = {}
    for c in db.q("SELECT student_id,game_id,best_score,best_stars,completed,plays FROM completions"):
        comps[(c["student_id"], c["game_id"])] = c
    r3 = []
    for s in db.q(f"SELECT id,name,grade FROM students WHERE disabled=0{practice.real_students()} ORDER BY name"):
        for g in gorder:
            c = comps.get((s["id"], g["id"]))
            if not c and (g["archived"] or not g["active"]):
                continue
            r3.append([s["name"], s["grade"], g["name"], c["best_stars"] if c else 0, c["best_score"] if c else 0,
                       "완료" if c and c["completed"] else "미완료", c["plays"] if c else 0])
    sheet("학생별 상세", ["이름", "학년", "미션", "최고 별", "최고 점수", "완료 여부", "플레이 수"], r3, [14, 7, 22, 8, 10, 10, 9])
    # ④ 게임별 통계 (플레이 수, 평균 별, 평균 시간, 단계별)
    from . import levels
    lv = list(levels.LEVEL_KEYS)
    r4 = []
    for g in gorder:
        ss = db.q("SELECT stars, active_sec, difficulty FROM play_sessions WHERE game_id=? AND preview=0 AND status='completed'", (g["id"],))
        if not ss and (g["archived"] or not g["active"]):
            continue
        n = len(ss)
        per = {k: 0 for k in lv}
        for x in ss:
            if x["difficulty"] in per:
                per[x["difficulty"]] += 1
        done = db.q1("SELECT COUNT(*) AS c FROM completions WHERE game_id=? AND completed=1", (g["id"],))["c"]
        r4.append([g["name"], n, round(sum(x["stars"] or 0 for x in ss) / n, 2) if n else 0,
                   round(sum(x["active_sec"] or 0 for x in ss) / n, 1) if n else 0, done] + [per[k] for k in lv])
    sheet("게임별 통계", ["미션", "플레이 수", "평균 별", "평균 시간(초)", "완료 학생 수"] + [f"{k} 플레이" for k in lv], r4, [22, 10, 9, 12, 12])
    # ⑤ 상품 교환 내역
    label = {"pending": "대기", "approved": "승인(미수령)", "rejected": "거절", "cancelled": "취소", "delivered": "수령"}
    r5 = []
    for o in db.q("SELECT o.*, s.name AS sname, s.grade AS sgrade, p.name AS pname FROM orders o "
                  "LEFT JOIN students s ON s.id=o.student_id LEFT JOIN products p ON p.id=o.product_id ORDER BY o.id"):
        r5.append([_fmt_t(o["created_at"]), o["sname"] or "", o["sgrade"] or "", o["pname"] or "", o["qty"], o["qty"] * o["price_each"],
                   label.get(o["status"], o["status"]), "미수령" if o["status"] == "approved" else ("수령" if o["status"] == "delivered" else ""),
                   o["reject_reason"] or "", _fmt_t(o["decided_at"]), _fmt_t(o["delivered_at"])])
    from . import shopflag   # v4.1.10: 상점 끔 + 지난 교환 기록 없음 → 교환 시트를 넣지 않음(기록이 있으면 포함)
    if shopflag.enabled() or r5:
        sheet("상품 교환 내역", ["신청 시각", "이름", "학년", "상품", "수량", "코인", "상태", "수령 여부", "거절 사유", "승인·거절 시각", "수령 시각"],
              r5, [16, 14, 7, 20, 6, 8, 12, 9, 20, 16, 16])
    # ⑥ 협찬 노출 통계 (집계 수치만)
    names = {s["id"]: s["name"] for s in db.q("SELECT id,name FROM sponsors")}
    slots = {s["key"]: s["label"] for s in db.q("SELECT key,label FROM promo_slots")}
    r6 = [[p["day"], slots.get(p["slot"], p["slot"]), names.get(p["sponsor_id"], "기본 표시" if not p["sponsor_id"] else "(삭제된 협찬사)"), p["count"]]
          for p in db.q("SELECT day,slot,sponsor_id,SUM(count) AS count FROM promo_stats GROUP BY day,slot,sponsor_id ORDER BY day,slot,sponsor_id")]
    sheet("협찬 노출 통계", ["날짜", "표시 위치", "협찬사", "노출 수"], r6, [12, 30, 20, 10])
    info = wb["학년대별 순위"]
    info["I1"] = note
    buf = io.BytesIO()
    wb.save(buf)
    return buf.getvalue()


# ---------------------------------------------------------------- 결과 백업 zip

def backup_zip():
    buf = io.BytesIO()
    snap, live = current_or_live()
    with tempfile.TemporaryDirectory() as td:
        dbcopy = os.path.join(td, "christmas.db")
        src = sqlite3.connect(db.db_path())
        dst = sqlite3.connect(dbcopy)
        with dst:
            src.backup(dst)
        src.close()
        dst.close()
        stamp = time.strftime("%Y%m%d_%H%M")
        with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
            z.write(dbcopy, f"DB_백업_{stamp}.db")
            z.writestr(f"최종결과_{stamp}.xlsx", export_xlsx())
            z.writestr(f"시상명단_{stamp}.html", awards_print_html(snap, not live))
            z.writestr("읽어보세요.txt", "행사 결과 백업\r\n- DB_백업: 학생 기록 전체(비밀번호는 암호화된 형태). 외부에 공유하지 마세요.\r\n"
                       "- 최종결과.xlsx: 순위·미션·교환·협찬 노출 통계(이름·학년만)\r\n- 시상명단.html: 브라우저로 열어 인쇄(PDF 로 저장 가능)\r\n")
    with db.tx() as c:
        db.log_admin("result_backup", "행사 결과 백업 zip 다운로드", c)
    return buf.getvalue()


# ---------------------------------------------------------------- 라우트

def _attach(name_ascii, name_ko, ext):
    return f"attachment; filename={name_ascii}.{ext}; filename*=UTF-8''{quote(name_ko)}.{ext}"


def register(app, helpers):
    err, body, admin_required = helpers["err"], helpers["body"], helpers["admin_required"]
    from flask import jsonify

    @app.route("/api/admin/final")
    @admin_required
    def api_final():
        maybe_finalize()
        return jsonify({"ok": True, "final": meta(), "awards": awards_state(),
                        "bands": [{"key": g["key"], "name": g["name"]} for g in rank_groups.get_groups()],
                        "event": event_state.status(),
                        "certificate": {k: db.get_setting(k, v) for k, v in CERT_DEFAULTS.items()}})

    @app.route("/api/admin/final/recalc", methods=["POST"])
    @admin_required
    def api_final_recalc():
        recalc()
        return jsonify({"ok": True, "final": meta()})

    @app.route("/api/admin/final/certificate", methods=["POST"])
    @admin_required
    def api_cert_settings():
        b = body()
        with db.tx() as c:
            for k, lim in CERT_LIMITS.items():
                if k in b:
                    v = "".join(ch for ch in str(b.get(k) or "") if ch >= " ").strip()
                    if len(v) > lim:
                        return err(f"{lim}자 이내로 입력하세요.")
                    db.set_setting(k, v, c)
        return jsonify({"ok": True})

    @app.route("/api/board/awards")
    def api_board_awards():
        maybe_finalize()
        return jsonify(dict(awards_state(), ok=True))

    @app.route("/api/admin/awards/next", methods=["POST"])
    @admin_required
    def api_awards_next():
        maybe_finalize()
        n = awards_next()
        if n is None:
            return err("최종 순위가 아직 확정되지 않았어요. [행사 종료] 후 보상 유예가 끝나면 확정됩니다.")
        st = awards_state()
        last = st["steps"][-1] if st["steps"] else None
        return jsonify({"ok": True, "shown": n, "total": st["total"],
                        "text": (f'{last["band"]} {last["rank"]}위 공개' if last else "공개할 순위가 없어요")})

    @app.route("/api/admin/awards/reset", methods=["POST"])
    @admin_required
    def api_awards_reset():
        db.set_setting("awards_step", 0)
        return jsonify({"ok": True})

    @app.route("/admin/print/awards")
    @admin_required
    def print_awards():
        snap, fixed = current_or_live()
        return Response(awards_print_html(snap, not fixed), mimetype="text/html")

    @app.route("/admin/print/certificates")
    @admin_required
    def print_certificates():
        snap, _ = current_or_live()
        live = compute()      # 인증서는 지금 기록(완료 미션·별) 기준
        rows = live["all"]
        ids = [x for x in (request.args.get("ids") or "").split(",") if x.strip().isdigit()]
        band = request.args.get("band") or ""
        if ids:
            want = {int(x) for x in ids}
            rows = [r for r in rows if r["id"] in want]
        elif request.args.get("names"):
            want = {x.strip() for x in request.args.get("names").split(",") if x.strip()}
            rows = [r for r in rows if r["name"] in want]
        elif band and band != "all":
            b = next((b for b in live["bands"] if b["key"] == band), None)
            rows = b["rows"] if b else []
        if request.args.get("done_only") == "1":
            rows = [r for r in rows if r["done"] > 0]
        rows = sorted(rows, key=lambda r: (r["grade"], r["name"]))
        return Response(certificates_html(rows, live["mission_total"]), mimetype="text/html")

    @app.route("/api/admin/final/export.xlsx")
    @admin_required
    def final_export():
        data = export_xlsx()
        return Response(data, mimetype="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                        headers={"Content-Disposition": _attach("final_results", "최종결과", "xlsx")})

    @app.route("/api/admin/final/backup.zip")
    @admin_required
    def final_backup():
        data = backup_zip()
        return Response(data, mimetype="application/zip",
                        headers={"Content-Disposition": _attach("event_result_backup", "행사결과_백업", "zip")})
