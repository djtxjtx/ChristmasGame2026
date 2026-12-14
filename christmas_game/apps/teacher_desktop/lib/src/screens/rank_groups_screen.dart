/// 랭킹 학년대 — **TODO: 아직 placeholder**. 구현하는 사람은 이 파일만 바꾸면 된다(다른 화면과 충돌 없음).
///
/// 옮길 기능 (legacy):
///   - 학년대 이름·개수·학년 연결 편집
///   - 교실 화면(/board) 표시 방식 선택
///   - 학년대 이름을 코드에 고정하지 않는다(CLAUDE.md 14)
///
/// 패턴: ConsumerStatefulWidget + `ref.read(apiClientProvider)` (ApiClient) + PollingMixin(필요하면) +
/// widgets/ (CgTable, confirmDialog(typeToConfirm:), showToast/showResult, ImageUploadButton, LimitedTextField) +
/// util/ko_format.dart (fmtT·hhmm). 자세한 규칙: apps/teacher_desktop/SCREENS.md
library;

import 'package:material_ui/material_ui.dart';

import '../widgets/placeholder_screen.dart';

const rankGroupsScreenSpec = ScreenSpec(
  title: "랭킹 학년대",
  legacyFiles: ["legacy_python/static/admin/admin_rank.js  settingsPanel()", "legacy_python/app/rank_groups.py"],
  endpoints: ["GET  /api/admin/rank_groups · POST /api/admin/rank_groups {groups, board_mode}", "GET  /api/admin/rank_groups/stats"],
  todos: ["학년대 이름·개수·학년 연결 편집", "교실 화면(/board) 표시 방식 선택", "학년대 이름을 코드에 고정하지 않는다(CLAUDE.md 14)"],
);

class RankGroupsScreen extends StatelessWidget {
  const RankGroupsScreen({super.key});

  @override
  Widget build(BuildContext context) => const PlaceholderScreen(spec: rankGroupsScreenSpec);
}
