"""학년·단계(난이도) 구성 — v3.2: 초1 ~ 고3, 6단계.

- 단계 키(lv1~lv6)는 고정이고, 단계 이름과 '어느 학년이 어느 단계인지'는 관리자가 바꿀 수 있다(settings.levels).
- 게임별 단계 값은 각 게임 manifest 의 default_settings[lv1..lv6] (관리자 수정값은 games.settings_json).
- 한 단계 쉽게/어렵게: lv1 에서 더 쉽게 → lv1 보조 모드, lv6 에서 더 어렵게 → lv6 도전 모드.
  보조 모드: 제한 시간 +30%, 손가락 시범 다시 표시, 힌트·반짝임 켬 / 도전 모드: 제한 시간 −20%, 속도 +15%.
  어떤 설정값이 '시간·속도·간격·도움'인지는 각 게임 manifest 의 settings_schema[키].adjust 로 표시한다.
"""
import json
import time

from . import db

LEVEL_KEYS = ["lv1", "lv2", "lv3", "lv4", "lv5", "lv6"]
GRADE_GROUPS = [
    ("초등", ["초1", "초2", "초3", "초4", "초5", "초6"]),
    ("중등", ["중1", "중2", "중3"]),
    ("고등", ["고1", "고2", "고3"]),
]
ALL_GRADES = [g for _, gs in GRADE_GROUPS for g in gs]
DEFAULT_LEVELS = [
    {"key": "lv1", "name": "초등 1~2학년", "grades": ["초1", "초2"]},
    {"key": "lv2", "name": "초등 3~4학년", "grades": ["초3", "초4"]},
    {"key": "lv3", "name": "초등 5~6학년", "grades": ["초5", "초6"]},
    {"key": "lv4", "name": "중등 1~2학년", "grades": ["중1", "중2"]},
    {"key": "lv5", "name": "중3·고1", "grades": ["중3", "고1"]},
    {"key": "lv6", "name": "고등 2~3학년", "grades": ["고2", "고3"]},
]
# 예전(3단계) 설정 키 → 새 단계 (v3.2 데이터 옮기기)
OLD_KEY_MAP = {"elem_low": "lv1", "elem_high": "lv3", "middle": "lv4"}

ASSIST_TIME = 1.30      # 보조 모드 제한 시간 +30%
CHALLENGE_TIME = 0.80   # 도전 모드 제한 시간 −20%
CHALLENGE_SPEED = 1.15  # 도전 모드 속도 +15%
DEMO_SEC_LV1 = 4.0      # lv1(또는 보조 모드) 손가락 시범 시간
DEMO_SEC = 2.5


def get_levels():
    """관리자 설정(없으면 기본값). 키 순서는 항상 lv1~lv6, 모든 학년은 정확히 한 단계에 속한다."""
    saved = db.get_setting("levels", None)
    if not isinstance(saved, list):
        return [dict(x, grades=list(x["grades"])) for x in DEFAULT_LEVELS]
    by_key = {x.get("key"): x for x in saved if isinstance(x, dict)}
    out = []
    for d in DEFAULT_LEVELS:
        s = by_key.get(d["key"], {})
        name = str(s.get("name") or d["name"]).strip()[:20] or d["name"]
        grades = [g for g in (s.get("grades") if isinstance(s.get("grades"), list) else d["grades"]) if g in ALL_GRADES]
        out.append({"key": d["key"], "name": name, "grades": grades})
    return out


def save_levels(items):
    """관리자 저장: 이름(20자)과 학년 연결. 학년은 한 단계에만 속해야 하고 빠진 학년이 없어야 한다."""
    by_key = {x.get("key"): x for x in items or [] if isinstance(x, dict)}
    seen, out = {}, []
    for d in DEFAULT_LEVELS:
        s = by_key.get(d["key"], {})
        name = "".join(ch for ch in str(s.get("name") or d["name"]) if ch >= " ").strip()[:20] or d["name"]
        grades = [g for g in (s.get("grades") or []) if g in ALL_GRADES]
        for g in grades:
            if g in seen:
                raise ValueError(f"{g} 이(가) '{seen[g]}' 와 '{name}' 두 단계에 들어 있습니다.")
            seen[g] = name
        out.append({"key": d["key"], "name": name, "grades": grades})
    missing = [g for g in ALL_GRADES if g not in seen]
    if missing:
        raise ValueError("어느 단계에도 연결되지 않은 학년이 있습니다: " + ", ".join(missing))
    db.set_setting("levels", out)
    return out


