"""v4.2.2 안내 문장 만들기(조사·품목 문장·읽기용 이름) · 한글 초성 검색 · 선생님/직원 PIN 해시(PBKDF2, 예전 SHA-256 자동 변환).

문장 예문은 tests/data/v422_sentences.json 하나로 Python(app/market_voice.py)과 JS(static/market/voice.js, Node)를 함께 검사한다.
"""
import hashlib
import json
import os
import shutil
import subprocess

import pytest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DATA = os.path.join(ROOT, "tests", "data", "v422_sentences.json")
with open(DATA, encoding="utf-8") as _f:
    CASES = json.load(_f)

SEARCH = [("김하늘", "ㄱㅎㄴ", True), ("김하늘", "하늘", True), ("김하늘", "김한", True), ("김하늘", "김하", True), ("김하늘", "깋", False),
          ("김하늘", "ㅎ늘", True), ("이도윤", "ㄱㅎ", False), ("김닭", "김달", True), ("박서준", "ㅅㅈ", True), ("박서준", "", True),
          ("박서준", "서주", True), ("박서준", "섲", True), ("박서준", "섳", False), ("이하늘", "ㅇㅎㄴ", True)]


def _node():
    return shutil.which("node")


def test_sentence_cases_count():
    assert len(CASES["cases"]) + len(CASES["particles"]) + len(CASES["staff"]) >= 20


@pytest.mark.parametrize("c", CASES["cases"], ids=[c["want"] for c in CASES["cases"]])
def test_kiosk_sentence_python(c):
    from app import market_voice
    assert market_voice.kiosk_sentence(CASES["kiosk_template"], c["name"], c["items"], c["omit_one"]) == c["want"]


@pytest.mark.parametrize("w,p,want", CASES["particles"])
def test_particles_python(w, p, want):
    from app import market_voice
    assert market_voice.with_particle(w, p) == want


@pytest.mark.parametrize("c", CASES["staff"], ids=[c["want"] for c in CASES["staff"]])
def test_staff_sentence_python(c):
    from app import market_voice
    assert market_voice.staff_sentence("{이름} 학생이 {금액}코인을 결제했어요", "{이름} 학생이 {메모}를 샀어요", c["name"], c["amount"], c["memo"]) == c["want"]


def test_items_phrase_rules():
    from app import market_voice as mv
    two = [{"name": "초코과자", "qty": 1}, {"name": "주스", "qty": 2}]
    assert mv.items_phrase(two[:1], omit_one=False) == "초코과자 1개"
    assert mv.items_phrase(two, omit_one=False) == "초코과자 1개와 주스 2개"
    assert mv.items_phrase(two + [{"name": "젤리", "qty": 1}], omit_one=False) == "초코과자 1개 외 2가지"
    assert mv.items_phrase([{"name": "C콘", "qty": 1, "read_name": "씨콘"}], spoken=False) == "C콘"   # 화면에는 원래 이름
    assert mv.items_phrase([], True) == ""
    assert mv.items_phrase(two, False, words={"unit": "봉", "and_more": "외 {n}개"}) == "초코과자 1봉과 주스 2봉"
    assert mv.fill("{이름}이에요", {"이름": "주스"}) == "주스이에요"     # 뒤가 한글이면 '이' 그대로(이다)
    assert mv.fill("{없음}을 샀어요", {}) == "을 샀어요"


@pytest.mark.skipif(not _node(), reason="Node.js 가 없어 JS 문장 검사를 건너뜁니다")
def test_same_cases_in_js():
    script = r"""
const T = require(process.argv[1]); const d = require(process.argv[2]); const out = [];
for (const c of d.cases) out.push([T.kioskSentence(d.kiosk_template, c.name, c.items, c.omit_one), c.want]);
for (const [w, p, want] of d.particles) out.push([T.withParticle(w, p), want]);
for (const c of d.staff) out.push([T.staffSentence('{이름} 학생이 {금액}코인을 결제했어요', '{이름} 학생이 {메모}를 샀어요', c.name, c.amount, c.memo), c.want]);
out.push([T.itemsPhrase([{name:'C콘',qty:1,read_name:'씨콘'}], true, null, false), 'C콘']);
out.push([T.fill('{이름}이에요', {'이름': '주스'}), '주스이에요']);
console.log(JSON.stringify(out));
"""
    r = subprocess.run(["node", "-e", script, os.path.join(ROOT, "static", "market", "voice.js"), DATA], capture_output=True, text=True, timeout=30)
    assert r.returncode == 0, r.stderr
    pairs = json.loads(r.stdout)
    bad = [p for p in pairs if p[0] != p[1]]
    assert not bad and len(pairs) >= 20


