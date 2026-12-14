"""협찬·홍보 콘텐츠 관리.

- 협찬사 0개가 정상 기본 상태. 활성 협찬사가 없으면 관리자가 고른 기본 표시 방식(숨김/학원/모집/축하)을 쓴다.
- 이름·로고·문구·등급·주최/주관·학원 로고는 모두 DB + 데이터 폴더 uploads/promo 에 있다(코드에 없음).
- 로고는 PNG/JPG/WebP 만 허용(SVG 거부), 5MB 제한, 원본 보관 + 슬롯용/인쇄용 WebP 변환본 생성(투명 유지, 비율 유지).
- 파일 이름에 내용 해시가 들어가므로 로고를 바꾸면 주소가 바뀌어 학생 브라우저 캐시에 이전 로고가 남지 않는다.
- 통계는 슬롯·협찬사별 집계 수치만 저장(어느 학생이 보았는지는 저장하지 않음).
"""
import csv
import hashlib
import io
import json
import os
import time
import zipfile

from PIL import Image, UnidentifiedImageError

from . import config, db

LIMITS = {"name": 30, "memo": 300, "alt_text": 40, "short_text": 40, "long_text": 200, "website": 200,
          "event_name": 40, "host_text": 60, "organizer_text": 80, "academy_name": 30, "academy_text": 60,
          "recruit_text": 40, "celebrate_text": 40, "tier": 20}
DEFAULT_MODES = {"hidden": "홍보 영역 숨김", "academy": "학원 자체 홍보 표시",
                 "recruit": "협찬사 모집 안내 문구 표시", "celebrate": "행사 축하 문구 표시"}
PROMO_SETTING_KEYS = ["promo_default_mode", "promo_global_off", "promo_stats_enabled", "promo_links_enabled",
                      "event_name", "host_text", "host_logo_key", "organizer_text", "organizer_logo_key",
                      "academy_name", "academy_text", "academy_logo_key", "recruit_text", "celebrate_text"]
ALLOWED_FORMATS = {"PNG": "png", "JPEG": "jpg", "WEBP": "webp"}
VARIANTS = {"s": (480, 192), "p": (1200, 480)}   # s: 화면 슬롯용(2배 해상도), p: 인쇄용


def promo_dir():
    d = os.path.join(config.data_dir(), "uploads", "promo")
    os.makedirs(d, exist_ok=True)
    return d


def clean_text(value, key):
    """일반 텍스트로만 저장(HTML 은 화면에서 textContent 로 출력되어 해석되지 않음). 줄바꿈·제어문자 정리 및 길이 제한."""
    if value is None:
        return ""
    s = str(value).replace("\r", "")
    if key not in ("long_text", "memo"):
        s = s.replace("\n", " ")
    s = "".join(ch for ch in s if ch == "\n" or ch >= " ")
    return s.strip()[: LIMITS.get(key, 200)]


class UploadError(Exception):
    pass


def process_image(data, filename="", folder=None, variants=VARIANTS):
    """이미지 검증·저장. (key, width, height) 반환."""
    if len(data) > config.MAX_UPLOAD_BYTES:
        raise UploadError("파일이 너무 큽니다. 5MB 이하 파일만 올릴 수 있습니다.")
    if not data:
        raise UploadError("빈 파일입니다.")
    head = data[:512].lstrip().lower()
    if filename.lower().endswith((".svg", ".svgz")) or head.startswith(b"<svg") or head.startswith(b"<?xml") or b"<svg" in head:
        raise UploadError("SVG 파일은 보안상 올릴 수 없습니다. PNG, JPG, WebP 파일을 사용해 주세요.")
    try:
        im = Image.open(io.BytesIO(data))
        im.verify()
        im = Image.open(io.BytesIO(data))
        fmt = im.format
        im.load()
    except (UnidentifiedImageError, OSError, SyntaxError, ValueError):
        raise UploadError("이미지 파일을 읽을 수 없습니다. PNG, JPG, WebP 파일만 올릴 수 있습니다.")
    if fmt not in ALLOWED_FORMATS:
        raise UploadError("PNG, JPG, WebP 형식만 올릴 수 있습니다.")
    if im.width * im.height > 40_000_000:
        raise UploadError("이미지 해상도가 너무 큽니다.")
    folder = folder or promo_dir()
    key = hashlib.sha256(data).hexdigest()[:20]
    orig = os.path.join(folder, f"{key}_orig.{ALLOWED_FORMATS[fmt]}")
    if not os.path.exists(orig):
        with open(orig, "wb") as f:
            f.write(data)
    if im.mode not in ("RGB", "RGBA"):
        im = im.convert("RGBA" if ("transparency" in im.info or im.mode in ("LA", "P", "PA")) else "RGB")
    for name, box in variants.items():
        out = os.path.join(folder, f"{key}_{name}.webp")
        if os.path.exists(out):
            continue
        v = im.copy()
        v.thumbnail(box, Image.LANCZOS)   # 비율 유지, 늘리거나 자르지 않음
        v.save(out, "WEBP", quality=88, method=4)
    return key, im.width, im.height


