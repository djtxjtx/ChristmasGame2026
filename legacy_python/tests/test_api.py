"""핵심 규칙 테스트: 회원가입, NFC 라우팅, 모드, 결과 검증·중복 방지, 상점 승인, 게임 교체, 홍보 관리."""
import io
import json
import os
import shutil

from PIL import Image

from conftest import admin_client

SAMPLE = "g_sample"   # 샘플(템플릿) 게임: 기본 비활성


def signup(app, name="김산타", grade="초3", pin="1234"):
    c = app.test_client()
    r = c.post("/api/signup", json={"name": name, "grade": grade, "pin": pin})
    assert r.get_json()["ok"], r.get_json()
    return c


def enable_sample(adm, mode="free"):
    adm.post("/api/admin/settings", json={"mode": mode})
    r = adm.post(f"/api/admin/games/{SAMPLE}/state", json={"active": True, "confirm": True})
    assert r.get_json()["ok"], r.get_json()


def play_once(c, clock, score=12, wait=20, gid=SAMPLE):
    s = c.post("/api/session/start", json={"game_id": gid}).get_json()
    assert s["ok"], s
    clock.advance(wait)
    r = c.post("/api/session/submit", json={"session_id": s["session_id"], "submit_key": s["submit_key"],
                                             "result": {"score": score, "taps": score}})
    return s, r


def png_bytes(w=300, h=100, mode="RGBA"):
    buf = io.BytesIO()
    Image.new(mode, (w, h), (200, 30, 30, 128) if mode == "RGBA" else (200, 30, 30)).save(buf, "PNG")
    return buf.getvalue()


# ---------------------------------------------------------------- 회원가입·로그인
def test_signup_rules(client):
    bad = [{"name": "A", "grade": "초3", "pin": "1234"}, {"name": "김", "grade": "초3", "pin": "1234"},
           {"name": "김산타", "grade": "초3", "pin": "12"}, {"name": "김산타", "grade": "성인", "pin": "1234"}, {"name": "김산타", "grade": "유치", "pin": "1234"},
           {"name": "김산타abc", "grade": "초3", "pin": "1234"}, {"name": "김산타", "grade": "초3", "pin": "12ab"}]
    for b in bad:
        assert not client.post("/api/signup", json=b).get_json()["ok"]
    assert client.post("/api/signup", json={"name": "김산타", "grade": "초3", "pin": "1234"}).get_json()["ok"]
    assert client.post("/api/signup", json={"name": "김산타", "grade": "초4", "pin": "9999"}).status_code == 409


def test_login_and_device_change_keeps_data(env):
    app, clock = env
    adm = admin_client(app)
    enable_sample(adm)
    c = signup(app)
    play_once(c, clock)
    phone2 = app.test_client()
    assert phone2.post("/api/login", json={"name": "김산타", "pin": "0000"}).status_code == 401
    assert phone2.post("/api/login", json={"name": "김산타", "pin": "1234"}).get_json()["ok"]
    me = phone2.get("/api/me/status").get_json()["me"]
    assert me["coins_earned"] > 0


def test_pin_view_only_localhost(env):
    app, _ = env
    adm = admin_client(app)
    signup(app)
    sid = adm.get("/api/admin/students").get_json()["students"][0]["id"]
    assert adm.get(f"/api/admin/students/{sid}/pin").get_json()["pin"] == "1234"
    adm.environ_base["REMOTE_ADDR"] = "192.168.0.50"
    assert adm.get(f"/api/admin/students/{sid}/pin").status_code == 403
    assert adm.post(f"/api/admin/students/{sid}", json={"pin": "5678"}).get_json()["ok"]


# ---------------------------------------------------------------- NFC 태그 라우팅
def test_tag_routing(env):
    app, _ = env
    adm = admin_client(app)
    enable_sample(adm, mode="tour")
    adm.post("/api/admin/tags", json={"code": "GAME77", "name": "테스트", "kind": "GAME", "game_id": SAMPLE})
    anon = app.test_client()
    r = anon.get("/t/GAME77")
    assert r.status_code == 302 and "/login?next=/t/GAME77" in r.headers["Location"]
    assert anon.get("/t/NOPE").status_code == 404
    assert anon.get("/t/JOIN").headers["Location"].endswith("/join")
    c = signup(app)
    # 투어 모드: 태그 방문 전에는 시작 불가
    assert c.post("/api/session/start", json={"game_id": SAMPLE}).status_code == 403
    r = c.get("/t/GAME77")
    assert r.headers["Location"].endswith("/play/" + SAMPLE)
    assert c.post("/api/session/start", json={"game_id": SAMPLE}).get_json()["ok"]
    # 비활성 태그 → 한국어 안내
    adm.post("/api/admin/tags/GAME77", json={"active": False})
    assert "현재 운영하지 않는 미션입니다" in c.get("/t/GAME77").get_data(as_text=True)
    tag = [t for t in adm.get("/api/admin/tags").get_json()["tags"] if t["code"] == "GAME77"][0]
    assert tag["access_count"] == 2 and tag["url"].endswith("/t/GAME77")


def test_tag_relink_without_rewrite(env):
    """같은 태그에 다른 게임 연결 → 태그 URL 은 그대로, 새 게임으로 이동."""
    app, _ = env
    adm = admin_client(app)
    enable_sample(adm)
    gid = adm.post("/api/admin/games", json={"module": "_template", "name": "새 게임"}).get_json()["id"]
    adm.post(f"/api/admin/games/{gid}/state", json={"active": True})
    adm.post("/api/admin/tags", json={"code": "GAME50", "kind": "GAME", "game_id": SAMPLE})
    url_before = [t for t in adm.get("/api/admin/tags").get_json()["tags"] if t["code"] == "GAME50"][0]["url"]
    adm.post("/api/admin/tags/GAME50", json={"game_id": gid, "confirm": True})
    c = signup(app)
    assert c.get("/t/GAME50").headers["Location"].endswith("/play/" + gid)
    url_after = [t for t in adm.get("/api/admin/tags").get_json()["tags"] if t["code"] == "GAME50"][0]["url"]
    assert url_before == url_after


def test_ordered_mode(env):
    app, clock = env
    adm = admin_client(app)
    enable_sample(adm, mode="ordered")
    gid = adm.post("/api/admin/games", json={"module": "_template", "name": "두번째"}).get_json()["id"]
    adm.post(f"/api/admin/games/{gid}/state", json={"active": True})
    active = [g["id"] for g in adm.get("/api/admin/games").get_json()["games"] if g["active"]]
    c = signup(app)
    first, second = active[0], active[1]
    assert c.post("/api/session/start", json={"game_id": second}).status_code == 403


# ---------------------------------------------------------------- 결과 검증·보상
def test_reward_and_duplicate_submit(env):
    app, clock = env
    adm = admin_client(app)
    enable_sample(adm)
    c = signup(app)
    s, r = play_once(c, clock, score=15)
    d = r.get_json()
    assert d["ok"] and d["result"]["stars"] == 3 and d["result"]["coins"] == 30
    # 네트워크 재전송: 같은 응답, 추가 지급 없음
    r2 = c.post("/api/session/submit", json={"session_id": s["session_id"], "submit_key": s["submit_key"], "result": {"score": 15}})
    assert r2.get_json()["duplicate"]
    assert c.get("/api/me/status").get_json()["me"]["coins_earned"] == 30
    # 보상 횟수(1회) 소진 후에는 기록만
    _, r3 = play_once(c, clock, score=15)
    assert r3.get_json()["result"]["coins"] == 0
    assert c.get("/api/me/status").get_json()["me"]["coins_earned"] == 30


