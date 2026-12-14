/// 프로그램 폴더(서버가 읽는 리소스: games/, seed/, static/, web/) 찾기.
///
/// 순서 (README.md "프로그램 폴더" 참고):
///   1. 실행 인자 `--program-dir <경로>`
///   2. 환경변수 `CG_PROGRAM_DIR`
///   3. 설치본: 실행 파일 옆 `program/` (Windows·Linux), macOS 는 `<앱>.app/Contents/Resources/program/`
///   4. 개발 실행: 현재 폴더·실행 파일 폴더에서 위로 올라가며 `packages/server/assets/seed` 를 찾음
///      (→ games 는 서버 Config 가 `../../games` = packages/games 로 찾는다)
///   못 찾으면 null → 서버 Config 의 기본 규칙을 따른다.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

bool _isProgramDir(String d) => Directory(p.join(d, 'seed')).existsSync();

/// 설치본에서 프로그램 폴더가 있어야 하는 위치(실행 파일 기준).
String bundledProgramDir({String? resolvedExecutable, bool? isMacOS}) {
  final exeDir = p.dirname(resolvedExecutable ?? Platform.resolvedExecutable);
  if (isMacOS ?? Platform.isMacOS) {
    // ChristmasGame2026.app/Contents/MacOS/<exe> → Contents/Resources/program
    return p.normalize(p.join(exeDir, '..', 'Resources', 'program'));
  }
  return p.join(exeDir, 'program');
}

String? resolveProgramDir({String? explicit, Map<String, String>? env, String? resolvedExecutable, String? cwd}) {
  if (explicit != null && explicit.isNotEmpty) return explicit;
  final e = env ?? Platform.environment;
  final fromEnv = e['CG_PROGRAM_DIR'];
  if (fromEnv != null && fromEnv.isNotEmpty) return fromEnv;
  final bundled = bundledProgramDir(resolvedExecutable: resolvedExecutable);
  if (_isProgramDir(bundled)) return bundled;
  for (final start in [cwd ?? Directory.current.path, p.dirname(resolvedExecutable ?? Platform.resolvedExecutable)]) {
    var d = p.absolute(start);
    for (var i = 0; i < 12; i++) {
      for (final cand in [p.join(d, 'packages', 'server', 'assets'), p.join(d, 'christmas_game', 'packages', 'server', 'assets')]) {
        if (_isProgramDir(cand)) return p.normalize(cand);
      }
      final parent = p.dirname(d);
      if (parent == d) break;
      d = parent;
    }
  }
  return null;
}
