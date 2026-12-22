"""v3.5 명단 사전 등록 · 로그인 카드 · 바로 로그인 QR · 입장 안내 포스터.

- 명단 업로드(xlsx/csv) → 미리보기·검증(등록 안 함) → [등록] 시 한 트랜잭션으로 새 학생만 추가(기존 학생 덮어쓰기 없음).
- 비밀번호는 회원가입과 똑같이 PBKDF2 해시 + Fernet 암호화(pin_enc) 로 저장. 빈 칸이면 쉬운 번호를 피한 4자리 자동 생성.
- 로그인 카드: A4 한 장에 8장. 이름·학년·비밀번호·바로 로그인 QR(/l/<토큰>)·Wi-Fi QR·단계 그림.
  카드 = 비밀번호와 같으므로 비밀번호가 들어가는 인쇄물·결과 파일은 서버 컴퓨터(localhost) 관리자만 연다(SECURITY.md).
- /l/<토큰>: 설정 login_qr_enabled 가 켜져 있으면 비밀번호 없이 로그인 후 /map. 잘못된 토큰은 항상 같은 안내.
- Wi-Fi 비밀번호는 관리자 전용 인쇄물·QR 에만 들어가고 학생 API·페이지에는 절대 넣지 않는다.
"""
import base64
import csv
import html
import io
import re
import secrets
import threading
import time
from concurrent.futures import ThreadPoolExecutor

import qrcode
from flask import Response, jsonify, redirect, request, send_file, session

from . import db, levels, netinfo, promo, security

TEMPLATE_HEADERS = ["이름", "학년", "비밀번호(선택)"]
RESULT_HEADERS = ["이름", "학년", "비밀번호", "결과", "메모"]
MAX_ROWS = 2000
MAX_FILE_BYTES = 5 * 1024 * 1024
TOKEN_RE = re.compile(r"^[A-Za-z0-9_\-]{20,64}$")
CARDS_PER_PAGE = 8
COMMON_PINS = {"2580", "0852", "1004", "8282", "1379", "2468", "1357", "9876", "6789"}

_results = {}            # 등록 결과 파일(메모리, 관리자 전용·짧은 보관)
_results_lock = threading.Lock()
_fails = {}              # /l/ 잘못된 토큰 시도 (IP → 시각 목록)
_fails_lock = threading.Lock()
FAIL_WINDOW = 300
FAIL_LIMIT = 30


# ---------------------------------------------------------------- 비밀번호·토큰

def is_easy_pin(pin):
    """쉬운 4자리 번호: 같은 숫자 반복(0000), 숫자 2종류뿐(1212·1122·1221·1112), 연속 오름/내림(1234·4321·0123·7890), 흔한 번호."""
    pin = str(pin)
    if len(set(pin)) <= 2:
        return True
    d = [int(c) for c in pin]
    steps = {(d[i + 1] - d[i]) % 10 for i in range(len(d) - 1)}
    if steps in ({1}, {9}):
        return True
    return pin in COMMON_PINS


def generate_pin():
    while True:
        pin = "".join(secrets.choice("0123456789") for _ in range(4))
        if not is_easy_pin(pin):
            return pin


def new_token():
    return secrets.token_urlsafe(18)   # 18바이트 → 24자, 추측 불가


def ensure_token(student_id, conn=None):
    """토큰이 없는 학생(현장 가입 등)은 카드 인쇄 시 만든다."""
    row = db.q1("SELECT login_token FROM students WHERE id=?", (student_id,))
    if row and row["login_token"]:
        return row["login_token"]
    tok = new_token()
    if conn is not None:
        conn.execute("UPDATE students SET login_token=? WHERE id=? AND login_token IS NULL", (tok, student_id))
    else:
        with db.tx() as c:
            c.execute("UPDATE students SET login_token=? WHERE id=? AND login_token IS NULL", (tok, student_id))
    return db.q1("SELECT login_token FROM students WHERE id=?", (student_id,))["login_token"]


def login_url(token):
    return netinfo.base_url() + "/l/" + token


# ---------------------------------------------------------------- 명단 파일 읽기·검증

def normalize_grade(v):
    g = re.sub(r"\s|학년|학교", "", str(v or ""))
    g = g.replace("초등", "초").replace("중등", "중").replace("고등", "고")
    return g


def cell_text(v):
    if v is None:
        return ""
    if isinstance(v, bool):
        return str(v)
    if isinstance(v, float) and v.is_integer():
        v = int(v)
    return str(v).replace("　", " ").strip()


