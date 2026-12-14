/// NFC 태그 관리 — **TODO: 아직 placeholder**. 구현하는 사람은 이 파일만 바꾸면 된다(다른 화면과 충돌 없음).
///
/// 옮길 기능 (legacy):
///   - 태그 표(코드·이름·종류·연결 게임·토큰 필수·활성·접속 수) + 추가·수정
///   - 태그 URL 목록 CSV 저장, QR 이미지(AdminImage), 태그 인쇄
///   - 휴대폰으로 태그 등록하기(QR 표시·진행 상황·재기록 필요만 보기)
///   - 숨은 보물 태그 설정(선착순·보너스 코인·랭킹 포함)
///   - 태그 URL 에는 태그 코드만(CLAUDE.md 6)
///
/// 패턴: ConsumerStatefulWidget + `ref.read(apiClientProvider)` (ApiClient) + PollingMixin(필요하면) +
/// widgets/ (CgTable, confirmDialog(typeToConfirm:), showToast/showResult, ImageUploadButton, LimitedTextField) +
/// util/ko_format.dart (fmtT·hhmm). 자세한 규칙: apps/teacher_desktop/SCREENS.md
library;

import 'package:material_ui/material_ui.dart';

import '../widgets/placeholder_screen.dart';

const tagsScreenSpec = ScreenSpec(
  title: "NFC 태그 관리",
  legacyFiles: [
    "legacy_python/static/admin/admin.js  tags()",
    "legacy_python/static/admin/admin_tagsetup.js (휴대폰 한 대로 태그 등록, v3.8)",
    "legacy_python/static/admin/admin_treasure.js  tagsPanel() (숨은 보물)",
    "legacy_python/docs/NFC_태그_기록_방법_설명서.md",
  ],
  endpoints: [
    "GET  /api/admin/tags · POST /api/admin/tags · /api/admin/tags/new · /api/admin/tags/<code>",
    "GET  /api/admin/tags/<code>/qr.png[?download=1] · /api/admin/tags/urls.csv",
    "GET  /admin/print/tags[?kind=treasure]",
    "GET  /api/admin/tag_setup/status · /api/admin/tag_setup/qr.png",
    "POST /api/admin/tag_setup/new · /presets · /stop",
    "GET  /admin/print/tag_order · /api/admin/tags/order.csv",
    "GET  /api/admin/treasures · POST /api/admin/treasures · /api/admin/treasures/<code> · /api/admin/treasures/settings",
  ],
  todos: [
    "태그 표(코드·이름·종류·연결 게임·토큰 필수·활성·접속 수) + 추가·수정",
    "태그 URL 목록 CSV 저장, QR 이미지(AdminImage), 태그 인쇄",
    "휴대폰으로 태그 등록하기(QR 표시·진행 상황·재기록 필요만 보기)",
    "숨은 보물 태그 설정(선착순·보너스 코인·랭킹 포함)",
    "태그 URL 에는 태그 코드만(CLAUDE.md 6)",
  ],
);

class TagsScreen extends StatelessWidget {
  const TagsScreen({super.key});

  @override
  Widget build(BuildContext context) => const PlaceholderScreen(spec: tagsScreenSpec);
}
