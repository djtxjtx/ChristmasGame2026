"""처음 실행 시 기본 설정과 초기 구성안을 넣는다. 이미 있는 값은 절대 덮어쓰지 않는다."""
import json
import os
import secrets
import time

from . import config, db, games_registry

DEFAULT_SETTINGS = {
    "port": config.DEFAULT_PORT,
    "host_ip_override": "",
    "mode": "tour",                 # free | tour | ordered
    "qr_enabled": True,
    "tag_token_in_url": False,      # 태그 URL 에 관리용 토큰 추가 (물리 인증 아님)
    "all_complete_bonus": 0,        # 전체 미션 완료 보너스(기본 0 = 지급 안 함)
    "max_pause_sec": 300,           # 한 판에서 허용하는 총 일시정지 시간
    "session_idle_expire_sec": 900,
    "allow_signup": True,           # 현장 회원가입 허용 (끄면 회원가입 카드 → "선생님께 로그인 카드를 받으세요")
    "login_qr_enabled": True,       # v3.5: 로그인 카드의 바로 로그인 QR(/l/<token>) 사용
    "show_ranking_to_students": True,
    "ranking_size": 20,
    # 홍보 기본값 (협찬사 0개가 정상 기본 상태)
    "promo_default_mode": "hidden",   # hidden | academy | recruit | celebrate
    "promo_global_off": False,
    "promo_stats_enabled": True,
    "event_name": "크리스마스 마법 대모험 2026",
    "host_text": "",
    "host_logo_key": None,
    "organizer_text": "",
    "organizer_logo_key": None,
    "academy_name": "",
    "academy_text": "",
    "academy_logo_key": None,
    "recruit_text": "이 자리에서 함께할 협찬사를 기다립니다",
    "celebrate_text": "메리 크리스마스! 즐거운 미션 되세요",
    "promo_links_enabled": False,
    "duel_enabled": True,
    "level_down_coin_pct": 80,   # '한 단계 쉽게'(lv1 보조 모드 포함) 코인 비율(%)
    "level_up_coin_pct": 100,
    "allow_level_shift": True,   # 학생이 게임마다 '한 단계 쉽게/어렵게'를 고를 수 있음    # '한 단계 어렵게'(lv6 도전 모드 포함) 코인 비율(%)
    "duel_max_bet": 50,
    "duel_tap_seconds": 10,
    "wifi_ssid": "",          # 학원(행사) Wi-Fi 이름 — Wi-Fi 자동 연결 QR·안내 인쇄용
    "wifi_password": "",
    "wifi_security": "WPA",   # WPA | WEP | nopass
    "wifi_hidden": False,
    "crowd_free_max": 2,      # 혼잡도: 이 값 이하 = 🟢 여유 (app/crowd.py)
    "crowd_busy_min": 6,      # 혼잡도: 이 값 이상 = 🔴 붐빔, 사이 = 🟡 보통
}

# 현실 게임 기본 활동(처음 한 번만 추가, 이후 관리자가 수정·삭제)
DEFAULT_REAL_GAMES = [
    {"id": "r_box_ball", "name": "엉덩이 상자 공 털기", "coins": 30, "stars": 1, "ready_sec": 5, "play_sec": 60, "tag": "REAL01"},
]

SEED_FILE = os.path.join(os.path.dirname(__file__), "seed", "initial_setup.json")


def ensure_defaults():
    conn = db.connect()
    existing = {r["key"] for r in conn.execute("SELECT key FROM settings")}
    for k, v in DEFAULT_SETTINGS.items():
        if k not in existing:
            db.set_setting(k, v)
    if "real_games_seeded" not in existing:
        acts = db.get_setting("offline_activities", None)
        acts = acts if isinstance(acts, list) else []
        names = {a.get("name") for a in acts}
        for g in DEFAULT_REAL_GAMES:
            if g["name"] not in names:
                acts.append({k: v for k, v in g.items() if k != "tag"})
            conn.execute("INSERT OR IGNORE INTO tags(code,name,kind,game_id,active,token,created_at) VALUES(?,?, 'REAL', ?, 1, ?, ?)",
                         (g["tag"], g["name"], g["id"], secrets.token_urlsafe(6), __import__("time").time()))
        db.set_setting("offline_activities", acts)
        db.set_setting("real_games_seeded", True)
    if "secret_key" not in existing:
        db.set_setting("secret_key", secrets.token_hex(32))


