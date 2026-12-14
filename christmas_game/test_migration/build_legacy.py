"""1단계: Python(legacy) 서버로 '실제 행사를 치른 데이터 폴더'를 만든다 — 정상 HTTP API 만 사용.

출발점은 mig_lib.make_old_data_dir() 의 v3.1 무렵 데이터 폴더(예전 스키마)다. Python 이 처음 켜질 때 시작 백업 → 열 추가 →
단계 v6 옮기기(예전 '고등학생'·'성인' → 학년 확인 필요) → 데이터 교체 v3.3(GAME10 → 루돌프의 종소리, 비밀 방 보관·기록 유지)을 한다.
그 뒤 관리자·학생 휴대폰 흉내(HTTP)로: 관리자 비밀번호, 운영 설정(모드·단계·학년대·도움말 번역·Wi-Fi·행사 정보), 학생 ~32명,
게임 플레이(별·코인·완료, 한 단계 쉽게/어렵게), 선생님 지급·취소, 현실 대결, 상품(PNG/WebP 사진), 교환(대기·승인·거절·수령·취소),
협찬사·등급·슬롯·로고(PNG 투명/JPG/WebP), 주최·학원 로고, 홍보 이력, 태그(require_token, 새 카드), 숨은 보물, 전체 공지, 도움 요청,
등록 도우미(tag_setup) 확인, 로그인 카드 토큰, 행사 종료 → 최종 순위 확정 → 시상 공개 일부.
"""
import json
import os
import time
import uuid

import mig_lib as m

ADMIN_PW = "산타선생님-2026!"
GAMES_DIR = os.path.join(m.LEGACY, "games")

# 회원가입으로 들어오는 학생(이름, 학년, PIN)
SIGNUP = [
    ("김하늘", "초1", "1111"), ("이바다", "초1", "2580"), ("박솔잎", "초2", "0007"), ("최은별", "초3", "3141"),
    ("정다온", "초3", "2718"), ("강시우", "초4", "1004"), ("조하린", "초4", "9090"), ("윤도윤", "초5", "8282"),
    ("장서연", "초5", "4321"), ("임지호", "초6", "6060"), ("한유나", "초6", "7777"), ("오준서", "중1", "12345678"),
    ("서지안", "중1", "5050"), ("신민준", "중2", "2468"), ("권예린", "중2", "1357"), ("황태양", "중3", "9876"),
    ("안소율", "고1", "1029"), ("송이준", "고2", "5683"), ("전하은", "고3", "0420"), ("홍길동", "고3", "8888"),
]
# 명단 일괄 등록(빈 PIN = 자동 발급)
ROSTER = [("배수아", "초2", "4545"), ("남궁민", "초5", ""), ("류채원", "중3", "3030"), ("문가온", "고1", ""),
          ("양다인", "초6", "6161"), ("구본호", "중1", ""), ("노은서", "고2", "2323"), ("하준우", "초4", "")]


def _manifest(module):
    return json.load(open(os.path.join(GAMES_DIR, module, "manifest.json"), encoding="utf-8"))


def _resolve(spec, settings, default=None):
    if spec is None:
        return default
    if isinstance(spec, (int, float)):
        return float(spec)
    if isinstance(spec, dict) and "setting" in spec:
        base = settings.get(spec["setting"])
        return default if base is None else float(base) * float(spec.get("times", 1)) + float(spec.get("plus", 0))
    return default