class RosterError(Exception):
    pass


def read_table(data, filename):
    name = (filename or "").lower()
    if len(data) > MAX_FILE_BYTES:
        raise RosterError("파일이 너무 큽니다(5MB 이하).")
    if name.endswith(".xlsx") or data[:2] == b"PK":
        try:
            import openpyxl
            wb = openpyxl.load_workbook(io.BytesIO(data), read_only=True, data_only=True)
            ws = wb.worksheets[0]
            rows = [[cell_text(c) for c in r] for r in ws.iter_rows(values_only=True)]
            wb.close()
            return rows
        except RosterError:
            raise
        except Exception:
            raise RosterError("엑셀 파일을 읽을 수 없습니다. 내려받은 양식(.xlsx)에 입력해 주세요.")
    if name.endswith(".csv") or name.endswith(".txt") or not name:
        text = None
        for enc in ("utf-8-sig", "cp949"):
            try:
                text = data.decode(enc)
                break
            except UnicodeDecodeError:
                continue
        if text is None:
            raise RosterError("CSV 글자 인코딩을 알 수 없습니다(UTF-8 또는 CP949/EUC-KR 로 저장해 주세요).")
        return [[cell_text(c) for c in r] for r in csv.reader(io.StringIO(text))]
    raise RosterError("엑셀(.xlsx) 또는 CSV(.csv) 파일만 올릴 수 있습니다.")


def table_to_rows(table):
    """머리글(이름·학년·비밀번호)이 있으면 그 순서로, 없으면 1~3열 순서로 읽는다."""
    table = [r for r in table if any(cell_text(c) for c in r)]
    if not table:
        return []
    col = {"name": 0, "grade": 1, "pin": 2}
    head = [cell_text(c).replace(" ", "") for c in table[0]]
    if any(h.startswith("이름") for h in head):
        for i, h in enumerate(head):
            if h.startswith("이름"):
                col["name"] = i
            elif h.startswith("학년"):
                col["grade"] = i
            elif h.startswith("비밀번호") or h.upper().startswith("PIN"):
                col["pin"] = i
        table = table[1:]
    if len(table) > MAX_ROWS:
        raise RosterError(f"한 번에 {MAX_ROWS}명까지 올릴 수 있습니다.")

    def at(r, i):
        return cell_text(r[i]) if i < len(r) else ""
    return [{"name": at(r, col["name"]), "grade": at(r, col["grade"]), "pin": at(r, col["pin"])} for r in table]


def validate(rows, existing=None):
    """각 줄: status ok | skip(이미 등록) | error. 오류 칸은 errors[필드] 에 이유."""
    if existing is None:
        existing = {r["name"] for r in db.q("SELECT name FROM students")}
    clean = []
    for i, r in enumerate(rows[:MAX_ROWS]):
        r = r if isinstance(r, dict) else {}
        name = re.sub(r"\s+", "", cell_text(r.get("name")))[:30]
        grade = normalize_grade(cell_text(r.get("grade")))[:10]
        pin = re.sub(r"\s+", "", cell_text(r.get("pin")))[:20]
        clean.append({"row": i + 1, "name": name, "grade": grade, "pin": pin})
    counts = {}
    for r in clean:
        counts[r["name"]] = counts.get(r["name"], 0) + 1
    for r in clean:
        errs = {}
        if not security.valid_name(r["name"]):
            errs["name"] = "이름은 한글 2~10자"
        if r["grade"] not in levels.ALL_GRADES:
            errs["grade"] = "학년은 초1~초6·중1~중3·고1~고3"
        if r["pin"] and not security.valid_pin(r["pin"]):
            errs["pin"] = "비밀번호는 숫자 4~8자리(빈 칸이면 자동)"
        if "name" not in errs and r["name"] in existing:
            r.update(status="skip", errors={}, message="이미 등록된 이름 — 건너뜀")
            continue
        if "name" not in errs and counts[r["name"]] > 1:
            errs["name"] = "파일 안에 같은 이름이 여러 번 있어요"
        if errs:
            r.update(status="error", errors=errs, message=" / ".join(errs.values()))
        else:
            r.update(status="ok", errors={}, message="등록 가능" + ("" if r["pin"] else " (비밀번호 자동)"))
    return clean


def summary(rows):
    return {k: sum(1 for r in rows if r["status"] == k) for k in ("ok", "skip", "error")}