def level_names():
    return {x["key"]: x["name"] for x in get_levels()}


def level_for_grade(grade, grade_check=0):
    if grade_check:
        return "lv6"
    for x in get_levels():
        if grade in x["grades"]:
            return x["key"]
    return "lv6" if grade not in ALL_GRADES else "lv1"


def level_for_student(st):
    keys = st.keys() if hasattr(st, "keys") else []
    return level_for_grade(st["grade"], st["grade_check"] if "grade_check" in keys else 0)


def coin_pct(step):
    if step < 0:
        return int(db.get_setting("level_down_coin_pct", 80) or 0)
    if step > 0:
        return int(db.get_setting("level_up_coin_pct", 100) or 0)
    return 100


def shifted(base, step):
    """(적용 단계, 모드 normal|assist|challenge, 코인 %)."""
    step = -1 if step < 0 else (1 if step > 0 else 0)
    i = LEVEL_KEYS.index(base) if base in LEVEL_KEYS else 0
    mode = "normal"
    j = i + step
    if j < 0:
        j, mode = 0, "assist"
    elif j >= len(LEVEL_KEYS):
        j, mode = len(LEVEL_KEYS) - 1, "challenge"
    return LEVEL_KEYS[j], mode, coin_pct(step)


def _clamp(spec, v):
    if "min" in spec:
        v = max(spec["min"], v)
    if "max" in spec:
        v = min(spec["max"], v)
    return int(round(v)) if spec.get("type", "int") == "int" else round(float(v), 3)


def apply_mode(manifest, settings, mode):
    """보조·도전 모드를 단계 설정값에 적용한다. schema[키].adjust: time | speed | interval | assist."""
    if mode not in ("assist", "challenge"):
        return dict(settings)
    schema = manifest.get("settings_schema", {})
    out = dict(settings)
    for key, spec in schema.items():
        adj = spec.get("adjust")
        if key not in out or not adj:
            continue
        v = out[key]
        if adj == "time":
            out[key] = _clamp(spec, v * (ASSIST_TIME if mode == "assist" else CHALLENGE_TIME))
        elif adj == "speed" and mode == "challenge":
            out[key] = _clamp(spec, v * CHALLENGE_SPEED)
        elif adj == "interval" and mode == "challenge":   # 간격·보이는 시간: 짧아질수록 빠름
            out[key] = _clamp(spec, v / CHALLENGE_SPEED)
        elif adj == "assist" and mode == "assist":
            out[key] = _clamp(spec, spec.get("max", 1))
    return out


def demo_seconds(level, mode):
    return DEMO_SEC_LV1 if (level == "lv1" or mode == "assist") else DEMO_SEC


def migrate_v6():
    """1회 자동 데이터 옮기기(실행 전 DB 백업). 기록·별·코인·랭킹은 건드리지 않는다."""
    if db.get_setting("levels_migrated_v6"):
        return None
    backup = db.backup_db("before_levels_v6")
    changed_games = 0
    flagged = 0
    with db.tx() as c:
        for g in c.execute("SELECT id, settings_json FROM games").fetchall():
            try:
                s = json.loads(g["settings_json"] or "{}")
            except ValueError:
                s = {}
            if not any(k in s for k in OLD_KEY_MAP):
                continue
            new = {k: v for k, v in s.items() if k in LEVEL_KEYS}
            for old, lv in OLD_KEY_MAP.items():
                if s.get(old) and lv not in new:
                    new[lv] = s[old]     # low→lv1, high→lv3, middle→lv4. 빈 단계는 게임 기본값 사용
            c.execute("UPDATE games SET settings_json=? WHERE id=?", (json.dumps(new, ensure_ascii=False), g["id"]))
            changed_games += 1
        for st in c.execute("SELECT id, grade FROM students").fetchall():
            if st["grade"] not in ALL_GRADES:     # 예: 예전 '고등학생'·'성인' → lv6 + 학년 확인 필요
                c.execute("UPDATE students SET grade_check=1 WHERE id=?", (st["id"],))
                flagged += 1
        db.set_setting("levels_migrated_v6", {"at": time.time(), "backup": backup, "games": changed_games, "flagged_students": flagged}, c)
        db.log_admin("migrate_levels_v6", f"games={changed_games} flagged={flagged} backup={backup}", c)
    return {"games": changed_games, "flagged_students": flagged, "backup": backup}