def test_result_validation(env):
    app, clock = env
    adm = admin_client(app)
    enable_sample(adm)
    c = signup(app)
    _, r = play_once(c, clock, score=15, wait=2)          # 너무 빨리 끝남
    assert r.status_code == 422
    _, r = play_once(c, clock, score=999, wait=20)        # 속도 초과
    assert r.status_code == 422
    _, r = play_once(c, clock, score=15, wait=500)        # 제한 시간 초과
    assert r.status_code == 422
    s = c.post("/api/session/start", json={"game_id": SAMPLE}).get_json()
    clock.advance(20)
    r = c.post("/api/session/submit", json={"session_id": s["session_id"], "submit_key": "wrong", "result": {"score": 1}})
    assert r.status_code == 403
    assert c.get("/api/me/status").get_json()["me"]["coins_earned"] == 0


def test_pause_does_not_count_and_new_game_abandons_old(env):
    app, clock = env
    adm = admin_client(app)
    enable_sample(adm)
    c = signup(app)
    s = c.post("/api/session/start", json={"game_id": SAMPLE}).get_json()
    clock.advance(10)
    c.post("/api/session/pause", json={"session_id": s["session_id"]})
    clock.advance(100)   # 전화 수신 등 — 활성 시간에 포함되지 않음
    assert c.post("/api/session/resume", json={"session_id": s["session_id"]}).get_json()["ok"]
    clock.advance(10)
    r = c.post("/api/session/submit", json={"session_id": s["session_id"], "submit_key": s["submit_key"], "result": {"score": 12}})
    assert r.get_json()["ok"]
    # 다른 NFC 게임 시작 → 이전 세션 종료(보상 없음)
    s1 = c.post("/api/session/start", json={"game_id": SAMPLE}).get_json()
    c.post("/api/session/start", json={"game_id": SAMPLE})
    clock.advance(20)
    r = c.post("/api/session/submit", json={"session_id": s1["session_id"], "submit_key": s1["submit_key"], "result": {"score": 12}})
    assert r.status_code == 409


def test_pause_too_long_expires(env):
    app, clock = env
    adm = admin_client(app)
    enable_sample(adm)
    c = signup(app)
    s = c.post("/api/session/start", json={"game_id": SAMPLE}).get_json()
    c.post("/api/session/pause", json={"session_id": s["session_id"]})
    clock.advance(10000)
    assert c.post("/api/session/resume", json={"session_id": s["session_id"]}).get_json()["expired"]


def test_preview_not_recorded(env):
    app, clock = env
    adm = admin_client(app)
    s = adm.post("/api/session/start", json={"game_id": SAMPLE, "preview": True, "difficulty": "middle"}).get_json()
    assert s["ok"] and s["preview"]
    clock.advance(20)
    d = adm.post("/api/session/submit", json={"session_id": s["session_id"], "submit_key": s["submit_key"], "result": {"score": 20}}).get_json()
    assert d["ok"] and d["preview"]
    assert adm.get("/api/admin/games").get_json()["has_records"] is False


# ---------------------------------------------------------------- 게임 교체·데이터 보호
def test_game_changes_keep_records(env):
    app, clock = env
    adm = admin_client(app)
    enable_sample(adm)
    gid = adm.post("/api/admin/games", json={"module": "_template", "name": "보조"}).get_json()["id"]
    adm.post(f"/api/admin/games/{gid}/state", json={"active": True})
    c = signup(app)
    play_once(c, clock, score=15)
    st = c.get("/api/me/status").get_json()
    total_before = st["progress"]["total"]
    # 행사 중 보상 변경 → 확인 필요
    r = adm.post(f"/api/admin/games/{SAMPLE}", json={"coins_by_stars": [0, 1, 2, 3]}).get_json()
    assert r.get("need_confirm")
    # 이름 변경 → 기록 유지
    assert adm.post(f"/api/admin/games/{SAMPLE}", json={"name": "새 이름 샘플"}).get_json()["ok"]
    # 보관 → 확인 후, 코인·별 유지, 미션 수 감소
    assert adm.post(f"/api/admin/games/{SAMPLE}/state", json={"archived": True}).get_json().get("need_confirm")
    assert adm.post(f"/api/admin/games/{SAMPLE}/state", json={"archived": True, "confirm": True}).get_json()["ok"]
    st2 = c.get("/api/me/status").get_json()
    assert st2["me"]["coins_earned"] == 30 and st2["me"]["stars"] == 3
    assert st2["progress"]["total"] == total_before - 1
    assert c.get("/api/ranking").get_json()["rows"][0]["coins"] == 30


def test_all_complete_and_bonus(env):
    app, clock = env
    adm = admin_client(app)
    # 다른 활성 게임은 모두 끄고 샘플만 남긴다
    for g in adm.get("/api/admin/games").get_json()["games"]:
        if g["active"]:
            adm.post(f"/api/admin/games/{g['id']}/state", json={"active": False, "confirm": True})
    enable_sample(adm)
    adm.post("/api/admin/settings", json={"all_complete_bonus": 50})
    c = signup(app)
    _, r = play_once(c, clock, score=15)
    d = r.get_json()
    assert d["all_complete"] and d["result"]["coins"] == 80


def test_activation_requires_validation_rules(env, tmp_path):
    app, _ = env
    from app import config, games_registry
    extra = os.path.join(config.data_dir(), config.EXTRA_GAMES_DIRNAME)
    src = os.path.join(config.GAMES_DIR, "_template")
    # 1) 템플릿 복사만으로 새 게임 추가 → 공통 코드 수정 없이 동작
    shutil.copytree(src, os.path.join(extra, "my_new_game"))
    p = os.path.join(extra, "my_new_game", "manifest.json")
    man = json.load(open(p, encoding="utf-8"))
    man["module"] = "my_new_game"
    man["title"] = "새로 만든 게임"
    json.dump(man, open(p, "w", encoding="utf-8"), ensure_ascii=False)
    # 2) 검증 규칙이 없는 모듈
    shutil.copytree(src, os.path.join(extra, "no_rules"))
    p2 = os.path.join(extra, "no_rules", "manifest.json")
    man2 = dict(man, module="no_rules")
    man2.pop("validation")
    json.dump(man2, open(p2, "w", encoding="utf-8"), ensure_ascii=False)
    games_registry.load_modules(force=True)
    adm = admin_client(app)
    gid = adm.post("/api/admin/games", json={"module": "my_new_game"}).get_json()["id"]
    assert adm.post(f"/api/admin/games/{gid}/state", json={"active": True}).get_json()["ok"]
    assert app.test_client().get(f"/games/my_new_game/game.js").status_code == 200
    bad = adm.post("/api/admin/games", json={"module": "no_rules"}).get_json()["id"]
    r = adm.post(f"/api/admin/games/{bad}/state", json={"active": True}).get_json()
    assert not r["ok"] and "검증" in r["error"]