def register_rows(rows):
    """검증을 다시 하고, ok 줄만 한 트랜잭션으로 추가. 비밀번호 해시는 잠금 밖에서 미리 계산."""
    checked = validate(rows)
    todo = [r for r in checked if r["status"] == "ok"]
    for r in todo:
        if not r["pin"]:
            r["pin"] = generate_pin()
            r["auto_pin"] = True
    with ThreadPoolExecutor(max_workers=4) as ex:   # PBKDF2(12만 회)는 GIL 을 놓으므로 병렬 계산
        hashes = list(ex.map(lambda r: security.hash_secret(r["pin"]), todo))
    now = time.time()
    with db.tx() as c:
        existing = {x["name"] for x in c.execute("SELECT name FROM students")}
        n = 0
        for r, ph in zip(todo, hashes):
            if r["name"] in existing:     # 미리보기 이후 누군가 가입한 경우: 덮어쓰지 않고 건너뜀
                r.update(status="skip", message="이미 등록된 이름 — 건너뜀")
                continue
            c.execute("INSERT INTO students(name,grade,pin_hash,pin_enc,created_at,login_token) VALUES(?,?,?,?,?,?)",
                      (r["name"], r["grade"], ph, security.enc_pin(r["pin"]), now, new_token()))
            existing.add(r["name"])
            r.update(status="registered", message="등록 완료" + (" (비밀번호 자동 생성)" if r.get("auto_pin") else ""))
            n += 1
        db.log_admin("roster_import", f"registered={n}", c)
    for r in checked:
        if r["status"] != "registered":
            r["pin"] = ""   # 등록하지 않은 줄의 비밀번호는 결과 파일에 남기지 않는다
    ids = {x["name"]: x["id"] for x in db.q("SELECT id,name FROM students")}
    for r in checked:
        if r["status"] == "registered":
            r["id"] = ids.get(r["name"])
    return checked


STATUS_LABEL = {"registered": "등록", "skip": "건너뜀", "error": "오류", "ok": "등록 가능"}


def store_result(rows):
    rid = secrets.token_urlsafe(12)
    with _results_lock:
        now = time.time()
        for k in [k for k, v in _results.items() if now - v["at"] > 3600]:
            _results.pop(k, None)
        while len(_results) >= 20:
            _results.pop(min(_results, key=lambda k: _results[k]["at"]))
        _results[rid] = {"at": now, "rows": rows}
    return rid


def result_rows(rid):
    with _results_lock:
        r = _results.get(rid)
    return r["rows"] if r else None


def xlsx_bytes(headers, rows, text_cols=()):
    import openpyxl
    from openpyxl.styles import Font, PatternFill
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = "명단"
    ws.append(headers)
    for c in ws[1]:
        c.font = Font(bold=True)
        c.fill = PatternFill("solid", fgColor="FFE0E0")
    for r in rows:
        ws.append(list(r))
    for i, w in enumerate([14, 8, 14, 10, 34][:len(headers)]):
        ws.column_dimensions[chr(65 + i)].width = w
    for ci in text_cols:   # 비밀번호 칸은 텍스트(0으로 시작하는 번호 유지)
        letter = chr(65 + ci)
        for row in range(1, max(ws.max_row, 300) + 1):
            ws[f"{letter}{row}"].number_format = "@"
    buf = io.BytesIO()
    wb.save(buf)
    return buf.getvalue()


def csv_bytes(headers, rows):
    out = io.StringIO()
    w = csv.writer(out)
    w.writerow(headers)
    for r in rows:
        w.writerow(r)
    return ("﻿" + out.getvalue()).encode("utf-8")


# ---------------------------------------------------------------- QR·인쇄 도우미

def wifi_qr_text():
    """Wi-Fi 자동 연결 QR 문자열 (admin_api.wifi_qr_text 와 같은 규칙). 관리자 인쇄물 전용."""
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


def qr_png(text, box=8, border=4):
    img = qrcode.make(text, error_correction=qrcode.constants.ERROR_CORRECT_M, box_size=box, border=border)
    buf = io.BytesIO()
    img.save(buf, "PNG")
    return buf.getvalue()


def qr_data_uri(text, box=8, border=4):
    return "data:image/png;base64," + base64.b64encode(qr_png(text, box, border)).decode()


def join_url():
    t = db.q1("SELECT * FROM tags WHERE code='JOIN'")
    return netinfo.tag_url(t) if t else netinfo.base_url() + "/t/JOIN"


