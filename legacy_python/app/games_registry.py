"""미니게임 모듈 레지스트리.

- games/<모듈>/manifest.json 을 읽어 사용 가능한 모듈 목록을 만든다(폴더를 추가하면 자동 인식).
- 게임 목록·이름·보상·태그 연결은 DB(games 테이블)에 있고, 이 파일은 특정 게임을 알지 못한다.
- 결과 검증은 각 모듈 manifest 의 validation/result_schema 규칙으로 한다. 규칙이 없으면 활성화 불가.
"""
import hashlib
import json
import math
import os
import re
import threading

from . import config, levels

_cache = {"sig": None, "mods": {}}
_lock = threading.Lock()
MODULE_RE = re.compile(r"^[A-Za-z0-9_\-]{1,40}$")
REQUIRED_VALIDATION = ("max_score", "min_duration_sec", "max_duration_sec", "max_score_per_sec")


def module_dirs():
    dirs = [config.GAMES_DIR]
    extra = os.path.join(config.data_dir(), config.EXTRA_GAMES_DIRNAME)
    if os.path.isdir(extra):
        dirs.append(extra)
    return dirs


def _signature():
    parts = []
    for base in module_dirs():
        try:
            for name in sorted(os.listdir(base)):
                mf = os.path.join(base, name, "manifest.json")
                if os.path.isfile(mf):
                    parts.append(f"{mf}:{os.path.getmtime(mf)}")
        except OSError:
            pass
    return "|".join(parts)


def _dir_version(path):
    h = hashlib.sha1()
    for root, _dirs, files in os.walk(path):
        for f in sorted(files):
            p = os.path.join(root, f)
            try:
                st = os.stat(p)
            except OSError:
                continue
            h.update(f"{os.path.relpath(p, path)}:{st.st_mtime_ns}:{st.st_size}".encode())
    return h.hexdigest()[:10]


def check_manifest(m):
    """모듈 manifest 가 공통 인터페이스 요구를 만족하는지 확인. 문제 목록을 돌려준다."""
    errs = []
    for k in ("module", "title", "entry", "settings_schema", "default_settings", "result_schema"):
        if k not in m:
            errs.append(f"manifest 에 '{k}' 항목이 없습니다")
    rs = m.get("result_schema") or {}
    if "score" not in rs:
        errs.append("result_schema 에 score 가 없습니다")
    v = m.get("validation")
    if not isinstance(v, dict):
        errs.append("결과 검증 규칙(validation)이 없습니다")
    else:
        for k in REQUIRED_VALIDATION:
            if k not in v:
                errs.append(f"결과 검증 규칙에 '{k}' 가 없습니다")
    ss = m.get("settings_schema") or {}
    for k in ("star1", "star2", "star3"):
        if k not in ss:
            errs.append(f"settings_schema 에 별 기준 '{k}' 가 없습니다")
    ds = m.get("default_settings") or {}
    for d in levels.LEVEL_KEYS:
        if d not in ds:
            errs.append(f"default_settings 에 단계 '{d}' 가 없습니다")
    if m.get("orientation", "portrait") not in ("portrait", "landscape"):
        errs.append("orientation 은 portrait 또는 landscape 여야 합니다")
    return errs


def load_modules(force=False):
    with _lock:
        sig = _signature()
        if not force and sig == _cache["sig"]:
            return _cache["mods"]
        mods = {}
        for base in module_dirs():
            try:
                names = sorted(os.listdir(base))
            except OSError:
                continue
            for name in names:
                path = os.path.join(base, name)
                mf = os.path.join(path, "manifest.json")
                if not (MODULE_RE.match(name) and os.path.isfile(mf)) or name in mods:
                    continue
                try:
                    with open(mf, encoding="utf-8") as f:
                        man = json.load(f)
                    errs = check_manifest(man)
                    if man.get("module") != name:
                        errs.append("manifest 의 module 값이 폴더 이름과 다릅니다")
                    if not os.path.isfile(os.path.join(path, man.get("entry", "game.js"))):
                        errs.append("entry 스크립트 파일이 없습니다")
                except (OSError, ValueError) as e:
                    man, errs = {"module": name, "title": name}, [f"manifest.json 을 읽을 수 없습니다: {e}"]
                mods[name] = {
                    "name": name,
                    "path": path,
                    "manifest": man,
                    "errors": errs,
                    "valid": not errs,
                    "version": _dir_version(path),
                }
        _cache["sig"] = sig
        _cache["mods"] = mods
        return mods