# ---------------------------------------------------------------- 상점: 예약 → 승인 시 차감
def test_shop_reserve_approve_reject(env):
    app, clock = env
    adm = admin_client(app)
    enable_sample(adm)
    adm.post("/api/admin/products", data={"name": "곰인형", "price": "20", "stock": "2", "per_student_limit": "1"})
    adm.post("/api/admin/products", data={"name": "사탕", "price": "5", "stock": "5", "per_student_limit": "0"})
    prods = {p["name"]: p["id"] for p in adm.get("/api/admin/products").get_json()["products"]}
    c = signup(app)
    play_once(c, clock, score=15)   # 30 코인
    assert c.post("/api/shop/order", json={"product_id": prods["곰인형"]}).get_json()["ok"]
    me = c.get("/api/me/status").get_json()["me"]
    assert me["coins_balance"] == 30 and me["coins_reserved"] == 20 and me["coins_available"] == 10
    assert not c.post("/api/shop/order", json={"product_id": prods["곰인형"]}).get_json()["ok"]   # 1인 제한
    assert c.post("/api/shop/order", json={"product_id": prods["사탕"]}).get_json()["ok"]
    assert not c.post("/api/shop/order", json={"product_id": prods["사탕"], "qty": 2}).get_json()["ok"]  # 코인 부족(5 남음)
    orders = adm.get("/api/admin/orders?status=pending").get_json()["orders"]
    bear = [o for o in orders if o["product"] == "곰인형"][0]
    candy = [o for o in orders if o["product"] == "사탕"][0]
    assert adm.post(f"/api/admin/orders/{bear['id']}/approve").get_json()["ok"]
    assert adm.post(f"/api/admin/orders/{candy['id']}/reject", json={"reason": "품절"}).get_json()["ok"]
    me = c.get("/api/me/status").get_json()
    assert me["me"]["coins_balance"] == 10 and me["me"]["coins_reserved"] == 0
    assert {n["status"] for n in me["notifications"]} == {"approved", "rejected"}
    assert adm.post(f"/api/admin/orders/{bear['id']}/deliver").get_json()["ok"]
    assert c.get("/api/me/status").get_json()["me"]["coins_balance"] == 10   # 수령 시 추가 차감 없음
    p = [x for x in adm.get("/api/admin/products").get_json()["products"] if x["name"] == "곰인형"][0]
    assert p["stock"] == 1 and p["reserved"] == 0
    assert c.get("/api/ranking").get_json()["rows"][0]["coins"] == 30          # 랭킹 감소 없음


# ---------------------------------------------------------------- 협찬·홍보
SLOTS = "auth_footer,map_banner,game_intro,game_result,all_clear,shop_top,ranking_board,net_test"


def test_promo_zero_sponsors_and_default_modes(env):
    app, _ = env
    adm = admin_client(app)
    c = app.test_client()
    slots = c.get("/api/promo?slots=" + SLOTS).get_json()["slots"]
    assert all(s["mode"] == "hidden" for s in slots.values())     # 기본: 숨김
    for mode in ("academy", "recruit", "celebrate"):
        adm.post("/api/admin/promo/settings", json={"promo_default_mode": mode, "academy_name": "행복학원"})
        s = c.get("/api/promo?slots=map_banner").get_json()["slots"]["map_banner"]
        assert s["mode"] == mode and s["items"]
    # 학원 모드인데 내용이 비어 있으면 숨김(빈 상자 없음)
    adm.post("/api/admin/promo/settings", json={"promo_default_mode": "academy", "academy_name": "", "academy_text": ""})
    assert c.get("/api/promo?slots=map_banner").get_json()["slots"]["map_banner"]["mode"] == "hidden"
    assert c.get("/api/promo?slots=net_test").get_json()["slots"]["net_test"]["mode"] == "hidden"   # 기본 꺼짐


def test_sponsor_lifecycle(env):
    app, clock = env
    adm = admin_client(app)
    c = app.test_client()
    r = adm.post("/api/admin/promo/sponsors", json={"name": "<b>테스트</b>상사", "short_text": "<script>alert(1)</script>" + "가" * 100,
                                                     "slots": ["map_banner", "shop_top"], "active": True}).get_json()
    sid = r["id"]
    item = c.get("/api/promo?slots=map_banner").get_json()["slots"]["map_banner"]["items"][0]   # 재시작 없이 반영
    assert item["name"] == "<b>테스트</b>상사"           # 일반 텍스트로 저장(화면은 textContent)
    assert len(item["text"]) == 40                        # 글자 수 제한
    # 로고: PNG 허용, SVG·5MB 초과 거부
    r = adm.post(f"/api/admin/promo/sponsors/{sid}/logo", data={"file": (io.BytesIO(png_bytes()), "logo.png")}, content_type="multipart/form-data").get_json()
    assert r["ok"]
    logo1 = c.get("/api/promo?slots=map_banner").get_json()["slots"]["map_banner"]["items"][0]["logo"]
    assert logo1 and "_s.webp" in logo1
    assert c.get(logo1.split("?")[0]).status_code == 200
    r = adm.post(f"/api/admin/promo/sponsors/{sid}/logo", data={"file": (io.BytesIO(png_bytes(50, 400)), "tall.png")}, content_type="multipart/form-data").get_json()
    logo2 = c.get("/api/promo?slots=map_banner").get_json()["slots"]["map_banner"]["items"][0]["logo"]
    assert logo2 != logo1                                 # 로고 교체 시 주소 변경 → 캐시 문제 없음
    svg = b'<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>'
    r = adm.post(f"/api/admin/promo/sponsors/{sid}/logo", data={"file": (io.BytesIO(svg), "x.svg")}, content_type="multipart/form-data").get_json()
    assert not r["ok"] and "SVG" in r["error"]
    big = b"\x89PNG" + b"0" * (5 * 1024 * 1024 + 10)
    r = adm.post(f"/api/admin/promo/sponsors/{sid}/logo", data={"file": (io.BytesIO(big), "big.png")}, content_type="multipart/form-data").get_json()
    assert not r["ok"] and "5MB" in r["error"]
    # 원본은 학생에게 전송하지 않음
    import glob
    from app import promo as promo_mod
    orig = [os.path.basename(p) for p in glob.glob(os.path.join(promo_mod.promo_dir(), "*_orig.*"))][0]
    assert c.get("/media/promo/" + orig).status_code == 404
    # 노출 기간
    adm.post(f"/api/admin/promo/sponsors/{sid}", json={"start_at": 4102444800})   # 2100년
    assert c.get("/api/promo?slots=map_banner").get_json()["slots"]["map_banner"]["mode"] == "hidden"
    adm.post(f"/api/admin/promo/sponsors/{sid}", json={"start_at": None})
    # 전체 일괄 끄기
    adm.post("/api/admin/promo/settings", json={"promo_global_off": True})
    assert c.get("/api/promo?slots=map_banner").get_json()["slots"]["map_banner"]["mode"] == "hidden"
    adm.post("/api/admin/promo/settings", json={"promo_global_off": False})
    # 협찬 상품 연결 → 협찬사 보관 후에도 상품·교환 기록 유지
    adm.post("/api/admin/products", data={"name": "협찬 선물", "price": "0", "stock": "3", "sponsor_id": str(sid), "show_sponsor": "1"})
    st = signup(app)
    shop = st.get("/api/shop").get_json()
    assert shop["products"][0]["badge"] == "<b>테스트</b>상사 협찬"
    assert st.post("/api/shop/order", json={"product_id": shop["products"][0]["id"]}).get_json()["ok"]
    adm.post(f"/api/admin/promo/sponsors/{sid}", json={"archived": True})
    shop = st.get("/api/shop").get_json()
    assert shop["products"][0]["badge"] is None and len(shop["orders"]) == 1
    oid = adm.get("/api/admin/orders").get_json()["orders"][0]["id"]
    assert adm.post(f"/api/admin/orders/{oid}/approve").get_json()["ok"]
    # 통계: 집계만, CSV
    csv_text = adm.get("/api/admin/promo/stats.csv").get_data(as_text=True)
    assert "노출 위치" in csv_text


