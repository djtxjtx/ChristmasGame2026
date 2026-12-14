/// 미니게임 관리 — **TODO: 아직 placeholder**. 구현하는 사람은 이 파일만 바꾸면 된다(다른 화면과 충돌 없음).
///
/// 옮길 기능 (legacy):
///   - 게임 표(드래그로 순서), 활성/비활성/보관, 테스트 플레이 링크(`/play/<id>?preview=1` 브라우저)
///   - 게임 수정: 이름·설명·방법·힌트·아이콘(글자 수 제한 LimitedTextField), 그림 설명 카드, 보상, 운영, 단계별 설정 lv1~lv6(빈칸 = 모듈 기본값)
///   - 학생 기록에 영향 있는 변경은 ApiClient.postConfirm + confirmDialog
///   - 게임 이름·개수를 코드에 쓰지 않는다(CLAUDE.md 2)
///
/// 패턴: ConsumerStatefulWidget + `ref.read(apiClientProvider)` (ApiClient) + PollingMixin(필요하면) +
/// widgets/ (CgTable, confirmDialog(typeToConfirm:), showToast/showResult, ImageUploadButton, LimitedTextField) +
/// util/ko_format.dart (fmtT·hhmm). 자세한 규칙: apps/teacher_desktop/SCREENS.md
library;

import 'package:material_ui/material_ui.dart';

import '../widgets/placeholder_screen.dart';

const gamesScreenSpec = ScreenSpec(
  title: "미니게임 관리",
  legacyFiles: ["legacy_python/static/admin/admin.js  games()", "legacy_python/app/games_registry.py · levels.py"],
  endpoints: [
    "GET  /api/admin/games · GET /api/admin/modules",
    "POST /api/admin/games (추가) · POST /api/admin/games/<gid> (수정, need_confirm → postConfirm)",
    "POST /api/admin/games/<gid>/state {active|archived}",
    "POST /api/admin/games/<gid>/image/<kind> (multipart, ImageUploadButton)",
    "POST /api/admin/games/<gid>/reset_settings · /api/admin/games/reset_all_settings",
    "POST /api/admin/games/order {ids}",
  ],
  todos: [
    "게임 표(드래그로 순서), 활성/비활성/보관, 테스트 플레이 링크(/play/<id>?preview=1 브라우저)",
    "게임 수정: 이름·설명·방법·힌트·아이콘(글자 수 제한 LimitedTextField), 그림 설명 카드, 보상, 운영, 단계별 설정 lv1~lv6(빈칸 = 모듈 기본값)",
    "학생 기록에 영향 있는 변경은 ApiClient.postConfirm + confirmDialog",
    "게임 이름·개수를 코드에 쓰지 않는다(CLAUDE.md 2)",
  ],
);

class GamesScreen extends StatelessWidget {
  const GamesScreen({super.key});

  @override
  Widget build(BuildContext context) => const PlaceholderScreen(spec: gamesScreenSpec);
}
