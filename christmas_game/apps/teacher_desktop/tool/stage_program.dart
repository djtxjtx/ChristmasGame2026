/// 데스크톱 설치본에 넣을 **프로그램 폴더**를 만든다 → apps/teacher_desktop/build/program/
///
///   cd christmas_game/apps/teacher_desktop
///   dart run tool/stage_program.dart [--web <학생 웹 빌드 폴더>] [--out <폴더>]
///
/// 구성 (서버 Config 가 읽는 이름 그대로):
///   seed/    ← packages/server/assets/seed     (최초 1회 초기 구성안)
///   static/  ← packages/server/assets/static   (예전 HTML 화면: /admin(원격 관리), /teacher, /board, 인쇄 등)
///   games/   ← packages/games/<모듈>/ 의 manifest.json + assets/ + 맨 위 *.json (Dart 코드·테스트·빌드 산출물 제외)
///   web/     ← apps/student_web/build/web       (학생용 Flutter 웹 빌드, 있으면)
///
/// 그 다음 `flutter build windows|linux` 가 CMake install 단계에서 이 폴더를 실행 파일 옆 `program/` 으로 복사한다.
/// macOS 는 README.md 의 "macOS 빌드" 절차(Run Script 로 Contents/Resources/program 에 복사)를 따른다.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

void main(List<String> args) {
  final appDir = p.normalize(p.join(p.dirname(Platform.script.toFilePath()), '..'));
  final root = p.normalize(p.join(appDir, '..', '..'));
  var out = p.join(appDir, 'build', 'program');
  var web = p.join(root, 'apps', 'student_web', 'build', 'web');
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--out' && i + 1 < args.length) out = args[++i];
    if (args[i] == '--web' && i + 1 < args.length) web = args[++i];
  }
  final outDir = Directory(out);
  if (outDir.existsSync()) outDir.deleteSync(recursive: true);
  outDir.createSync(recursive: true);

  final serverAssets = p.join(root, 'packages', 'server', 'assets');
  _copyDir(p.join(serverAssets, 'seed'), p.join(out, 'seed'));
  _copyDir(p.join(serverAssets, 'static'), p.join(out, 'static'));

  final gamesSrc = Directory(p.join(root, 'packages', 'games'));
  var games = 0;
  for (final d in gamesSrc.listSync().whereType<Directory>().toList()..sort((a, b) => a.path.compareTo(b.path))) {
    final name = p.basename(d.path);
    if (name.startsWith('.')) continue;
    final manifest = File(p.join(d.path, 'manifest.json'));
    if (!manifest.existsSync()) continue;
    final dest = p.join(out, 'games', name);
    Directory(dest).createSync(recursive: true);
    for (final e in d.listSync()) {
      final b = p.basename(e.path);
      if (e is File && b.endsWith('.json') && b != 'pubspec.json') e.copySync(p.join(dest, b));
      if (e is Directory && b == 'assets') _copyDir(e.path, p.join(dest, 'assets'));
    }
    games++;
  }

  var webNote = '없음 (apps/student_web 에서 flutter build web 후 다시 실행하세요)';
  if (Directory(web).existsSync()) {
    _copyDir(web, p.join(out, 'web'));
    webNote = web;
  }
  File(p.join(out, 'PROGRAM_DIR.txt')).writeAsStringSync(
    'ChristmasGame2026 프로그램 폴더 (자동 생성: tool/stage_program.dart, ${DateTime.now().toIso8601String()})\n'
    '이 폴더는 설치할 때마다 새로 덮어씁니다. 학생 기록은 여기가 아니라 데이터 폴더에 있습니다.\n',
  );
  stdout.writeln('프로그램 폴더: $out');
  stdout.writeln('  seed, static, games($games개 모듈), web: $webNote');
}

void _copyDir(String src, String dst) {
  final s = Directory(src);
  if (!s.existsSync()) {
    stderr.writeln('경고: $src 가 없습니다');
    return;
  }
  for (final e in s.listSync(recursive: true, followLinks: false)) {
    final rel = p.relative(e.path, from: src);
    if (p.split(rel).any((x) => x == '.dart_tool' || x == '__pycache__')) continue;
    final target = p.join(dst, rel);
    if (e is Directory) {
      Directory(target).createSync(recursive: true);
    } else if (e is File) {
      Directory(p.dirname(target)).createSync(recursive: true);
      e.copySync(target);
    }
  }
}