def get_module(name):
    return load_modules().get(name)


def module_file(name, relpath):
    mod = get_module(name)
    if not mod:
        return None
    full = os.path.normpath(os.path.join(mod["path"], relpath))
    if not full.startswith(os.path.normpath(mod["path"]) + os.sep):
        return None
    return full if os.path.isfile(full) else None


# ---------------- 설정값 ----------------

def _coerce(spec, value):
    t = spec.get("type", "int")
    try:
        if t == "int":
            v = int(round(float(value)))
        elif t == "float":
            v = float(value)
            if math.isnan(v) or math.isinf(v):
                return None
        elif t == "bool":
            v = bool(value)
            return v
        else:
            v = str(value)[:200]
            return v
    except (TypeError, ValueError):
        return None
    if "min" in spec:
        v = max(spec["min"], v)
    if "max" in spec:
        v = min(spec["max"], v)
    return v


def effective_settings(manifest, saved, difficulty):
    """모듈 기본값 위에 관리자 저장값을 덮어쓰고 스키마 범위로 제한."""
    schema = manifest.get("settings_schema", {})
    base = dict((manifest.get("default_settings") or {}).get(difficulty) or {})
    over = (saved or {}).get(difficulty) or {}
    out = {}
    for key, spec in schema.items():
        val = over.get(key, base.get(key))
        if val is None:
            continue
        cv = _coerce(spec, val)
        if cv is not None:
            out[key] = cv
    return out


def clean_settings_input(manifest, data):
    """관리자 입력(난이도별 dict)을 스키마에 맞게 정리. 오류 메시지 목록 반환."""
    schema = manifest.get("settings_schema", {})
    out, errs = {}, []
    names = levels.level_names()
    for d in levels.LEVEL_KEYS:
        label = names.get(d, d)
        src = (data or {}).get(d) or {}
        o = {}
        for key, spec in schema.items():
            if key not in src or src[key] in ("", None):
                continue
            cv = _coerce(spec, src[key])
            if cv is None:
                errs.append(f"{label} - {spec.get('label', key)} 값이 올바르지 않습니다")
                continue
            o[key] = cv
        merged = effective_settings(manifest, {d: o}, d)
        if all(k in merged for k in ("star1", "star2", "star3")):
            if not (merged["star1"] <= merged["star2"] <= merged["star3"]):
                errs.append(f"{label}: 별 기준 점수는 별1 ≤ 별2 ≤ 별3 이어야 합니다")
        out[d] = o
    return out, errs


# ---------------- 결과 검증 ----------------

def resolve(spec, settings, default=None):
    if spec is None:
        return default
    if isinstance(spec, (int, float)):
        return float(spec)
    if isinstance(spec, dict) and "setting" in spec:
        base = settings.get(spec["setting"])
        if base is None:
            return default
        return float(base) * float(spec.get("times", 1)) + float(spec.get("plus", 0))
    return default


def validate_result(manifest, settings, result, active_sec):
    """(ok, 사유, 정리된 결과) — 서버가 신뢰하는 값은 이 함수를 통과한 값뿐이다."""
    if not isinstance(result, dict):
        return False, "결과 형식이 올바르지 않습니다", None
    schema = manifest.get("result_schema", {})
    clean = {}
    for key, spec in schema.items():
        if key not in result:
            if key == "score":
                return False, "점수가 없습니다", None
            continue
        raw = result[key]
        if isinstance(raw, bool) or not isinstance(raw, (int, float)):
            return False, f"{key} 값 형식 오류", None
        if isinstance(raw, float) and (math.isnan(raw) or math.isinf(raw)):
            return False, f"{key} 값 형식 오류", None
        if "min" in spec and raw < spec["min"]:
            return False, f"{key} 값이 허용 범위보다 작습니다", None
        if "max" in spec and raw > spec["max"]:
            return False, f"{key} 값이 허용 범위를 넘었습니다", None
        clean[key] = int(round(raw)) if spec.get("type", "int") == "int" else float(raw)
    rules = manifest.get("validation") or {}
    score = clean["score"]
    min_d = resolve(rules.get("min_duration_sec"), settings, 0)
    max_d = resolve(rules.get("max_duration_sec"), settings, None)
    max_s = resolve(rules.get("max_score"), settings, None)
    rate = resolve(rules.get("max_score_per_sec"), settings, None)
    if active_sec + 0.5 < (min_d or 0):
        return False, "너무 빨리 끝났습니다(시간 검증 실패)", None
    if max_d is not None and active_sec > max_d:
        return False, "제한 시간을 넘었습니다(시간 검증 실패)", None
    if max_s is not None and score > max_s:
        return False, "최대 점수를 넘었습니다(점수 검증 실패)", None
    if rate is not None and score > rate * max(active_sec, 1.0) + 1:
        return False, "점수 증가 속도가 비정상입니다(점수 검증 실패)", None
    return True, "", clean