def seed_if_empty():
    with open(SEED_FILE, encoding="utf-8") as f:
        seed = json.load(f)
    now = time.time()
    mods = games_registry.load_modules()
    with db.tx() as c:
        if c.execute("SELECT COUNT(*) FROM promo_slots").fetchone()[0] == 0:
            for i, s in enumerate(seed["promo_slots"]):
                c.execute(
                    "INSERT INTO promo_slots(key,label,enabled,max_items,per_page,rotate_sec,sort_order) VALUES(?,?,?,?,?,?,?)",
                    (s["key"], s["label"], s["enabled"], s["max_items"], s["per_page"], s["rotate_sec"], i),
                )
        if c.execute("SELECT COUNT(*) FROM sponsor_tiers").fetchone()[0] == 0:
            for i, name in enumerate(seed["sponsor_tiers"]):
                c.execute("INSERT INTO sponsor_tiers(name,sort_order) VALUES(?,?)", (name, i))
        if c.execute("SELECT COUNT(*) FROM sponsors").fetchone()[0] == 0 and seed.get("sample_sponsor"):
            s = seed["sample_sponsor"]
            c.execute(
                "INSERT INTO sponsors(name,memo,alt_text,short_text,long_text,slots_json,active,is_sample,created_at,updated_at,tier_id)"
                " VALUES(?,?,?,?,?,?,0,1,?,?,(SELECT id FROM sponsor_tiers ORDER BY sort_order LIMIT 1 OFFSET 1))",
                (s["name"], s["memo"], s["alt_text"], s["short_text"], s["long_text"], json.dumps(s["slots"]), now, now),
            )
        if c.execute("SELECT COUNT(*) FROM games").fetchone()[0] == 0:
            for i, g in enumerate(seed["games"]):
                mod = mods.get(g["module"])
                man = mod["manifest"] if mod else {}
                rewards = man.get("default_rewards", {})
                active = 1 if (g.get("active") and mod and mod["valid"]) else 0
                c.execute(
                    "INSERT INTO games(id,module,name,description,howto,icon_emoji,orientation,coins_by_stars_json,reward_limit,"
                    "min_stars_complete,active,sort_order,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    (
                        g["id"], g["module"], g["name"], man.get("description", ""), man.get("howto", ""),
                        man.get("icon_emoji", "🎄"), man.get("orientation", "portrait"),
                        json.dumps(rewards.get("coins_by_stars", [0, 10, 20, 30])),
                        int(rewards.get("reward_limit", 1)), int(rewards.get("min_stars_complete", 1)),
                        active, (i + 1) * 10, now, now,
                    ),
                )
                if g.get("tag"):
                    c.execute(
                        "INSERT OR IGNORE INTO tags(code,name,kind,game_id,active,token,created_at) VALUES(?,?,?,?,1,?,?)",
                        (g["tag"], g["name"], "GAME", g["id"], secrets.token_urlsafe(6), now),
                    )
            for t in seed["special_tags"]:
                c.execute(
                    "INSERT OR IGNORE INTO tags(code,name,kind,active,token,created_at) VALUES(?,?,?,1,?,?)",
                    (t["code"], t["name"], t["kind"], secrets.token_urlsafe(6), now),
                )


