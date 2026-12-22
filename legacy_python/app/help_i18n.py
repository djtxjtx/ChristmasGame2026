"""도움말 번역(한국어 기본 + 러시아어·중국어 간체).

- 메뉴·버튼·게임 내용은 번역하지 않는다. 도움말(핵심 안내 문구, 그림 설명 카드의 작은 번역 줄, 듣기)만 번역한다.
- 핵심 도움말 기본값: app/seed/help_texts.json. 관리자가 고친 값은 settings["help_texts"] = {key: {ko, ru, zh}} 로
  저장되고 기본값 위에 덮어쓴다. 번역이 비어 있으면 항상 한국어로 보여 준다(빈 화면 금지).
- 학생의 도움말 언어: 기기(localStorage) + 로그인 학생은 students.help_lang.
- 모든 문구는 일반 텍스트로 정리하고, 화면에서는 textContent 로만 출력한다.
"""
import json
import os
import threading

from flask import jsonify, redirect

from . import db

LANGS = ("ko", "ru", "zh")
TRANS_LANGS = ("ru", "zh")
LANG_NAMES = {"ko": "한국어", "ru": "Русский", "zh": "中文"}
TEXT_MAX = 200
SETTING_KEY = "help_texts"
SEED_FILE = os.path.join(os.path.dirname(__file__), "seed", "help_texts.json")

_seed_cache = {"mtime": None, "items": []}
_seed_lock = threading.Lock()


def clean_text(s, limit=TEXT_MAX):
    """제어 문자 제거·한 줄 정리. (정리된 글, 잘렸는지)"""
    s = "".join(ch if ch >= " " else " " for ch in str(s or "")).strip()
    s = " ".join(s.split())
    return s[:limit], len(s) > limit


def norm_lang(v):
    v = str(v or "").strip().lower()
    if v in ("zh-cn", "zh_cn", "zh-hans", "cn"):
        v = "zh"
    if v in ("ru-ru",):
        v = "ru"
    return v if v in LANGS else None


def seed_items():
    """기본 도움말 목록(seed JSON). 파일이 바뀌면 다시 읽는다."""
    with _seed_lock:
        try:
            mt = os.path.getmtime(SEED_FILE)
        except OSError:
            return []
        if mt != _seed_cache["mtime"]:
            try:
                with open(SEED_FILE, encoding="utf-8") as f:
                    data = json.load(f)
                items = []
                for it in data.get("items") or []:
                    key = str(it.get("key") or "").strip()
                    if not key:
                        continue
                    row = {"key": key, "icon": clean_text(it.get("icon"), 8)[0], "label": clean_text(it.get("label"), 60)[0],
                           "ui": bool(it.get("ui")),   # ui=True: 도움말 창 고정 문구(제목·닫기 등), 목록에는 안 나옴
                           # v4.1.10 선물 상점 끔: shop_only = 상점 켬일 때만, noshop_for = 상점 끔일 때 그 키 대신 보임
                           "shop_only": bool(it.get("shop_only")), "noshop_for": str(it.get("noshop_for") or "")}
                    for lg in LANGS:
                        row[lg] = clean_text(it.get(lg))[0]
                    # v4.8.3 인터넷 사이트 방식에서 대신 쓰는 기본 문구("학원 Wi-Fi 필수" 안내를 뺀 것)
                    row["cloud"] = {k: clean_text(v, 60 if k == "label" else TEXT_MAX)[0] for k, v in (it.get("cloud") or {}).items()
                                    if k == "label" or k in LANGS}
                    items.append(row)
                _seed_cache["items"] = items
                _seed_cache["mtime"] = mt
            except (OSError, ValueError):
                return []
        from . import cloud
        out = [dict(x) for x in _seed_cache["items"]]
        for x in out:
            alt = x.pop("cloud")
            if cloud.is_cloud():
                x.update(alt)
        return out


def overrides():
    v = db.get_setting(SETTING_KEY, {}) or {}
    return v if isinstance(v, dict) else {}


def merged_items():
    """기본값 + 관리자 수정값. 각 항목: key, icon, label, ko, ru, zh, default{ko,ru,zh}, custom."""
    over = overrides()
    out = []
    for it in seed_items():
        o = over.get(it["key"]) if isinstance(over.get(it["key"]), dict) else {}
        row = dict(it)
        row["default"] = {lg: it[lg] for lg in LANGS}
        custom = False
        for lg in LANGS:
            if lg in o and o[lg] is not None:
                row[lg] = clean_text(o[lg])[0]
                custom = custom or row[lg] != it[lg]
        if not row["ko"]:
            row["ko"] = it["ko"]          # 한국어는 절대 비지 않게
        row["custom"] = custom
        out.append(row)
    return out


def _for_shop_state(items):
    """v4.1.10: 상점 켬/끔에 맞는 도움말만(데이터: seed 의 shop_only·noshop_for). 키는 그대로 두고 내용만 바꾼다."""
    from . import shopflag
    if shopflag.enabled():
        return [x for x in items if not x.get("noshop_for")]
    alt = {x["noshop_for"]: x for x in items if x.get("noshop_for")}
    out = []
    for x in items:
        if x.get("shop_only") or x.get("noshop_for"):
            continue
        a = alt.get(x["key"])
        if a:
            x = dict(a, key=x["key"])
        out.append(x)
    return out