def test_promo_history_export_import(env, tmp_path):
    app, _ = env
    adm = admin_client(app)
    sid = adm.post("/api/admin/promo/sponsors", json={"name": "가나상사", "slots": ["map_banner"], "active": True}).get_json()["id"]
    adm.post(f"/api/admin/promo/sponsors/{sid}/logo", data={"file": (io.BytesIO(png_bytes()), "l.png")}, content_type="multipart/form-data")
    hist = adm.get("/api/admin/promo/history").get_json()["history"]
    adm.post(f"/api/admin/promo/sponsors/{sid}", json={"name": "바뀐이름"})
    target = [h for h in hist if "로고" in h["summary"]][0]["id"]
    assert adm.post(f"/api/admin/promo/history/{target}/restore").get_json()["ok"]
    names = [s["name"] for s in adm.get("/api/admin/promo").get_json()["sponsors"] if not s["archived"]]
    assert "가나상사" in names
    data = adm.get("/api/admin/promo/export.zip").data
    # 다른 컴퓨터(새 데이터 폴더)를 흉내: 로고 파일 삭제 후 가져오기
    from app import promo as promo_mod
    for f in os.listdir(promo_mod.promo_dir()):
        os.remove(os.path.join(promo_mod.promo_dir(), f))
    r = adm.post("/api/admin/promo/import", data={"file": (io.BytesIO(data), "p.zip")}, content_type="multipart/form-data").get_json()
    assert r["ok"], r
    item = app.test_client().get("/api/promo?slots=map_banner").get_json()["slots"]["map_banner"]["items"][0]
    assert item["name"] == "가나상사" and item["logo"]


def test_sample_sponsor_inactive_and_no_real_brand(env):
    app, _ = env
    adm = admin_client(app)
    sp = adm.get("/api/admin/promo").get_json()["sponsors"]
    assert len(sp) == 1 and sp[0]["is_sample"] and not sp[0]["active"] and sp[0]["name"] == "예시 협찬사"


def test_print_page_uses_current_promo(env):
    app, _ = env
    adm = admin_client(app)
    adm.post("/api/admin/promo/sponsors", json={"name": "인쇄확인사", "slots": ["print_card"], "active": True})
    html = adm.get("/admin/print/tags").get_data(as_text=True)
    assert "인쇄확인사" in html and "qr.png" in html
    assert adm.get("/api/admin/tags/JOIN/qr.png").mimetype == "image/png"


def test_admin_requires_header_and_login(env):
    app, _ = env
    c = app.test_client()
    assert c.get("/api/admin/dashboard").status_code == 401
    adm = admin_client(app)
    adm.environ_base.pop("HTTP_X_CG")
    assert adm.post("/api/admin/settings", json={"mode": "free"}).status_code == 403


def test_delete_student(env):
    app, clock = env
    adm = admin_client(app)
    enable_sample(adm)
    adm.post("/api/admin/products", data={"name": "사탕", "price": "5", "stock": "3", "per_student_limit": "0"})
    c = signup(app, name="지울학생")
    signup(app, name="남을학생")
    play_once(c, clock, score=15)
    pid = c.get("/api/shop").get_json()["products"][0]["id"]
    assert c.post("/api/shop/order", json={"product_id": pid}).get_json()["ok"]
    sid = [s for s in adm.get("/api/admin/students").get_json()["students"] if s["name"] == "지울학생"][0]["id"]
    # 이름이 틀리면 삭제 안 됨
    assert not adm.post(f"/api/admin/students/{sid}/delete", json={"confirm_name": "다른이름"}).get_json()["ok"]
    r = adm.post(f"/api/admin/students/{sid}/delete", json={"confirm_name": "지울학생"}).get_json()
    assert r["ok"] and "백업" in r["message"]
    names = [s["name"] for s in adm.get("/api/admin/students").get_json()["students"]]
    assert names == ["남을학생"]
    assert c.get("/api/me/status").status_code == 401           # 삭제된 학생의 로그인 세션 무효
    assert all(row["name"] != "지울학생" for row in app.test_client().get("/api/ranking").get_json()["rows"])
    p = adm.get("/api/admin/products").get_json()["products"][0]
    assert p["reserved"] == 0 and p["stock"] == 3                # 승인 대기 예약 해제
    assert adm.get("/api/admin/orders").get_json()["orders"] == []
    from app import config
    import os as _os
    assert any("before_delete_student" in f for f in _os.listdir(_os.path.join(config.data_dir(), "backups")))
    # 같은 이름으로 다시 가입 가능
    signup(app, name="지울학생")


def test_teacher_awards(env):
    app, clock = env
    adm = admin_client(app)
    a = signup(app, name="가팀학생")
    b = signup(app, name="나팀학생")
    ids = {s["name"]: s["id"] for s in adm.get("/api/admin/students").get_json()["students"]}
    # 활동 목록 저장
    r = adm.post("/api/admin/activities", json={"activities": [{"name": "눈싸움 우승", "coins": 30, "stars": 2}, {"name": ""}]}).get_json()
    assert r["ok"] and len(r["activities"]) == 1
    # 팀(2명) 지급 + 같은 요청 재전송은 한 번만
    body = {"student_ids": [ids["가팀학생"], ids["나팀학생"]], "coins": 30, "stars": 2, "activity": "눈싸움 우승",
            "memo": "<b>잘했어요</b>", "request_key": "testkey0001"}
    assert adm.post("/api/admin/awards", json=body).get_json()["ok"]
    assert adm.post("/api/admin/awards", json=body).get_json()["ok"]
    st = a.get("/api/me/status").get_json()
    assert st["me"]["coins_earned"] == 30 and st["me"]["stars"] == 2
    n = [x for x in st["notifications"] if x["type"] == "award"]
    assert len(n) == 1 and n[0]["activity"] == "눈싸움 우승" and n[0]["memo"] == "<b>잘했어요</b>"
    a.post("/api/notifications/seen", json={"award_ids": [n[0]["id"]]})
    assert not [x for x in a.get("/api/me/status").get_json()["notifications"] if x["type"] == "award"]
    # 랭킹 반영
    assert app.test_client().get("/api/ranking").get_json()["rows"][0]["coins"] == 30
    # 회수: 보유보다 많이는 불가, 가능한 만큼은 가능
    r = adm.post("/api/admin/awards", json={"student_ids": [ids["가팀학생"]], "coins": -50, "stars": 0, "activity": "조정", "request_key": "testkey0002"}).get_json()
    assert not r["ok"]
    r = adm.post("/api/admin/awards", json={"student_ids": [ids["가팀학생"]], "coins": -10, "stars": -1, "activity": "조정", "request_key": "testkey0003"}).get_json()
    assert r["ok"]
    assert a.get("/api/me/status").get_json()["me"]["coins_earned"] == 20
    # 0/0 지급, 학생 미선택 거부
    assert not adm.post("/api/admin/awards", json={"student_ids": [ids["가팀학생"]], "coins": 0, "stars": 0, "activity": "x", "request_key": "testkey0004"}).get_json()["ok"]
    assert not adm.post("/api/admin/awards", json={"student_ids": [], "coins": 5, "stars": 0, "activity": "x", "request_key": "testkey0005"}).get_json()["ok"]
    # 취소: 나팀학생 지급 취소 → 원상 복구, 두 번 취소 불가
    hist = adm.get(f"/api/admin/awards?student_id={ids['나팀학생']}").get_json()["history"]
    lid = hist[0]["id"]
    assert adm.post(f"/api/admin/awards/{lid}/cancel").get_json()["ok"]
    assert not adm.post(f"/api/admin/awards/{lid}/cancel").get_json()["ok"]
    me = b.get("/api/me/status").get_json()["me"]
    assert me["coins_earned"] == 0 and me["stars"] == 0
    # 코인을 상품 예약에 쓴 뒤에는 그만큼 취소 불가
    adm.post("/api/admin/products", data={"name": "인형", "price": "20", "stock": "5", "per_student_limit": "0"})
    pid = a.get("/api/shop").get_json()["products"][0]["id"]
    assert a.post("/api/shop/order", json={"product_id": pid}).get_json()["ok"]
    first = [h for h in adm.get(f"/api/admin/awards?student_id={ids['가팀학생']}").get_json()["history"] if h["activity"] == "눈싸움 우승"][0]
    assert not adm.post(f"/api/admin/awards/{first['id']}/cancel").get_json()["ok"]
    # 학생 내역
    led = adm.get(f"/api/admin/students/{ids['가팀학생']}/ledger").get_json()["ledger"]
    assert any("눈싸움 우승" in x["what"] for x in led)
    # 학생은 지급 API 사용 불가
    assert a.post("/api/admin/awards", json=body).status_code == 401


