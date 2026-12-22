"""v3.8 NFC 태그 등록 간소화 — 휴대폰 한 대로 기록·확인·설치 장소 입력.

흐름
1. 관리자 컴퓨터 > NFC 태그 관리 > [📱 휴대폰으로 태그 등록하기] → 등록 도우미 QR(/setup/<토큰>).
   토큰은 추측할 수 없는 무작위 값(secrets.token_urlsafe(16))이고, 30분 동안 쓰지 않으면 만료된다
   (만든 때부터 30분, 사용해도 연장하지 않음). [새로 만들기] 를 누르면 예전 토큰·쿠키는 즉시 무효.
2. QR 을 처음 연 휴대폰 1대에만 도우미 쿠키(xmas_helper, HttpOnly, path=/)를 준다. 쿠키 값은 토큰과 다른
   무작위 값이며 서버에는 SHA-256 해시만 둔다. 같은 QR 을 다른 휴대폰(다른 브라우저)이 열면 거절한다.
   도우미 쿠키는 학생·관리자 세션(xmas_session)과 완전히 별개라 관리자 API·학생 API·학생 개인 정보에 닿지 않는다.
   도우미가 할 수 있는 일: 도우미 화면 보기, 태그 기록 확인(실제로 찍은 태그만), 설치 장소 저장.
3. 도우미 쿠키가 있는 휴대폰이 태그(/t/<코드>)를 찍으면 학생 게임 대신 '기록 확인' 화면으로 간다.
   그 /t/ 접속 자체가 "태그에 주소가 제대로 써졌다"는 증거다. 그래서 찍지 않은 태그는 절대 '확인됨'이 되지 않는다.
   기다리던 태그와 다른 태그를 찍으면 [GAME05 확인] 을 눌러야 확인된다(10분 안, 방금 찍은 그 태그만).
4. 확인할 때 접속한 서버 주소(request.host)를 tags.verified_host 에 남긴다. 지금 서버 주소(IP:포트)와 다르면
   '주소 변경으로 재기록 필요'. 관리자 휴대폰으로 찍는 기존 확인(관리자 로그인 폰, v3.2 카드 등록)도 같은 함수로 기록한다.

스키마(시작 백업 뒤, 추가만): tag_setup_tokens 표, tags.verified_host · tags.verified_by 열, settings.tag_location_presets.
"""
import csv
import hashlib
import html
import io
import secrets
import time
from functools import wraps

import qrcode
from flask import Response, jsonify, redirect, request, send_file

from . import awards, db, netinfo, promo

COOKIE = "xmas_helper"
TOKEN_TTL = 30 * 60          # 만든 때부터 30분 동안만 유효(지시서 v3.8). 길게 등록하려면 [새로 만들기]
TOKEN_MAX = TOKEN_TTL        # 사용해도 연장하지 않음
SCAN_TTL = 10 * 60           # 다른 태그를 찍은 뒤 [확인] 을 누를 수 있는 시간
LOC_MAX = 60
DEFAULT_PRESETS = ["1층 입구", "2층 라운지", "3층 강의실", "상담실 앞", "복도 게시판"]
SETTING_PRESETS = "tag_location_presets"

KIND_LABEL = {"JOIN": "회원가입 태그", "GAME": "미션 태그", "REAL": "현실 게임 태그", "SHOP": "상점 태그",
              "TREASURE": "숨은 보물 태그", "NEW": "미지정 카드",
              "STATION": "현장 게임 태그"}
KIND_ORDER = {"JOIN": 0, "GAME": 1, "STATION": 2, "REAL": 3, "SHOP": 4, "TREASURE": 5, "NEW": 6}
STATUS_LABEL = {"unverified": "미확인", "verified": "확인됨", "rewrite": "주소 변경으로 재기록 필요"}

_now = time.time   # 테스트에서 바꿔 끼운다