def logo_url(key, variant="s"):
    if not key:
        return None
    if not os.path.exists(os.path.join(promo_dir(), f"{key}_{variant}.webp")):
        return None
    return f"/media/promo/{key}_{variant}.webp?v={key[:8]}"


def logo_files(key):
    if not key:
        return []
    d = promo_dir()
    return [f for f in os.listdir(d) if f.startswith(key + "_")]


# ---------------- 표시 해석 ----------------

def _visible_now(sp, now):
    if not sp["active"] or sp["archived"]:
        return False
    if sp["start_at"] and now < sp["start_at"]:
        return False
    if sp["end_at"] and now > sp["end_at"]:
        return False
    return True


def visible_sponsors(now=None):
    now = now or time.time()
    rows = db.q(
        "SELECT s.*, t.name AS tier_name, COALESCE(t.sort_order, 999) AS tier_order FROM sponsors s "
        "LEFT JOIN sponsor_tiers t ON t.id=s.tier_id ORDER BY tier_order, s.sort_order, s.id"
    )
    return [r for r in rows if _visible_now(r, now)]


def _fallback_items(mode, st, variant):
    if mode == "academy":
        name = st.get("academy_name") or ""
        text = st.get("academy_text") or ""
        logo = logo_url(st.get("academy_logo_key"), variant)
        if not (name or text or logo):
            return []
        return [{"id": 0, "name": name, "show_name": bool(name), "text": text, "logo": logo, "alt": name}]
    if mode == "recruit":
        t = st.get("recruit_text") or ""
        return [{"id": 0, "name": "", "show_name": False, "text": t, "logo": None, "alt": ""}] if t else []
    if mode == "celebrate":
        t = st.get("celebrate_text") or ""
        name = st.get("event_name") or ""
        if not (t or name):
            return []
        return [{"id": 0, "name": name, "show_name": bool(name), "text": t, "logo": None, "alt": ""}]
    return []


def resolve_slots(keys, variant="s", count_stats=True, preview_state=None):
    """슬롯별 표시 내용. preview_state 를 주면 저장 전 미리보기용."""
    st = db.all_settings()
    now = time.time()
    slots = {r["key"]: r for r in db.q("SELECT * FROM promo_slots")}
    sponsors = visible_sponsors(now)
    out = {}
    stats = []
    for key in keys:
        slot = slots.get(key)
        if not slot or not slot["enabled"] or st.get("promo_global_off"):
            out[key] = {"mode": "hidden"}
            continue
        items = []
        for sp in sponsors:
            try:
                sl = json.loads(sp["slots_json"] or "[]")
            except ValueError:
                sl = []
            if key not in sl:
                continue
            items.append({
                "id": sp["id"], "name": sp["name"], "show_name": bool(sp["show_name"]) or not sp["logo_key"],
                "text": sp["short_text"], "logo": logo_url(sp["logo_key"], variant), "alt": sp["alt_text"] or sp["name"],
                "tier": sp["tier_name"] or "",
            })
            if len(items) >= max(1, slot["max_items"]):
                break
        mode = "sponsors"
        if not items:
            mode = st.get("promo_default_mode", "hidden")
            items = _fallback_items(mode, st, variant)
            if not items:
                out[key] = {"mode": "hidden"}
                continue
        out[key] = {"mode": mode, "items": items, "rotate_sec": slot["rotate_sec"], "per_page": slot["per_page"],
                    "label": "협찬" if mode == "sponsors" else ""}
        if count_stats and st.get("promo_stats_enabled", True):
            shown = items[: max(1, slot["per_page"])]
            stats.extend((key, it["id"]) for it in shown)
    if stats:
        day = time.strftime("%Y-%m-%d")
        with db.tx() as c:
            for slot_key, sid in stats:
                c.execute(
                    "INSERT INTO promo_stats(day,slot,sponsor_id,count) VALUES(?,?,?,1) "
                    "ON CONFLICT(day,slot,sponsor_id) DO UPDATE SET count=count+1",
                    (day, slot_key, sid),
                )
    return out