def promo_strip_html():
    """인쇄용 협찬·홍보 줄 (print_card 슬롯 설정을 따름). QR 안에는 로고를 넣지 않는다."""
    e = html.escape
    slot = promo.resolve_slots(["print_card"], variant="p", count_stats=True)["print_card"]
    if slot.get("mode") == "hidden":
        return ""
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
    return f'<div class="promo">{label}{"".join(parts)}</div>'


PRINT_CSS_BASE = """body { font-family:'Malgun Gothic','Apple SD Gothic Neo',sans-serif; margin:0; color:#222; }
.bar { padding:10px; background:#eee; font-size:14px; } @media print { .bar { display:none; } }
.promo { display:flex; gap:3mm; justify-content:center; align-items:center; flex-wrap:nowrap; overflow:hidden; }
.pl { font-size:6.5pt; color:#999; border:1px solid #ccc; border-radius:3px; padding:0 1mm; }
.pi { display:flex; align-items:center; gap:1.5mm; max-width:40mm; overflow:hidden; }
.pi img { object-fit:contain; } .pn { font-weight:bold; font-size:8pt; } .pt { font-size:7pt; color:#555; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; }
.qr { image-rendering:pixelated; background:#fff; display:block; margin:0 auto; }"""


def login_cards_html(students):
    e = html.escape
    ev = promo.event_info("p")
    from . import cloud
    on_cloud = cloud.is_cloud()   # v4.8.3 인터넷 사이트 방식: Wi-Fi QR·학원 Wi-Fi 안내가 필요 없다
    wtxt = None if on_cloud else wifi_qr_text()
    wifi_uri = qr_data_uri(wtxt, box=6, border=3) if wtxt else None
    ssid = db.get_setting("wifi_ssid", "") or ""
    promo_html = promo_strip_html()
    qr_off = not db.get_setting("login_qr_enabled", True)
    cards = []
    for s in students:
        pin = security.dec_pin(s["pin_enc"]) or "(선생님께 문의)"
        login_uri = qr_data_uri(login_url(s["login_token"]), box=6, border=3)
        wifi_box = (f'<div class="qb"><img class="qr wifi-qr" src="{wifi_uri}" alt="Wi-Fi QR"><b>① Wi-Fi</b>'
                    f'<span class="ss">{e(ssid)}</span></div>') if wifi_uri else ""
        steps = ('<div class="steps"><span>📶 1. Wi-Fi QR 찍기</span><span class="ar">→</span><span>🔑 2. 로그인 QR 찍기</span></div>'
                 if wifi_uri else '<div class="steps"><span>📶 학원 Wi-Fi 연결 후</span><span class="ar">→</span><span>🔑 로그인 QR 찍기</span></div>')
        if on_cloud:
            steps = '<div class="steps"><span>🔑 카메라로 로그인 QR 찍기</span></div>'
        cards.append(f"""<div class="lc" data-student="{int(s['id'])}">
 <div class="ev">{e(ev.get('event_name') or '')}</div>
 <div class="who"><span class="nm">{e(s['name'])}</span><span class="gr">{e(s['grade'])}</span></div>
 <div class="pw">비밀번호 <b>{e(pin)}</b></div>
 <div class="qrs">{wifi_box}<div class="qb"><img class="qr login-qr" src="{login_uri}" alt="로그인 QR"><b>{'② ' if wifi_uri else ''}로그인</b>{'<span class="ss">(지금은 이름·비밀번호로 로그인)</span>' if qr_off else ''}</div></div>
 {steps}
 <div class="keep">🔒 이 카드는 비밀번호와 같아요. 다른 사람에게 보여 주거나 빌려주지 마세요.</div>
 {promo_html}
</div>""")
    pages = []
    for i in range(0, len(cards), CARDS_PER_PAGE):
        pages.append('<section class="page">' + "".join(cards[i:i + CARDS_PER_PAGE]) + "</section>")
    css = PRINT_CSS_BASE + """
@page { size: A4; margin: 7mm; }
.page { display:grid; grid-template-columns: 1fr 1fr; grid-template-rows: repeat(4, 69mm); gap:2mm; width:196mm; break-after:page; page-break-after:always; }
.page:last-child { break-after:auto; page-break-after:auto; }
.lc { border:1.5px dashed #b22; border-radius:4mm; padding:2.5mm 3mm; box-sizing:border-box; overflow:hidden; display:flex; flex-direction:column; gap:1mm; break-inside:avoid; }
.ev { font-size:8pt; color:#b22; font-weight:bold; text-align:center; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; min-height:1em; }
.who { display:flex; align-items:baseline; justify-content:center; gap:3mm; } .nm { font-size:17pt; font-weight:bold; } .gr { font-size:11pt; }
.pw { text-align:center; font-size:10pt; } .pw b { font-size:14pt; letter-spacing:2px; font-family:Consolas,monospace; }
.qrs { display:flex; justify-content:center; gap:6mm; } .qb { text-align:center; font-size:8pt; display:flex; flex-direction:column; align-items:center; }
.qb .qr { width:26mm; height:26mm; } .ss { font-size:6.5pt; color:#555; max-width:30mm; overflow:hidden; white-space:nowrap; text-overflow:ellipsis; }
.steps { display:flex; justify-content:center; align-items:center; gap:2mm; font-size:8.5pt; font-weight:bold; } .steps span { background:#eef8f0; border-radius:2mm; padding:0.5mm 1.5mm; } .steps .ar { background:none; }
.keep { font-size:6.5pt; color:#777; text-align:center; }
.promo { height:7mm; } .pi img { max-height:6mm; max-width:24mm; }"""
    body = "".join(pages) or "<p style='padding:20px'>인쇄할 학생이 없습니다.</p>"
    return f"""<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>로그인 카드 인쇄</title><style>{css}</style></head><body>
<div class="bar"><button onclick="print()">인쇄하기</button> · A4 한 장에 {CARDS_PER_PAGE}명 · 총 {len(students)}명 ·
 <b>이 카드는 비밀번호와 같습니다. 학생에게 직접 나눠 주고, 남은 카드는 회수·폐기하세요.</b> 잃어버리면 [로그인 카드 다시 발급]으로 예전 카드를 무효로 하세요.</div>
{body}</body></html>"""


