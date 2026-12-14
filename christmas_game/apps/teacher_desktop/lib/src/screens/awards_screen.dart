/// 코인·별 지급 — **TODO: 아직 placeholder**. 구현하는 사람은 이 파일만 바꾸면 된다(다른 화면과 충돌 없음).
///
/// 옮길 기능 (legacy):
///   - ① 무엇을 줄까요? (현실 게임·활동 목록, 추가·수정)
///   - ② 누구에게 줄까요? (여러 명 = 팀 지급, 학생 검색)
///   - 지급 실행 + 최근 지급 기록 + 취소
///   - 코인 대결(/api/admin/duels)은 선생님 휴대폰(/teacher) 전용 — 데스크톱에는 목록만 선택
///
/// 패턴: ConsumerStatefulWidget + `ref.read(apiClientProvider)` (ApiClient) + PollingMixin(필요하면) +
/// widgets/ (CgTable, confirmDialog(typeToConfirm:), showToast/showResult, ImageUploadButton, LimitedTextField) +
/// util/ko_format.dart (fmtT·hhmm). 자세한 규칙: apps/teacher_desktop/SCREENS.md
library;

import 'package:material_ui/material_ui.dart';

import '../widgets/placeholder_screen.dart';

const awardsScreenSpec = ScreenSpec(
  title: "코인·별 지급",
  legacyFiles: ["legacy_python/static/admin/admin.js  awardsTab(), showLedger()", "legacy_python/app/awards.py"],
  endpoints: [
    "GET  /api/admin/activities · POST /api/admin/activities",
    "GET  /api/admin/awards · POST /api/admin/awards",
    "POST /api/admin/awards/<lid>/cancel",
    "GET  /api/admin/students",
  ],
  todos: [
    "① 무엇을 줄까요? (현실 게임·활동 목록, 추가·수정)",
    "② 누구에게 줄까요? (여러 명 = 팀 지급, 학생 검색)",
    "지급 실행 + 최근 지급 기록 + 취소",
    "코인 대결(/api/admin/duels)은 선생님 휴대폰(/teacher) 전용 — 데스크톱에는 목록만 선택",
  ],
);

class AwardsScreen extends StatelessWidget {
  const AwardsScreen({super.key});

  @override
  Widget build(BuildContext context) => const PlaceholderScreen(spec: awardsScreenSpec);
}