SCHEMA = """
CREATE TABLE IF NOT EXISTS tag_setup_tokens (
  token TEXT PRIMARY KEY,
  created_at REAL NOT NULL,
  expires_at REAL NOT NULL,
  revoked INTEGER NOT NULL DEFAULT 0,
  cookie_hash TEXT,
  bound_at REAL,
  last_used_at REAL,
  expected_code TEXT,
  scan_code TEXT,
  scan_at REAL,
  scan_host TEXT,
  scan_verified INTEGER NOT NULL DEFAULT 0
);
"""


def ensure_schema():
    conn = db.connect()
    conn.executescript(SCHEMA)
    cols = [r["name"] for r in conn.execute("PRAGMA table_info(tags)")]
    if "verified_host" not in cols:
        conn.execute("ALTER TABLE tags ADD COLUMN verified_host TEXT")   # 확인할 때 접속한 서버 주소(IP:포트)
    if "verified_by" not in cols:
        conn.execute("ALTER TABLE tags ADD COLUMN verified_by TEXT")     # helper | admin
    if db.get_setting(SETTING_PRESETS) is None:
        db.set_setting(SETTING_PRESETS, DEFAULT_PRESETS)


# ---------------------------------------------------------------- 주소·상태

def _is_local(host):
    h = (host or "").split(":")[0].lower()
    return h in ("localhost", "") or h.startswith("127.")


def current_host():
    return netinfo.base_url().split("://", 1)[-1].rstrip("/").lower()


def status_of(t, cur=None):
    if not t["verified_at"]:
        return "unverified"
    vh = (t["verified_host"] or "").lower()
    cur = cur or current_host()
    if vh.endswith(".run.app") and netinfo.seen_host(vh) == cur:   # v4.8.3 이전에 사이트로 찍은 기록(구글 내부 주소로 남음)
        return "verified"
    if vh and not _is_local(vh) and vh != cur:
        return "rewrite"
    return "verified"


def ordered_tags(active_only=True):
    rows = db.q("SELECT * FROM tags" + (" WHERE active=1" if active_only else ""))
    from . import shopflag   # v4.1.10: 상점 끔이면 SHOP 태그는 '꺼짐'(삭제 안 함) → 등록 도우미·목록에서 뺌
    if not shopflag.enabled():
        rows = [t for t in rows if t["kind"] != "SHOP"]
    return sorted(rows, key=lambda t: (KIND_ORDER.get(t["kind"], 9), t["code"]))


def linked_label(t, games=None):
    k = t["kind"]
    if k == "GAME":
        g = (games or {}).get(t["game_id"]) if games is not None else (
            db.q1("SELECT * FROM games WHERE id=?", (t["game_id"],)) if t["game_id"] else None)
        return g["name"] if g else "연결된 게임 없음"
    if k == "STATION":   # v4.1 현장 보드게임 (app/stations.py)
        st = db.q1("SELECT name, emoji FROM stations WHERE id=?", (t["game_id"],)) if t["game_id"] else None
        return "현장 게임: " + st["emoji"] + " " + st["name"] if st else "현장 게임(연결 안 됨)"
    if k == "REAL":
        a = awards.activity_by_id(t["game_id"]) if t["game_id"] else None
        return "현실 게임: " + a["name"] if a else "현실 게임(연결 안 됨)"
    return {"JOIN": "학생 회원가입", "SHOP": "선물 상점", "TREASURE": "숨은 보물", "NEW": "아직 연결 안 됨"}.get(k, "")


def describe(t, games=None):
    """'미션 태그 3 · 눈꽃 미로 탈출' — 태그 이름 + 연결된 게임 이름(DB 값, 같으면 한 번만)."""
    link = linked_label(t, games)
    name = t["name"] or t["code"]
    return name if (not link or link == name) else name + " · " + link


