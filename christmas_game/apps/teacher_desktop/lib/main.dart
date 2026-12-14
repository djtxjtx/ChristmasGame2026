/// 크리스마스 미션 교사용 데스크톱 앱 (macOS · Windows, v4.0).
///
///   cg_teacher_desktop [--port 8080] [--host 0.0.0.0] [--data-dir 경로] [--program-dir 경로] [--no-autostart-server]
///
/// 서버(packages/server)를 백그라운드 isolate 에 내장하고, 서버 상태 창 + 관리자 화면을 제공한다. README.md 참고.
library;

import 'package:material_ui/material_ui.dart';

import 'src/app.dart';
import 'src/state/app_options.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(await buildTeacherApp(AppOptions.parse(args)));
}
