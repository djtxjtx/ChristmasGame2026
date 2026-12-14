"""v4.3.1~v4.3.2 관리자 코인 차감 창 UI 테스트 (Chromium 에뮬레이션: PC 1280px, 태블릿 768px, 휴대폰 375px — 실기 미검증)."""
import pytest

from ui_helpers import run_node, skip_no_pw, start_server, stop_server

pytestmark = skip_no_pw


@pytest.fixture(scope="module")
def server():
    base, proc, data = start_server(8220, 8226, "cg_ui_v431_")
    yield base
    stop_server(proc, data)


def test_coin_deduct_ui(server):
    o = run_node("v431_coin_deduct.js", server)
    assert o["head"] == "김하늘 (초3) · 현재 🪙 60"
    assert o["focus"] == "dd-amount" and o["inputmode"] == "numeric"
    assert o["prev17"].startswith("60 → 43 (17코인 차감)")
    assert o["typedBad"] == "52"            # 'a.-5 2,x' → 숫자만
    assert o["pasted"] == "1000"            # 붙여넣기 "1,000원"
    assert o["warn"] == "현재 60코인까지 차감할 수 있어요" and o["goDisabledOver"]
    assert o["warnColor"].startswith("rgb(176, 0, 32)")
    assert o["quick"] == "20" and not o["goDisabled20"]
    assert o["focusAfterEnter"] == "dd-reason"
    assert o["confirm"] == "김하늘 학생 코인 20개를 차감할까요? (잔액만 차감 · 사유: 규칙 위반) 60 → 40"
    assert o["done"] == "✅ 성공 1명 / 건너뜀 0명" and o["undo"] == "되돌림 완료"
    assert o["rowDefaults"] == ["20", "20", "20"]
    assert any("잔액 부족" in x for x in o["rowWarn"]) and o["shortShown"]
    assert "30 → 25" in o["rowWarn2"]
    assert o["bulkDone"] == "✅ 성공 2명 / 건너뜀 1명", o["bulkLines"]
    for k in ("modal1280", "modal768", "modal375"):
        v = o["overflow"][k]
        assert v["sw"] <= v["cw"] + 1, (k, v)
    assert o["overflow"]["modal768"]["im"] == "numeric" and o["overflow"]["modal375"]["im"] == "numeric"
    assert o["today"] == "오늘 관리자 차감 2건 · 합계 25코인" and o["logRows"] >= 4 and "adjustments.csv" in o["csvHref"]
    assert o["kpi"] == o["today"]
    assert any(x.startswith("관리자 차감 (규칙 위반)") for x in o["meLedger"]), o["meLedger"]