def tag_item(t, games, cur, base):
    s = status_of(t, cur)
    return {"code": t["code"], "name": t["name"], "kind": t["kind"], "kind_label": KIND_LABEL.get(t["kind"], t["kind"]),
            "linked": linked_label(t, games), "location": t["location"], "url": netinfo.tag_url(t, base),
            "status": s, "status_label": STATUS_LABEL[s], "verified_at": t["verified_at"],
            "verified_host": t["verified_host"], **_station_notes(t)}


def _station_notes(t):
    """v4.1.7: 현장 게임 태그 — 태그 부착 위치 메모·필요 공간(설치 장소 정할 때 함께 보여 줌). 비어 있으면 빈 값."""
    if t["kind"] != "STATION" or not t["game_id"]:
        return {"placement_note": "", "space_required": ""}
    st = db.q1("SELECT tag_placement_note, space_required FROM stations WHERE id=?", (t["game_id"],))
    return {"placement_note": st["tag_placement_note"] if st else "", "space_required": st["space_required"] if st else ""}


def progress(cur=None):
    cur = cur or current_host()
    rows = ordered_tags()
    st = [status_of(t, cur) for t in rows]
    return {"total": len(rows), "verified": st.count("verified"), "rewrite": st.count("rewrite"),
            "unverified": st.count("unverified")}


def rewrite_count():
    try:
        return progress()["rewrite"]
    except Exception:   # 프로그램 창 표시용 — 실패해도 창이 멈추지 않게
        return 0


def rewrite_warning():
    n = rewrite_count()
    return f"태그 {n}개 재기록 필요 (서버 주소가 바뀌었습니다)" if n else ""


def mark_verified(code, host, by, conn=None):
    """실제로 /t/<코드> 접속이 들어왔을 때만 부른다(찍은 것이 증거)."""
    now = _now()
    sql = "UPDATE tags SET verified_at=?, verified_host=?, verified_by=? WHERE code=?"
    if conn is not None:
        conn.execute(sql, (now, (host or "").lower(), by, code))
        return
    with db.tx() as c:
        c.execute(sql, (now, (host or "").lower(), by, code))


# ---------------------------------------------------------------- 토큰·쿠키

def _hash(v):
    return hashlib.sha256(v.encode()).hexdigest()


def new_token():
    now = _now()
    tok = secrets.token_urlsafe(16)
    with db.tx() as c:
        c.execute("UPDATE tag_setup_tokens SET revoked=1 WHERE revoked=0")
        c.execute("INSERT INTO tag_setup_tokens(token,created_at,expires_at) VALUES(?,?,?)", (tok, now, now + TOKEN_TTL))
        db.log_admin("tag_setup_new", "등록 도우미 QR 새로 만들기(예전 QR·휴대폰 연결 무효)", c)
    return tok


def stop_all(reason="tag_setup_stop"):
    with db.tx() as c:
        c.execute("UPDATE tag_setup_tokens SET revoked=1 WHERE revoked=0")
        db.log_admin(reason, "등록 도우미 끝내기", c)


def current_token_row():
    r = db.q1("SELECT * FROM tag_setup_tokens WHERE revoked=0 ORDER BY created_at DESC LIMIT 1")
    if r and r["expires_at"] > _now():
        return r
    return None


def helper_row(touch=True):
    """요청의 도우미 쿠키가 유효하면 토큰 행, 아니면 None (만료·무효 → 일반 휴대폰과 똑같이 동작)."""
    secret = request.cookies.get(COOKIE)
    if not secret or len(secret) > 100:
        return None
    if _nfc_mode():   # v4.6.4: NFC 등록 담당이 등록되면 이 방식(이전 방식)은 쉰다 → 담당자 로그인(/staff)
        return None
    r = db.q1("SELECT * FROM tag_setup_tokens WHERE cookie_hash=? AND revoked=0", (_hash(secret),))
    now = _now()
    if not r or r["expires_at"] <= now:
        return None
    if touch and (not r["last_used_at"] or now - r["last_used_at"] > 20):
        exp = min(now + TOKEN_TTL, r["created_at"] + TOKEN_MAX)
        with db.tx() as c:
            c.execute("UPDATE tag_setup_tokens SET last_used_at=?, expires_at=? WHERE token=?", (now, exp, r["token"]))
    return r


