"""v4.1.10 선물 상점 켜기·끄기 — 상점과 관련된 판단은 모두 이 파일 하나를 본다.

- 설정: settings.shop_enabled (기본 끔). 새로 설치한 DB 와 이미 쓰던 DB 모두 처음 한 번 '끔'으로 넣는다(넣기 전 자동 백업).
- 서버 한 곳(before_request, register())에서 막는다:
  · 학생 상점 API(/api/shop, /api/shop/order, /api/shop/cancel, /api/shop/mygifts, /api/shop/pickup_qr/…) → 403 "상점 운영 안 함"
  · 학생 상점 화면(/shop, SHOP 태그가 보내는 곳) → "지금은 선물 상점을 운영하지 않아요" + 미션 지도로(3초 뒤 자동 이동)
  · 관리자 상점 API 는 읽기만: 상품 추가·수정, 교환 승인·거절(1건·일괄), 교환 신청 마감/다시 받기 → 403.
    예외: 이미 승인된 선물의 '수령 완료'(미수령 목록 처리)는 선생님이 직접 처리하도록 계속 허용한다.
- 화면에는 플래그 하나만 내려 보낸다: 모든 HTML 의 <html data-shop="on|off"> (page()), 학생 요약(student_summary)의 shop_enabled.
  화면은 .shop-only 를 숨기고(CSS 한 줄), 문구는 seed/shop_texts.json 의 on/off 값({{shop:키}})을 쓴다.
- 끌 때: 대기 중인 교환 신청 → '운영 종료로 취소'(승인 전이라 코인 변화 없음), 승인·미수령은 그대로(미수령 목록),
  감사 로그(admin_log) + 관리자 안내 "대기 신청 N건 취소, 미수령 M건 남음".
- 상품·교환·코인·랭킹 데이터는 지우지 않는다. 다시 켜면 모든 기능이 원래대로 돌아온다.
"""
import csv
import io
import json
import os
import re
import threading
import time

from flask import Response, jsonify, request

from . import db

SETTING = "shop_enabled"
API_MSG = "상점 운영 안 함"
SEED_FILE = os.path.join(os.path.dirname(__file__), "seed", "shop_texts.json")
CANCEL_REASON = "운영 종료로 취소"

# 학생 상점 API(경로 앞부분) · 관리자 상점 쓰기 API
STUDENT_API = ("/api/shop",)
ADMIN_WRITE = (
    re.compile(r"^/api/admin/products(/\d+)?$"),
    re.compile(r"^/api/admin/orders/\d+/(approve|reject)$"),
    re.compile(r"^/api/admin/order_batch/(approve|reject)$"),
)
EVENT_SHOP_ACTIONS = ("close_shop", "open_shop")

_seed = {"mtime": None, "data": {}}
_lock = threading.Lock()


def enabled():
    return bool(db.get_setting(SETTING, False))


def _seed_data():
    with _lock:
        try:
            mt = os.path.getmtime(SEED_FILE)
        except OSError:
            return {}
        if mt != _seed["mtime"]:
            try:
                with open(SEED_FILE, encoding="utf-8") as f:
                    _seed["data"] = json.load(f)
                _seed["mtime"] = mt
            except (OSError, ValueError):
                return {}
        return _seed["data"]


def market_in_use():
    """v4.2.0: 선물 상점은 꺼져 있고 산타 마켓을 쓰는 중 → 문구는 seed 의 market 값({마켓} = 마켓 이름)."""
    try:
        from . import market
        return market.enabled()
    except Exception:   # 마켓 표가 아직 없을 때(아주 이른 시작 단계)
        return False


def texts(on=None):
    """{키: 지금 상태의 문구}"""
    on = enabled() if on is None else on
    side = "on" if on else "off"
    mk = None
    if not on and market_in_use():
        from . import market
        mk = market.market_name()
    out = {}
    for k, v in (_seed_data().get("texts") or {}).items():
        v = v or {}
        if mk is not None and v.get("market") is not None:
            out[k] = str(v["market"]).replace("{마켓}", mk)
        else:
            out[k] = str(v.get(side, ""))
    return out


def text(key, on=None):
    return texts(on).get(key, "")


def hidden_promo_slots():
    """상점 끔일 때 표시하지 않는 상점 전용 홍보 슬롯 키(협찬 데이터는 그대로)."""
    return set() if enabled() else set(_seed_data().get("promo_slots") or [])


def counts(c=None):
    c = c or db.connect()
    return {"pending": c.execute("SELECT COUNT(*) FROM orders WHERE status='pending'").fetchone()[0],
            "unpicked": c.execute("SELECT COUNT(*) FROM orders WHERE status='approved'").fetchone()[0],
            "orders_total": c.execute("SELECT COUNT(*) FROM orders").fetchone()[0]}


