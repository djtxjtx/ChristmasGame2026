"""같은 데이터 폴더에서 Python·Dart 서버의 응답을 같은 순서·같은 방법으로 모은다(비교용).

- 관리자 JSON (대시보드·학생·게임·태그·상품·교환·협찬·설정·학년대·도움말·최종 순위·공지·도움 요청·보물·등록 도우미 …)
- 공개 JSON (랭킹·학년대 랭킹·교실 화면·시상 공개·행사 정보·홍보(관리자 nocount))
- 학생마다 원래 PIN 으로 로그인 → 내 상태·지도·상점·내 선물·도움말 언어·보물 요약·게임 정보
- 관리자 PIN 보기(localhost) — 학생마다
- 업로드 파일(협찬 로고 s/p, 주최·학원 로고, 상품 사진)의 바이트
- CSV 내보내기 텍스트
"""
import mig_lib as m

ADMIN_JSON = [
    "/api/admin/dashboard", "/api/admin/students", "/api/admin/levels", "/api/admin/activities", "/api/admin/awards",
    "/api/admin/duels", "/api/admin/modules", "/api/admin/games", "/api/admin/tags", "/api/admin/products", "/api/admin/orders",
    "/api/admin/orders?status=approved", "/api/admin/promo", "/api/admin/promo/preview", "/api/admin/promo/history",
    "/api/admin/promo/stats", "/api/admin/settings", "/api/admin/rank_groups", "/api/admin/rank_groups/stats",
    "/api/admin/help_texts", "/api/admin/final", "/api/admin/announce", "/api/admin/helpreq", "/api/admin/treasures",
    "/api/admin/tag_setup/status", "/api/admin/roster/status", "/api/admin/order_batch/list", "/api/admin/pickup/unpicked",
    "/api/admin/wifi_info", "/api/admin/network",
]
PUBLIC_JSON = ["/api/config", "/api/ranking", "/api/ranking?board=1", "/api/ranking/bands", "/api/ranking/bands?board=1",
               "/api/event", "/api/board/awards"]
STUDENT_JSON = ["/api/me/status", "/api/map", "/api/shop", "/api/shop/mygifts", "/api/me/help_lang", "/api/treasures/summary",
                "/api/help", "/api/ranking", "/api/ranking/bands", "/api/play/g_catch_gifts/info", "/api/play/g_secret_room/info"]
CSV = ["/api/admin/rank_groups/export.csv", "/api/admin/tags/urls.csv", "/api/admin/promo/stats.csv", "/api/admin/tags/order.csv"]


def _json(r):
    try:
        return {"status": r.status_code, "json": r.json()}
    except ValueError:
        return {"status": r.status_code, "text": r.text[:500]}


def capture(base, facts):
    out = {"admin": {}, "public": {}, "students": {}, "pins": {}, "logins": {}, "media": {}, "csv": {}, "pickup": {}}
    adm = m.admin_login(base, facts["admin_password"])
    for p in ADMIN_JSON:
        out["admin"][p] = _json(adm.get(p))
    ids = {s["name"]: s["id"] for s in adm.jget("/api/admin/students")["students"]}
    for name, sid in sorted(ids.items()):
        out["admin"][f"/api/admin/students/<{name}>/ledger"] = _json(adm.get(f"/api/admin/students/{sid}/ledger"))
        r = adm.get(f"/api/admin/students/{sid}/pin")
        out["pins"][name] = (r.json() or {}).get("pin")
    for name, code in sorted((facts.get("pickup_codes") or {}).items()):
        out["pickup"][name] = _json(adm.get(f"/api/admin/pickup/lookup?code={code}"))
    slots = ",".join(s["key"] for s in adm.jget("/api/admin/promo")["slots"])
    out["admin"]["/api/promo?nocount=1"] = _json(adm.get(f"/api/promo?slots={slots}&nocount=1"))
    anon = m.Client(base)
    for p in PUBLIC_JSON:
        out["public"][p] = _json(anon.get(p))
    for p in CSV:
        r = adm.get(p)
        out["csv"][p] = {"status": r.status_code, "type": r.headers.get("Content-Type"), "text": r.content.decode("utf-8-sig", "replace")}
    # 업로드 파일
    promo = adm.jget("/api/admin/promo")
    urls = set()
    for s in promo["sponsors"]:
        for k in ("logo_s", "logo_p"):
            if s.get(k):
                urls.add(s[k])
    for k, v in promo["settings"].items():
        if k.endswith("_url") and v:
            urls.add(v)
    for pr in adm.jget("/api/admin/products")["products"]:
        if pr.get("image"):
            urls.add(pr["image"])
            urls.add(pr["image"].replace("_s.webp", "_p.webp"))
    for u in sorted(urls):
        r = adm.get(u)
        out["media"][u] = {"status": r.status_code, "type": r.headers.get("Content-Type", "").split(";")[0], "bytes": r.content}
    # 학생: 원래 PIN 으로 로그인
    for name, pin in sorted(facts["pins"].items()):
        c, r = m.student_login(base, name, pin)
        out["logins"][name] = r.status_code == 200 and bool((r.json() or {}).get("ok"))
        st = {}
        for p in STUDENT_JSON:
            st[p] = _json(c.get(p))
        out["students"][name] = st
    return out
