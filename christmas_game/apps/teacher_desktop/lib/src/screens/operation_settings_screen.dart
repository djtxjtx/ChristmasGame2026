/// 운영 설정 — **TODO: 아직 placeholder**. 구현하는 사람은 이 파일만 바꾸면 된다(다른 화면과 충돌 없음).
///
/// 옮길 기능 (legacy):
///   - 운영 모드(투어/자유/지정 순서)·전체 완료 보너스·최대 일시정지·랭킹 표시 인원
///   - QR 대체 접속, 태그 URL 토큰, 현장 회원가입, 학생 랭킹 공개, 코인 대결(최대 베팅·연타 시간)
///   - 👥 미션 혼잡도 기준(여유 ≤ / 붐빔 ≥, 붐빔 > 여유 검사)
///   - 🔑 로그인 QR 사용·현장 가입 QR
///
/// 패턴: ConsumerStatefulWidget + `ref.read(apiClientProvider)` (ApiClient) + PollingMixin(필요하면) +
/// widgets/ (CgTable, confirmDialog(typeToConfirm:), showToast/showResult, ImageUploadButton, LimitedTextField) +
/// util/ko_format.dart (fmtT·hhmm). 자세한 규칙: apps/teacher_desktop/SCREENS.md
library;

import 'package:material_ui/material_ui.dart';

import '../widgets/placeholder_screen.dart';

const operationSettingsScreenSpec = ScreenSpec(
  title: "운영 설정",
  legacyFiles: [
    "legacy_python/static/admin/admin.js  settings() — 운영 모드·보상, 혼잡도 기준",
    "legacy_python/static/admin/admin_roster.js  roster-settings-slot (🔑 학생 로그인·가입 방식)",
  ],
  endpoints: [
    "GET  /api/admin/settings · POST /api/admin/settings {mode, qr_enabled, tag_token_in_url, all_complete_bonus, max_pause_sec, allow_signup, show_ranking_to_students, ranking_size, duel_enabled, duel_max_bet, duel_tap_seconds, crowd_free_max, crowd_busy_min, …}",
    "GET  /api/admin/join_qr.png",
  ],
  todos: [
    "운영 모드(투어/자유/지정 순서)·전체 완료 보너스·최대 일시정지·랭킹 표시 인원",
    "QR 대체 접속, 태그 URL 토큰, 현장 회원가입, 학생 랭킹 공개, 코인 대결(최대 베팅·연타 시간)",
    "👥 미션 혼잡도 기준(여유 ≤ / 붐빔 ≥, 붐빔 > 여유 검사)",
    "🔑 로그인 QR 사용·현장 가입 QR",
  ],
);

class OperationSettingsScreen extends StatelessWidget {
  const OperationSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => const PlaceholderScreen(spec: operationSettingsScreenSpec);
}