def entrance_poster_html():
    """입장 안내 포스터(A4): ① Wi-Fi QR ② 게임 시작 QR(회원가입 카드) 또는 NFC ③ '인터넷 없음' 알림이 나와도 연결 유지."""
    from . import cloud
    e = html.escape
    ssid = db.get_setting("wifi_ssid", "") or ""
    pw = db.get_setting("wifi_password", "") or ""
    sec = db.get_setting("wifi_security", "WPA")
    ev = promo.event_info("p")
    wtxt = wifi_qr_text()
    signup_on = bool(db.get_setting("allow_signup", True))
    wifi_uri = qr_data_uri(wtxt) if wtxt else None
    promo_html = promo_strip_html()
    if signup_on:
        step2 = (f'<img class="qr" src="{qr_data_uri(join_url())}" alt="게임 시작 QR">'
                 '<div class="big">게임 시작 QR 찍기</div><div class="sm">또는 회원가입 NFC 카드에 휴대폰 뒷면 대기 📱〰️</div>')
    else:
        no2 = "" if cloud.is_cloud() else "② "
        step2 = (f'<div class="pict">🪪📱</div><div class="big">로그인 카드의 {no2}로그인 QR 찍기</div>'
                 '<div class="sm">로그인 카드는 선생님께 받아요</div>')
    wifi_block = (f'<img class="qr" src="{wifi_uri}" alt="Wi-Fi QR"><div class="big">카메라로 Wi-Fi QR 찍기</div>'
                  '<div class="sm">"네트워크 연결" 알림을 누르면 자동 연결</div>') if wifi_uri else \
        '<div class="pict">📶</div><div class="big">학원 Wi-Fi 연결</div>'
    css = PRINT_CSS_BASE + """
@page { size: A4; margin: 10mm; }
.poster { border:4px solid #c62828; border-radius:16px; padding:7mm 8mm; text-align:center; box-sizing:border-box; }
h1 { font-size:26pt; margin:1mm 0 3mm; } .ev { color:#c62828; font-weight:bold; font-size:14pt; }
.warn { background:#fff3cc; border-radius:10px; padding:3mm; font-size:12.5pt; font-weight:bold; }
.steps { display:grid; grid-template-columns: 1fr 1fr 1fr; gap:5mm; margin:5mm 0; align-items:stretch; }
.step { border:2px solid #ddd; border-radius:12px; padding:4mm 3mm; display:flex; flex-direction:column; align-items:center; gap:2mm; }
.num { width:13mm; height:13mm; border-radius:50%; background:#c62828; color:#fff; font-size:20pt; font-weight:bold; line-height:13mm; }
.step .qr { width:46mm; height:46mm; } .big { font-size:14pt; font-weight:bold; } .sm { font-size:10.5pt; color:#444; }
.pict { font-size:40pt; line-height:46mm; height:46mm; }
.phone { width:44mm; border:3px solid #333; border-radius:6mm; padding:3mm 2mm; background:#f7f7f7; text-align:left; font-size:9pt; }
.noti { background:#fff; border-radius:2mm; padding:2mm; box-shadow:0 0 0 1px #ccc; } .noti .t { font-weight:bold; }
.keepbtn { display:inline-block; margin-top:2mm; background:#1a7f37; color:#fff; border-radius:2mm; padding:1mm 3mm; font-weight:bold; }
.ssid { font-size:16pt; font-weight:bold; margin:3mm 0; }
.tips { text-align:left; font-size:10.5pt; line-height:1.55; margin:3mm auto 0; max-width:175mm; }
.promo { margin-top:4mm; height:16mm; } .pi img { max-height:12mm; max-width:40mm; }"""
    if cloud.is_cloud():   # v4.8.3 인터넷 사이트 방식: 아무 Wi-Fi·모바일 데이터로 접속 — Wi-Fi 단계 없이
        return f"""<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>입장 안내 포스터</title><style>{css}
.steps {{ grid-template-columns:1fr 1fr; }}</style></head><body>
<div class="bar"><button onclick="print()">인쇄하기</button> · 입장 안내 포스터(A4) — 입구·회원가입 카드 옆·교실에 붙여 주세요.</div>
<div class="poster"><div class="ev">{e(ev.get('event_name') or '')}</div>
<h1>🎄 이렇게 시작해요!</h1>
<div class="warn">아무 Wi-Fi 나 모바일 데이터(LTE·5G)로 다 돼요.</div>
<div class="steps">
 <div class="step s1"><div class="num">1</div>{step2}</div>
 <div class="step s2"><div class="num">2</div><div class="pict">📱🏷️</div><div class="big">미션 카드에 휴대폰 대기</div><div class="sm">화면 위에 뜨는 알림을 누르면 미션이 열려요</div></div>
</div>
<div class="tips" style="text-align:center">안 열리면 카드 옆 QR코드를 카메라로 찍거나 선생님께 말씀해 주세요!</div>
{promo_html}</div></body></html>"""
    pw_line = ('<br>비밀번호: ' + e(pw)) if sec != "nopass" and pw else ""
    return f"""<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>입장 안내 포스터</title><style>{css}</style></head><body>
<div class="bar"><button onclick="print()">인쇄하기</button> · 입장 안내 포스터(A4) — 입구·회원가입 카드 옆·교실에 붙여 주세요.</div>
<div class="poster"><div class="ev">{e(ev.get('event_name') or '')}</div>
<h1>🎄 이렇게 시작해요!</h1>
<div class="warn">모바일 데이터(LTE·5G)로는 미션 게임이 열리지 않아요. 꼭 학원 Wi-Fi 에 연결해 주세요.</div>
<div class="steps">
 <div class="step s1"><div class="num">1</div>{wifi_block}</div>
 <div class="step s2"><div class="num">2</div>{step2}</div>
 <div class="step s3"><div class="num">3</div>
  <div class="phone"><div class="noti"><div class="t">⚠️ 인터넷에 연결되어 있지 않음</div><div>이 Wi-Fi 를 계속 사용할까요?</div>
  <span class="keepbtn">✔ 연결 유지</span></div></div>
  <div class="big">"인터넷 없음" 알림이 나와도 연결 유지</div><div class="sm">학원 Wi-Fi 는 인터넷 없이 게임만 돼요. 정상이에요!</div></div>
</div>
<div class="ssid">📶 Wi-Fi 이름: {e(ssid)}{pw_line}</div>
<div class="tips"><b>📱 연결이 자꾸 끊기거나 게임이 안 열리면</b><br>
· <b>삼성</b>: 설정 → 연결 → Wi-Fi → (⋮) 인텔리전트 Wi-Fi → <b>"모바일 데이터로 전환" 끄기</b> (또는 잠시 모바일 데이터 끄기)<br>
· <b>아이폰</b>: 설정 → 셀룰러 → 맨 아래 <b>"Wi-Fi 지원" 끄기</b> (또는 잠시 셀룰러 데이터 끄기)<br>
· 그래도 안 되면 선생님께 말씀해 주세요!</div>
{promo_html}</div></body></html>"""


