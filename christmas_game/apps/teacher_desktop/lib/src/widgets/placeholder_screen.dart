/// 아직 옮기지 않은 메뉴의 임시 화면. 각 화면 파일(lib/src/screens/*_screen.dart)이 [ScreenSpec] 으로
/// "legacy 어느 파일의 어떤 기능을, 어떤 API 로" 옮겨야 하는지 적어 두고 이 위젯으로 보여 준다.
/// 화면을 구현하면 그 파일의 build() 를 실제 화면으로 바꾸고 SCREENS.md 의 상태를 고친다.
library;

import 'package:material_ui/material_ui.dart';

import 'panel.dart';

class ScreenSpec {
  final String title;
  final List<String> legacyFiles;
  final List<String> endpoints;
  final List<String> todos;
  const ScreenSpec({required this.title, required this.legacyFiles, required this.endpoints, required this.todos});
}

class PlaceholderScreen extends StatelessWidget {
  final ScreenSpec spec;
  const PlaceholderScreen({super.key, required this.spec});

  @override
  Widget build(BuildContext context) {
    final mono = const TextStyle(fontFamily: 'monospace', fontSize: 13);
    return ListView(
      key: const Key('placeholder-screen'),
      padding: const EdgeInsets.all(18),
      children: [
        ScreenTitle(spec.title),
        Note.text('이 화면은 아직 데스크톱 앱으로 옮기는 중입니다(TODO). 그동안 아래 기능은 예전 브라우저 관리자 화면(http://localhost:포트/admin)에서 쓸 수 있습니다.'),
        Panel(
          title: 'TODO — 옮길 기능',
          children: [for (final t in spec.todos) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text('☐ $t'))],
        ),
        Panel(
          title: 'legacy 원본',
          children: [for (final f in spec.legacyFiles) Text(f, style: mono)],
        ),
        Panel(
          title: 'API (packages/server, 관리자 세션 + X-CG)',
          children: [for (final e in spec.endpoints) SelectableText(e, style: mono)],
        ),
      ],
    );
  }
}
