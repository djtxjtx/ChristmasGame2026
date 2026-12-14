/// 도움말 번역 — **TODO: 아직 placeholder**. 구현하는 사람은 이 파일만 바꾸면 된다(다른 화면과 충돌 없음).
///
/// 옮길 기능 (legacy):
///   - 🌐 도움말 번역(Русский · 中文) 키별 편집 표
///   - 기본값 되돌리기·글자 수 제한
///
/// 패턴: ConsumerStatefulWidget + `ref.read(apiClientProvider)` (ApiClient) + PollingMixin(필요하면) +
/// widgets/ (CgTable, confirmDialog(typeToConfirm:), showToast/showResult, ImageUploadButton, LimitedTextField) +
/// util/ko_format.dart (fmtT·hhmm). 자세한 규칙: apps/teacher_desktop/SCREENS.md
library;

import 'package:material_ui/material_ui.dart';

import '../widgets/placeholder_screen.dart';

const helpTextsScreenSpec = ScreenSpec(
  title: "도움말 번역",
  legacyFiles: ["legacy_python/static/admin/admin_help.js", "legacy_python/app/help_i18n.py", "legacy_python/docs/도움말_번역_관리_설명서.md"],
  endpoints: ["GET  /api/admin/help_texts · POST /api/admin/help_texts"],
  todos: ["🌐 도움말 번역(Русский · 中文) 키별 편집 표", "기본값 되돌리기·글자 수 제한"],
);

class HelpTextsScreen extends StatelessWidget {
  const HelpTextsScreen({super.key});

  @override
  Widget build(BuildContext context) => const PlaceholderScreen(spec: helpTextsScreenSpec);
}