# ---------------------------------------------------------------- 라우트

def _fail_count(ip, add=False):
    now = time.time()
    with _fails_lock:
        lst = [t for t in _fails.get(ip, []) if now - t < FAIL_WINDOW]
        if add:
            lst.append(now)
        if lst:
            _fails[ip] = lst
        else:
            _fails.pop(ip, None)
        if len(_fails) > 5000:
            _fails.clear()
        return len(lst)


def register_roster(app, helpers):
    err, body = helpers["err"], helpers["body"]
    admin_required, is_admin = helpers["admin_required"], helpers["is_admin"]
    remote_is_local, message_page = helpers["remote_is_local"], helpers["message_page"]

    def ok(**kw):
        d = {"ok": True}
        d.update(kw)
        return jsonify(d)

    def local_only_msg():
        return ("비밀번호·로그인 QR 이 들어간 카드와 결과 파일은 보안을 위해 서버 컴퓨터(localhost)에서만 열 수 있습니다. "
                "(학원 Wi-Fi 의 HTTP 통신은 암호화되지 않습니다)")

    # ---- 학생: 바로 로그인 QR
    @app.route("/l/<token>")
    def login_link(token):
        if not db.get_setting("login_qr_enabled", True):
            return message_page("로그인 QR 을 지금은 쓸 수 없어요",
                                "선생님이 로그인 QR 을 꺼 두었어요. 카드에 적힌 이름과 비밀번호로 로그인해 주세요.",
                                link="/login", link_text="이름·비밀번호로 로그인")
        ip = request.remote_addr or ""
        if _fail_count(ip) >= FAIL_LIMIT:
            return message_page("잠시 후 다시 시도해 주세요", "잘못된 로그인 QR 을 너무 많이 열었어요. 선생님께 말씀해 주세요.",
                                link="/login", link_text="이름·비밀번호로 로그인", status=429)
        st = db.q1("SELECT * FROM students WHERE login_token=?", (token,)) if TOKEN_RE.match(token or "") else None
        if not st or st["disabled"]:
            _fail_count(ip, add=True)
            return message_page("로그인 카드를 확인할 수 없어요",
                                "카드가 다시 발급되었거나 올바르지 않은 QR 이에요. 선생님께 새 로그인 카드를 받아 주세요.",
                                link="/login", link_text="이름·비밀번호로 로그인", status=404)
        with db.tx() as c:
            c.execute("UPDATE students SET fail_count=0, last_seen=? WHERE id=?", (time.time(), st["id"]))
        session.pop("sid", None)
        session.permanent = True
        session["sid"] = st["id"]
        session["sv"] = st["session_ver"]
        r = redirect("/map")
        r.headers["Cache-Control"] = "no-store"
        return r

    # ---- 관리자: 명단 양식·미리보기·등록
    @app.route("/api/admin/roster/template.<fmt>")
    @admin_required
    def roster_template(fmt):
        sample = [["김산타", "초3", ""], ["이루돌", "중1", "5823"]]
        if fmt == "xlsx":
            data = xlsx_bytes(TEMPLATE_HEADERS, sample, text_cols=(2,))
            return send_file(io.BytesIO(data), as_attachment=True, download_name="student_roster_template.xlsx",
                             mimetype="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", max_age=0)
        if fmt == "csv":
            return Response(csv_bytes(TEMPLATE_HEADERS, sample), mimetype="text/csv; charset=utf-8",
                            headers={"Content-Disposition": "attachment; filename=student_roster_template.csv"})
        return err("양식 형식은 xlsx 또는 csv 입니다.", 404)

    @app.route("/api/admin/roster/preview", methods=["POST"])
    @admin_required
    def roster_preview():
        f = request.files.get("file")
        if not f:
            return err("파일을 선택해 주세요.")
        data = f.read(MAX_FILE_BYTES + 1)
        try:
            rows = table_to_rows(read_table(data, f.filename or ""))
        except RosterError as e:
            return err(str(e))
        if not rows:
            return err("파일에 학생이 없습니다. 양식의 이름·학년 칸을 채워 주세요.")
        checked = validate(rows)
        return ok(rows=checked, summary=summary(checked))

    @app.route("/api/admin/roster/validate", methods=["POST"])
    @admin_required
    def roster_validate():
        rows = body().get("rows")
        if not isinstance(rows, list) or not rows:
            return err("검사할 명단이 없습니다.")
        if len(rows) > MAX_ROWS:
            return err(f"한 번에 {MAX_ROWS}명까지 올릴 수 있습니다.")
        checked = validate(rows)
        return ok(rows=checked, summary=summary(checked))

    @app.route("/api/admin/roster/register", methods=["POST"])
    @admin_required
    def roster_register():
        rows = body().get("rows")
        if not isinstance(rows, list) or not rows:
            return err("등록할 명단이 없습니다.")
        if len(rows) > MAX_ROWS:
            return err(f"한 번에 {MAX_ROWS}명까지 올릴 수 있습니다.")
        out = register_rows(rows)
        rid = store_result(out)
        counts = {"registered": sum(1 for r in out if r["status"] == "registered"),
                  "skipped": sum(1 for r in out if r["status"] == "skip"),
                  "errors": sum(1 for r in out if r["status"] == "error")}
        public = [{k: r.get(k) for k in ("row", "name", "grade", "status", "message", "id")} for r in out]   # 비밀번호는 응답에 넣지 않음
        return ok(result_id=rid, counts=counts, rows=public, can_download=remote_is_local(),
                  message=f"등록 {counts['registered']}명 / 건너뜀 {counts['skipped']}명 / 오류 {counts['errors']}명")

    @app.route("/api/admin/roster/result/<rid>.<fmt>")
    @admin_required
    def roster_result(rid, fmt):
        if not remote_is_local():
            return err(local_only_msg(), 403)
        rows = result_rows(rid)
        if rows is None:
            return err("결과 파일이 만료되었습니다(1시간 보관). 학생 비밀번호는 학생 관리에서 확인하세요.", 404)
        data = [[r["name"], r["grade"], r.get("pin") or "", STATUS_LABEL.get(r["status"], r["status"]), r.get("message", "")] for r in rows]
        db.log_admin("roster_result_download", rid)
        if fmt == "xlsx":
            return send_file(io.BytesIO(xlsx_bytes(RESULT_HEADERS, data, text_cols=(2,))), as_attachment=True,
                             download_name="student_roster_result.xlsx",
                             mimetype="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", max_age=0)
        if fmt == "csv":
            return Response(csv_bytes(RESULT_HEADERS, data), mimetype="text/csv; charset=utf-8",
                            headers={"Content-Disposition": "attachment; filename=student_roster_result.csv",
                                     "Cache-Control": "no-store"})
        return err("형식은 xlsx 또는 csv 입니다.", 404)

    # ---- 관리자: 로그인 카드
    @app.route("/api/admin/students/<int:sid>/login_card/reissue", methods=["POST"])
    @admin_required
    def login_card_reissue(sid):
        s = db.q1("SELECT id, name FROM students WHERE id=?", (sid,))
        if not s:
            return err("학생을 찾을 수 없습니다.", 404)
        with db.tx() as c:   # 새 토큰 + 이전 카드로 로그인된 기기도 로그아웃
            c.execute("UPDATE students SET login_token=?, session_ver=session_ver+1 WHERE id=?", (new_token(), sid))
            db.log_admin("login_card_reissue", f"{sid}:{s['name']}", c)
        return ok(message=f"'{s['name']}' 학생의 로그인 카드를 다시 발급했습니다. 예전 카드의 로그인 QR 은 더 이상 쓸 수 없고, "
                          "이 학생은 모든 기기에서 로그아웃됩니다. 새 카드를 인쇄해 주세요.")

    @app.route("/admin/print/login_cards")
    def print_login_cards():
        if not is_admin():
            return redirect("/admin")
        if not remote_is_local():
            return Response(f"<meta charset=utf-8><p style='font:16px sans-serif;padding:20px'>{html.escape(local_only_msg())}</p>",
                            mimetype="text/html", status=403)
        raw = request.args.get("ids") or ""
        if raw == "all" or request.args.get("all") == "1":
            rows = db.q("SELECT id FROM students WHERE disabled=0 ORDER BY grade, name")
            ids = [r["id"] for r in rows]
        else:
            ids = [int(x) for x in raw.split(",") if x.strip().isdigit()][:2000]
        with db.tx() as c:
            for i in ids:
                ensure_token(i, c)
        students = []
        if ids:
            got = {r["id"]: r for r in db.q(f"SELECT * FROM students WHERE id IN ({','.join('?' * len(ids))})", ids)}
            students = [got[i] for i in ids if i in got]
        db.log_admin("print_login_cards", str(len(students)))
        resp = Response(login_cards_html(students), mimetype="text/html")
        resp.headers["Cache-Control"] = "no-store"
        return resp

    @app.route("/api/admin/roster/status")
    @admin_required
    def roster_status():
        return ok(login_qr_enabled=bool(db.get_setting("login_qr_enabled", True)),
                  allow_signup=bool(db.get_setting("allow_signup", True)),
                  can_print_cards=remote_is_local(), has_wifi=bool(wifi_qr_text()))