def _give(adm, sid, coins, key):
    assert adm.post("/api/admin/awards", json={"student_ids": [sid], "coins": coins, "stars": 0, "activity": "준비", "request_key": key}).get_json()["ok"]


def test_duel(env):
    app, clock = env
    adm = admin_client(app)
    a = signup(app, name="대결하나")
    b = signup(app, name="대결둘")
    ids = {s["name"]: s["id"] for s in adm.get("/api/admin/students").get_json()["students"]}
    _give(adm, ids["대결하나"], 40, "duelprep01")
    _give(adm, ids["대결둘"], 15, "duelprep02")
    # 코인 부족·같은 학생·최대 베팅 초과 거부
    assert not adm.post("/api/admin/duels", json={"a_id": ids["대결하나"], "b_id": ids["대결둘"], "bet": 20, "mode": "tap", "request_key": "duelk00001"}).get_json()["ok"]
    assert not adm.post("/api/admin/duels", json={"a_id": ids["대결하나"], "b_id": ids["대결하나"], "bet": 5, "mode": "tap", "request_key": "duelk00002"}).get_json()["ok"]
    assert not adm.post("/api/admin/duels", json={"a_id": ids["대결하나"], "b_id": ids["대결둘"], "bet": 51, "mode": "tap", "request_key": "duelk00003"}).get_json()["ok"]
    r = adm.post("/api/admin/duels", json={"a_id": ids["대결하나"], "b_id": ids["대결둘"], "bet": 10, "mode": "tap", "request_key": "duelk00004"}).get_json()
    assert r["ok"]
    did = r["duel"]["id"]
    # 같은 요청 재전송 → 같은 대결
    assert adm.post("/api/admin/duels", json={"a_id": ids["대결하나"], "b_id": ids["대결둘"], "bet": 10, "mode": "tap", "request_key": "duelk00004"}).get_json()["duel"]["id"] == did
    # 대결 중 건 코인은 예약 → 사용 가능 코인 감소
    assert b.get("/api/me/status").get_json()["me"]["coins_available"] == 5
    # 정산: 대결둘 승리
    assert adm.post(f"/api/admin/duels/{did}/settle", json={"winner": "b", "a_score": 40, "b_score": 52}).get_json()["ok"]
    assert adm.post(f"/api/admin/duels/{did}/settle", json={"winner": "a"}).get_json()["duel"]["winner_id"] == ids["대결둘"]  # 재정산 불가
    ma, mb = a.get("/api/me/status").get_json(), b.get("/api/me/status").get_json()
    assert ma["me"]["coins_earned"] == 30 and mb["me"]["coins_earned"] == 25 and mb["me"]["coins_available"] == 25
    assert any(n.get("kind") == "duel" and n["coins"] == 10 for n in mb["notifications"])
    assert any(n.get("kind") == "duel" and n["coins"] == -10 for n in ma["notifications"])
    # 취소 → 코인 변화 없음
    did2 = adm.post("/api/admin/duels", json={"a_id": ids["대결하나"], "b_id": ids["대결둘"], "bet": 5, "mode": "real", "request_key": "duelk00005"}).get_json()["duel"]["id"]
    assert adm.post(f"/api/admin/duels/{did2}/cancel").get_json()["ok"]
    assert a.get("/api/me/status").get_json()["me"]["coins_available"] == 30
    # 무승부
    did3 = adm.post("/api/admin/duels", json={"a_id": ids["대결하나"], "b_id": ids["대결둘"], "bet": 5, "mode": "real", "request_key": "duelk00006"}).get_json()["duel"]["id"]
    adm.post(f"/api/admin/duels/{did3}/settle", json={"winner": "draw"})
    assert a.get("/api/me/status").get_json()["me"]["coins_earned"] == 30
    # 학생은 대결 API 사용 불가
    assert a.post("/api/admin/duels", json={}).status_code == 401


def test_real_game_tag(env):
    app, _ = env
    adm = admin_client(app)
    acts = adm.get("/api/admin/activities").get_json()["activities"]
    box = [x for x in acts if x["name"] == "엉덩이 상자 공 털기"][0]
    assert box["ready_sec"] == 5 and box["play_sec"] == 60 and box["id"] == "r_box_ball"
    tag = [t for t in adm.get("/api/admin/tags").get_json()["tags"] if t["code"] == "REAL01"][0]
    assert tag["kind"] == "REAL" and tag["game_name"] == "엉덩이 상자 공 털기"
    # 선생님(관리자) 폰 → 타이머 자동 시작 화면
    r = adm.get("/t/REAL01")
    assert r.status_code == 302 and "/teacher?real=r_box_ball&auto=1" in r.headers["Location"]
    # 학생 폰 → 안내만
    st = signup(app, name="현실학생")
    page = st.get("/t/REAL01").get_data(as_text=True)
    assert "선생님과 함께하는 현실 게임" in page
    # 활동 목록을 다시 저장해도 ID·시간 유지(태그 연결 유지)
    adm.post("/api/admin/activities", json={"activities": acts + [{"name": "새 게임", "coins": 5, "stars": 0, "ready_sec": 3, "play_sec": 30}]})
    acts2 = adm.get("/api/admin/activities").get_json()["activities"]
    assert [x for x in acts2 if x["name"] == "엉덩이 상자 공 털기"][0]["id"] == "r_box_ball"
    new = [x for x in acts2 if x["name"] == "새 게임"][0]
    assert adm.post("/api/admin/tags", json={"code": "REAL02", "kind": "REAL", "game_id": new["id"]}).get_json()["ok"]
    assert not adm.post("/api/admin/tags", json={"code": "REAL03", "kind": "REAL", "game_id": "nope"}).get_json()["ok"]
    assert adm.get("/t/REAL02").headers["Location"].endswith("real=" + new["id"] + "&auto=1")
    # 선생님 페이지 제공
    assert "선생님 휴대폰" in app.test_client().get("/teacher").get_data(as_text=True)


