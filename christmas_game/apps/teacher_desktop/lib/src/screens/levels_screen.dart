/// 학년 · 단계 — **TODO: 아직 placeholder**. 구현하는 사람은 이 파일만 바꾸면 된다(다른 화면과 충돌 없음).
///
/// 옮길 기능 (legacy):
///   - lv1~lv6 이름·연결 학년(각 학년은 한 단계에만) 표
///   - 쉽게/어렵게 선택 허용 + 코인 %
///   - 6단계 데이터 옮기기 결과 표시(migration)
///   - 단계 키·학년 목록은 서버 응답에서(코드에 고정 금지, CLAUDE.md 12)
///
/// 패턴: ConsumerStatefulWidget + `ref.read(apiClientProvider)` (ApiClient) + PollingMixin(필요하면) +
/// widgets/ (CgTable, confirmDialog(typeToConfirm:), showToast/showResult, ImageUploadButton, LimitedTextField) +
/// util/ko_format.dart (fmtT·hhmm). 자세한 규칙: apps/teacher_desktop/SCREENS.md
library;

import 'package:material_ui/material_ui.dart';

import '../widgets/placeholder_screen.dart';

const levelsScreenSpec = ScreenSpec(
  title: "학년 · 단계",
  legacyFiles: ["legacy_python/static/admin/admin.js  levelsPanel()", "legacy_python/app/levels.py"],
  endpoints: [
    "GET  /api/admin/levels · POST /api/admin/levels {levels}",
    "POST /api/admin/settings {level_down_coin_pct, level_up_coin_pct, allow_level_shift}",
  ],
  todos: ["lv1~lv6 이름·연결 학년(각 학년은 한 단계에만) 표", "쉽게/어렵게 선택 허용 + 코인 % ", "6단계 데이터 옮기기 결과 표시(migration)", "단계 키·학년 목록은 서버 응답에서(코드에 고정 금지, CLAUDE.md 12)"],
);

class LevelsScreen extends StatelessWidget {
  const LevelsScreen({super.key});

  @override
  Widget build(BuildContext context) => const PlaceholderScreen(spec: levelsScreenSpec);
}