def _nfc_mode():
    from . import nfc_staff
    return nfc_staff.nfc_mode()


NFC_MODE_MSG = "NFC 등록 담당 선생님이 등록되어 있어요. 담당 선생님 카드의 QR(/staff)로 들어가 비밀번호를 눌러 주세요."


def bind(token):
    """(결과, 쿠키 비밀값) — 결과: ok | same | taken | invalid"""
    r = db.q1("SELECT * FROM tag_setup_tokens WHERE token=?", (token,))
    now = _now()
    if not r or r["revoked"] or r["expires_at"] <= now:
        return "invalid", None
    if r["cookie_hash"]:
        secret = request.cookies.get(COOKIE) or ""
        return ("same", None) if secret and _hash(secret) == r["cookie_hash"] else ("taken", None)
    secret = secrets.token_urlsafe(24)
    with db.tx() as c:
        cur = c.execute("UPDATE tag_setup_tokens SET cookie_hash=?, bound_at=?, last_used_at=?, expires_at=? "
                        "WHERE token=? AND cookie_hash IS NULL AND revoked=0",
                        (_hash(secret), now, now, min(now + TOKEN_TTL, r["created_at"] + TOKEN_MAX), token))
        if cur.rowcount != 1:
            return "taken", None
        db.log_admin("tag_setup_bind", "등록 도우미 휴대폰 연결", c)
    return "ok", secret


# ---------------------------------------------------------------- /t/<코드> (도우미 휴대폰)

def helper_scan(tag, host, k, message_page):
    """도우미 쿠키가 있으면 확인 화면으로, 없으면 None(→ 지금과 똑같은 학생·관리자 동작)."""
    r = helper_row()
    if r is None:
        return None
    if tag["require_token"] and k != tag["token"]:
        return message_page("⚠️ 태그 주소가 올바르지 않아요", tag["code"] + " 태그에 토큰(?k=)이 빠졌거나 틀렸어요. 등록 도우미 화면에서 주소를 다시 복사해 태그를 다시 기록하세요.",
                            link="/setup", link_text="등록 도우미로 돌아가기")
    now = _now()
    expected = r["expected_code"]
    ok = expected in (None, "", tag["code"])
    with db.tx() as c:
        if ok:
            mark_verified(tag["code"], host, "helper", conn=c)
        c.execute("UPDATE tag_setup_tokens SET scan_code=?, scan_at=?, scan_host=?, scan_verified=?, expected_code=? WHERE token=?",
                  (tag["code"], now, (host or "").lower(), 1 if ok else 0, None if ok else expected, r["token"]))
    return redirect("/setup?scan=" + tag["code"])


# ---------------------------------------------------------------- 인쇄·내보내기 도우미

def csv_safe(v):
    s = "" if v is None else str(v)
    return "'" + s if s[:1] in ("=", "+", "-", "@", "\t", "\r") else s


def presets():
    p = db.get_setting(SETTING_PRESETS, DEFAULT_PRESETS)
    return [x for x in p if isinstance(x, str) and x][:20] if isinstance(p, list) else list(DEFAULT_PRESETS)


def location_choices():
    out = list(presets())
    for r in db.q("SELECT DISTINCT location FROM tags WHERE location<>'' ORDER BY location"):
        if r["location"] not in out:
            out.append(r["location"])
    return out[:30]