def stars_for(score, settings):
    stars = 0
    for i, key in enumerate(("star1", "star2", "star3"), start=1):
        if key in settings and score >= settings[key]:
            stars = i
    return stars


# ---------------- 그림 설명 카드 / 설명 영상 ----------------
GESTURES = ("tap", "drag-x", "swipe", "swipe-up", "swipe-down", "swipe-left", "swipe-right", "drag", "type")
CARD_TEXT_MAX = 14
CARD_TRANS_MAX = 30                      # v3.4 카드 번역(text_ru·text_zh) 글자 수 제한
CARD_TRANS_KEYS = ("text_ru", "text_zh")
VIDEO_EXT = (".mp4", ".webm")


def clean_cards(cards):
    """카드 목록 정리. (정리된 목록, 오류 목록). 2~4장, 문구 14자 이내, 동작은 정해진 값만."""
    errs = []
    if not isinstance(cards, list):
        return [], ["카드 형식이 올바르지 않습니다"]
    out = []
    for i, c in enumerate(cards[:4]):
        if not isinstance(c, dict):
            continue
        icon = "".join(ch for ch in str(c.get("icon") or "") if ch >= " ").strip()[:8]
        text = "".join(ch for ch in str(c.get("text") or "") if ch >= " ").replace("\n", " ").strip()
        g = str(c.get("gesture") or "").strip()
        if not icon or not text:
            errs.append(f"{i + 1}번 카드: 그림과 문구를 모두 넣어 주세요")
            continue
        if len(text) > CARD_TEXT_MAX:
            errs.append(f"{i + 1}번 카드: 문구는 {CARD_TEXT_MAX}자 이내로 써 주세요 ({len(text)}자)")
            text = text[:CARD_TEXT_MAX]
        item = {"icon": icon, "text": text}
        if g:
            if g not in GESTURES:
                errs.append(f"{i + 1}번 카드: 동작 '{g}' 은(는) 지원하지 않습니다")
            else:
                item["gesture"] = g
        if c.get("bad"):
            item["bad"] = True
        # v3.4 도움말 번역 줄(러시아어·중국어, 선택). 비어 있으면 학생 화면은 한국어만 보여 준다.
        for tk in CARD_TRANS_KEYS:
            tv = " ".join("".join(ch if ch >= " " else " " for ch in str(c.get(tk) or "")).split())
            if not tv:
                continue
            if len(tv) > CARD_TRANS_MAX:
                errs.append(f"{i + 1}번 카드: 번역({tk[-2:]})은 {CARD_TRANS_MAX}자 이내로 써 주세요 ({len(tv)}자)")
                tv = tv[:CARD_TRANS_MAX]
            item[tk] = tv
        out.append(item)
    if len(out) < 2:
        errs.append("카드는 2장 이상이어야 합니다")
    return out, errs


def default_cards(manifest):
    cards, _errs = clean_cards(manifest.get("howto_cards") or [])
    if len(cards) >= 2:
        return cards
    # 모듈에 카드가 없으면 기본 2장(아이콘 + 조작 안내 첫 문장)으로 대신한다
    howto = (manifest.get("howto") or "화면을 눌러 게임을 해요").split(".")[0][:CARD_TEXT_MAX]
    return [{"icon": manifest.get("icon_emoji") or "🎄", "gesture": "tap", "text": "화면을 콕 눌러요"},
            {"icon": "⭐", "text": howto or "별을 모아요"}]


def effective_cards(manifest, saved_json):
    if saved_json:
        try:
            cards, errs = clean_cards(json.loads(saved_json))
            if len(cards) >= 2:
                return cards
        except ValueError:
            pass
    return default_cards(manifest)


def howto_video(mod):
    """manifest 의 howto_video(게임 폴더 안 mp4/webm)가 실제로 있으면 상대 경로 반환."""
    v = (mod["manifest"].get("howto_video") or "").strip()
    if not v or not v.lower().endswith(VIDEO_EXT):
        return None
    return v if module_file(mod["name"], v) else None