def test_register_new_card_from_phone(env):
    app, _ = env
    adm = admin_client(app)
    phone = admin_client(app)   # 관리자 휴대폰 (관리자 여러 대)
    r = phone.post("/api/admin/tags/new", json={"count": 3}).get_json()
    assert r["ok"] and len(r["cards"]) == 3
    code = r["cards"][0]["code"]
    assert r["cards"][0]["url"].endswith("/t/" + code) and code.startswith("C")
    # 학생이 미지정 카드를 찍으면 안내만
    st = signup(app, name="카드학생")
    assert "아직 준비 중인 카드" in st.get("/t/" + code).get_data(as_text=True)
    # 관리자 휴대폰으로 찍으면 등록 확인 + verified_at 기록
    assert "카드 등록 확인" in phone.get("/t/" + code).get_data(as_text=True)
    t = [x for x in adm.get("/api/admin/tags").get_json()["tags"] if x["code"] == code][0]
    assert t["kind"] == "NEW" and t["verified_at"]
    # 관리자 컴퓨터에서 게임 지정 (대상 없으면 거부)
    assert not adm.post(f"/api/admin/tags/{code}", json={"kind": "GAME"}).get_json()["ok"]
    assert adm.post(f"/api/admin/tags/{code}", json={"kind": "GAME", "game_id": SAMPLE, "name": ""}).get_json()["ok"]
    t = [x for x in adm.get("/api/admin/tags").get_json()["tags"] if x["code"] == code][0]
    assert t["kind"] == "GAME" and t["game_id"] == SAMPLE and t["name"] == "샘플 게임"
    # 지정 후 학생이 찍으면 게임으로 이동, 관리자 폰이면 확인 화면
    enable_sample(adm)
    assert st.get("/t/" + code).headers["Location"].endswith("/play/" + SAMPLE)
    assert "카드 확인" in phone.get("/t/" + code).get_data(as_text=True)
    # 두 번째 카드는 현실 게임으로, 세 번째는 상점으로
    c2, c3 = r["cards"][1]["code"], r["cards"][2]["code"]
    assert adm.post(f"/api/admin/tags/{c2}", json={"kind": "REAL", "game_id": "r_box_ball"}).get_json()["ok"]
    assert phone.get("/t/" + c2).headers["Location"].endswith("real=r_box_ball&auto=1")
    assert adm.post(f"/api/admin/tags/{c3}", json={"kind": "SHOP"}).get_json()["ok"]
    assert st.get("/t/" + c3).headers["Location"].endswith("/shop")
    # 학생은 카드 생성 불가
    assert st.post("/api/admin/tags/new", json={"count": 1}).status_code == 401


def test_wifi_qr_and_poster(env):
    app, _ = env
    adm = admin_client(app)
    assert adm.get("/api/admin/wifi_qr.png").status_code == 404          # 설정 전
    assert adm.post("/api/admin/settings", json={"wifi_ssid": "학원;2F", "wifi_password": 'p:a"ss,1', "wifi_security": "WPA"}).get_json()["ok"]
    r = adm.get("/api/admin/wifi_qr.png")
    assert r.status_code == 200 and r.mimetype == "image/png"
    try:
        import cv2
        import numpy as np
        img = cv2.imdecode(np.frombuffer(r.data, np.uint8), cv2.IMREAD_COLOR)
        text, _pts, _ = cv2.QRCodeDetector().detectAndDecode(img)
        assert text == r'WIFI:T:WPA;S:학원\;2F;P:p\:a\"ss\,1;;', text
    except ImportError:
        pass
    poster = adm.get("/admin/print/wifi").get_data(as_text=True)
    assert "학원;2F" in poster and "모바일 데이터" in poster
    assert "먼저 학원 Wi-Fi" in adm.get("/admin/print/tags").get_data(as_text=True)
    assert adm.get("/api/admin/wifi_info").get_json()["has_qr"]
    # 학생은 Wi-Fi 비밀번호 API 접근 불가
    st = signup(app, name="와이파이학생")
    assert st.get("/api/admin/wifi_info").status_code == 401
    assert not adm.post("/api/admin/settings", json={"wifi_security": "BAD"}).get_json()["ok"]


def test_howto_cards_admin_edit_and_reset(env):
    app, _ = env
    adm = admin_client(app)
    info = adm.get(f"/api/play/{SAMPLE}/info?preview=1&difficulty=lv1").get_json()
    cards = info["game"]["howto_cards"]
    assert 2 <= len(cards) <= 4 and cards[0]["gesture"] == "tap" and info["game"]["howto_video"] is None
    assert info["reward_text"].startswith("⭐1개 이상이면 미션 완료")
    # 잘못된 카드 거부
    bad = [[{"icon": "⭐", "text": "가" * 15}, {"icon": "🎁", "text": "선물"}],
           [{"icon": "⭐", "text": "하나"}],
           [{"icon": "⭐", "text": "하나", "gesture": "fly"}, {"icon": "🎁", "text": "선물"}]]
    for b in bad:
        assert not adm.post(f"/api/admin/games/{SAMPLE}", json={"howto_cards": b}).get_json()["ok"]
    new = [{"icon": "🛷", "gesture": "drag-x", "text": "좌우로 밀어요"}, {"icon": "⚫", "text": "석탄은 피해요", "bad": True},
           {"icon": "<b>", "text": "<i>x</i>"}]
    assert adm.post(f"/api/admin/games/{SAMPLE}", json={"howto_cards": new}).get_json()["ok"]
    got = adm.get(f"/api/play/{SAMPLE}/info?preview=1").get_json()["game"]["howto_cards"]
    assert got[0] == new[0] and got[1]["bad"] is True and got[2]["text"] == "<i>x</i>"   # 화면은 textContent 로 출력
    g = [x for x in adm.get("/api/admin/games").get_json()["games"] if x["id"] == SAMPLE][0]
    assert g["howto_cards_custom"] and g["howto_cards_default"][0]["gesture"] == "tap"
    assert adm.post(f"/api/admin/games/{SAMPLE}", json={"howto_cards": None}).get_json()["ok"]   # [기본값으로]
    assert adm.get(f"/api/play/{SAMPLE}/info?preview=1").get_json()["game"]["howto_cards"] == cards


def test_howto_video_slot(env):
    app, _ = env
    from app import config, games_registry
    extra = os.path.join(config.data_dir(), config.EXTRA_GAMES_DIRNAME)
    dst = os.path.join(extra, "vid_game")
    shutil.copytree(os.path.join(config.GAMES_DIR, "_template"), dst)
    man = json.load(open(os.path.join(dst, "manifest.json"), encoding="utf-8"))
    man["module"] = "vid_game"
    man["howto_video"] = "howto.mp4"
    json.dump(man, open(os.path.join(dst, "manifest.json"), "w", encoding="utf-8"), ensure_ascii=False)
    games_registry.load_modules(force=True)
    adm = admin_client(app)
    gid = adm.post("/api/admin/games", json={"module": "vid_game"}).get_json()["id"]
    assert adm.get(f"/api/play/{gid}/info?preview=1").get_json()["game"]["howto_video"] is None   # 파일 없음 → 자리만
    open(os.path.join(dst, "howto.mp4"), "wb").write(b"\x00\x00\x00\x18ftypmp42")
    games_registry.load_modules(force=True)
    url = adm.get(f"/api/play/{gid}/info?preview=1").get_json()["game"]["howto_video"]
    assert url and url.startswith("/games/vid_game/howto.mp4")
    assert app.test_client().get(url.split("?")[0]).status_code == 200