def event_info(variant="s"):
    st = db.all_settings()
    return {
        "event_name": st.get("event_name", ""),
        "host_text": st.get("host_text", ""),
        "host_logo": logo_url(st.get("host_logo_key"), variant),
        "organizer_text": st.get("organizer_text", ""),
        "organizer_logo": logo_url(st.get("organizer_logo_key"), variant),
        "academy_name": st.get("academy_name", ""),
        "academy_text": st.get("academy_text", ""),
        "academy_logo": logo_url(st.get("academy_logo_key"), variant),
    }


# ---------------- 이력 / 되돌리기 ----------------

def snapshot():
    st = db.all_settings()
    return {
        "version": 1,
        "settings": {k: st.get(k) for k in PROMO_SETTING_KEYS},
        "tiers": [dict(r) for r in db.q("SELECT * FROM sponsor_tiers ORDER BY sort_order")],
        "slots": [dict(r) for r in db.q("SELECT * FROM promo_slots ORDER BY sort_order")],
        "sponsors": [dict(r) for r in db.q("SELECT * FROM sponsors ORDER BY id")],
        "product_links": [dict(r) for r in db.q("SELECT id, sponsor_id, show_sponsor FROM products")],
    }


def record_history(summary):
    with db.tx() as c:
        c.execute("INSERT INTO promo_history(at,summary,snapshot_json) VALUES(?,?,?)",
                  (time.time(), summary[:200], json.dumps(snapshot(), ensure_ascii=False)))
        # 이력은 최근 200개만 유지
        c.execute("DELETE FROM promo_history WHERE id NOT IN (SELECT id FROM promo_history ORDER BY id DESC LIMIT 200)")


SPONSOR_COLS = ["name", "memo", "logo_key", "logo_w", "logo_h", "alt_text", "short_text", "long_text", "show_name",
                "tier_id", "slots_json", "sort_order", "active", "archived", "start_at", "end_at", "website", "is_sample"]


def apply_snapshot(snap, mode="restore"):
    """restore: 같은 id 는 그대로 되돌리고, 스냅샷 이후 생긴 협찬사는 보관 처리(삭제하지 않음).
    import: 기존 협찬사는 보관 처리하고 가져온 협찬사를 새로 추가."""
    now = time.time()
    with db.tx() as c:
        for k, v in (snap.get("settings") or {}).items():
            if k in PROMO_SETTING_KEYS:
                db.set_setting(k, v, c)
        tier_map = {}
        for t in snap.get("tiers") or []:
            row = c.execute("SELECT id FROM sponsor_tiers WHERE name=?", (t["name"],)).fetchone()
            if row:
                c.execute("UPDATE sponsor_tiers SET sort_order=?, archived=? WHERE id=?", (t["sort_order"], t.get("archived", 0), row["id"]))
                tier_map[t["id"]] = row["id"]
            else:
                cur = c.execute("INSERT INTO sponsor_tiers(name,sort_order,archived) VALUES(?,?,?)", (t["name"], t["sort_order"], t.get("archived", 0)))
                tier_map[t["id"]] = cur.lastrowid
        for s in snap.get("slots") or []:
            c.execute("UPDATE promo_slots SET enabled=?, max_items=?, per_page=?, rotate_sec=? WHERE key=?",
                      (s["enabled"], s["max_items"], s["per_page"], s["rotate_sec"], s["key"]))
        snap_ids = {s["id"] for s in snap.get("sponsors") or []}
        id_map = {}
        if mode == "import":
            c.execute("UPDATE sponsors SET active=0, archived=1, updated_at=? WHERE archived=0", (now,))
        for s in snap.get("sponsors") or []:
            vals = {k: s.get(k) for k in SPONSOR_COLS}
            vals["tier_id"] = tier_map.get(s.get("tier_id"), None)
            exists = c.execute("SELECT id FROM sponsors WHERE id=?", (s["id"],)).fetchone() if mode == "restore" else None
            if exists:
                sets = ",".join(f"{k}=?" for k in SPONSOR_COLS)
                c.execute(f"UPDATE sponsors SET {sets}, updated_at=? WHERE id=?", [vals[k] for k in SPONSOR_COLS] + [now, s["id"]])
                id_map[s["id"]] = s["id"]
            else:
                cols = ",".join(SPONSOR_COLS)
                cur = c.execute(f"INSERT INTO sponsors({cols},created_at,updated_at) VALUES({','.join('?' * len(SPONSOR_COLS))},?,?)",
                                [vals[k] for k in SPONSOR_COLS] + [now, now])
                id_map[s["id"]] = cur.lastrowid
        if mode == "restore":
            if snap_ids:
                c.execute(f"UPDATE sponsors SET active=0, archived=1, updated_at=? WHERE id NOT IN ({','.join('?' * len(snap_ids))})",
                          [now] + list(snap_ids))
            else:
                c.execute("UPDATE sponsors SET active=0, archived=1, updated_at=?", (now,))
            for pl in snap.get("product_links") or []:
                c.execute("UPDATE products SET sponsor_id=?, show_sponsor=? WHERE id=?", (pl["sponsor_id"], pl["show_sponsor"], pl["id"]))
    return id_map