def test_choseong_search_python():
    from app import hangul
    for name, q, want in SEARCH:
        assert hangul.matches(name, q) is want, (name, q)
    assert hangul.choseong("김하늘") == "ㄱㅎㄴ"


@pytest.mark.skipif(not _node(), reason="Node.js 가 없어 JS 검사를 건너뜁니다")
def test_choseong_search_and_compose_js():
    script = r"""
const H = require(process.argv[1]); const cases = JSON.parse(process.argv[2]);
console.log(JSON.stringify({m: cases.map(c => H.matches(c[0], c[1])), k: [H.compose('ㄱㅣㅁㅎㅏㄴㅡㄹ'.split('')), H.compose('ㄷㅏㄹㄱ'.split('')), H.compose('ㄷㅏㄹㄱㅣ'.split('')), H.compose('ㄱㅗㅏㅇ'.split('')), H.compose('ㅎ'.split(''))]}));
"""
    r = subprocess.run(["node", "-e", script, os.path.join(ROOT, "static", "market", "hangul.js"), json.dumps(SEARCH, ensure_ascii=False)],
                       capture_output=True, text=True, timeout=30)
    assert r.returncode == 0, r.stderr
    o = json.loads(r.stdout)
    assert o["m"] == [w for _, _, w in SEARCH]
    assert o["k"] == ["김하늘", "닭", "달기", "광", "ㅎ"]


# ---------------------------------------------------------------- PIN 해시
def test_check_pin_hash_formats():
    from app import security
    new = security.hash_secret("1234")
    assert new.startswith("pbkdf2$") and security.check_pin_hash("1234", new) == (True, False)
    assert security.check_pin_hash("0000", new) == (False, False)
    old = hashlib.sha256(b"1234").hexdigest()
    assert security.check_pin_hash("1234", old) == (True, True)
    assert security.check_pin_hash("0000", old) == (False, False)
    assert security.check_pin_hash("1234", "") == (False, False) and security.check_pin_hash("1234", "garbage") == (False, False)


def test_legacy_sha256_station_and_teacher_pins_upgrade(env):
    app, clock = env
    from app import db, security, stations
    old = hashlib.sha256(b"4321").hexdigest()
    db.set_setting("station_pin_hash", old)
    sid = stations.all_stations()[0]["id"]
    with db.tx() as c:
        c.execute("UPDATE stations SET pin_hash=? WHERE id=?", (hashlib.sha256(b"8765").hexdigest(), sid))
    t = app.test_client()
    t.environ_base["HTTP_X_CG"] = "1"
    assert t.post("/api/teacher/login", json={"pin": "1111"}).status_code == 403
    assert db.get_setting("station_pin_hash") == old                  # 틀린 PIN 으로는 바꾸지 않음
    r = t.post("/api/teacher/login", json={"pin": "4321"}).get_json()
    assert r["ok"] and r["scope_all"]
    gh = db.get_setting("station_pin_hash")
    assert gh.startswith("pbkdf2$") and security.check_secret("4321", gh)
    t2 = app.test_client()
    t2.environ_base["HTTP_X_CG"] = "1"
    assert t2.post("/api/teacher/login", json={"pin": "4321"}).get_json()["ok"]      # 바뀐 뒤에도 같은 PIN 으로 로그인
    t3 = app.test_client()
    t3.environ_base["HTTP_X_CG"] = "1"
    assert t3.post("/api/teacher/login", json={"pin": "8765"}).get_json()["ok"]
    assert stations.station_row(sid)["pin_hash"].startswith("pbkdf2$")
    assert db.q1("SELECT COUNT(*) AS n FROM admin_log WHERE action='station_pin_upgrade'")["n"] == 2
    # 새로 정하는 PIN 은 처음부터 PBKDF2
    stations.set_global_pin("2222")
    assert db.get_setting("station_pin_hash").startswith("pbkdf2$")


def test_legacy_sha256_market_staff_pin_upgrade(env):
    app, clock = env
    from app import db, security
    db.set_setting("market_enabled", True)
    db.set_setting("market_staff_pin_hash", hashlib.sha256(b"2468").hexdigest())
    s = app.test_client()
    s.environ_base["HTTP_X_CG"] = "1"
    assert s.post("/api/market/staff/login", json={"pin": "2468"}).get_json()["ok"]
    h = db.get_setting("market_staff_pin_hash")
    assert h.startswith("pbkdf2$") and security.check_secret("2468", h)
    from conftest import admin_client
    adm = admin_client(app)
    adm.post("/api/admin/market/staff_pin", json={"pin": "1357"})
    assert db.get_setting("market_staff_pin_hash").startswith("pbkdf2$")