def plan_result(module, settings, stars):
    """(결과, 필요한 진행 시간 초). 별 목표에 맞는 점수 + 검증 규칙(최소 시간·점수 속도·최대 점수)을 지키는 시간."""
    man = _manifest(module)
    rules = man.get("validation") or {}
    min_d = _resolve(rules.get("min_duration_sec"), settings, 0) or 0
    max_d = _resolve(rules.get("max_duration_sec"), settings, None)
    max_s = _resolve(rules.get("max_score"), settings, None)
    rate = _resolve(rules.get("max_score_per_sec"), settings, None)
    score = int(settings.get(f"star{stars}", 0)) if stars else max(0, int(settings.get("star1", 10)) // 3)
    if max_s is not None:
        score = min(score, int(max_s))
    need = min_d
    if rate:
        need = max(need, (score - 1) / rate)
    need += 1.2
    if max_d is not None and need > max_d:
        raise RuntimeError(f"{module}: 별 {stars} 목표가 제한 시간 안에 불가능")
    res = {"score": score}
    for k, spec in (man.get("result_schema") or {}).items():
        if k != "score":
            res[k] = int(spec.get("min", 0))
    return res, need


class Builder:
    def __init__(self, base, data_dir, report):
        self.base = base
        self.data_dir = data_dir
        self.r = report
        self.facts = {"admin_password": ADMIN_PW, "pins": {}, "grades": {}}
        self.adm = None
        self.students = {}   # 이름 → Client

    # ------------------------------------------------ 관리자·설정
    def admin_setup(self):
        anon = m.Client(self.base)
        anon.jpost("/api/admin/setup", {"password": ADMIN_PW})
        self.adm = m.admin_login(self.base, ADMIN_PW)

    def settings(self):
        a = self.adm
        a.jpost("/api/admin/settings", {
            "mode": "tour", "wifi_ssid": "산타학원_5G", "wifi_password": "jingle-bells#2026", "wifi_security": "WPA",
            "wifi_hidden": False, "host_ip_override": "192.168.10.5", "ranking_size": 15, "all_complete_bonus": 40,
            "allow_level_shift": True, "level_down_coin_pct": 70, "level_up_coin_pct": 120, "crowd_free_max": 1,
            "crowd_busy_min": 4, "duel_max_bet": 30})
        lv = a.jget("/api/admin/levels")["levels"]
        names = {"lv1": "새싹반(초1~2)", "lv2": "꿈나무반", "lv3": "초등 고학년", "lv4": "중등 A", "lv5": "중등 B·고1", "lv6": "고등 도전반"}
        for x in lv:
            x["name"] = names[x["key"]]
        # 고1 을 lv6 로 옮기기(학년 연결 변경)
        for x in lv:
            if "고1" in x["grades"]:
                x["grades"].remove("고1")
        [x for x in lv if x["key"] == "lv6"][0]["grades"].insert(0, "고1")
        a.jpost("/api/admin/levels", {"levels": lv})
        a.jpost("/api/admin/rank_groups", {"board_mode": a.jget("/api/admin/rank_groups")["board_modes"][-1]["key"], "groups": [
            {"key": "low", "name": "새싹 리그", "grades": ["초1", "초2", "초3"]},
            {"key": "mid", "name": "별빛 리그", "grades": ["초4", "초5", "초6"]},
            {"key": "teen", "name": "은하 리그", "grades": ["중1", "중2", "중3", "고1", "고2", "고3"]}]})
        ht = a.jget("/api/admin/help_texts")
        items = ht["items"]
        keys = [x["key"] for x in items][:3]
        self.facts["help_keys"] = keys
        payload = {k: {"ru": f"Помощь {i + 1}: подойди к учителю", "zh": f"帮助 {i + 1}：请找老师"} for i, k in enumerate(keys)}
        payload[keys[0]]["ko"] = "선생님께 손을 들어 알려 주세요"
        d = a.jpost("/api/admin/help_texts", {"items": payload})
        assert sum(1 for x in d["items"] if x["custom"]) == 3, d
        a.jpost("/api/admin/promo/settings", {
            "event_name": "크리스마스 마법 대모험 2026", "host_text": "산타학원 학부모회", "organizer_text": "북극 교육재단",
            "academy_name": "산타학원", "academy_text": "겨울방학 특강 모집 중 ☃", "recruit_text": "협찬 문의: 데스크",
            "celebrate_text": "모두 수고했어요!", "promo_default_mode": "academy", "promo_links_enabled": False})
        a.upload("/api/admin/promo/settings/logo/host", "host.png", m.img_bytes("PNG", 320, 120, (200, 30, 30), alpha=90), "image/png")
        a.upload("/api/admin/promo/settings/logo/academy", "academy.jpg", m.img_bytes("JPEG", 400, 160, (30, 60, 200)), "image/jpeg")
        a.jpost("/api/admin/activities", {"activities": a.jget("/api/admin/activities")["activities"] + [
            {"id": "r_snowball", "name": "눈싸움 과녁 맞히기", "coins": 20, "stars": 1, "ready_sec": 5, "play_sec": 45}]})
        a.jpost("/api/admin/final/certificate", {k: v for k, v in {
            "cert_title": "크리스마스 마법 대모험 상장", "cert_issuer": "산타학원장"}.items()}, expect_ok=False)

    # ------------------------------------------------ 협찬·상품
    def promo_and_products(self):
        a = self.adm
        tiers = a.jget("/api/admin/promo")["tiers"]
        a.jpost("/api/admin/promo/tiers", {"tiers": [{"id": tiers[0]["id"], "name": "골드 협찬"}, {"id": tiers[1]["id"], "name": "실버 협찬"},
                                                     {"id": tiers[2]["id"], "name": "상품 협찬", "archived": True}, {"name": "브론즈 협찬"}]})
        tiers = a.jget("/api/admin/promo")["tiers"]
        tid = {t["name"]: t["id"] for t in tiers}
        slots = [s["key"] for s in a.jget("/api/admin/promo")["slots"]]
        sp = [
            ("눈사람 문구점", "골드 협찬", ["map_banner", "ranking_board", "shop_top"], ("PNG", 600, 200, (240, 240, 255), 0), "logo_rgba.png", "image/png"),
            ("루돌프 제과", "실버 협찬", ["game_result", "all_clear"], ("JPEG", 500, 300, (180, 90, 40), None), "logo.jpg", "image/jpeg"),
            ("북극곰 서점", "브론즈 협찬", ["auth_footer", "map_banner"], ("WEBP", 480, 160, (20, 160, 120), 200), "logo.webp", "image/webp"),
            ("썰매 태권도", "실버 협찬", ["print_card", "net_test"], ("PNG", 300, 300, (90, 20, 120), None), "logo_sq.png", "image/png"),
        ]
        ids = []
        for i, (name, tier, sl, img, fn, mime) in enumerate(sp):
            sid = a.jpost("/api/admin/promo/sponsors", {
                "name": name, "tier_id": tid[tier], "slots": [s for s in sl if s in slots], "active": True, "show_name": i != 1,
                "alt_text": f"{name} 로고", "short_text": f"{name}과 함께하는 크리스마스", "long_text": f"{name}이(가) 이번 행사를 응원합니다.\n고맙습니다!",
                "memo": "계약 12/1", "website": "https://example.com/" + str(i) if i == 0 else ""})["id"]
            fmt, w, h, col, alpha = img
            a.upload(f"/api/admin/promo/sponsors/{sid}/logo", fn, m.img_bytes(fmt, w, h, col, alpha=alpha), mime)
            ids.append(sid)
        # 기간 지정 협찬(아직 노출 전), 보관 협찬, 복제
        a.jpost(f"/api/admin/promo/sponsors/{ids[3]}", {"start_at": 1893456000.0, "end_at": 1893542400.0})
        dup = a.jpost(f"/api/admin/promo/sponsors/{ids[2]}/duplicate")["id"]
        a.jpost(f"/api/admin/promo/sponsors/{dup}", {"archived": True})
        a.jpost("/api/admin/promo/sponsors/order", {"ids": [ids[1], ids[0], ids[2], ids[3]]})
        a.jpost("/api/admin/promo/slots/map_banner", {"max_items": 4, "per_page": 2, "rotate_sec": 7})
        a.jpost("/api/admin/promo/slots/net_test", {"enabled": False})
        self.facts["sponsor_ids"] = ids
        # 상품(PNG·WebP 사진, 협찬 연결)
        prods = [("반짝 머리띠", 30, 10, 2, ("PNG", 800, 600, (250, 200, 210), 255), "p1.png", "image/png", ids[0]),
                 ("초코 선물상자", 50, 6, 1, ("WEBP", 640, 640, (120, 70, 30), None), "p2.webp", "image/webp", ids[1]),
                 ("눈꽃 스티커", 10, 40, 3, ("PNG", 500, 500, (200, 230, 255), None), "p3.png", "image/png", None),
                 ("산타 인형", 120, 2, 1, ("WEBP", 900, 700, (220, 20, 20), 180), "p4.webp", "image/webp", None),
                 ("연필 세트", 20, 0, 1, None, None, None, None)]
        for i, (name, price, stock, lim, img, fn, mime, spid) in enumerate(prods):
            fields = {"name": name, "price": str(price), "stock": str(stock), "per_student_limit": str(lim), "description": f"{name} 설명",
                      "sort_order": str(i * 10), "active": "1"}
            if spid:
                fields.update(sponsor_id=str(spid), show_sponsor="1")
            if img:
                fmt, w, h, col, alpha = img
                r = a.s.post(self.base + "/api/admin/products", files={"file": (fn, m.img_bytes(fmt, w, h, col, alpha=alpha), mime)},
                             data=fields, headers={"X-CG": "1"})
            else:
                r = a.s.post(self.base + "/api/admin/products", json={k: v for k, v in fields.items()}, headers={"X-CG": "1"})
            assert r.json()["ok"], r.text
        self.facts["products"] = {p["name"]: p["id"] for p in a.jget("/api/admin/products")["products"]}
        a.jpost(f"/api/admin/products/{self.facts['products']['연필 세트']}", {"active": False})

    # ------------------------------------------------ 학생
    def students_join(self):
        for name, grade, pin in SIGNUP:
            c = m.Client(self.base)
            c.jpost("/api/signup", {"name": name, "grade": grade, "pin": pin})
            self.students[name] = c
            self.facts["pins"][name] = pin
            self.facts["grades"][name] = grade
        res = self.adm.jpost("/api/admin/roster/register", {"rows": [{"name": n, "grade": g, "pin": p} for n, g, p in ROSTER]})
        assert res["counts"]["registered"] == len(ROSTER), res
        ids = {s["name"]: s["id"] for s in self.adm.jget("/api/admin/students")["students"]}
        for n, g, p in ROSTER:
            if not p:   # 자동 발급 PIN: 서버 컴퓨터(localhost)에서 PIN 확인
                p = self.adm.jget(f"/api/admin/students/{ids[n]}/pin")["pin"]
            self.facts["pins"][n] = p
            self.facts["grades"][n] = g
            c, r = m.student_login(self.base, n, p)
            assert r.json()["ok"], r.text
            self.students[n] = c
        for n, g, p, *_ in m.OLD_STUDENTS:   # v3.1 무렵 학생(학년 확인 필요 2명 포함)
            self.facts["pins"][n] = p
            self.facts["grades"][n] = g
            c, r = m.student_login(self.base, n, p)
            assert r.json()["ok"], r.text
            self.students[n] = c
        self.facts["student_ids"] = {s["name"]: s["id"] for s in self.adm.jget("/api/admin/students")["students"]}
        # 학년 확인: 한 명은 관리자가 확인(고3), 다른 한 명(문성인)은 그대로 grade_check 유지
        self.adm.jpost(f"/api/admin/students/{self.facts['student_ids']['한옛고딩']}", {"grade": "고3"})
        self.facts["grades"]["한옛고딩"] = "고3"
        # 비활성 학생 1명, PIN 재설정 1명
        self.adm.jpost(f"/api/admin/students/{self.facts['student_ids']['홍길동']}", {"pin": "4040"})
        self.facts["pins"]["홍길동"] = "4040"
        c, r = m.student_login(self.base, "홍길동", "4040")
        assert r.json()["ok"]
        self.students["홍길동"] = c
        self.students["이바다"].jpost("/api/me/help_lang", {"lang": "ru"})
        self.students["박솔잎"].jpost("/api/me/help_lang", {"lang": "zh"})

    # ------------------------------------------------ 태그·플레이
    def tags(self):
        a = self.adm
        tags = {t["code"]: t for t in a.jget("/api/admin/tags")["tags"]}
        # require_token 태그 (NFC 에 ?k=토큰 이 기록된 카드)
        a.jpost("/api/admin/tags/GAME03", {"require_token": True, "location": "3층 과학실", "hint": "책장 옆"})
        a.jpost("/api/admin/tags", {"code": "GAME11", "name": "선물 받기(2층)", "kind": "GAME", "game_id": "g_catch_gifts", "location": "2층 로비"})
        a.jpost("/api/admin/tags/GAME11", {"require_token": True})
        a.jpost("/api/admin/tags", {"code": "REAL02", "name": "눈싸움 과녁", "kind": "REAL", "game_id": "r_snowball"})
        cards = a.jpost("/api/admin/tags/new", {"count": 3})["cards"]
        self.facts["new_cards"] = [c["code"] for c in cards]
        a.jpost(f"/api/admin/tags/{cards[0]['code']}", {"kind": "GAME", "game_id": "g_spot_diff"})
        a.jpost("/api/admin/tags/GAME09", {"active": False})
        tags = {t["code"]: t for t in a.jget("/api/admin/tags")["tags"]}
        self.facts["tag_tokens"] = {c: tags[c]["token"] for c in ("GAME03", "GAME11")}
        # 숨은 보물
        a.jpost("/api/admin/treasures", {"code": "GIFT01", "name": "황금 종", "location": "도서관", "emoji": "🔔", "found_msg": "황금 종을 찾았어!",
                                         "bonus_coins": 15, "first_come": 0, "hint": "책 사이", "show_hint": True})
        a.jpost("/api/admin/treasures", {"code": "GIFT02", "name": "은빛 별", "location": "식당", "emoji": "⭐", "bonus_coins": 25, "first_come": 3})
        a.jpost("/api/admin/treasures", {"code": cards[1]["code"], "name": "숨은 양말", "emoji": "🧦", "bonus_coins": 5})
        a.jpost("/api/admin/treasures/settings", {"in_ranking": True})

    def play_rounds(self):
        """학생마다 태그를 찍고(투어 모드) 게임을 한다. 한 학생은 한 번에 한 판이므로 '라운드'로 나눠 동시에 진행."""
        names = list(self.students)
        games = {g["id"]: g for g in self.adm.jget("/api/admin/games")["games"]}
        tag_of = {"g_catch_gifts": "GAME01", "g_memory_cards": "GAME02", "g_snow_maze": "GAME03", "g_spot_diff": "GAME05",
                  "g_santa_run": "GAME06", "g_typing_magic": "GAME07", "g_code_breaker": "GAME08", "g10-bell-memory": "GAME10"}
        rounds = [["g_catch_gifts", "g_santa_run"], ["g_memory_cards", "g_snow_maze"], ["g_spot_diff", "g_code_breaker"],
                  ["g_typing_magic", "g10-bell-memory"], ["g_catch_gifts", "g_snow_maze"]]
        n_games = 0
        for ri, rgames in enumerate(rounds):
            pending = []
            for si, name in enumerate(names):
                if name in ("서중삼",) or (si + ri) % 5 == 4:      # 쉬는 학생(기록 다양하게)
                    continue
                gid = rgames[(si + ri) % len(rgames)]
                c = self.students[name]
                code = tag_of[gid]
                k = self.facts["tag_tokens"].get(code)
                r = c.get(f"/t/{code}" + (f"?k={k}" if k else ""))
                assert r.status_code == 302 and "/play/" in r.headers.get("Location", ""), (name, code, r.status_code, r.text[:200])
                shift = [0, 0, -1, 1, 0][(si * 3 + ri) % 5]
                s = c.jpost("/api/session/start", {"game_id": gid, "shift": shift})
                stars = [3, 2, 1, 3, 0, 2][(si + 2 * ri) % 6]
                res, need = plan_result(games[gid]["module"], s["settings"], stars)
                pending.append((c, s, res, need, name, gid))
            if not pending:
                continue
            wait = max(p[3] for p in pending)
            m.log(f"    라운드 {ri + 1}: {len(pending)}판, {wait:.1f}초 대기")
            # 일시정지/재개 1건(paused_total 기록)
            pc, ps = pending[0][0], pending[0][1]
            pc.jpost("/api/session/pause", {"session_id": ps["session_id"]})
            time.sleep(0.6)
            pc.jpost("/api/session/resume", {"session_id": ps["session_id"]})
            time.sleep(wait + 0.6)
            for c, s, res, need, name, gid in pending:
                d = c.jpost("/api/session/submit", {"session_id": s["session_id"], "submit_key": s["submit_key"], "result": res})
                n_games += 1
        # 거절(검증 실패) 1건, 포기 1건
        c = self.students["김하늘"]
        c.get("/t/GAME01")
        s = c.jpost("/api/session/start", {"game_id": "g_catch_gifts"})
        c.jpost("/api/session/submit", {"session_id": s["session_id"], "submit_key": s["submit_key"], "result": {"score": 99999}}, expect_ok=False)
        s = c.jpost("/api/session/start", {"game_id": "g_catch_gifts"})
        c.jpost("/api/session/abandon", {"session_id": s["session_id"]})
        self.facts["games_played"] = n_games

    def treasure_and_misc(self):
        for i, name in enumerate(["최은별", "정다온", "강시우", "조하린", "오준서"]):
            c = self.students[name]
            r = c.get("/t/GIFT02")
            assert r.status_code in (200, 302), r.status_code
            if i < 2:
                c.get("/t/GIFT01")
                c.get("/treasure/GIFT01")
        # 선생님 지급(현실 게임) + 취소 1건
        ids = self.facts["student_ids"]
        a = self.adm
        a.jpost("/api/admin/awards", {"student_ids": [ids["김하늘"], ids["이바다"], ids["안소율"]], "coins": 20, "stars": 1,
                                      "activity": "엉덩이 상자 공 털기", "memo": "1등", "request_key": uuid.uuid4().hex})
        r = a.jpost("/api/admin/awards", {"student_ids": [ids["송이준"]], "coins": 15, "stars": 0, "activity": "눈싸움 과녁 맞히기",
                                          "request_key": uuid.uuid4().hex})
        hist = a.jget("/api/admin/awards")["history"]
        a.jpost(f"/api/admin/awards/{hist[0]['id']}/cancel", expect_ok=False)
        a.jpost("/api/admin/awards", {"student_ids": [ids["전하은"]], "coins": 10, "stars": 0, "activity": "청소 도우미",
                                      "request_key": uuid.uuid4().hex})
        # 현실 대결(선생님 판정)
        try:
            d = a.jpost("/api/admin/duels", {"a_id": ids["윤도윤"], "b_id": ids["장서연"], "bet": 10, "mode": "real",
                                             "request_key": uuid.uuid4().hex})
            did = d.get("id") or d.get("duel", {}).get("id") or a.jget("/api/admin/duels")["duels"][0]["id"]
            a.jpost(f"/api/admin/duels/{did}/settle", {"winner": "a", "a_score": 31, "b_score": 27})
        except m.ApiError as e:
            m.log(f"    (현실 대결 생략: {e})")
        # 학생 알림 확인
        self.students["김하늘"].jpost("/api/notifications/seen", {"award_ids": [h["id"] for h in a.jget("/api/admin/awards")["history"]]})

    def shop(self):
        p = self.facts["products"]
        a = self.adm
        orders = [("김하늘", "눈꽃 스티커", 2), ("이바다", "반짝 머리띠", 1), ("최은별", "초코 선물상자", 1), ("정다온", "눈꽃 스티커", 1),
                  ("강시우", "반짝 머리띠", 1), ("안소율", "눈꽃 스티커", 1), ("송이준", "반짝 머리띠", 1), ("전하은", "눈꽃 스티커", 3),
                  ("오준서", "초코 선물상자", 1), ("한옛고딩", "반짝 머리띠", 1), ("윤도윤", "눈꽃 스티커", 1), ("조하린", "눈꽃 스티커", 1)]
        made = []
        for name, prod, qty in orders:
            d = self.students[name].jpost("/api/shop/order", {"product_id": p[prod], "qty": qty}, expect_ok=False)
            if d.get("ok"):
                made.append(name)
        self.facts["orders_made"] = made
        lst = a.jget("/api/admin/orders?status=pending")["orders"]
        by = {o["student"]: o["id"] for o in lst}
        # 학생 취소 1건
        if "조하린" in by:
            mine = self.students["조하린"].jget("/api/shop")
            self.students["조하린"].jpost("/api/shop/cancel", {"order_id": by["조하린"]})
        # 일괄 승인(1건씩 shop.approve) / 개별 승인 / 거절
        batch = [by[n] for n in ("김하늘", "이바다", "최은별", "정다온", "안소율") if n in by]
        a.jpost("/api/admin/order_batch/preview", {"ids": batch})
        a.jpost("/api/admin/order_batch/approve", {"ids": batch})
        for n in ("송이준", "전하은", "한옛고딩"):
            if n in by:
                a.jpost(f"/api/admin/orders/{by[n]}/approve")
        if "강시우" in by:
            a.jpost(f"/api/admin/orders/{by['강시우']}/reject", {"reason": "재고 확인 필요"})
        if "오준서" in by:
            a.jpost("/api/admin/order_batch/reject", {"ids": [by["오준서"]], "reason": "선물 소진"})
        # 수령: 번호로 2건, 주문 번호로 1건
        appr = a.jget("/api/admin/orders?status=approved")["orders"]
        self.facts["pickup_codes"] = {o["student"]: o["pickup_code"] for o in appr}
        for o in appr[:2]:
            look = a.jget(f"/api/admin/pickup/lookup?code={o['pickup_code']}")
            a.jpost("/api/admin/pickup/complete", {"code": o["pickup_code"]})
        if len(appr) > 2:
            a.jpost(f"/api/admin/orders/{appr[2]['id']}/deliver")
        for n in ("김하늘", "이바다"):
            self.students[n].jget("/api/shop/mygifts")

    def notices(self):
        a = self.adm
        a.jpost("/api/admin/announce", {"text": "3시에 강당에서 시상식이 있어요!", "target": "all", "duration": 0, "important": True})
        x = a.jpost("/api/admin/announce", {"text": "2층 화장실 공사 중", "target": "all", "duration": 300})
        lst = a.jget("/api/admin/announce")
        a.jpost("/api/admin/announce/quick", {"texts": ["간식 시간!", "잠시 모여 주세요", "곧 마감합니다"]})
        a.jpost("/api/admin/announce/clear", {"id": (x.get("announcement") or x.get("item") or {}).get("id") or 0}, expect_ok=False)
        for n, reason, screen in (("윤초이", "tag", "map"), ("임지호", "game", "intro"), ("한유나", "gift", "shop")):
            self.students[n].jpost("/api/help_request", {"reason": reason, "screen": screen})
        reqs = a.jget("/api/admin/helpreq")
        open_ = reqs.get("open") or []
        if open_:
            a.jpost(f"/api/admin/helpreq/{open_[0]['id']}", {"action": "going"})
            a.jpost(f"/api/admin/helpreq/{open_[0]['id']}", {"action": "resolve"})
        if len(open_) > 1:
            a.jpost(f"/api/admin/helpreq/{open_[1]['id']}", {"action": "going"})

    def tag_setup(self):
        a = self.adm
        st = a.jpost("/api/admin/tag_setup/new")
        url = st["token"]["url"]
        token = url.rsplit("/", 1)[1]
        a.jpost("/api/admin/tag_setup/presets", {"presets": ["1층 현관", "2층 복도", "3층 과학실", "도서관"]})
        h = m.Client(self.base)   # 등록 도우미 휴대폰
        r = h.get("/setup/" + token)
        assert r.status_code == 302, r.status_code
        h.jget("/api/setup/state")
        for code in ("GAME02", "GAME05", "JOIN"):
            h.jpost("/api/setup/expect", {"code": code})
            r = h.get("/t/" + code)
            assert r.status_code == 302 and "scan=" in r.headers["Location"], (code, r.status_code)
            h.jpost("/api/setup/confirm_scan", {"code": code})
            h.jpost("/api/setup/save", {"code": code, "location": "1층 현관" if code == "JOIN" else "2층 복도"})
        h.jpost("/api/setup/end")
        # 관리자 휴대폰으로 찍어 확인
        self.adm.get("/t/GAME06")
        self.adm.get("/t/SHOP")

    def login_cards(self):
        ids = self.facts["student_ids"]
        for n in ("배수아", "남궁민", "류채원", "김하늘", "황태양", "문성인"):
            self.adm.jpost(f"/api/admin/students/{ids[n]}/login_card/reissue")
        r = self.adm.get("/admin/print/login_cards")
        assert r.status_code == 200
        # 한 명은 재발급 두 번(예전 카드 무효)
        self.adm.jpost(f"/api/admin/students/{ids['김하늘']}/login_card/reissue")

    def end_event(self):
        a = self.adm
        a.jpost("/api/admin/event", {"action": "grace", "grace_sec": 0})
        a.jpost("/api/admin/event", {"action": "close_shop"})
        a.jpost("/api/admin/event", {"action": "end"})
        fin = a.jget("/api/admin/final")
        assert fin["final"], fin
        a.jpost("/api/admin/final/recalc")
        for _ in range(3):
            a.jpost("/api/admin/awards/next")
        # 행사 종료 후에도 선물 수령은 계속
        appr = a.jget("/api/admin/orders?status=approved")["orders"]
        if appr:
            a.jpost("/api/admin/pickup/complete", {"code": appr[0]["pickup_code"]})

    def run(self):
        steps = [("관리자 비밀번호", self.admin_setup), ("운영 설정", self.settings), ("협찬·상품", self.promo_and_products),
                 ("학생 가입·명단 등록", self.students_join), ("태그·보물", self.tags), ("게임 플레이", self.play_rounds),
                 ("보물·지급·대결", self.treasure_and_misc), ("교환·수령", self.shop), ("공지·도움 요청", self.notices),
                 ("등록 도우미", self.tag_setup), ("로그인 카드", self.login_cards), ("행사 종료·최종 순위·시상", self.end_event)]
        for name, fn in steps:
            t = time.time()
            fn()
            m.log(f"  · {name} ({time.time() - t:.1f}s)")
        return self.facts