def init_all(backup=True):
    if backup:
        db.backup_db("startup")
    db.init_db()
    fresh = db.q1("SELECT COUNT(*) AS c FROM games")["c"] == 0   # v4.1: 새로 설치(게임 표가 비어 있음) 여부 — 현장 게임 태그 켬/끔
    ensure_defaults()
    seed_if_empty()
    from . import levels
    levels.migrate_v6()
    from . import data_migrations
    data_migrations.run_all()   # app/seed/migrations/*.json (게임 교체 등, 1회씩)
    from . import event_state
    event_state.ensure_defaults()   # 행사 상태(진행 중/종료됨)
    from . import final_results
    final_results.ensure_schema()   # 확정 순위 표(final_snapshots) — 테이블 추가만
    from . import announce, helpreq
    announce.ensure_schema()        # v3.7 전체 공지(announcements) — CREATE IF NOT EXISTS 만
    helpreq.ensure_schema()         # v3.7 도움 요청(help_requests) — CREATE IF NOT EXISTS 만
    from . import treasure
    treasure.ensure_schema()   # v3.7 숨은 보물(treasures·treasure_finds 표, students.treasure_coins 열) — 추가만, 시작 백업 뒤
    from . import tag_setup
    tag_setup.ensure_schema()  # v3.8 등록 도우미(tag_setup_tokens 표, tags.verified_host·verified_by 열) — 추가만, 시작 백업 뒤
    from . import staff
    staff.prepare(fresh)   # v4.6.0: 스키마·데이터 바꾸기 전 1회 자동 백업(before_v460, 이미 설치된 프로그램만)
    from . import stations
    stations.ensure(fresh)
    from . import nfc_staff
    nfc_staff.prepare(fresh)        # v4.6.4: 바꾸기 전 1회 자동 백업(before_v464, 이미 설치된 프로그램만)
    nfc_staff.ensure_schema()       # v4.6.4 NFC 등록 담당: tags·help_requests·staff 열 추가(ADD COLUMN), tag_checks 표 — staff.ensure 보다 먼저
    staff.ensure()         # v4.6.0 담당 선생님 표(CREATE IF NOT EXISTS)·초기 배치 7명(이름 비움)·보상·포인트 이름 설정 기본값·무승부 끄기(1회)
    data_migrations.run_all("after_stations")   # v4.9.1 게임별 포인트 표 등 현장 게임 표가 있어야 하는 데이터 파일(1회씩, 직전 백업)
    from . import student_notices
    student_notices.ensure_schema()   # v4.1.9 학생 알림(student_notices 표) — CREATE IF NOT EXISTS 만
    from . import shopflag
    shopflag.ensure()   # v4.1.10 선물 상점 사용(shop_enabled) 처음 1회 '끔' — 변경 직전 백업, 대기 신청만 취소(데이터 삭제 없음)    # v4.1~v4.1.8 현장 보드게임(stations 등 표 추가 + 초기 구성안·기본값 갱신, 멱등) — 추가만, 시작 백업 뒤
    from . import market
    market.ensure()   # v4.2.0~v4.2.2 산타 마켓 표(CREATE IF NOT EXISTS)·기본 설정·'전달 대기'→'완료' — 바꾸기 전 자동 백업
    from . import coinadj
    coinadj.ensure()   # v4.3.1 관리자 코인 차감: 빠른 사유 목록·되돌리기 시간 기본값(없을 때만)
    from . import easy_admin
    easy_admin.ensure()   # v4.4.0 쉬운 관리 모드 설정 기본값(시작 모드 = 쉬운 모드, 타일, 자주 쓰는 공지, 자동 로그아웃 2시간)
    from . import santa, practice
    santa.ensure()      # v4.5.0 산타 출동 타임(santa_runs 표 CREATE IF NOT EXISTS, 설정 기본값)
    from . import cloud
    cloud.apply_initial_admin_password()   # v4.7.0 인터넷 사이트: 관리자 비밀번호가 없을 때만 비밀 값으로(복원된 DB 는 그대로)
    from . import sponsor_items
    sponsor_items.ensure_schema()   # v4.8.0 협찬 아이템(sponsor_items·student_items 표, 협찬 간판 자리 2곳) — 추가만, practice.ensure 보다 먼저
    from . import teacher_missions
    teacher_missions.ensure()   # v4.10.8 선생님이 확인하는 미션(teacher_missions 표 CREATE IF NOT EXISTS, 처음 미션은 없을 때만)
    from . import errlog
    errlog.ensure_schema()   # v4.8.1 오류 기록(client_errors 표) — CREATE IF NOT EXISTS 만, 학생 기록 표 아님
    practice.ensure()   # v4.5.0 리허설 모드: 기록 표마다 is_practice 열(추가 전 자동 백업) + 연습 표시 트리거 — 맨 마지막(모든 표가 만들어진 뒤)