def resolve(lang, keys=None):
    """학생 화면용: (언어, 도움말 항목 목록, 도움말 창 고정 문구 dict). 번역이 없으면 한국어(fallback=True)."""
    lang = norm_lang(lang) or "ko"
    want = None
    if keys:
        want = [k for k in keys if k]
    allitems = _for_shop_state(merged_items())
    items = [x for x in allitems if not x["ui"]]
    if want is not None:
        by = {x["key"]: x for x in items}
        items = [by[k] for k in want if k in by]

    def one(it):
        t = it.get(lang) or ""
        return {"key": it["key"], "icon": it["icon"], "ko": it["ko"], "text": t if t else it["ko"],
                "lang": lang if t else "ko", "fallback": lang != "ko" and not t}
    ui = {x["key"]: one(x) for x in allitems if x["ui"]}
    return lang, [one(x) for x in items], ui


def clean_admin_input(data):
    """관리자 입력 {key: {ko, ru, zh}} → (저장할 override dict, 오류 목록). 기본값과 같은 값은 저장하지 않는다."""
    errs = []
    if not isinstance(data, dict):
        return None, ["형식이 올바르지 않습니다"]
    seed = {x["key"]: x for x in seed_items()}
    cur = overrides()
    out = {k: dict(v) for k, v in cur.items() if k in seed and isinstance(v, dict)}
    for key, vals in data.items():
        if key not in seed:
            errs.append(f"알 수 없는 도움말 항목: {key}")
            continue
        if not isinstance(vals, dict):
            errs.append(f"{seed[key]['label']}: 형식이 올바르지 않습니다")
            continue
        row = {}
        for lg in LANGS:
            if lg not in vals:
                continue
            t, cut = clean_text(vals[lg])
            if cut:
                errs.append(f"{seed[key]['label']} ({LANG_NAMES[lg]}): {TEXT_MAX}자 이내로 써 주세요")
                continue
            if lg == "ko" and not t:
                errs.append(f"{seed[key]['label']}: 한국어 문구는 비울 수 없습니다")
                continue
            if t != seed[key][lg]:
                row[lg] = t
        merged = dict(out.get(key, {}))
        for lg in LANGS:
            if lg in vals:
                merged.pop(lg, None)
        merged.update(row)
        if merged:
            out[key] = merged
        else:
            out.pop(key, None)
    return out, errs


def student_lang(st):
    try:
        return norm_lang(st["help_lang"]) if st is not None and "help_lang" in st.keys() else None
    except (KeyError, IndexError):
        return None


# ---------------------------------------------------------------- 라우트

def register(app, helpers):
    page, err, body = helpers["page"], helpers["err"], helpers["body"]
    current_student, student_required, admin_required = helpers["current_student"], helpers["student_required"], helpers["admin_required"]

    @app.route("/me")
    def me_page():
        if not current_student():
            return redirect("/login?next=/me")
        return page("me.html")

    @app.route("/api/help")
    def api_help():
        from flask import request
        keys = [k.strip() for k in (request.args.get("keys") or "").split(",") if k.strip()] or None
        lang, items, ui = resolve(request.args.get("lang"), keys)
        resp = jsonify({"ok": True, "lang": lang, "langs": [{"code": c, "name": LANG_NAMES[c]} for c in LANGS], "items": items, "ui": ui})
        resp.headers["Cache-Control"] = "no-store"
        return resp

    @app.route("/api/me/help_lang", methods=["GET"])
    @student_required
    def api_me_help_lang_get(st):
        return jsonify({"ok": True, "help_lang": student_lang(st)})

    @app.route("/api/me/help_lang", methods=["POST"])
    @student_required
    def api_me_help_lang_set(st):
        lang = norm_lang(body().get("lang"))
        if not lang:
            return err("지원하지 않는 언어예요.")
        with db.tx() as c:
            c.execute("UPDATE students SET help_lang=? WHERE id=?", (lang, st["id"]))
        return jsonify({"ok": True, "help_lang": lang})

    @app.route("/api/admin/help_texts")
    @admin_required
    def api_admin_help_get():
        return jsonify({"ok": True, "items": merged_items(), "max": TEXT_MAX,
                        "langs": [{"code": c, "name": LANG_NAMES[c]} for c in LANGS],
                        "review_note": "러시아어·중국어 번역은 원어민 교사 검수 필요"})

    @app.route("/api/admin/help_texts", methods=["POST"])
    @admin_required
    def api_admin_help_set():
        b = body()
        if b.get("reset"):
            key = b.get("key")
            cur = overrides()
            if key:
                cur.pop(key, None)
            else:
                cur = {}
            with db.tx() as c:
                db.set_setting(SETTING_KEY, cur, c)
                db.log_admin("help_texts_reset", key or "all", c)
            return jsonify({"ok": True, "message": "기본 번역으로 되돌렸습니다.", "items": merged_items()})
        out, errs = clean_admin_input(b.get("items"))
        if errs:
            return err(" / ".join(errs[:5]))
        with db.tx() as c:
            db.set_setting(SETTING_KEY, out, c)
            db.log_admin("help_texts", ",".join(sorted((b.get("items") or {}).keys()))[:200], c)
        return jsonify({"ok": True, "message": "도움말 번역을 저장했습니다.", "items": merged_items()})