# ---------------- 내보내기 / 가져오기 ----------------

def export_zip():
    snap = snapshot()
    keys = {s["logo_key"] for s in snap["sponsors"] if s.get("logo_key")}
    for k in ("host_logo_key", "organizer_logo_key", "academy_logo_key"):
        if snap["settings"].get(k):
            keys.add(snap["settings"][k])
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("promo_settings.json", json.dumps(snap, ensure_ascii=False, indent=2))
        z.writestr("README.txt", "크리스마스 미션 게임 협찬·홍보 설정 내보내기 파일입니다. 관리자 화면 > 협찬·홍보 관리 > 가져오기 로 적용하세요.\n")
        for k in keys:
            for f in logo_files(k):
                if "_orig." in f:
                    z.write(os.path.join(promo_dir(), f), "logos/" + f)
    return buf.getvalue()


def import_zip(data):
    if len(data) > 60 * 1024 * 1024:
        raise UploadError("가져오기 파일이 너무 큽니다.")
    try:
        z = zipfile.ZipFile(io.BytesIO(data))
    except zipfile.BadZipFile:
        raise UploadError("zip 파일이 아닙니다.")
    with z:
        if "promo_settings.json" not in z.namelist():
            raise UploadError("promo_settings.json 이 없는 파일입니다.")
        snap = json.loads(z.read("promo_settings.json").decode("utf-8"))
        # 로고는 원본을 다시 검증·변환한다(외부 파일을 그대로 신뢰하지 않음). 키는 내용 해시라 동일하게 재현된다.
        for name in z.namelist():
            if not name.startswith("logos/") or name.endswith("/"):
                continue
            info = z.getinfo(name)
            if info.file_size > config.MAX_UPLOAD_BYTES:
                continue
            process_image(z.read(name), os.path.basename(name))
    for s in snap.get("sponsors") or []:
        for k in ("name", "memo", "alt_text", "short_text", "long_text", "website"):
            s[k] = clean_text(s.get(k), k)
        if s.get("logo_key") and not logo_url(s["logo_key"]):
            s["logo_key"] = None
    for k in list((snap.get("settings") or {}).keys()):
        if k.endswith("_logo_key") and snap["settings"][k] and not logo_url(snap["settings"][k]):
            snap["settings"][k] = None
        elif k in LIMITS:
            snap["settings"][k] = clean_text(snap["settings"][k], k)
    snap.pop("product_links", None)  # 상품 연결은 컴퓨터마다 상품 id 가 달라 가져오지 않는다
    record_history("가져오기 전 자동 저장")
    apply_snapshot(snap, mode="import")
    record_history("홍보 설정 가져오기")
    return len(snap.get("sponsors") or [])


def stats_csv():
    names = {r["id"]: r["name"] for r in db.q("SELECT id,name FROM sponsors")}
    labels = {r["key"]: r["label"] for r in db.q("SELECT key,label FROM promo_slots")}
    out = io.StringIO()
    w = csv.writer(out)
    w.writerow(["날짜", "노출 위치", "협찬사", "노출(제공) 횟수"])
    for r in db.q("SELECT * FROM promo_stats ORDER BY day, slot, sponsor_id"):
        w.writerow([r["day"], labels.get(r["slot"], r["slot"]),
                    names.get(r["sponsor_id"], "기본 표시(학원/모집/축하)") if r["sponsor_id"] else "기본 표시(학원/모집/축하)",
                    r["count"]])
    return "﻿" + out.getvalue()   # Excel 에서 한글이 깨지지 않도록 BOM
