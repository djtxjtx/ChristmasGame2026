"""v3.4 도움말 번역(ru·zh) 백엔드 테스트: /api/help 한국어 대체, 학생 계정 언어 저장, 관리자 번역 편집, 카드 번역 정리."""
import json
import os

from conftest import admin_client

from app import games_registry, help_i18n

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def signup(app, name="김산타", grade="초3", pin="1234"):
    c = app.test_client()
    r = c.post("/api/signup", json={"name": name, "grade": grade, "pin": pin})
    assert r.get_json()["ok"], r.get_json()
    return c


def test_seed_texts_complete_and_short():
    items = help_i18n.seed_items()
    keys = {x["key"] for x in items}
    for k in ("signup", "login_required", "nfc_tap", "nfc_notification", "qr_fallback", "wifi_keep", "map_read",
              "stars_coins", "gift_exchange", "mission_not_running", "connection_lost", "paused", "rotate_screen",
              "result_save_failed"):
        assert k in keys, k
    for it in items:
        for lg in ("ko", "ru", "zh"):
            assert it[lg], (it["key"], lg)
            assert len(it[lg]) <= help_i18n.TEXT_MAX, (it["key"], lg, len(it[lg]))
    wifi = [x for x in items if x["key"] == "wifi_keep"][0]
    assert "인터넷 없음" in wifi["ko"]


def test_api_help_languages_and_fallback(env):
    app, _ = env
    c = app.test_client()
    ko = c.get("/api/help?lang=ko").get_json()
    ru = c.get("/api/help?lang=ru").get_json()
    zh = c.get("/api/help?lang=zh").get_json()
    assert ko["ok"] and ru["lang"] == "ru" and zh["lang"] == "zh"
    by_ru = {x["key"]: x for x in ru["items"]}
    assert by_ru["signup"]["lang"] == "ru" and not by_ru["signup"]["fallback"]
    assert by_ru["signup"]["ko"].startswith("이름은 한글")
    assert any("一" <= ch <= "鿿" for ch in {x["key"]: x for x in zh["items"]}["paused"]["text"])
    # 도움말 창 고정 문구(제목·닫기 등)도 데이터에서 온다 — 목록에는 섞이지 않는다
    assert ru["ui"]["ui_title"]["text"] == "Помощь" and zh["ui"]["ui_close"]["text"] == "关闭"
    assert not any(x["key"].startswith("ui_") for x in ru["items"])
    assert len(ru["items"]) == 14
    # 지원하지 않는 언어 → 한국어
    assert c.get("/api/help?lang=fr").get_json()["lang"] == "ko"
    # keys 로 일부만
    part = c.get("/api/help?lang=ru&keys=paused,rotate_screen,nope").get_json()
    assert [x["key"] for x in part["items"]] == ["paused", "rotate_screen"]
    # 관리자가 러시아어를 비우면 → 한국어로 대체(빈 칸 금지)
    adm = admin_client(app)
    r = adm.post("/api/admin/help_texts", json={"items": {"paused": {"ru": ""}}}).get_json()
    assert r["ok"], r
    p = {x["key"]: x for x in c.get("/api/help?lang=ru").get_json()["items"]}["paused"]
    assert p["fallback"] and p["lang"] == "ko" and p["text"] == p["ko"] and p["text"]


def test_admin_help_texts_edit_limits_and_reset(env):
    app, _ = env
    adm = admin_client(app)
    d = adm.get("/api/admin/help_texts").get_json()
    assert d["ok"] and d["max"] == 200 and "원어민" in d["review_note"]
    assert {"ko", "ru", "zh", "default", "label"} <= set(d["items"][0])
    # HTML 은 일반 텍스트로 저장(학생 화면은 textContent)
    evil = "<b>Тест</b><img src=x onerror=alert(1)>"
    assert adm.post("/api/admin/help_texts", json={"items": {"paused": {"ru": evil, "zh": "暂停\n测试"}}}).get_json()["ok"]
    p = {x["key"]: x for x in app.test_client().get("/api/help?lang=ru").get_json()["items"]}["paused"]
    assert p["text"] == evil
    z = {x["key"]: x for x in app.test_client().get("/api/help?lang=zh").get_json()["items"]}["paused"]
    assert z["text"] == "暂停 测试"       # 줄바꿈·제어 문자는 한 줄로
    # 200자 초과 거부, 한국어 비우기 거부, 모르는 키 거부
    assert not adm.post("/api/admin/help_texts", json={"items": {"paused": {"ru": "я" * 201}}}).get_json()["ok"]
    assert not adm.post("/api/admin/help_texts", json={"items": {"paused": {"ko": "  "}}}).get_json()["ok"]
    assert not adm.post("/api/admin/help_texts", json={"items": {"zzz": {"ru": "x"}}}).get_json()["ok"]
    assert adm.post("/api/admin/help_texts", json={"items": {"paused": {"ru": "я" * 200}}}).get_json()["ok"]
    items = {x["key"]: x for x in adm.get("/api/admin/help_texts").get_json()["items"]}
    assert items["paused"]["custom"] and items["paused"]["ru"] == "я" * 200
    # 한 항목 되돌리기 → 기본 번역
    r = adm.post("/api/admin/help_texts", json={"reset": True, "key": "paused"}).get_json()
    assert r["ok"]
    items = {x["key"]: x for x in r["items"]}
    assert not items["paused"]["custom"] and items["paused"]["ru"] == items["paused"]["default"]["ru"]
    # 전체 되돌리기
    adm.post("/api/admin/help_texts", json={"items": {"signup": {"zh": "改"}}})
    r = adm.post("/api/admin/help_texts", json={"reset": True}).get_json()
    assert r["ok"] and not any(x["custom"] for x in r["items"])
    # 학생·비로그인은 관리자 API 불가
    assert app.test_client().post("/api/admin/help_texts", json={"reset": True}).status_code in (401, 403)