def set_enabled(on, by="admin", force=False):
    """켜기/끄기. 끌 때 대기 신청 취소(코인 변화 없음)·미수령 유지·감사 로그. 반환: {enabled, cancelled, unpicked, message}
    이미 같은 상태면 아무것도 하지 않는다(force=True: 처음 설정 넣기)."""
    on = bool(on)
    if not force and db.get_setting(SETTING) is not None and enabled() == on:
        return {"enabled": on, "cancelled": 0, "unpicked": counts()["unpicked"], "message": "바뀐 것이 없습니다.", "unchanged": True}
    db.backup_db("shop_on" if on else "shop_off")
    now = time.time()
    with db.tx() as c:
        cancelled = 0
        if not on:
            cancelled = c.execute("UPDATE orders SET status='cancelled', reject_reason=?, decided_at=?, student_seen=1 "
                                  "WHERE status='pending'", (CANCEL_REASON, now)).rowcount
        unpicked = c.execute("SELECT COUNT(*) FROM orders WHERE status='approved'").fetchone()[0]
        db.set_setting(SETTING, on, c)
        msg = ("선물 상점을 켰습니다." if on else f"선물 상점을 껐습니다. 대기 신청 {cancelled}건 취소, 미수령 {unpicked}건 남음")
        db.log_admin("shop_enable" if on else "shop_disable", f"{msg} ({by})", c)
        if not on:
            notes = [n for n in (db.get_setting("admin_notices", []) or []) if not str(n.get("id", "")).startswith("shop_off")]
            notes.append({"id": f"shop_off_{int(now)}", "text": msg + ("" if not unpicked else " — [설정]의 '미수령 목록'에서 선생님이 직접 처리해 주세요."),
                          "at": now})
            db.set_setting("admin_notices", notes, c)
    return {"enabled": on, "cancelled": cancelled, "unpicked": unpicked, "message": msg}


def ensure():
    """v4.1.10 이전 DB·새 DB: 설정이 없으면 '끔'으로 넣는다(시작 백업 + 변경 직전 백업, 1회만)."""
    if db.get_setting(SETTING) is None:
        set_enabled(False, by="v4.1.10 업데이트", force=True)


def is_shop_notice(n):
    """대시보드의 상점 관련 경고(상점 끔일 때 숨김). 끔 안내 자체는 보인다."""
    t = str((n or {}).get("text", ""))
    return not str((n or {}).get("id", "")).startswith("shop_off") and ("교환" in t or "상품" in t or "재고" in t)


# ---------------------------------------------------------------- 서버 한 곳에서 막기
def register(app, helpers):
    err, admin_required, message_page = helpers["err"], helpers["admin_required"], helpers["message_page"]

    @app.before_request
    def shop_guard():
        if enabled():
            return None
        p = request.path
        if p == "/shop":
            return message_page(text("disabled_title"), text("disabled_body"), auto_go=3)
        if any(p == x or p.startswith(x + "/") for x in STUDENT_API):
            return err(API_MSG, 403, shop_disabled=True)
        if request.method == "POST":
            if any(rx.match(p) for rx in ADMIN_WRITE):
                return err(API_MSG + " — 상점 데이터는 읽기만 할 수 있어요. [설정]에서 '상점 사용'을 켜면 다시 쓸 수 있어요.", 403, shop_disabled=True)
            if p == "/api/admin/event":
                b = request.get_json(silent=True) or {}
                if b.get("action") in EVENT_SHOP_ACTIONS:
                    return err(API_MSG, 403, shop_disabled=True)
        return None

    @app.route("/api/admin/shop")
    @admin_required
    def shop_status():
        return jsonify({"ok": True, "enabled": enabled(), **counts()})

    @app.route("/api/admin/shop", methods=["POST"])
    @admin_required
    def shop_set():
        b = request.get_json(silent=True) or {}
        if "enabled" not in b:
            return err("enabled 값이 필요합니다.")
        r = set_enabled(bool(b.get("enabled")))
        return jsonify({"ok": True, **r, **counts()})

    @app.route("/api/admin/shop/orders.csv")
    @admin_required
    def shop_orders_csv():
        """상점 데이터 보기(읽기 전용): 지난 교환 기록 CSV — 이름·학년만(비밀번호·토큰 없음)."""
        out = io.StringIO()
        w = csv.writer(out)
        w.writerow(["번호", "신청 시각", "이름", "학년", "상품", "수량", "코인", "상태", "사유", "승인·거절 시각", "수령 시각"])
        st_ko = {"pending": "대기", "approved": "승인(미수령)", "delivered": "수령 완료", "rejected": "거절", "cancelled": "취소"}

        def ts(v):
            return time.strftime("%Y-%m-%d %H:%M", time.localtime(v)) if v else ""
        for r in db.q("SELECT o.*, s.name AS student, s.grade, p.name AS product FROM orders o JOIN students s ON s.id=o.student_id "
                      "JOIN products p ON p.id=o.product_id ORDER BY o.id"):
            w.writerow([r["id"], ts(r["created_at"]), r["student"], r["grade"], r["product"], r["qty"], r["qty"] * r["price_each"],
                        st_ko.get(r["status"], r["status"]), r["reject_reason"] or "", ts(r["decided_at"]), ts(r["delivered_at"])])
        return Response("﻿" + out.getvalue(), mimetype="text/csv; charset=utf-8",
                        headers={"Content-Disposition": "attachment; filename=shop_orders.csv"})
