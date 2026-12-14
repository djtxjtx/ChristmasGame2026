/// 교환 승인 · 수령 — **TODO: 아직 placeholder**. 구현하는 사람은 이 파일만 바꾸면 된다(다른 화면과 충돌 없음).
///
/// 옮길 기능 (legacy):
///   - 상태 필터(전체/승인 대기/승인됨(미수령)/수령 완료/거절/학생 취소) + 신청 표
///   - 승인·거절(사유 60자)·수령 완료 버튼 — 승인 때만 코인·재고 차감 안내 문구 그대로
///   - 일괄 선택 → 미리보기 → 승인/거절 (자동 승인 기능 금지, CLAUDE.md 8)
///   - 미수령 선물 목록 + 인쇄
///   - 처리 후 adminBadgesProvider.pollOrders() 로 메뉴 배지 갱신
///
/// 패턴: ConsumerStatefulWidget + `ref.read(apiClientProvider)` (ApiClient) + PollingMixin(필요하면) +
/// widgets/ (CgTable, confirmDialog(typeToConfirm:), showToast/showResult, ImageUploadButton, LimitedTextField) +
/// util/ko_format.dart (fmtT·hhmm). 자세한 규칙: apps/teacher_desktop/SCREENS.md
library;

import 'package:material_ui/material_ui.dart';

import '../widgets/placeholder_screen.dart';

const ordersScreenSpec = ScreenSpec(
  title: "교환 승인 · 수령",
  legacyFiles: [
    "legacy_python/static/admin/admin.js  orders()",
    "legacy_python/static/admin/admin_orders.js (v3.6 일괄 승인·수령)",
    "legacy_python/app/admin_api.py · app/pickup.py · app/shop.py",
  ],
  endpoints: [
    "GET  /api/admin/orders?status=pending|approved|delivered|rejected|cancelled",
    "POST /api/admin/orders/<id>/approve | reject {reason} | deliver",
    "GET  /api/admin/order_batch/list",
    "POST /api/admin/order_batch/preview {ids}",
    "POST /api/admin/order_batch/approve {ids}  (서버가 1건씩 shop.approve)",
    "POST /api/admin/order_batch/reject {ids, reason}",
    "GET  /api/admin/pickup/unpicked",
    "GET  /admin/print/unpicked (인쇄: openPrintPage)",
  ],
  todos: [
    "상태 필터(전체/승인 대기/승인됨(미수령)/수령 완료/거절/학생 취소) + 신청 표",
    "승인·거절(사유 60자)·수령 완료 버튼 — 승인 때만 코인·재고 차감 안내 문구 그대로",
    "일괄 선택 → 미리보기 → 승인/거절 (자동 승인 기능 금지, CLAUDE.md 8)",
    "미수령 선물 목록 + 인쇄",
    "처리 후 adminBadgesProvider.pollOrders() 로 메뉴 배지 갱신",
  ],
);

class OrdersScreen extends StatelessWidget {
  const OrdersScreen({super.key});

  @override
  Widget build(BuildContext context) => const PlaceholderScreen(spec: ordersScreenSpec);
}
