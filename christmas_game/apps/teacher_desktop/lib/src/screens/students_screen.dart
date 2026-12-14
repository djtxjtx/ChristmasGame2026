/// 학생 관리 — **TODO: 아직 placeholder**. 구현하는 사람은 이 파일만 바꾸면 된다(다른 화면과 충돌 없음).
///
/// 옮길 기능 (legacy):
///   - 이름 검색 + 학년대 필터 + 학생 표(이름·학년·단계·누적·보유·예약·별·미션 완료·최근 접속·비밀번호·상태)
///   - 도움 요청에서 넘어올 때 ref.read(adminNavProvider).arg['search'] 를 검색칸에 넣기
///   - 학년 바꾸기(확인 창), 비밀번호 확인(localhost)·재설정, 잠금 해제, 사용 중지/재개
///   - 삭제: confirmDialog(typeToConfirm: 학생 이름) — 삭제 직전 서버가 자동 백업 (CLAUDE.md 7)
///   - 내역·지급(ledger) 창
///   - 명단 등록(CSV/xlsx 양식 받기·미리보기·검증·등록·결과 파일 저장) + 로그인 카드 인쇄·재발급
///
/// 패턴: ConsumerStatefulWidget + `ref.read(apiClientProvider)` (ApiClient) + PollingMixin(필요하면) +
/// widgets/ (CgTable, confirmDialog(typeToConfirm:), showToast/showResult, ImageUploadButton, LimitedTextField) +
/// util/ko_format.dart (fmtT·hhmm). 자세한 규칙: apps/teacher_desktop/SCREENS.md
library;

import 'package:material_ui/material_ui.dart';

import '../widgets/placeholder_screen.dart';

const studentsScreenSpec = ScreenSpec(
  title: "학생 관리",
  legacyFiles: [
    "legacy_python/static/admin/admin.js  students(), showLedger()",
    "legacy_python/static/admin/admin_roster.js (명단 등록·로그인 카드)",
    "legacy_python/static/admin/admin_rank.js  bandFilter()",
  ],
  endpoints: [
    "GET  /api/admin/students  (can_view_pin = localhost → 앱에서는 true)",
    "POST /api/admin/students/<sid> {grade | pin | unlock | disabled}",
    "GET  /api/admin/students/<sid>/pin (localhost 전용)",
    "POST /api/admin/students/<sid>/delete {confirm_name}",
    "GET  /api/admin/students/<sid>/ledger",
    "POST /api/admin/students/<sid>/login_card/reissue",
    "GET  /api/admin/roster/template.csv|xlsx · /api/admin/roster/status",
    "POST /api/admin/roster/preview|validate|register (multipart file)",
    "GET  /api/admin/roster/result/<rid>.<fmt>",
    "GET  /admin/print/login_cards?ids=… (localhost 전용, openPrintPage)",
    "GET  /api/admin/rank_groups (학년대 필터)",
  ],
  todos: [
    "이름 검색 + 학년대 필터 + 학생 표(이름·학년·단계·누적·보유·예약·별·미션 완료·최근 접속·비밀번호·상태)",
    "도움 요청에서 넘어올 때 ref.read(adminNavProvider).arg['search'] 를 검색칸에 넣기",
    "학년 바꾸기(확인 창), 비밀번호 확인(localhost)·재설정, 잠금 해제, 사용 중지/재개",
    "삭제: confirmDialog(typeToConfirm: 학생 이름) — 삭제 직전 서버가 자동 백업 (CLAUDE.md 7)",
    "내역·지급(ledger) 창",
    "명단 등록(CSV/xlsx 양식 받기·미리보기·검증·등록·결과 파일 저장) + 로그인 카드 인쇄·재발급",
  ],
);

class StudentsScreen extends StatelessWidget {
  const StudentsScreen({super.key});

  @override
  Widget build(BuildContext context) => const PlaceholderScreen(spec: studentsScreenSpec);
}