def test_student_help_lang_persisted_in_account(env):
    app, _ = env
    c = signup(app)
    assert c.get("/api/me/help_lang").get_json()["help_lang"] is None
    assert c.get("/api/me/status").get_json()["help_lang"] is None
    assert c.post("/api/me/help_lang", json={"lang": "ru"}).get_json()["help_lang"] == "ru"
    assert not c.post("/api/me/help_lang", json={"lang": "fr"}).get_json()["ok"]
    # 다른 기기에서 로그인해도 계정 값 유지
    phone2 = app.test_client()
    assert phone2.post("/api/login", json={"name": "김산타", "pin": "1234"}).get_json()["ok"]
    assert phone2.get("/api/me/status").get_json()["help_lang"] == "ru"
    assert phone2.post("/api/me/help_lang", json={"lang": "zh-CN"}).get_json()["help_lang"] == "zh"
    assert c.get("/api/me/help_lang").get_json()["help_lang"] == "zh"
    # 로그인 안 한 상태
    anon = app.test_client()
    assert anon.post("/api/me/help_lang", json={"lang": "ru"}).status_code == 401
    # 회원가입 항목은 여전히 이름·학년·비밀번호 3가지뿐 (언어 칸 없음)
    with open(os.path.join(ROOT, "static", "student", "join.html"), encoding="utf-8") as f:
        html = f.read()
    import re
    names = set(re.findall(r'<input[^>]*name="([^"]+)"', html))
    assert names == {"name", "pin"}          # 학년은 버튼(라디오), 언어 선택은 폼 입력이 아님
    assert 'data-help-lang' in html


def test_me_page_requires_login(env):
    app, _ = env
    anon = app.test_client()
    r = anon.get("/me")
    assert r.status_code == 302 and "/login" in r.headers["Location"]
    c = signup(app)
    r = c.get("/me")
    assert r.status_code == 200 and "data-help-lang" in r.get_data(as_text=True)


def test_card_translations_clean_and_flow_to_info(env):
    app, _ = env
    cards, errs = games_registry.clean_cards([
        {"icon": "⭐", "text": "별을 콕 눌러요", "text_ru": "Нажми на звезду", "text_zh": "点一下星星"},
        {"icon": "🎁", "text": "선물", "text_ru": "x" * 31, "text_zh": "  "},
        {"icon": "🎄", "text": "트리", "text_ru": "<i>a</i>\nb"},
    ])
    assert len(cards) == 3
    assert cards[0]["text_ru"] == "Нажми на звезду" and cards[0]["text_zh"] == "点一下星星"
    assert len(cards[1]["text_ru"]) == 30 and "text_zh" not in cards[1]
    assert any("30자" in e for e in errs)
    assert cards[2]["text_ru"] == "<i>a</i> b"
    # 한국어 문구는 여전히 14자 제한
    _c, e2 = games_registry.clean_cards([{"icon": "⭐", "text": "가" * 15}, {"icon": "⭐", "text": "나"}])
    assert any("14자" in e for e in e2)
    # 관리자 카드 수정 → /api/play/<id>/info 로 번역 필드 전달
    adm = admin_client(app)
    games = adm.get("/api/admin/games").get_json()["games"]
    g = [x for x in games if x["active"] and not x["archived"]][0]
    new = [{"icon": "🦌", "text": "루돌프를 위로", "text_ru": "Тяни оленя вверх", "text_zh": "把驯鹿往上拉"}, {"icon": "🔔", "text": "종을 모아요"}]
    assert adm.post(f"/api/admin/games/{g['id']}", json={"howto_cards": new}).get_json()["ok"]
    info = adm.get(f"/api/play/{g['id']}/info?preview=1&difficulty=lv1").get_json()
    hc = info["game"]["howto_cards"]
    assert hc[0]["text_ru"] == "Тяни оленя вверх" and hc[0]["text_zh"] == "把驯鹿往上拉"
    assert "text_ru" not in hc[1]                 # 번역 없음 → 학생 화면은 한국어만
    assert not adm.post(f"/api/admin/games/{g['id']}", json={"howto_cards": [{"icon": "⭐", "text": "가", "text_ru": "я" * 31}, {"icon": "⭐", "text": "나"}]}).get_json()["ok"]
    adm.post(f"/api/admin/games/{g['id']}", json={"howto_cards": None})


def test_all_manifests_have_card_translations():
    mods = games_registry.load_modules(force=True)
    assert "_template" in mods and "bell_memory" in mods
    for name, mod in mods.items():
        cards = mod["manifest"].get("howto_cards") or []
        assert cards, name
        for c in cards:
            for k in ("text_ru", "text_zh"):
                assert c.get(k), (name, c)
                assert len(c[k]) <= games_registry.CARD_TRANS_MAX, (name, k, c[k])
            assert len(c["text"]) <= games_registry.CARD_TEXT_MAX
        cleaned, errs = games_registry.clean_cards(cards)
        assert not errs, (name, errs)
        assert all("text_ru" in c and "text_zh" in c for c in cleaned)
        # 다른 필드(텍스트·아이콘)는 그대로
        assert json.dumps([c["text"] for c in cleaned], ensure_ascii=False) == json.dumps([c["text"] for c in cards], ensure_ascii=False)