def test_reset_difficulty_defaults_keeps_coins(env):
    app, clock = env
    adm = admin_client(app)
    enable_sample(adm)
    # 관리자 수정 난이도
    assert adm.post(f"/api/admin/games/{SAMPLE}", json={"settings": {"lv1": {"star1": 1, "star2": 2, "star3": 3}}, "confirm": True}).get_json()["ok"]
    g = [x for x in adm.get("/api/admin/games").get_json()["games"] if x["id"] == SAMPLE][0]
    assert g["has_custom_settings"] and g["effective_settings"]["lv1"]["star1"] == 1
    c = signup(app, name="기본값학생")
    play_once(c, clock, score=15)
    before = c.get("/api/me/status").get_json()["me"]
    rank_before = app.test_client().get("/api/ranking").get_json()["rows"]
    r = adm.post(f"/api/admin/games/{SAMPLE}/reset_settings", json={}).get_json()
    assert r.get("need_confirm") and "학생 기록과 랭킹" in r["message"]
    assert adm.post(f"/api/admin/games/{SAMPLE}/reset_settings", json={"confirm": True}).get_json()["ok"]
    g = [x for x in adm.get("/api/admin/games").get_json()["games"] if x["id"] == SAMPLE][0]
    assert not g["has_custom_settings"] and g["effective_settings"]["lv1"]["star1"] == 5
    assert adm.post("/api/admin/games", json={"module": "_template", "name": "둘째"}).get_json()["ok"]
    r = adm.post("/api/admin/games/reset_all_settings", json={}).get_json()
    assert r.get("need_confirm")
    assert adm.post("/api/admin/games/reset_all_settings", json={"confirm": True}).get_json()["ok"]
    after = c.get("/api/me/status").get_json()["me"]
    assert (after["coins_earned"], after["stars"]) == (before["coins_earned"], before["stars"])
    assert app.test_client().get("/api/ranking").get_json()["rows"] == rank_before


def test_levels_grades_and_shift(env):
    app, clock = env
    adm = admin_client(app)
    cfg = app.test_client().get("/api/config").get_json()
    assert cfg["grades"] == ["초1", "초2", "초3", "초4", "초5", "초6", "중1", "중2", "중3", "고1", "고2", "고3"]
    assert [g["name"] for g in cfg["grade_groups"]] == ["초등", "중등", "고등"]
    from app import levels
    expect = {"초1": "lv1", "초2": "lv1", "초3": "lv2", "초4": "lv2", "초5": "lv3", "초6": "lv3",
              "중1": "lv4", "중2": "lv4", "중3": "lv5", "고1": "lv5", "고2": "lv6", "고3": "lv6"}
    for g, lv in expect.items():
        assert levels.level_for_grade(g) == lv, g
    assert levels.shifted("lv1", -1) == ("lv1", "assist", 80)
    assert levels.shifted("lv6", 1) == ("lv6", "challenge", 100)
    assert levels.shifted("lv3", -1)[:2] == ("lv2", "normal") and levels.shifted("lv3", 1)[:2] == ("lv4", "normal")
    enable_sample(adm)
    c = signup(app, name="일학년", grade="초1")
    info = c.get(f"/api/play/{SAMPLE}/info").get_json()
    assert info["difficulty"] == "lv1" and info["shift_options"]["-1"]["mode"] == "assist"
    assert info["shift_options"]["-1"]["demo_sec"] == 4 and info["shift_options"]["0"]["demo_sec"] == 4
    # 보조 모드: 제한 시간 +30% (샘플 게임 time_limit 은 adjust=time 이 없으면 그대로)
    s = c.post("/api/session/start", json={"game_id": SAMPLE, "shift": -1}).get_json()
    assert s["mode"] == "assist" and s["coin_pct"] == 80
    assert s["settings"]["time_limit"] == 26                     # 20초 × 1.3 (보조 모드 +30%)
    clock.advance(25)
    r = c.post("/api/session/submit", json={"session_id": s["session_id"], "submit_key": s["submit_key"], "result": {"score": 15}}).get_json()
    assert r["result"]["coins"] == 24          # 30 × 80%
    h = signup(app, name="삼학년", grade="고3")
    s = h.post("/api/session/start", json={"game_id": SAMPLE, "shift": 1}).get_json()
    assert s["difficulty"] == "lv6" and s["mode"] == "challenge"
    # 관리자 단계 구성 변경(이름·학년 연결), 학년 중복·누락 거부
    lv = adm.get("/api/admin/levels").get_json()["levels"]
    lv[0]["name"] = "1~2학년"
    assert adm.post("/api/admin/levels", json={"levels": lv}).get_json()["ok"]
    bad = [dict(x) for x in lv]
    bad[1]["grades"] = bad[1]["grades"] + ["초1"]
    assert not adm.post("/api/admin/levels", json={"levels": bad}).get_json()["ok"]
    bad = [dict(x) for x in lv]
    bad[5]["grades"] = ["고2"]
    assert not adm.post("/api/admin/levels", json={"levels": bad}).get_json()["ok"]


def test_apply_mode_adjust():
    from app import levels
    man = {"settings_schema": {"time_limit": {"type": "int", "min": 10, "max": 300, "adjust": "time"},
                               "fall_speed": {"type": "float", "min": 0.1, "max": 2, "adjust": "speed"},
                               "spawn_sec": {"type": "float", "min": 0.2, "max": 5, "adjust": "interval"},
                               "guide": {"type": "int", "min": 0, "max": 1, "adjust": "assist"}}}
    base = {"time_limit": 100, "fall_speed": 1.0, "spawn_sec": 1.15, "guide": 0}
    a = levels.apply_mode(man, base, "assist")
    assert a == {"time_limit": 130, "fall_speed": 1.0, "spawn_sec": 1.15, "guide": 1}
    c = levels.apply_mode(man, base, "challenge")
    assert c["time_limit"] == 80 and c["fall_speed"] == 1.15 and abs(c["spawn_sec"] - 1.0) < 1e-9 and c["guide"] == 0


def test_migrate_old_levels(env, tmp_path):
    app, _ = env
    from app import db, levels
    with db.tx() as c:
        c.execute("UPDATE games SET settings_json=? WHERE id=?",
                  (json.dumps({"elem_low": {"star1": 7}, "elem_high": {"star1": 8}, "middle": {"star1": 9}}), SAMPLE))
        c.execute("INSERT INTO students(name,grade,pin_hash,created_at,coins_earned,stars) VALUES('옛고딩','고등학생','x',0,50,3)")
        c.execute("INSERT INTO students(name,grade,pin_hash,created_at,coins_earned,stars) VALUES('옛중삼','중3','x',0,20,1)")
    db.set_setting("levels_migrated_v6", None)
    res = levels.migrate_v6()
    assert res["games"] == 1 and res["flagged_students"] == 1 and res["backup"]
    s = json.loads(db.q1("SELECT settings_json FROM games WHERE id=?", (SAMPLE,))["settings_json"])
    assert s == {"lv1": {"star1": 7}, "lv3": {"star1": 8}, "lv4": {"star1": 9}}
    old = db.q1("SELECT * FROM students WHERE name='옛고딩'")
    assert old["grade_check"] == 1 and levels.level_for_student(old) == "lv6" and old["coins_earned"] == 50 and old["stars"] == 3
    assert levels.level_for_student(db.q1("SELECT * FROM students WHERE name='옛중삼'")) == "lv5"
    assert levels.migrate_v6() is None                     # 1회만
    adm = admin_client(app)
    row = [x for x in adm.get("/api/admin/students").get_json()["students"] if x["name"] == "옛고딩"][0]
    assert row["grade_check"] and row["level"] == "lv6"
    assert adm.post(f"/api/admin/students/{row['id']}", json={"grade": "고1"}).get_json()["ok"]
    row = [x for x in adm.get("/api/admin/students").get_json()["students"] if x["name"] == "옛고딩"][0]
    assert not row["grade_check"] and row["level"] == "lv5" and row["coins_earned"] == 50


