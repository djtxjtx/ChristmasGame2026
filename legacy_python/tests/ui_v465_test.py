"""v4.6.5 NFC 바로 쓰기 UI 자동 검사 — 모의 NDEFReader(addInitScript)로 쓰기·다시 읽기를 흉내 냄.
실제 안드로이드 크롬의 Web NFC·실제 NFC 태그 쓰기/읽기/잠그기·chrome://flags 설정은 미검증."""
import pytest

from ui_helpers import run_node, skip_no_pw, start_server, stop_server

pytestmark = skip_no_pw


@pytest.fixture(scope="module")
def server():
    base, proc, data = start_server(8330, 8350, "cg_ui_v465_")
    yield base
    stop_server(proc, data)


def test_v465_nfc_direct_ui(server):
    o = run_node("v465.js", server, timeout=500)
    assert not o.get("fatal"), o.get("fatal")
    assert not o["errors"], o["errors"]
    c = o["checks"]
    for k, a in o["audits"].items():
        assert not a["small"], (k, a["small"][:5])
        assert not a["shortBtn"], (k, a["shortBtn"][:5])
        assert not a["btnText"], (k, a["btnText"][:5])
        assert not a["lowContrast"] and a["minRatio"] >= 7, (k, a["lowContrast"][:5])
        assert not a["banned"], (k, a["banned"])
        assert not a["overflow"], k
        assert not a["clipped"], (k, a["clipped"][:5])
    # 방식 판별
    assert c["detectA"]["mode"] == "A" and c["detectA"]["canLock"] and not c["bannerA"]
    assert c["detectB"]["mode"] == "B" and not c["detectB"]["hasReader"]
    assert c["detectInsecure"]["mode"] == "B" and c["detectInsecure"]["hasReader"] and not c["detectInsecure"]["secure"]
    assert c["classify"] == ["short", "locked", "unsupported", "off", "short", "perm", "abort"]
    # 바로 쓰기: 쓰기 → 다시 읽기 일치 → 서버 확인
    assert c["writeBtn"] == "📲 태그 쓰기" and c["waitText"] == "휴대폰 뒷면을 태그에 대 주세요"
    assert c["beforeTap"] == "todo" and c["afterTap"] == "done"
    assert c["okText"] == "✅ " + c["firstCode"] + " 등록 완료"
    assert c["mockLog1"] == ["read", "write", "read"] and c["written1"] == [c["url1"]]
    assert c["skip"] and "다음 태그" in c["nextBtn"] and c["nextTitle"].split(" ")[0] != c["firstCode"]
    # 덮어쓰기 확인
    assert "들어 있어요. 덮어쓸까요?" in c["owText"] and c["owCancelState"] == "todo"
    assert "등록 완료" in c["owOk"] and c["owState"] == "done"
    # 같은 주소
    assert c["sameText"] == "이미 등록된 태그예요 ✅" and c["sameNoWrite"] and c["sameState"] == "done"
    # 다시 읽은 주소가 다르면 완료 아님
    assert c["mismatch"]["kind"] == "mismatch" and c["mismatch"]["state"] == "todo"
    f = c["fails"]
    assert f["short"]["text"] == "태그에 2초 동안 대고 있어 주세요"
    assert f["locked"]["text"] == "이 태그는 잠겨 있어요. 새 태그를 써 주세요"
    assert f["unsupported"]["text"] == "이 태그는 쓸 수 없어요. NTAG215 태그를 써 주세요"
    assert f["off"]["text"] == "휴대폰 설정에서 NFC 를 켜 주세요" and f["off"]["offPic"]
    for k in f:
        assert f[k]["kind"] == k and "다시 하기" in f[k]["retry"] and f[k]["retryH"] >= 87.5
    assert c["retryOk"] == "done"
    # 잠그기: 기본 숨김 → 설정 켬 → 빨간 경고 → 두 번 확인
    assert c["lockHidden"] and "영원히 다시 쓸 수 없어요" in c["lockWarn"] and "다시는 바꿀 수 없어요" in c["lockWarn2"]
    r, g, b_ = [int(x) for x in c["lockWarnColor"].replace("rgb(", "").replace(")", "").split(",")[:3]]
    assert r > 120 and r > 2 * g and r > 2 * b_   # 빨간 글씨(대비 7:1 을 지키는 진한 빨강)
    assert c["lockedBefore2"] == 0 and c["locks"] == 1 and c["lockedApi"]
    # 여기서 쓰기
    assert "3층 복도" in c["herePlaces"] and "1층 입구" in c["herePlaces"]
    assert sorted(c["hereCards"]) == ["GAME06", "GAME09"] and "GAME06" in c["hereNext"]
    assert c["herePlaced"] == "3층 복도" and c["hereNextTitle"].startswith("GAME09")
    # 앱 방식(B)
    assert "한 번만 설정하면 태그에 대기만 해도 등록돼요" in c["bannerB"]
    assert not c["bOne"]["written"] and c["bOne"]["banner"] and len(c["bOne"]["strip"]) == 6
    assert c["bCopied"] == c["bOne"]["url"]
    assert c["bOk"] == "✅ 확인 완료" and c["bState"] == "done"
    assert c["bNext"]["title"] != "" and c["bNext"]["url"] != c["bOne"]["url"] and "/t/" in c["bNext"]["url"]
    # 설정 안내
    assert c["host"] == c["hostApi"] and c["hostCopied"] == c["host"]
    assert len(c["setupPics"]) == 4 and "chrome://flags" in c["setupPics"][0] and "Insecure origins treated as secure" in c["setupPics"][1]
    assert "Relaunch" in c["setupPics"][3] and "학생 휴대폰에는 필요 없어요" in c["setupNote"]
    assert "준비 완료" not in c["readyBefore"] and c["readyAfter"] == "✅ 바로 쓰기 준비 완료"
    assert c["iphone"] == {"mode": "B", "banner": False}
    assert c["xlsx"]["status"] == 200 and "spreadsheetml" in c["xlsx"]["type"] and c["xlsx"]["size"] > 1000
