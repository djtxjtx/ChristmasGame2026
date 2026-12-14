/// 협찬·홍보 관리 — **TODO: 아직 placeholder**. 구현하는 사람은 이 파일만 바꾸면 된다(다른 화면과 충돌 없음).
///
/// 옮길 기능 (legacy):
///   - 기본 표시 방식·행사 기본 정보(학원 로고 업로드)
///   - 협찬사 목록(드래그 순서, 복제, 로고, 노출 위치·기간, 연결 상품)
///   - 협찬 등급(명칭·개수), 노출 위치(슬롯) 켜기/끄기
///   - 폭별 미리보기(promo_preview.html 을 브라우저로), 변경 이력·되돌리기, 노출 통계 CSV, 내보내기/가져오기 zip
///   - 협찬 콘텐츠를 코드에 넣지 않는다(CLAUDE.md 1)
///
/// 패턴: ConsumerStatefulWidget + `ref.read(apiClientProvider)` (ApiClient) + PollingMixin(필요하면) +
/// widgets/ (CgTable, confirmDialog(typeToConfirm:), showToast/showResult, ImageUploadButton, LimitedTextField) +
/// util/ko_format.dart (fmtT·hhmm). 자세한 규칙: apps/teacher_desktop/SCREENS.md
library;

import 'package:material_ui/material_ui.dart';

import '../widgets/placeholder_screen.dart';

const promoScreenSpec = ScreenSpec(
  title: "협찬·홍보 관리",
  legacyFiles: [
    "legacy_python/static/admin/admin.js  promoTab()",
    "legacy_python/static/admin/promo_preview.html",
    "legacy_python/docs/협찬_홍보_관리_설명서.md · 협찬사_로고_제출_규격_안내.md",
  ],
  endpoints: [
    "GET  /api/admin/promo · POST /api/admin/promo/settings · /api/admin/promo/settings/logo/<which>",
    "POST /api/admin/promo/sponsors · /api/admin/promo/sponsors/<sid> · /<sid>/logo · /<sid>/duplicate · /api/admin/promo/sponsors/order",
    "POST /api/admin/promo/tiers · /api/admin/promo/slots/<key>",
    "GET  /api/admin/promo/history · POST /api/admin/promo/history/<hid>/restore",
    "GET  /api/admin/promo/stats · /api/admin/promo/stats.csv · /api/admin/promo/preview",
    "GET  /api/admin/promo/export.zip · POST /api/admin/promo/import",
  ],
  todos: [
    "기본 표시 방식·행사 기본 정보(학원 로고 업로드)",
    "협찬사 목록(드래그 순서, 복제, 로고, 노출 위치·기간, 연결 상품)",
    "협찬 등급(명칭·개수), 노출 위치(슬롯) 켜기/끄기",
    "폭별 미리보기(promo_preview.html 을 브라우저로), 변경 이력·되돌리기, 노출 통계 CSV, 내보내기/가져오기 zip",
    "협찬 콘텐츠를 코드에 넣지 않는다(CLAUDE.md 1)",
  ],
);

class PromoScreen extends StatelessWidget {
  const PromoScreen({super.key});

  @override
  Widget build(BuildContext context) => const PlaceholderScreen(spec: promoScreenSpec);
}
