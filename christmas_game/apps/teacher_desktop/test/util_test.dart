import 'dart:io';

import 'package:cg_teacher_desktop/src/api/api_client.dart';
import 'package:cg_teacher_desktop/src/engine/program_dir.dart';
import 'package:cg_teacher_desktop/src/state/app_options.dart';
import 'package:cg_teacher_desktop/src/util/ko_format.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('한국어 시간 표시', () {
    final t = DateTime(2026, 12, 24, 15, 7).millisecondsSinceEpoch / 1000;
    expect(fmtT(t), '12. 24. 오후 03:07');
    expect(fmtT(DateTime(2026, 12, 24, 0, 5).millisecondsSinceEpoch / 1000), '12. 24. 오전 12:05');
    expect(fmtT(null), '-');
    expect(hhmm(t), '15:07');
    expect(koDate(t), '2026년 12월 24일 (목)');
    expect(ago(100, 135), '35초 전');
    expect(ago(100, 400), '5분 전');
    expect(fmtElapsed(3700), '1시간 1분');
    expect(fmtElapsed(null), '-');
    expect(minSec(65), '1분 5초');
  });

  test('Content-Disposition 파일 이름 (한글 우선)', () {
    expect(filenameFromDisposition("attachment; filename=final_results.xlsx; filename*=UTF-8''%EC%B5%9C%EC%A2%85%EA%B2%B0%EA%B3%BC.xlsx"), '최종결과.xlsx');
    expect(filenameFromDisposition('attachment; filename="a.csv"'), 'a.csv');
    expect(filenameFromDisposition(null), isNull);
  });

  test('실행 인자', () {
    final o = AppOptions.parse(['--port', '9090', '--data-dir', '/x', '--no-autostart-server']);
    expect(o.port, 9090);
    expect(o.dataDir, '/x');
    expect(o.autoStartServer, isFalse);
  });

  test('프로그램 폴더 찾기: 인자 > 환경변수 > 실행 파일 옆 program/ > 개발 폴더', () {
    final tmp = Directory.systemTemp.createTempSync('cgprog');
    addTearDown(() => tmp.deleteSync(recursive: true));
    expect(resolveProgramDir(explicit: '/a', env: {'CG_PROGRAM_DIR': '/b'}), '/a');
    expect(resolveProgramDir(env: {'CG_PROGRAM_DIR': '/b'}), '/b');
    final exe = p.join(tmp.path, 'bundle', 'cg_teacher_desktop');
    Directory(p.join(tmp.path, 'bundle', 'program', 'seed')).createSync(recursive: true);
    expect(resolveProgramDir(env: const {}, resolvedExecutable: exe), p.join(tmp.path, 'bundle', 'program'));
    expect(bundledProgramDir(resolvedExecutable: '/Apps/X.app/Contents/MacOS/X', isMacOS: true), '/Apps/X.app/Contents/Resources/program');
    // 개발: 이 저장소 안에서 실행하면 packages/server/assets 를 찾는다
    final dev = resolveProgramDir(env: const {}, resolvedExecutable: p.join(tmp.path, 'nowhere', 'x'));
    expect(dev, isNotNull);
    expect(dev!.endsWith(p.join('packages', 'server', 'assets')), isTrue);
  });
}