def order_sheet_html(rows, games):
    e = html.escape
    base = netinfo.base_url()
    trs = []
    for i, t in enumerate(rows, 1):
        st = status_of(t)
        done = "(이미 확인됨)" if st == "verified" else ("(재기록 필요)" if st == "rewrite" else "")
        trs.append(f"""<tr><td class="n">{i}</td><td class="ck">☐<div class="st">{e(done)}</div></td>
<td><b class="code">{e(t['code'])}</b><div class="nm">{e(describe(t, games))}</div></td>
<td class="q"><img src="/api/admin/tags/{e(t['code'])}/qr.png" alt="QR"></td>
<td class="url">{e(netinfo.tag_url(t, base))}</td><td class="loc">{e(t['location'] or '')}</td></tr>""")
    stickers = "".join(f'<div class="sk"><b>{e(t["code"])}</b></div>' for t in rows)
    return f"""<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>태그 기록 순서표</title>
<style>
@page {{ size: A4; margin: 10mm; }}
body {{ font-family: 'Malgun Gothic','Apple SD Gothic Neo',sans-serif; margin:0; color:#222; }}
.bar {{ padding:10px; background:#eee; }} @media print {{ .bar {{ display:none; }} }}
h1 {{ font-size:16pt; margin:4mm 0 2mm; }} .sub {{ font-size:9pt; color:#555; margin:0 0 3mm; }}
table {{ width:100%; border-collapse:collapse; font-size:9pt; }}
th, td {{ border:1px solid #999; padding:1.5mm; vertical-align:middle; }}
tr {{ break-inside:avoid; page-break-inside:avoid; }}
.n {{ width:8mm; text-align:center; }} .ck {{ width:12mm; text-align:center; font-size:16pt; }} .st {{ font-size:6.5pt; color:#777; }}
.code {{ font-size:13pt; }} .nm {{ font-size:8pt; color:#555; }}
.q img {{ width:18mm; height:18mm; image-rendering:pixelated; display:block; }}
.url {{ font-size:7pt; word-break:break-all; width:52mm; }} .loc {{ width:38mm; height:12mm; }}
.stickers {{ page-break-before:always; break-before:page; }}
.sgrid {{ display:grid; grid-template-columns:repeat(5, 1fr); gap:3mm; }}
.sk {{ border:1px dashed #888; border-radius:2mm; height:14mm; display:flex; align-items:center; justify-content:center; }}
.sk b {{ font-size:14pt; letter-spacing:.5pt; }}
</style></head><body>
<div class="bar"><button onclick="print()">인쇄하기</button> · 작업용 표입니다(학생에게 나눠 주지 마세요). 서버 주소: {e(base)}</div>
<section class="sheet"><h1>태그 기록 순서표</h1>
<p class="sub">순서대로 [복사 → NFC Tools 에서 쓰기 → 태그를 다시 찍어 확인] 후 ☐ 에 표시하고 설치 장소를 적으세요. 휴대폰 등록 도우미에서 '확인됨'이 되어야 끝입니다.</p>
<table><thead><tr><th>순번</th><th>확인</th><th>코드 · 이름</th><th>QR</th><th>기록할 URL</th><th>설치 장소</th></tr></thead>
<tbody>{''.join(trs) or '<tr><td colspan="6">기록할 활성 태그가 없습니다.</td></tr>'}</tbody></table></section>
<section class="stickers"><h1>번호 스티커</h1><p class="sub">잘라서 태그 뒷면이나 봉투에 붙이세요(태그 구분용).</p>
<div class="sgrid">{stickers}</div></section>
</body></html>"""


def order_csv(rows, games):
    base = netinfo.base_url()
    out = io.StringIO()
    w = csv.writer(out)
    w.writerow(["순번", "태그 코드", "기록할 URL", "태그 종류", "라벨 문구"])
    for i, t in enumerate(rows, 1):
        # 숨은 보물은 라벨에 이름을 넣지 않는다(보물 위치·이름이 드러나지 않게)
        label = t["code"] if t["kind"] == "TREASURE" else (t["code"] + " " + describe(t, games)).strip()
        w.writerow([i, csv_safe(t["code"]), csv_safe(netinfo.tag_url(t, base)), "NTAG215 권장", csv_safe(label)])
    return "﻿" + out.getvalue()