# ---------------------------------------------------------------- v3.3 GAME10 → 루돌프의 종소리 기억하기
BELL = "g10-bell-memory"


def test_fresh_install_game10_is_bell(env):
    app, _ = env
    adm = admin_client(app)
    games = {g["id"]: g for g in adm.get("/api/admin/games").get_json()["games"]}
    assert BELL in games and games[BELL]["active"] and "g_secret_room" not in games
    tag = [t for t in adm.get("/api/admin/tags").get_json()["tags"] if t["code"] == "GAME10"][0]
    assert tag["game_id"] == BELL
    c = signup(app, name="종소리학생")
    assert c.get("/t/GAME10").headers["Location"].endswith("/play/" + BELL)   # GAME10 태그로 새 게임
    assert c.get("/api/me/status").get_json()["progress"]["total"] == 10
    # secret_room 모듈은 지우지 않고 남아 있어 [게임 추가]로 다시 쓸 수 있음
    assert any(m["module"] == "secret_room" and m["valid"] for m in adm.get("/api/admin/modules").get_json()["modules"])


def _old_install(app, clock, relink_elsewhere=False):
    """v3.2 이하 설치 상태 흉내: g_secret_room 이 GAME10 에 연결, 학생이 비밀 방으로 코인·별·완료 기록 보유."""
    from app import db
    adm = admin_client(app)
    now = 1.0
    with db.tx() as c:
        c.execute("DELETE FROM games WHERE id=?", (BELL,))
        c.execute("INSERT INTO games(id,module,name,active,sort_order,created_at,updated_at) VALUES('g_secret_room','secret_room','산타의 비밀 방',1,100,?,?)", (now, now))
        c.execute("UPDATE tags SET game_id=?, name='산타의 비밀 방' WHERE code='GAME10'", ("g_catch_gifts" if relink_elsewhere else "g_secret_room",))
    db.set_setting("data_migrations_done", {})
    st = signup(app, name="비밀방학생")
    sid = [s for s in adm.get("/api/admin/students").get_json()["students"] if s["name"] == "비밀방학생"][0]["id"]
    with db.tx() as c:
        c.execute("INSERT INTO completions(student_id,game_id,best_score,best_stars,plays,rewarded_plays,coins_total,completed,first_completed_at,last_at)"
                  " VALUES(?,?,900,3,1,1,30,1,1,1)", (sid, "g_secret_room"))
        c.execute("UPDATE students SET coins_earned=30, stars=3 WHERE id=?", (sid,))
    return adm, st, sid


def test_existing_install_swaps_game10(env):
    app, clock = env
    from app import data_migrations, db
    adm, st, sid = _old_install(app, clock)
    before = st.get("/api/me/status").get_json()["me"]
    rank_before = app.test_client().get("/api/ranking").get_json()["rows"]
    res = data_migrations.run_all()
    assert res and res[0][0] == "v3.3-game10-bell-memory"
    games = {g["id"]: g for g in adm.get("/api/admin/games").get_json()["games"]}
    assert games[BELL]["active"] and not games[BELL]["archived"]
    assert games["g_secret_room"]["archived"] and not games["g_secret_room"]["active"]       # 삭제 아님, 보관
    tag = [t for t in adm.get("/api/admin/tags").get_json()["tags"] if t["code"] == "GAME10"][0]
    assert tag["game_id"] == BELL and tag["url"].endswith("/t/GAME10")                      # 태그 재기록 불필요
    after = st.get("/api/me/status").get_json()
    assert (after["me"]["coins_earned"], after["me"]["stars"]) == (before["coins_earned"], before["stars"]) == (30, 3)
    assert app.test_client().get("/api/ranking").get_json()["rows"] == rank_before
    assert after["progress"]["total"] == 10                                                    # 미션 수 그대로 10
    assert db.q1("SELECT completed FROM completions WHERE student_id=? AND game_id='g_secret_room'", (sid,))["completed"] == 1
    assert st.get("/t/GAME10").headers["Location"].endswith("/play/" + BELL)
    done = db.get_setting("data_migrations_done")["v3.3-game10-bell-memory"]
    assert done["backup"] and "before_" in done["backup"]                                      # 실행 전 DB 백업
    assert data_migrations.run_all() == []                                                    # 1회만


def test_existing_install_admin_relinked_game10_only_notice(env):
    app, clock = env
    from app import data_migrations
    adm, st, sid = _old_install(app, clock, relink_elsewhere=True)
    data_migrations.run_all()
    tag = [t for t in adm.get("/api/admin/tags").get_json()["tags"] if t["code"] == "GAME10"][0]
    assert tag["game_id"] == "g_catch_gifts"                                                  # 자동으로 바꾸지 않음
    notes = adm.get("/api/admin/dashboard").get_json()["notices"]
    assert any("GAME10 교체 필요" in n["text"] for n in notes)
    nid = [n for n in notes if "GAME10" in n["text"]][0]["id"]
    assert adm.post("/api/admin/notices/dismiss", json={"id": nid}).get_json()["ok"]
    assert not any("GAME10" in n["text"] for n in adm.get("/api/admin/dashboard").get_json()["notices"])


def _bell_honest_fast(settings, tap=0.3, gap=1.6):
    """잘하는 학생의 빠른 정상 기록(실수 없음): (점수, 걸린 시간)."""
    s, g, fl = settings["start_len"], settings["goal_len"], settings["flash_ms"] / 1000
    flashes = sum(range(s, g + 1))
    dur = 0.6 * (g - s + 1) + flashes * fl + flashes * tap + gap * (g - s)
    score = 10 * flashes + settings["lives"] * 30 + max(0, int(settings["time_limit"] - dur))
    return score, dur


def test_bell_validation_all_levels_and_modes():
    from app import games_registry, levels
    games_registry.load_modules(force=True)
    man = games_registry.get_module("bell_memory")["manifest"]
    for lv in levels.LEVEL_KEYS:
        for mode in ("normal", "assist", "challenge"):
            st = levels.apply_mode(man, games_registry.effective_settings(man, {}, lv), mode)
            for tap in (0.25, 0.5, 1.0):
                score, dur = _bell_honest_fast(st, tap=tap)
                ok, why, _ = games_registry.validate_result(man, st, {"score": score, "rounds": st["goal_len"] - st["start_len"] + 1,
                                                                      "max_len": st["goal_len"], "lives_left": st["lives"], "success": 1, "mistakes": 0}, dur)
                assert ok, (lv, mode, tap, score, dur, why)
                assert games_registry.stars_for(score, st) >= 2, (lv, mode, score)         # 목표 길이 성공 = 별 2개 이상
            # 불가능한 기록은 거부
            assert not games_registry.validate_result(man, st, {"score": 5000}, 60)[0]
            assert not games_registry.validate_result(man, st, {"score": 600}, 3)[0]