def vendor_xlsx(rows, games):
    """v4.6.5 [태그 업체용 주소 목록 저장] — 미리 써진 태그를 업체에 주문할 때 보낼 엑셀(코드·주소). 받은 태그도 찍어서 확인해야 확인 완료."""
    from openpyxl import Workbook
    from openpyxl.styles import Font
    base = netinfo.base_url()
    wb = Workbook()
    ws = wb.active
    ws.title = "NFC 태그 주소"
    ws.append(["순번", "태그 코드", "기록할 주소(URL 레코드 1개)", "태그 종류", "라벨 문구", "놓을 장소"])
    for cell in ws[1]:
        cell.font = Font(bold=True)
    for i, t in enumerate(rows, 1):
        label = t["code"] if t["kind"] == "TREASURE" else (t["code"] + " " + describe(t, games)).strip()
        place = "" if t["kind"] == "TREASURE" else (t["planned_location"] or "")
        ws.append([i, csv_safe(t["code"]), csv_safe(netinfo.tag_url(t, base)), "NTAG215 권장", csv_safe(label), csv_safe(place)])
    ws.column_dimensions["C"].width = 44
    ws.column_dimensions["E"].width = 30
    ws.freeze_panes = "A2"
    buf = io.BytesIO()
    wb.save(buf)
    return buf.getvalue()


# ---------------------------------------------------------------- 라우트

def register(app, helpers):
    err, body, admin_required = helpers["err"], helpers["body"], helpers["admin_required"]
    page, message_page = helpers["page"], helpers["message_page"]

    def helper_required(fn):
        @wraps(fn)
        def w(*a, **kw):
            r = helper_row()
            if r is None:
                return err("등록 도우미 연결이 없거나 만료되었어요. 관리자 컴퓨터에서 등록 도우미 QR 을 새로 만들어 찍어 주세요.", 401, helper_expired=True)
            if request.method == "POST" and request.headers.get("X-CG") != "1":
                return err("잘못된 요청입니다.", 403)
            return fn(r, *a, **kw)
        return w

    def games_map():
        return {g["id"]: g for g in db.q("SELECT * FROM games")}

    # ------------------------------------------------ 휴대폰(도우미)
    @app.route("/setup/<token>")
    def setup_bind(token):
        if not (8 <= len(token) <= 64) or not all(ch.isalnum() or ch in "-_" for ch in token):
            return message_page("등록 도우미 QR 이 올바르지 않아요", "관리자 컴퓨터 > NFC 태그 관리에서 등록 도우미 QR 을 새로 만들어 찍어 주세요.",
                                link="/setup", link_text="확인", status=404)
        if _nfc_mode():   # v4.6.4 이전 방식 → 담당자 로그인
            return message_page("담당 선생님 화면으로 들어가 주세요", NFC_MODE_MSG, link="/staff", link_text="담당 선생님 화면으로", status=409)
        res, secret = bind(token)
        if res == "invalid":
            return message_page("등록 도우미 QR 이 만료되었어요", "관리자 컴퓨터 > NFC 태그 관리에서 [새로 만들기]를 누른 뒤 새 QR 을 찍어 주세요.",
                                link="/setup", link_text="확인", status=410)
        if res == "taken":
            return message_page("이미 다른 휴대폰에서 사용 중인 QR 이에요",
                                "등록 도우미는 처음 연 휴대폰 1대만 쓸 수 있어요(같은 휴대폰이라도 다른 브라우저 앱이면 안 돼요). 이 휴대폰으로 하려면 관리자 컴퓨터에서 [새로 만들기]를 누르세요.",
                                link="/setup", link_text="확인", status=403)
        resp = redirect("/setup")
        if secret:
            resp.set_cookie(COOKIE, secret, max_age=TOKEN_MAX, path="/", httponly=True, samesite="Lax")
        return resp

    @app.route("/setup")
    def setup_page():
        return page("setup.html")

    @app.route("/api/setup/state")
    @helper_required
    def setup_state(r):
        base = netinfo.base_url()
        cur = base.split("://", 1)[-1].rstrip("/").lower()
        games = games_map()
        rows = ordered_tags()
        items = [tag_item(t, games, cur, base) for t in rows]
        scan = None
        if r["scan_code"] and r["scan_at"] and _now() - r["scan_at"] < SCAN_TTL:
            t = db.q1("SELECT * FROM tags WHERE code=?", (r["scan_code"],))
            if t:
                sh = r["scan_host"] or ""
                scan = {"code": t["code"], "desc": describe(t, games), "verified": bool(r["scan_verified"]),
                        "at": r["scan_at"], "host": sh, "location": t["location"],
                        "address_changed": bool(sh and not _is_local(sh) and sh != cur),
                        "expected": r["expected_code"]}
        st = [i["status"] for i in items]
        return jsonify({"ok": True, "tags": items, "base": base, "now": _now(), "expires_at": r["expires_at"],
                        "progress": {"total": len(items), "verified": st.count("verified"), "rewrite": st.count("rewrite"),
                                     "unverified": st.count("unverified")},
                        "expected": r["expected_code"], "scan": scan, "locations": location_choices()})

    @app.route("/api/setup/expect", methods=["POST"])
    @helper_required
    def setup_expect(r):
        code = str(body().get("code") or "").upper()
        if code and not db.q1("SELECT 1 FROM tags WHERE code=?", (code,)):
            return err("태그를 찾을 수 없어요.", 404)
        with db.tx() as c:
            # 새로 기다리기 시작하면 예전에 찍은(아직 처리 안 한) 기록은 지운다
            c.execute("UPDATE tag_setup_tokens SET expected_code=?, scan_code=NULL, scan_at=NULL, scan_host=NULL, scan_verified=0 "
                      "WHERE token=?", (code or None, r["token"]))
        return jsonify({"ok": True, "expected": code or None})

    @app.route("/api/setup/confirm_scan", methods=["POST"])
    @helper_required
    def setup_confirm(r):
        code = str(body().get("code") or "").upper()
        # 방금(10분 안) 이 휴대폰으로 실제로 찍은 그 태그만 확인할 수 있다
        if not code or r["scan_code"] != code or not r["scan_at"] or _now() - r["scan_at"] >= SCAN_TTL:
            return err("이 태그를 휴대폰으로 다시 찍어 주세요. (찍은 태그만 확인할 수 있어요)", 409)
        with db.tx() as c:
            if not r["scan_verified"]:
                mark_verified(code, r["scan_host"], "helper", conn=c)
            c.execute("UPDATE tag_setup_tokens SET scan_verified=1, expected_code=NULL WHERE token=?", (r["token"],))
        return jsonify({"ok": True})

    @app.route("/api/setup/cancel_scan", methods=["POST"])
    @helper_required
    def setup_cancel(r):
        with db.tx() as c:
            c.execute("UPDATE tag_setup_tokens SET scan_code=NULL, scan_at=NULL, scan_host=NULL, scan_verified=0 WHERE token=?", (r["token"],))
        return jsonify({"ok": True})

    @app.route("/api/setup/save", methods=["POST"])
    @helper_required
    def setup_save(r):
        b = body()
        code = str(b.get("code") or "").upper()
        t = db.q1("SELECT * FROM tags WHERE code=?", (code,))
        if not t:
            return err("태그를 찾을 수 없어요.", 404)
        loc = promo.clean_text(b.get("location"), "academy_text")[:LOC_MAX]
        with db.tx() as c:
            c.execute("UPDATE tags SET location=? WHERE code=?", (loc, code))
            if r["scan_code"] == code:
                c.execute("UPDATE tag_setup_tokens SET scan_code=NULL, scan_at=NULL, scan_host=NULL, scan_verified=0 WHERE token=?", (r["token"],))
            db.log_admin("tag_setup_location", f"{code}: {loc}", c)
        return jsonify({"ok": True, "location": loc})

    @app.route("/api/setup/end", methods=["POST"])
    @helper_required
    def setup_end(r):
        with db.tx() as c:
            c.execute("UPDATE tag_setup_tokens SET revoked=1 WHERE token=?", (r["token"],))
            db.log_admin("tag_setup_end", "휴대폰에서 등록 도우미 끝내기", c)
        resp = jsonify({"ok": True})
        resp.delete_cookie(COOKIE, path="/")
        return resp

    # ------------------------------------------------ 관리자 컴퓨터
    def admin_status():
        r = current_token_row()
        tok = None
        if r:
            tok = {"url": netinfo.base_url() + "/setup/" + r["token"], "created_at": r["created_at"],
                   "expires_at": r["expires_at"], "bound": bool(r["cookie_hash"]), "bound_at": r["bound_at"],
                   "last_used_at": r["last_used_at"], "expected": r["expected_code"]}
        return {"ok": True, "token": tok, "progress": progress(), "base_url": netinfo.base_url(),
                "presets": presets(), "now": _now(), "nfc_mode": _nfc_mode(), "nfc_mode_msg": NFC_MODE_MSG if _nfc_mode() else ""}

    @app.route("/api/admin/tag_setup/status")
    @admin_required
    def ts_status():
        return jsonify(admin_status())

    @app.route("/api/admin/tag_setup/new", methods=["POST"])
    @admin_required
    def ts_new():
        if _nfc_mode():
            return err(NFC_MODE_MSG, 409, nfc_mode=True)
        new_token()
        return jsonify(admin_status())

    @app.route("/api/admin/tag_setup/stop", methods=["POST"])
    @admin_required
    def ts_stop():
        stop_all()
        return jsonify(admin_status())

    @app.route("/api/admin/tag_setup/qr.png")
    @admin_required
    def ts_qr():
        r = current_token_row()
        if not r:
            return err("등록 도우미 QR 이 없습니다. [휴대폰으로 태그 등록하기]를 누르세요.", 404)
        img = qrcode.make(netinfo.base_url() + "/setup/" + r["token"], error_correction=qrcode.constants.ERROR_CORRECT_M,
                          box_size=10, border=3)
        buf = io.BytesIO()
        img.save(buf, "PNG")
        buf.seek(0)
        return send_file(buf, mimetype="image/png", max_age=0)

    @app.route("/api/admin/tag_setup/presets", methods=["POST"])
    @admin_required
    def ts_presets():
        raw = body().get("presets")
        if isinstance(raw, str):
            raw = raw.replace("\n", ",").split(",")
        if not isinstance(raw, list):
            return err("자주 쓰는 설치 장소 목록이 올바르지 않습니다.")
        vals = []
        for x in raw:
            s = promo.clean_text(x, "academy_text")[:LOC_MAX]
            if s and s not in vals:
                vals.append(s)
        with db.tx() as c:
            db.set_setting(SETTING_PRESETS, vals[:20], c)
            db.log_admin("tag_setup_presets", ", ".join(vals[:20]), c)
        return jsonify({"ok": True, "presets": vals[:20]})

    @app.route("/admin/print/tag_order")
    def print_tag_order():
        if not helpers["is_admin"]():
            return redirect("/admin")
        return Response(order_sheet_html(ordered_tags(), games_map()), mimetype="text/html", headers={"Cache-Control": "no-store"})

    @app.route("/api/admin/tags/vendor.xlsx")
    @admin_required
    def tags_vendor_xlsx():
        return Response(vendor_xlsx(ordered_tags(), games_map()),
                        mimetype="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                        headers={"Content-Disposition": "attachment; filename=nfc_tag_vendor.xlsx"})

    @app.route("/api/admin/tags/order.csv")
    @admin_required
    def tags_order_csv():
        return Response(order_csv(ordered_tags(), games_map()), mimetype="text/csv; charset=utf-8",
                        headers={"Content-Disposition": "attachment; filename=nfc_tag_order.csv"})
